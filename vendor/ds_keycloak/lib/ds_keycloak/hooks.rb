# frozen_string_literal: true

module DsKeycloak
  # Points d'accroche sur le code de Démarches Numériques, posés par Module#prepend (aucun fichier de DN modifié).
  module Hooks
    module_function

    def install!
      ::ProConnectLoginComponent.prepend(ProConnectLoginComponentHook) unless ::ProConnectLoginComponent <= ProConnectLoginComponentHook
      ::ProConnectAdministrateurAnnouncementComponent.prepend(ProConnectAnnouncementHook) unless ::ProConnectAdministrateurAnnouncementComponent <= ProConnectAnnouncementHook
      ::Users::SessionsController.prepend(SessionsControllerHook) unless ::Users::SessionsController <= SessionsControllerHook
    end

    # Annonce « ProConnect bientôt obligatoire pour les administrateurs » retirée.
    module ProConnectAnnouncementHook
      def render? = false
    end

    # Le bouton ProConnect devient le bouton Keycloak (même adresse : elle mène à Keycloak, voir Engine).
    module ProConnectLoginComponentHook
      def render_in(view_context, &)
        DsKeycloak::LoginButton.render(view_context, url: @url, heading_level: @heading_level || :h2)
      end
    end

    # Déconnexion : DN ferme sa session, puis on renvoie vers Keycloak pour fermer aussi la sienne
    # (au lieu de la page d'accueil, à la fin de Users::SessionsController#destroy).
    module SessionsControllerHook
      def destroy
        @ds_keycloak_id_token = cookies.encrypted[DsKeycloak::SessionsController::ID_TOKEN_COOKIE]
        cookies.delete(DsKeycloak::SessionsController::ID_TOKEN_COOKIE)
        super
      end

      private

      def respond_to_on_destroy(*, **)
        url = keycloak_logout_url(@ds_keycloak_id_token) if @ds_keycloak_id_token.present?
        return super if url.blank?

        redirect_to url, allow_other_host: true, status: :see_other
      end

      def keycloak_logout_url(id_token)
        DsKeycloak::Client.logout_url(
          id_token:,
          post_logout_redirect_uri: DsKeycloak.config.post_logout_redirect_uri || root_url
        )
      rescue *DsKeycloak::SessionsController::OIDC_ERRORS => e
        Rails.logger.warn("[ds_keycloak] déconnexion Keycloak impossible : #{e.class}: #{e.message}")
        nil
      end
    end
  end
end
