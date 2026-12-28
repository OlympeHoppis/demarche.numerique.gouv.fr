# frozen_string_literal: true

module DsFederation
  # Compare les dossiers d'une démarche partagée avec ceux de l'instance partenaire (voir Reconciliation).
  class ReconcileJob < ::ActiveJob::Base
    queue_as { DsFederation.config.queue_name }

    def perform(shared_procedure_id)
      shared_procedure = SharedProcedure.active.find_by(id: shared_procedure_id)
      Reconciliation.run!(shared_procedure) if shared_procedure&.partner_instance&.active?
    end
  end
end
