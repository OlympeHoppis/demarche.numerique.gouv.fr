# frozen_string_literal: true

module DsFederation
  # Envoie les événements en attente d'une démarche partagée à l'instance partenaire, par lots, dans l'ordre.
  # Un lot est limité en nombre (max_batch_size) et en taille (max_batch_bytes).
  class DeliverJob < ::ActiveJob::Base
    queue_as { DsFederation.config.queue_name }

    LOCK_NAMESPACE = 0x0d5f

    retry_on Client::Failure, wait: :polynomially_longer, attempts: 25

    def self.enqueue_after_commit(shared_procedure)
      ActiveRecord.after_all_transactions_commit { perform_later(shared_procedure.id) }
    end

    # once : une seule tentative (tâche horaire), sans la série de nouveaux essais.
    def perform(shared_procedure_id, once: false)
      shared_procedure = SharedProcedure.find_by(id: shared_procedure_id)
      return if shared_procedure.nil? || !shared_procedure.partner_instance.active?

      # Un seul envoi à la fois par démarche : l'ordre des séquences est préservé.
      outcome = nil
      ran = AdvisoryLock.try_with(LOCK_NAMESPACE, shared_procedure.id) { outcome = deliver_pending(shared_procedure) }

      # Un événement créé pendant que le verrou était tenu a pu voir son propre job abandonner :
      # on vérifie après avoir rendu le verrou.
      self.class.perform_later(shared_procedure.id) if ran && outcome == :done && shared_procedure.outbox_events.pending.exists?
    rescue Client::Failure => e
      raise unless once

      Rails.logger.warn("[ds_federation] envoi de la démarche #{shared_procedure_id} : #{e.message}")
    end

    private

    # :done quand il n'y a plus rien à envoyer, :stopped quand l'envoi est suspendu (événement refusé),
    # :waiting quand une image jointe est encore en cours de traitement par Démarches Numériques (voir AnnouncedFiles).
    def deliver_pending(shared_procedure)
      @single = false
      @last_expected = nil
      @renumbered = false
      loop do
        batch = next_batch(shared_procedure)
        return @wait_until ? wait_for_files(shared_procedure) : :done if batch.empty?

        result = deliver(shared_procedure, batch)
        return :stopped if result == :stopped
      end
    end

    # Le traitement terminé relance l'envoi (Hooks.blob_changed) ; ce job-ci n'est qu'un filet de sécurité.
    def wait_for_files(shared_procedure)
      self.class.set(wait_until: @wait_until + 1.second).perform_later(shared_procedure.id)
      :waiting
    end

    # Lot suivant, dans l'ordre des séquences, sans dépasser le nombre ni la taille maximale
    # (au moins un événement, même s'il dépasse la taille à lui seul).
    def next_batch(shared_procedure)
      limit = @single ? 1 : DsFederation.config.max_batch_size
      rows = shared_procedure.outbox_events.pending.limit(limit).pluck(:id, Arel.sql("octet_length(body::text)"))
      ids = []
      total = 0
      rows.each do |id, size|
        break if ids.any? && total + size.to_i > DsFederation.config.max_batch_bytes

        ids << id
        total += size.to_i
      end
      # L'ordre est gardé : un événement qui attend ses fichiers retient les suivants.
      @wait_until = nil
      OutboxEvent.where(id: ids).order(:sequence).to_a.take_while { (@wait_until = AnnouncedFiles.wait_until(_1)).nil? }
        .each { AnnouncedFiles.refresh!(_1) }
    end

    def deliver(shared_procedure, batch)
      OutboxEvent.where(id: batch.map(&:id)).update_all(["attempts = attempts + 1, updated_at = ?", Time.current])
      response = shared_procedure.partner_instance.client.post(
        "shared_procedures/#{shared_procedure.shared_id}/events", { events: batch.map(&:body) }
      )

      case response.status
      when 200
        mark(batch, response.json["results"])
        # Aucun événement traité : ce n'est pas la réponse de l'instance partenaire (page de maintenance de la
        # passerelle…). Renvoyer le même lot aussitôt tournerait sans fin.
        retry_later!(batch, response) if batch.all? { _1.status == "pending" }
      when 409
        expected = response.json["expected_sequence"].to_i
        retry_later!(batch, response) unless expected.positive?
        mark(batch, response.json["results"])
        # Sans réponse pour un numéro inférieur à celui attendu : ce numéro a déjà servi, avant une restauration d'ici.
        reused = batch.find { _1.status == "pending" && _1.sequence < expected }
        reused ? renumber(shared_procedure, reused.sequence, expected) : resend_from(shared_procedure, expected)
      when 413
        # Corps trop gros pour le serveur web du partenaire : on réessaie événement par événement.
        return @single = true if batch.size > 1

        fail!(batch, "HTTP 413 : événement trop volumineux pour l'instance partenaire (client_max_body_size du serveur web)")
      when 404, 422
        # Un 404 de la passerelle (route supprimée, API non déployée) n'est pas un refus de l'instance partenaire.
        retry_later!(batch, response) unless response.refused_by_partner?

        fail!(batch, describe(response))
      else
        # Y compris 401 : jeton de la passerelle refusé, partenaire pas encore approuvé…
        retry_later!(batch, response)
      end
    end

    # Les événements restent en attente ; l'envoi reprend seul quand la panne est réglée.
    def retry_later!(batch, response)
      message = describe(response)
      OutboxEvent.where(id: batch.map(&:id)).update_all(last_error: message)
      raise Client::Failure.new(message, status: response.status, body: response.json)
    end

    def describe(response) = "HTTP #{response.status} #{response.json.to_json.first(500)}"

    def renumber(shared_procedure, from, expected)
      raise Client::Failure.new("numéros d'envoi encore refusés après renumérotation", status: 409) if @renumbered

      @renumbered = true
      Restoration.renumber!(shared_procedure, from:, expected:)
      nil
    end

    # Le partenaire a détecté un trou : on renvoie depuis la séquence qu'il attend,
    # sauf si cet événement a été refusé (le renvoyer ne servirait à rien : envoi suspendu).
    def resend_from(shared_procedure, expected)
      first = shared_procedure.outbox_events.find_by(sequence: expected)
      if first.nil? || first.status == "failed"
        Rails.logger.error("[ds_federation] #{shared_procedure.shared_id} : l'instance partenaire attend l'événement n° #{expected}, " \
                           "#{first.nil? ? 'introuvable' : 'refusé'} ici : envoi suspendu (rake ds_federation:retry après correction)")
        return :stopped
      end
      # Le même trou deux fois de suite : on réessaiera plus tard plutôt que de boucler.
      raise Client::Failure.new("trou de séquence persistant à n° #{expected}", status: 409) if @last_expected == expected

      @last_expected = expected
      shared_procedure.outbox_events.where(sequence: expected..).where(status: "delivered").update_all(status: "pending")
      nil
    end

    def fail!(batch, message)
      OutboxEvent.where(id: batch.map(&:id)).update_all(status: "failed", last_error: message)
    end

    def mark(batch, results)
      by_id = batch.index_by(&:event_id)
      Array.wrap(results).grep(Hash).each do |result|
        event = by_id[result["event_id"]] or next
        case result["status"]
        when "accepted", "duplicate"
          event.update_columns(status: "delivered", delivered_at: Time.current, last_error: nil)
        when "rejected"
          event.update_columns(status: "failed", last_error: result["reason"])
        end
      end
    end
  end
end
