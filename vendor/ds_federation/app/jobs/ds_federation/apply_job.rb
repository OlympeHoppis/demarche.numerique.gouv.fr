# frozen_string_literal: true

module DsFederation
  # Applique dans l'ordre les événements reçus d'une démarche partagée.
  # - Panne passagère (instance d'origine injoignable pour télécharger une pièce jointe…) :
  #   l'événement reste « received » et le job est relancé plus tard, avec un délai croissant.
  # - Autre erreur : l'événement est marqué « rejected » et bloque les suivants de la même démarche,
  #   pour ne jamais appliquer un événement avant celui qui le précède (reprise : rake ds_federation:retry).
  class ApplyJob < ::ActiveJob::Base
    queue_as { DsFederation.config.queue_name }

    LOCK_NAMESPACE = 0x0d5e
    BATCH = 50
    TRANSIENT_ATTEMPTS = 20 # environ une semaine d'essais

    class Transient < Error; end

    retry_on Transient, wait: :polynomially_longer, attempts: TRANSIENT_ATTEMPTS do |job, error|
      # Essais épuisés : l'événement en tête de file est refusé (il bloque la suite, visible sur la page Partage).
      event = InboxEvent.where(shared_procedure_id: job.arguments.first, status: "received").order(:origin_instance_id, :sequence).first
      event&.update_columns(status: "rejected", rejection_reason: "abandon après #{TRANSIENT_ATTEMPTS} essais : #{error.message}".first(2000))
    end

    def self.enqueue_after_commit(shared_procedure)
      ActiveRecord.after_all_transactions_commit { perform_later(shared_procedure.id) }
    end

    def perform(shared_procedure_id)
      shared_procedure = SharedProcedure.find_by(id: shared_procedure_id)
      return if shared_procedure.nil?

      transient = nil
      ran = AdvisoryLock.try_with(LOCK_NAMESPACE, shared_procedure.id) { transient = apply_pending(shared_procedure) }
      raise Transient, transient if transient

      # Un événement arrivé pendant que le verrou était tenu a pu voir son propre job abandonner :
      # on vérifie après avoir rendu le verrou.
      self.class.perform_later(shared_procedure.id) if ran && pending?(shared_procedure)
    end

    private

    def pending?(shared_procedure)
      shared_procedure.inbox_events.where(status: "received").exists? &&
        !shared_procedure.inbox_events.where(status: "rejected").exists?
    end

    # Renvoie le message de la panne passagère rencontrée, ou nil.
    def apply_pending(shared_procedure)
      if shared_procedure.inbox_events.where(status: "rejected").exists?
        Rails.logger.warn("[ds_federation] #{shared_procedure.shared_id} : événement rejeté en attente, application suspendue")
        return nil
      end

      loop do
        events = shared_procedure.inbox_events.where(status: "received").order(:origin_instance_id, :sequence).limit(BATCH).to_a
        return nil if events.empty?

        events.each do |event|
          apply_one!(event)
        rescue StandardError => e
          next if e.is_a?(Files::IntegrityError) && supersede!(event)

          if transient?(e)
            event.update_columns(rejection_reason: "nouvel essai prévu : #{e.class}: #{e.message}".first(2000))
            Rails.logger.warn("[ds_federation] événement #{event.event_id} : panne passagère, nouvel essai prévu : #{e.message}")
            return "#{e.class}: #{e.message}"
          end

          event.update_columns(status: "rejected", rejection_reason: "#{e.class}: #{e.message}".first(2000))
          Rails.logger.error("[ds_federation] événement #{event.event_id} rejeté : #{e.class} #{e.message}")
          Sentry.capture_exception(e) if defined?(Sentry)
          return nil
        end
      end
    end

    # L'application et le changement de statut sont validés ensemble : pas de double application après un arrêt brutal.
    def apply_one!(event)
      Current.set(applying: true, file_notes: []) do
        InboxEvent.transaction do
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

      InboxEvent.transaction do
        snapshot = event.body.dig("payload", "snapshot")
        if event.event_type.start_with?("dossier.")
          # Changement d'adresse annoncé par l'image sautée : gardé par la suivante.
          if snapshot["user_previous_email"].present? && later.body.dig("payload", "snapshot", "user_previous_email").blank?
            later.body["payload"]["snapshot"]["user_previous_email"] = snapshot["user_previous_email"]
            later.update_columns(body: later.body)
          end
          Conflicts.superseded!(event.shared_procedure, snapshot)
        end
        event.update_columns(status: "applied", applied_at: Time.current, rejection_reason: nil)
      end
      Rails.logger.info("[ds_federation] événement #{event.event_id} remplacé par l'image plus récente n° #{later.sequence}")
      true
    end

    def later_image(event)
      scope = InboxEvent.where(shared_procedure_id: event.shared_procedure_id, origin_instance_id: event.origin_instance_id, status: "received")
                        .where("sequence > ?", event.sequence).order(:sequence)
      if event.event_type.start_with?("dossier.")
        shared_id = event.body.dig("payload", "snapshot", "shared_id")
        scope.where("event_type LIKE 'dossier.%'").where("body #>> '{payload,snapshot,shared_id}' = ?", shared_id).first
      elsif Applier::PROCEDURE_EVENTS.include?(event.event_type)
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
