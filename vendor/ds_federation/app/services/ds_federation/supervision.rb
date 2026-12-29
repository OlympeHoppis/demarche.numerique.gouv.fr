# frozen_string_literal: true

module DsFederation
  # Ce qui demande une intervention, par démarche partagée : page du manager et courriel d'alerte (voir Alerts).
  module Supervision
    # Un écart vu une seule fois est en général réglé par le renvoi de la nuit.
    GAP_COUNT = 2

    LABELS = {
      rejected: "événement(s) reçu(s) et refusé(s) ici",
      failed: "envoi(s) refusé(s) par l'instance partenaire",
      late_out: "envoi(s) en retard",
      late_in: "événement(s) reçu(s) et pas encore appliqué(s)",
      unsent: "image(s) impossible(s) à construire",
      gaps: "dossier(s) différent(s) d'une instance à l'autre",
      recovering: "dossier(s) à reprendre de l'instance partenaire après une restauration",
    }.freeze

    Row = Struct.new(:shared, :counts, keyword_init: true) do
      def problems = counts.filter { |_, count| count.positive? }
      def ok? = problems.empty?
    end

    class Failure < Error; end

    module_function

    def rows
      late = DsFederation.config.alert_delay.ago
      counts = {
        rejected: InboxEvent.where(status: "rejected"),
        failed: OutboxEvent.where(status: "failed"),
        late_out: OutboxEvent.where(status: "pending", created_at: ..late),
        late_in: InboxEvent.where(status: "received", created_at: ..late),
        unsent: FailedPublication.where("attempts > 1"),
        gaps: gaps,
        recovering: Restoration.records,
      }.transform_values { _1.group(:shared_procedure_id).count }
      SharedProcedure.includes(:partner_instance).order(:id).map do |shared|
        Row.new(shared:, counts: counts.transform_values { _1.fetch(shared.id, 0) })
      end
    end

    def gaps
      SharedRecord.where(record_type: "Dossier").where("(version_vector #>> '{gap,count}')::int >= ?", GAP_COUNT)
    end

    # --- Actions du manager

    # Nouvel essai de tout ce qui est refusé pour une démarche.
    def retry!(shared)
      received = shared.inbox_events.where(status: "rejected").update_all(status: "received", rejection_reason: nil)
      sent = shared.outbox_events.where(status: "failed").update_all(status: "pending", last_error: nil)
      FailedPublication.where(shared_procedure_id: shared.id).find_each(&:retry!)
      { received:, sent: }
    end

    # Événement reçu écarté pour de bon. L'état qu'il portait est retenu : la modification suivante de l'autre
    # instance s'appuie dessus et serait sinon prise pour un conflit.
    def ignore_received!(event, by:)
      InboxEvent.transaction do
        event.lock!
        raise Failure, "cet événement n'est plus en erreur" unless event.status == "rejected"

        Conflicts.superseded!(event.shared_procedure, event.snapshot) if event.dossier_shared_id
        event.update_columns(status: "ignored", applied_at: Time.current, rejection_reason: "écarté par #{by} ; #{event.rejection_reason}".first(2000))
      end
      ApplyJob.perform_later(event.shared_procedure_id)
    end

    # Envoi refusé, écarté pour de bon : un événement vide part sous le même numéro, sans quoi les suivants attendraient.
    def ignore_sent!(event)
      Reconciliation.check_partner!(event.shared_procedure.partner_instance)
      OutboxEvent.transaction do
        event.lock!
        raise Failure, "cet envoi n'est plus en erreur" unless event.status == "failed"

        event.update_columns(event_type: "sync.skipped", status: "pending", last_error: nil,
                             body: event.body.merge("type" => "sync.skipped", "payload" => {}))
      end
      DeliverJob.perform_later(event.shared_procedure_id)
    end

    # Demande à l'autre instance une image fraîche de l'objet d'un événement refusé : elle le remplacera.
    def refresh!(event)
      shared = event.shared_procedure
      if event.procedure_image? then Reconciliation.request!(shared, procedure: true)
      elsif (id = event.dossier_shared_id) then Reconciliation.request!(shared, dossiers: [id])
      else raise Failure, "cet événement ne porte ni dossier ni démarche à redemander"
      end
    end
  end
end
