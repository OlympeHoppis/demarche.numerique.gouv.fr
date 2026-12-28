# frozen_string_literal: true

module DsKeycloak
  # Déconnexion demandée par Keycloak (OpenID Connect Back-Channel Logout) : appel de serveur à serveur, sans cookie.
  # Le jeton signé par le royaume tient lieu d'authentification.
  class BackchannelLogoutsController < ActionController::API
    def create
      response.headers["Cache-Control"] = "no-store"
      claims = Client.verify_logout_token!(params[:logout_token].to_s)
      closed = Session.close!(sub: claims["sub"].presence, sid: claims["sid"].presence)
      Rails.logger.info("[ds_keycloak] déconnexion demandée par Keycloak : #{closed} session(s) fermée(s)")
      head :ok
    rescue *SessionsController::OIDC_ERRORS => e
      Rails.logger.warn("[ds_keycloak] jeton de déconnexion refusé : #{e.class}: #{e.message}")
      render json: { error: "invalid_request" }, status: :bad_request
    end
  end
end
