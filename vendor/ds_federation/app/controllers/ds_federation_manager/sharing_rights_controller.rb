# frozen_string_literal: true

# Hors du module DsFederation pour la même raison que DsFederationAdmin::SharesController :
# routes et mise en page du manager de Démarches Numériques.
module DsFederationManager
  # Droit de partage d'un administrateur, donné ou retiré par un super-admin depuis sa fiche du manager.
  # Hérite du contrôleur du manager (authentification du super-admin), configurable par
  # DS_FEDERATION_MANAGER_PARENT_CONTROLLER.
  class SharingRightsController < DsFederation.config.manager_parent_controller.constantize
    skip_before_action :default_params, raise: false

    def create
      administrateur = ::Administrateur.find(params[:administrateur_id])
      DsFederation::SharingRight.find_or_create_by!(administrateur_id: administrateur.id) do |right|
        right.granted_by = granted_by
      end
      flash.notice = "#{administrateur.email} peut maintenant activer le partage de ses démarches."
      redirect_to manager_administrateur_path(administrateur)
    end

    def destroy
      administrateur = ::Administrateur.find(params[:administrateur_id])
      DsFederation::SharingRight.where(administrateur_id: administrateur.id).delete_all
      flash.notice = "Droit de partage retiré à #{administrateur.email}. Ses démarches déjà partagées le restent."
      redirect_to manager_administrateur_path(administrateur)
    end

    private

    def granted_by
      respond_to?(:current_super_admin, true) ? current_super_admin&.email : nil
    end
  end
end
