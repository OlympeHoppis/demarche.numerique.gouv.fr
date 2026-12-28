# frozen_string_literal: true

# Volontairement hors du module DsFederation : les contrôleurs de ce module (engine isolé)
# résolvent leurs adresses dans les routes de la gem, alors que cette page s'affiche dans
# la mise en page de Démarches Numériques, qui utilise les routes de l'application.
module DsFederationAdmin
  # Page « Partage » d'une démarche : /admin/procedures/:procedure_id/partage
  # Hérite du contrôleur d'administration de Démarches Numériques (authentification,
  # mise en page, retrieve_procedure), configurable par DS_FEDERATION_ADMIN_PARENT_CONTROLLER.
  # Visible par tout administrateur de la démarche ; activer le partage demande le droit de partage
  # (DsFederation::SharingRight, donné dans le manager).
  class SharesController < DsFederation.config.admin_parent_controller.constantize
    before_action :retrieve_procedure

    def show
      @shared = DsFederation::SharedProcedure.find_by(procedure_id: @procedure.id)
      @instances = DsFederation::Instance.active.order(:identifier).to_a
      @can_share = DsFederation::SharingRight.granted?(current_administrateur)
      if @shared
        DsFederation::Sharing.refresh_remote_info(@shared)
        @pending = @shared.outbox_events.where(status: "pending").count
        @unsent = DsFederation::FailedPublication.where(shared_procedure_id: @shared.id).count
        @gaps = DsFederation::Supervision.gaps.where(shared_procedure_id: @shared.id).count
        @failed = @shared.outbox_events.where(status: "failed").order(:sequence).last(5)
        @rejected = @shared.inbox_events.where(status: "rejected").order(:sequence).last(5)
        @conflicts = DsFederation::Conflicts.recent(@shared, 20).to_a if @shared.origin_here?
        @file_notes = @shared.inbox_events.where(status: "applied").where.not(rejection_reason: nil).order(:sequence).last(5)
      else
        @request = DsFederation::ShareRequest.find_by(procedure_id: @procedure.id)
        @never_published = DsFederation::Sharing.never_published?(@procedure)
        @has_dossiers = @procedure.respond_to?(:dossiers) && @procedure.dossiers.where.not(state: "brouillon").exists?
      end
    end

    def create
      unless DsFederation::SharingRight.granted?(current_administrateur)
        flash.alert = "Vous n'avez pas le droit d'activer le partage. Demandez-le à un super-administrateur."
        return redirect_to request.path
      end

      case params[:operation].presence || "toggle"
      when "toggle"
        if params[:share] == "1"
          partner = DsFederation::Instance.active.find(params.require(:instance_id))
          DsFederation::Sharing.request!(@procedure, partner, requested_by: current_administrateur.email)
          flash.notice = "Partage activé : la démarche sera recopiée sur #{partner.identifier} à sa publication."
        else
          DsFederation::Sharing.cancel_request!(@procedure)
          flash.notice = "Partage désactivé : la démarche reste sur cette instance."
        end
      when "retry"
        share_request = DsFederation::ShareRequest.find_by!(procedure_id: @procedure.id)
        DsFederation::Sharing.share!(@procedure, share_request.partner_instance)
        flash.notice = "La démarche est maintenant partagée avec #{share_request.partner_instance.identifier}."
      when "share_now"
        partner = DsFederation::Instance.active.find(params.require(:instance_id))
        DsFederation::Sharing.share!(@procedure, partner)
        flash.notice = "La démarche est maintenant partagée avec #{partner.identifier}."
      end
      redirect_to request.path
    rescue DsFederation::Error, ActiveRecord::RecordNotFound, ActionController::ParameterMissing => e
      flash.alert = "Partage impossible : #{e.message}"
      redirect_to request.path
    end
  end
end
