# frozen_string_literal: true

module DsKeycloak
  # Connexion par Keycloak : aller (login) et retour (callback) du flux OpenID Connect.
  # Les adresses de FranceConnect et de ProConnect mènent aussi à #login (voir Engine).
  class SessionsController < ::ApplicationController
    STATE_COOKIE = :ds_keycloak_state
    NONCE_COOKIE = :ds_keycloak_nonce
    ID_TOKEN_COOKIE = :ds_keycloak_id_token

    OIDC_ERRORS = [
      DsKeycloak::Client::Error,
      OpenIDConnect::Exception,
      Rack::OAuth2::Client::Error,
      JSON::JWT::Exception,
      Faraday::Error,
      SocketError,
      KeyError,
    ].freeze

    def login
      state = SecureRandom.hex(16)
      nonce = SecureRandom.hex(16)
      write_cookie(STATE_COOKIE, state)
      write_cookie(NONCE_COOKIE, nonce)

      redirect_to DsKeycloak::Client.authorization_uri(redirect_uri:, state:, nonce:), allow_other_host: true
    rescue *OIDC_ERRORS => e
      failure(:unavailable, e)
    end

    def callback
      expected_state = cookies.encrypted[STATE_COOKIE]
      nonce = cookies.encrypted[NONCE_COOKIE]
      cookies.delete(STATE_COOKIE)
      cookies.delete(NONCE_COOKIE)

      return failure(:cancelled) if params[:error].present?
      return failure(:invalid_state) if !valid_state?(expected_state) || params[:code].blank? || nonce.blank?

      auth = DsKeycloak::Client.authenticate(code: params[:code], nonce:, redirect_uri:)
      return failure(:email_missing) if auth.email.blank?
      return failure(:email_unverified) if DsKeycloak.config.require_verified_email && !auth.email_verified?

      sign_in_from_keycloak(find_or_create_user(auth.email), auth)
      redirect_to stored_location_for(:user) || root_path
    rescue *OIDC_ERRORS => e
      failure(:unavailable, e)
    end

    private

    def sign_in_from_keycloak(user, auth)
      write_cookie(ID_TOKEN_COOKIE, auth.id_token)
      # Double facteur prouvé par Keycloak : pas de lien de confirmation par e-mail pour l'instructeur
      # (mécanisme d'appareil de confiance de DN, partagé avec ProConnect).
      set_pro_connect_session_info_cookie(user.id, mfa: true) if auth.mfa?
      replace_session(user, login_method: DsKeycloak.config.session_login_method.to_sym)
      user.update_preferred_domain(Current.host) if user.respond_to?(:update_preferred_domain)
    end

    # Même rapprochement que ProConnect : par adresse e-mail, compte créé confirmé s'il n'existe pas.
    def find_or_create_user(email)
      user = User.find_by(email:)

      if user.nil?
        user = User.create!(
          email:,
          password: Devise.friendly_token[0, 20],
          confirmed_at: Time.current,
          email_verified_at: Time.current
        )
        user.after_confirmation
      elsif user.email_verified_at.nil?
        user.update!(email_verified_at: Time.current)
      end

      user
    end

    def valid_state?(expected_state)
      expected_state.present? && ActiveSupport::SecurityUtils.secure_compare(expected_state, params[:state].to_s)
    end

    def redirect_uri
      DsKeycloak.config.redirect_uri || "#{request.base_url}/keycloak/callback"
    end

    def write_cookie(name, value)
      cookies.encrypted[name] = { value:, secure: Rails.env.production?, httponly: true, same_site: :lax }
    end

    def failure(reason, error = nil)
      Rails.logger.warn("[ds_keycloak] connexion refusée (#{reason})#{" : #{error.class}: #{error.message}" if error}")
      message = t("ds_keycloak.errors.#{reason}", provider: DsKeycloak.config.provider_name)

      # Connexion exclusive : la page de connexion de DN renvoie vers Keycloak, on affiche donc l'erreur ici.
      if DsKeycloak.exclusive?
        @message = message
        render "ds_keycloak/sessions/failure", status: :unauthorized
      else
        redirect_to new_user_session_path, alert: message
      end
    end
  end
end
