# frozen_string_literal: true

module DsFederationManager
  # Supervision des démarches partagées, dans le manager : état de chaque démarche, événements refusés et actions.
  class SupervisionController < DsFederation.config.manager_parent_controller.constantize
    EVENTS_SHOWN = 50

    skip_before_action :default_params, raise: false

    def index
      @rows = DsFederation::Supervision.rows
      @rejected = DsFederation::InboxEvent.where(status: "rejected").includes(:shared_procedure).order(:id).limit(EVENTS_SHOWN)
      @failed = DsFederation::OutboxEvent.where(status: "failed").includes(:shared_procedure).order(:id).limit(EVENTS_SHOWN)
      @unsent = DsFederation::FailedPublication.includes(:shared_procedure).order(:id).limit(EVENTS_SHOWN)
      @gaps = DsFederation::Supervision.gaps.includes(:shared_procedure).order(:id).limit(EVENTS_SHOWN)
    end

    def update
      flash.notice = send(:"perform_#{operation}")
      redirect_to ds_federation_supervision_path
    rescue DsFederation::Error => e
      flash.alert = "Action impossible : #{e.message}"
      redirect_to ds_federation_supervision_path
    end

    private

    OPERATIONS = %w[retry reconcile ignore_received ignore_sent refresh].freeze
    private_constant :OPERATIONS

    # Le menu du manager liste les ressources de ce nom.
    def namespace = "manager"

    def operation
      OPERATIONS.include?(params[:operation]) ? params[:operation] : raise(ActionController::BadRequest, "opération inconnue")
    end

    def perform_retry
      shared = DsFederation::SharedProcedure.find(params[:id])
      DsFederation::Supervision.retry!(shared)
      DsFederation::ApplyJob.perform_later(shared.id)
      DsFederation::DeliverJob.perform_later(shared.id)
      "Nouvel essai lancé pour la démarche #{shared.procedure_id}."
    end

    def perform_reconcile
      shared = DsFederation::SharedProcedure.find(params[:id])
      DsFederation::ReconcileJob.perform_later(shared.id)
      "Comparaison lancée pour la démarche #{shared.procedure_id}."
    end

    def perform_ignore_received
      event = DsFederation::InboxEvent.find(params[:id])
      DsFederation::Supervision.ignore_received!(event, by: current_super_admin.email)
      "Réception n° #{event.sequence} écartée."
    end

    def perform_ignore_sent
      event = DsFederation::OutboxEvent.find(params[:id])
      DsFederation::Supervision.ignore_sent!(event)
      "Envoi n° #{event.sequence} écarté."
    end

    def perform_refresh
      event = DsFederation::InboxEvent.find(params[:id])
      DsFederation::Supervision.refresh!(event)
      "Image à jour demandée à #{event.shared_procedure.partner_instance.identifier}."
    end
  end
end
