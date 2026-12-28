# frozen_string_literal: true

module DsFederation
  # Applique les événements reçus d'une démarche partagée, dans l'ordre pour un même objet (dossier, démarche).
  # - Panne passagère (instance d'origine injoignable pour télécharger une pièce jointe…) : l'événement reste
  #   « received », les suivants du même objet attendent, et le job est relancé plus tard avec un délai croissant.
  # - Autre erreur : l'événement est marqué « rejected ». Seul son objet est touché ; les autres dossiers continuent.
  #   Chaque image étant complète, l'image suivante du même objet remplace celle qui a été refusée.
  # - Une image de démarche refusée retient les dossiers arrivés après elle : leur formulaire peut en dépendre.
  class ApplyJob < ::ActiveJob::Base
    queue_as { DsFederation.config.queue_name }

    LOCK_NAMESPACE = 0x0d5e
    BATCH = 50
    TRANSIENT_ATTEMPTS = 20 # environ une semaine d'essais
    # Pannes passagères de suite au bout desquelles l'instance partenaire est jugée injoignable : inutile de tout essayer.
    TRANSIENT_IN_A_ROW = 3
    RETRY_NOTE = "nouvel essai prévu"

    class Transient < Error; end

    # Essais épuisés : les événements encore en panne sont refusés, sauf ceux arrivés depuis peu (ils ont leurs propres essais).
    retry_on Transient, wait: :polynomially_longer, attempts: TRANSIENT_ATTEMPTS do |job, error|
      id = job.arguments.first
      InboxEvent.where(shared_procedure_id: id, status: "received").where("rejection_reason LIKE ?", "#{RETRY_NOTE}%")
                .where(created_at: ..1.day.ago)
                .update_all(status: "rejected", rejection_reason: "abandon après #{TRANSIENT_ATTEMPTS} essais : #{error.message}".first(2000))
      perform_later(id, once: true)
    end

    def self.enqueue_after_commit(shared_procedure)
      ActiveRecord.after_all_transactions_commit { perform_later(shared_procedure.id) }
    end

    # once : une seule tentative (tâche horaire), sans la série de nouveaux essais.
    def perform(shared_procedure_id, once: false)
      shared_procedure = SharedProcedure.find_by(id: shared_procedure_id)
      return if shared_procedure.nil?

      transient = nil
      ran = AdvisoryLock.try_with(LOCK_NAMESPACE, shared_procedure.id) { transient = apply_pending(shared_procedure) }

      # Un événement arrivé pendant que le verrou était tenu a pu voir son propre job abandonner :
      # on vérifie après avoir rendu le verrou.
      self.class.perform_later(shared_procedure.id) if ran && !@interrupted && arrived_since?(shared_procedure)
      raise Transient, transient if transient && !once
    end

    private

    def arrived_since?(shared_procedure)
      shared_procedure.inbox_events.where(status: "received").where("sequence > ?", @cursor).exists?
    end

    # Renvoie le message de la dernière panne passagère rencontrée, ou nil.
    def apply_pending(shared_procedure)
      @rejected = shared_procedure.inbox_events.where(status: "rejected").order(:sequence).group_by(&:subject_key)
      @waiting = Set.new # objets en panne passagère
      @transient = nil
      @in_a_row = 0
      @interrupted = false
      # Une image de démarche appliquée libère des dossiers déjà passés en revue : nouveau passage.
      loop { break unless pass(shared_procedure) }
      @transient
    end

    # Parcourt les événements à appliquer. Renvoie vrai si un nouveau passage est utile.
    def pass(shared_procedure)
      @cursor = 0
      @held_from = @rejected["procedure"]&.first&.sequence
      freed = false
      loop do
        events = shared_procedure.inbox_events.where(status: "received").where("sequence > ?", @cursor).order(:sequence).limit(BATCH).to_a
        return freed if events.empty?

        events.each do |event|
          @cursor = event.sequence
          next if held?(event)

          held_before = @held_from
          attempt(event)
          freed ||= !held_before.nil? && @held_from.nil?
          return false if @interrupted
        end
      end
    end

    def held?(event)
      return true if @waiting.include?(event.subject_key)

      event.event_type.start_with?("dossier.") && !@held_from.nil? && event.sequence > @held_from
    end

    def attempt(event)
      key = event.subject_key
      apply_one!(event)
      @in_a_row = 0
      @rejected[key]&.reject! { _1.sequence < event.sequence }
      @held_from = @rejected[key]&.first&.sequence if event.procedure_image?
    rescue StandardError => e
      return if e.is_a?(Files::IntegrityError) && supersede!(event)

      @held_from ||= event.sequence if event.procedure_image?
      if transient?(e)
        event.update_columns(rejection_reason: "#{RETRY_NOTE} : #{e.class}: #{e.message}".first(2000))
        Rails.logger.warn("[ds_federation] événement #{event.event_id} : panne passagère, nouvel essai prévu : #{e.message}")
        @waiting << key
        @transient = "#{e.class}: #{e.message}"
        @interrupted = (@in_a_row += 1) >= TRANSIENT_IN_A_ROW
      else
        event.update_columns(status: "rejected", rejection_reason: "#{e.class}: #{e.message}".first(2000))
        (@rejected[key] ||= []) << event
        Rails.logger.error("[ds_federation] événement #{event.event_id} rejeté : #{e.class} #{e.message}")
        Sentry.capture_exception(e) if defined?(Sentry)
      end
    end

    # L'application et le changement de statut sont validés ensemble : pas de double application après un arrêt brutal.
    def apply_one!(event)
      Current.set(applying: true, file_notes: []) do
        InboxEvent.transaction do
          # Images refusées du même objet : celle-ci les remplace.
          Array(@rejected[event.subject_key]).each { replace!(_1, event) if _1.sequence < event.sequence }
          Applier.apply!(event)
          # Appliqué ; les fichiers refusés par les règles d'échange sont notés pour la page Partage.
          notes = Current.file_notes.presence && "Fichiers non recopiés : #{Current.file_notes.join(' ; ')}".first(2000)
          event.update_columns(status: "applied", applied_at: Time.current, rejection_reason: notes)
        end
      end
    end

    # Fichier modifié ou retiré par l'instance d'origine après l'annonce : si une image plus récente du même objet est
    # déjà arrivée, elle remplace celle-ci (chaque image est complète). Renvoie faux s'il n'y en a pas.
    def supersede!(event)
      later = later_image(event) or return false

      InboxEvent.transaction { replace!(event, later) }
      Rails.logger.info("[ds_federation] événement #{event.event_id} remplacé par l'image plus récente n° #{later.sequence}")
      true
    end

    def replace!(event, later)
      if event.dossier_shared_id
        # Changement d'adresse annoncé par l'image sautée : gardé par la suivante.
        previous_email = event.snapshot["user_previous_email"]
        if previous_email.present? && later.snapshot["user_previous_email"].blank?
          later.snapshot["user_previous_email"] = previous_email
          later.update_columns(body: later.body)
        end
        Conflicts.superseded!(event.shared_procedure, event.snapshot)
      end
      event.update_columns(status: "applied", applied_at: Time.current, rejection_reason: nil)
    end

    def later_image(event)
      scope = InboxEvent.where(shared_procedure_id: event.shared_procedure_id, origin_instance_id: event.origin_instance_id, status: "received")
                        .where("sequence > ?", event.sequence).order(:sequence)
      if event.dossier_shared_id
        scope.where("event_type LIKE 'dossier.%'").where("body #>> '{payload,snapshot,shared_id}' = ?", event.dossier_shared_id).first
      elsif event.procedure_image?
        scope.where(event_type: Applier::PROCEDURE_EVENTS).first
      end
    end

    def transient?(error)
      case error
      when Client::Failure then error.transient?
      when ActiveRecord::Deadlocked, ActiveRecord::LockWaitTimeout, ActiveRecord::ConnectionNotEstablished then true
      else false
      end
    end
  end
end
