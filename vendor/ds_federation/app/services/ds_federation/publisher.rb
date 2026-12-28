# frozen_string_literal: true

module DsFederation
  # Transforme une action locale en événement à envoyer.
  # Une erreur de la gem ne fait jamais échouer l'action de l'utilisateur : elle est journalisée.
  module Publisher
    PROCEDURE_SNAPSHOT_EVENTS = %w[procedure.created procedure.updated procedure.published procedure.revision_published].freeze

    module_function

    # Seule l'instance d'origine de la démarche diffuse son paramétrage (règle de conception) :
    # les modifications faites sur la réplique ne sont pas propagées.
    # dedupe (par défaut pour procedure.updated) : rien n'est envoyé si l'image est identique à la dernière envoyée.
    def procedure_changed(procedure, event_type, dedupe: event_type == "procedure.updated")
      shared = shared_for(procedure&.id) or return

      unless shared.origin_here?
        Rails.logger.info("[ds_federation] #{event_type} sur la réplique #{shared.shared_id} : non propagé (paramétrage géré par l'instance d'origine)")
        return
      end

      publish_procedure!(shared, procedure, event_type, dedupe:)
    rescue StandardError => e
      report(e, "événement #{event_type} non enregistré")
      FailedPublication.note!(shared, "Procedure", procedure.id, event_type, e) if shared
    end

    def publish_procedure!(shared, procedure, event_type, dedupe: false)
      record_event(shared, event_type, { kind: "procedure", shared_id: shared.shared_id }) do
        snapshot = ProcedureSnapshot.build(procedure.reload)
        next :skip if dedupe && same_as_last_sent?(shared, snapshot)

        { snapshot: snapshot }
      end
    end

    def same_as_last_sent?(shared, snapshot)
      last = shared.outbox_events.where(event_type: PROCEDURE_SNAPSHOT_EVENTS).order(:sequence).last
      previous = last&.body&.dig("payload", "snapshot")
      previous.present? && JsonbValue.digest(snapshot) == JsonbValue.digest(previous)
    end

    # Clôture, dépublication, réouverture : décidées sur l'instance d'origine seulement (0.7.0).
    # Sur la réplique, l'administration est en consultation ; une clôture locale automatique
    # (date de clôture atteinte) n'est pas renvoyée : l'origine fait la même de son côté.
    def procedure_status_changed(procedure, event_type)
      shared = shared_for(procedure&.id)
      return if shared.nil? || !shared.origin_here?

      publish_status!(shared, procedure, event_type)
    rescue StandardError => e
      report(e, "événement #{event_type} non enregistré")
      FailedPublication.note!(shared, "ProcedureStatus", procedure.id, event_type, e) if shared
    end

    def publish_status!(shared, procedure, event_type)
      record_event(shared, event_type, { kind: "procedure", shared_id: shared.shared_id }) { ProcedureStatus.payload(procedure.reload) }
    end

    # Les dossiers circulent dans les deux sens : l'instance où l'action a eu lieu envoie l'image.
    # Une même action déclenche souvent plusieurs accroches (décision + attestation + justificatif…) :
    # une image identique à la dernière envoyée n'est pas renvoyée, sauf avec force: true.
    def dossier_changed(dossier, webhook_event, force: false)
      return if dossier.nil? || dossier.brouillon?

      shared = shared_for(dossier.revision&.procedure_id) or return
      publish_dossier!(shared, dossier, webhook_event, force:)
    rescue StandardError => e
      report(e, "dossier #{dossier&.id} : événement #{webhook_event} non enregistré")
      if shared
        FailedPublication.note!(shared, "Dossier", dossier.id, webhook_event, e,
                                user_previous_email: Current.previous_user_emails.to_h[dossier.user_id])
      end
    end

    def publish_dossier!(shared, dossier, webhook_event, force: false)
      OutboxEvent.transaction(requires_new: true) do
        record = SharedRecord.for!(dossier, "sd", shared) { _1.version_vector = { "deposited" => "here" } }
        record_event(shared, "dossier.#{webhook_event}", { kind: "dossier", shared_id: record.shared_id }) do
          snapshot = DossierSnapshot.build(dossier.reload, record.shared_id, shared_procedure: shared)
          digest = JsonbValue.digest(snapshot)
          record.lock!
          next :skip if !force && record.version_vector.to_h["sent_digest"] == digest

          { snapshot: snapshot.merge(Conflicts.sent!(record, digest, snapshot)) }
        end
      end
    end

    # Refait un envoi noté par FailedPublication, avec l'état actuel. Lève l'erreur en cas de nouvel échec.
    def publish_again!(failure)
      shared = failure.shared_procedure
      case failure.record_type
      when "Dossier"
        dossier = ::Dossier.find_by(id: failure.record_id) or return
        previous = failure.user_previous_email && { dossier.user_id => failure.user_previous_email }
        Current.set(previous_user_emails: previous) { publish_dossier!(shared, dossier, failure.event_type) }
      when "Procedure"
        procedure = ::Procedure.find_by(id: failure.record_id) or return
        publish_procedure!(shared, procedure, failure.event_type, dedupe: true)
      when "ProcedureStatus"
        procedure = ::Procedure.find_by(id: failure.record_id) or return
        publish_status!(shared, procedure, failure.event_type)
      end
    end

    def shared_for(procedure_id)
      return if procedure_id.nil? || Current.applying?

      SharedProcedure.active.find_by(procedure_id:)
    end

    # Enregistre l'événement dans l'outbox (point de sauvegarde : rien n'est gardé si le bloc renvoie :skip).
    def record_event(shared, event_type, subject)
      OutboxEvent.transaction(requires_new: true) do
        OutboxEvent.record!(shared_procedure: shared, event_type: event_type, subject: subject) do
          payload = yield
          raise ActiveRecord::Rollback if payload == :skip

          payload
        end
      end
    end

    def report(error, message)
      Rails.logger.error("[ds_federation] #{message} : #{error.class} #{error.message}")
      Sentry.capture_exception(error) if defined?(Sentry)
    end
  end
end
