# frozen_string_literal: true

module DsKeycloak
  # Points d'accroche sur le code de Démarches Numériques, posés par Module#prepend (aucun fichier de DN modifié).
  module Hooks
    module_function

    def install!
      ::ProConnectLoginComponent.prepend(ProConnectLoginComponentHook) unless ::ProConnectLoginComponent <= ProConnectLoginComponentHook
      ::ProConnectAdministrateurAnnouncementComponent.prepend(ProConnectAnnouncementHook) unless ::ProConnectAdministrateurAnnouncementComponent <= ProConnectAnnouncementHook
      ::Users::SessionsController.prepend(SessionsControllerHook) unless ::Users::SessionsController <= SessionsControllerHook
      ::Users::ConfirmationsController.prepend(ConfirmationsControllerHook) unless ::Users::ConfirmationsController <= ConfirmationsControllerHook
      ::Dossier.prepend(DossierIdentityHook) unless ::Dossier <= DossierIdentityHook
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

    # Étape d'identité du dossier : prénom et nom Keycloak proposés dans les cases restées vides, modifiables
    # (ceux de l'usager, ou ceux du mandataire sur un dossier pour un tiers). Le préremplissage de DN
    # (FranceConnect, ProConnect) passe avant : seules les cases qu'il laisse vides sont remplies.
    module DossierIdentityHook
      def prefill_individual_from(...)
        super
        ds_keycloak_prefill_identity
      end

      def assign_for_tiers(...)
        super
        ds_keycloak_prefill_identity
      end

      private

      def ds_keycloak_prefill_identity
        return unless procedure&.for_individual?

        given_name, family_name = DsKeycloak::Identity.names_for(user)
        return if given_name.nil?

        if for_tiers?
          self.mandataire_first_name = given_name if mandataire_first_name.blank?
          self.mandataire_last_name = family_name if mandataire_last_name.blank?
        elsif individual
          individual.prenom = given_name if individual.prenom.blank?
          individual.nom = family_name if individual.nom.blank?
        end
      end
    end

    # Connexion exclusive : le lien de confirmation d'une adresse la confirme, sans ouvrir de session DN.
    module ConfirmationsControllerHook
      def sign_in_after_confirmation?(resource)
        return false if DsKeycloak.exclusive?

        super
      end
    end

    # Déconnexion : DN ferme sa session, puis on renvoie vers Keycloak pour fermer aussi la sienne
    # (au lieu de la page d'accueil, à la fin de Users::SessionsController#destroy).
    module SessionsControllerHook
      def destroy
        reference = cookies.encrypted[DsKeycloak::SessionsController::ID_TOKEN_COOKIE]
        @ds_keycloak_session = reference.present?
        @ds_keycloak_id_token = DsKeycloak::IdTokenStore.take(reference)
        cookies.delete(DsKeycloak::SessionsController::ID_TOKEN_COOKIE)
        super
      end

      private

      def respond_to_on_destroy(*, **)
        url = keycloak_logout_url(@ds_keycloak_id_token) if @ds_keycloak_session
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
