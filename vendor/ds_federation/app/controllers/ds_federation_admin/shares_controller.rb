# frozen_string_literal: true

# Volontairement hors du module DsFederation : les contrôleurs de ce module (engine isolé)
# résolvent leurs adresses dans les routes de la gem, alors que cette page s'affiche dans
# la mise en page de Démarches Numériques, qui utilise les routes de l'application.
module DsFederationAdmin
  # Page « Partage » d'une démarche : /admin/procedures/:procedure_id/partage
  # Hérite du contrôleur d'administration de Démarches Numériques (authentification,
  # mise en page, retrieve_procedure), configurable par DS_FEDERATION_ADMIN_PARENT_CONTROLLER.
  class SharesController < DsFederation.config.admin_parent_controller.constantize
    before_action :retrieve_procedure

    def show
      @shared = DsFederation::SharedProcedure.find_by(procedure_id: @procedure.id)
      @instances = DsFederation::Instance.active.order(:identifier)
      if @shared
        @pending = @shared.outbox_events.where(status: "pending").count
        @failed = @shared.outbox_events.where(status: "failed").order(:sequence).last(5)
        @rejected = @shared.inbox_events.where(status: "rejected").order(:sequence).last(5)
        @file_notes = @shared.inbox_events.where(status: "applied").where.not(rejection_reason: nil).order(:sequence).last(5)
      end
    end

    def create
      partner = DsFederation::Instance.active.find(params.require(:instance_id))
      DsFederation::Sharing.share!(@procedure, partner)
      flash.notice = "La démarche est maintenant partagée avec #{partner.identifier}."
      redirect_to request.path
    rescue DsFederation::Error, ActiveRecord::RecordNotFound, ActionController::ParameterMissing => e
      flash.alert = "Partage impossible : #{e.message}"
      redirect_to request.path
    end
  end
end
