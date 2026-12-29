# frozen_string_literal: true

require "openid_connect"

module DsKeycloak
  # Dialogue OpenID Connect avec le royaume Keycloak (flux « authorization code », client confidentiel).
  # Les adresses du royaume sont lues sur sa découverte (.well-known/openid-configuration) et mises en cache.
  module Client
    ENDPOINT_KEYS = %w[issuer authorization_endpoint token_endpoint userinfo_endpoint end_session_endpoint].freeze
    CACHE_TTL = 1.day
    LOGOUT_EVENT = "http://schemas.openid.net/event/backchannel-logout"
    LOGOUT_TOKEN_MAX_AGE = 5.minutes.to_i
    CLOCK_SKEW = 1.minute.to_i

    Error = Class.new(StandardError)

    Authentication = Data.define(:claims, :id_token, :amr, :acr) do
      def sub = claims["sub"].presence

      # Identifiant de la session Keycloak, repris dans le jeton de déconnexion.
      def sid = claims["sid"].presence

      def email = claims["email"].to_s.strip.downcase.presence

      def given_name = claims["given_name"].to_s.strip.presence

      def family_name = claims["family_name"].to_s.strip.presence

      def email_verified? = [true, "true"].include?(claims["email_verified"])

      def mfa?
        config = DsKeycloak.config
        amr.intersect?(config.mfa_amr_values) || (acr.present? && config.mfa_acr_values.include?(acr))
      end
    end

    module_function

    # code_verifier : secret PKCE gardé par le navigateur (cookie chiffré) ; Keycloak n'en reçoit ici que l'empreinte.
    def authorization_uri(redirect_uri:, state:, nonce:, code_verifier:)
      code_challenge = Base64.urlsafe_encode64(Digest::SHA256.digest(code_verifier), padding: false)
      oidc_client(redirect_uri:).authorization_uri(scope: DsKeycloak.config.scopes, state:, nonce:, code_challenge:, code_challenge_method: "S256")
    end

    def authenticate(code:, nonce:, redirect_uri:, code_verifier:)
      client = oidc_client(redirect_uri:)
      client.authorization_code = code
      access_token = client.access_token!(code_verifier:)

      raw_id_token = access_token.id_token
      raise Error, "réponse de Keycloak sans id_token" if raw_id_token.blank?

      id_token = OpenIDConnect::ResponseObject::IdToken.decode(raw_id_token, jwks_for(raw_id_token))
      id_token.verify!(issuer: endpoints.fetch("issuer"), client_id: DsKeycloak.config.client_id, nonce:)

      claims = id_token.raw_attributes.to_h.stringify_keys
      claims = claims.merge(access_token.userinfo!.raw_attributes.to_h.stringify_keys) if endpoints["userinfo_endpoint"].present?
      raise Error, "sub différent entre id_token et userinfo" if claims["sub"] != id_token.sub

      Authentication.new(claims:, id_token: raw_id_token, amr: Array(id_token.amr).map(&:to_s), acr: id_token.acr&.to_s)
    end

    # Jeton de déconnexion envoyé par Keycloak (OpenID Connect Back-Channel Logout 1.0, § 2.6). Renvoie ses claims.
    def verify_logout_token!(raw)
      claims = JSON::JWT.decode(raw, jwks_for(raw), [:RS256, :RS384, :RS512, :PS256, :PS384, :PS512, :ES256, :ES384, :ES512])
      now = Time.current.to_i
      raise Error, "émetteur inattendu" if claims["iss"] != endpoints.fetch("issuer")
      raise Error, "destinataire inattendu" unless Array(claims["aud"]).include?(DsKeycloak.config.client_id)
      raise Error, "jeton expiré ou trop ancien" if claims["iat"].to_i < now - LOGOUT_TOKEN_MAX_AGE || (claims["exp"] && claims["exp"].to_i < now - CLOCK_SKEW)
      raise Error, "ce n'est pas un jeton de déconnexion" unless claims["events"].is_a?(Hash) && claims["events"].key?(LOGOUT_EVENT)
      raise Error, "nonce interdit dans un jeton de déconnexion" if claims.key?("nonce")
      raise Error, "ni sid ni sub" if claims["sid"].blank? && claims["sub"].blank?

      claims
    end

    # Déconnexion RP-initiated : Keycloak ferme sa session puis renvoie vers post_logout_redirect_uri.
    def logout_url(id_token:, post_logout_redirect_uri:)
      endpoint = endpoints["end_session_endpoint"]
      return if endpoint.blank?

      params = { client_id: DsKeycloak.config.client_id, post_logout_redirect_uri:, id_token_hint: id_token }.compact
      "#{endpoint}?#{params.to_query}"
    end

    def oidc_client(redirect_uri:)
      config = DsKeycloak.config
      missing = config.missing_settings
      raise Error, "réglages manquants : #{missing.join(', ')}" if missing.any?

      OpenIDConnect::Client.new(
        identifier: config.client_id,
        secret: config.client_secret,
        redirect_uri:,
        authorization_endpoint: endpoints.fetch("authorization_endpoint"),
        token_endpoint: endpoints.fetch("token_endpoint"),
        userinfo_endpoint: endpoints["userinfo_endpoint"]
      )
    end

    def endpoints = discovery.fetch("endpoints")

    # Clés de signature du royaume ; relues à la découverte quand Keycloak a fait tourner ses clés.
    def jwks_for(raw_id_token)
      kid = JSON::JWT.decode(raw_id_token, :skip_verification).kid
      jwks = JSON::JWK::Set.new(discovery.fetch("jwks"))
      return jwks if kid.blank? || jwks.any? { it[:kid] == kid }
      # Un jeton forgé ne doit pas faire interroger Keycloak à chaque appel.
      return jwks unless Rails.cache.write("#{cache_key}:rotation", true, unless_exist: true, expires_in: 30.seconds)

      JSON::JWK::Set.new(refresh!.fetch("jwks"))
    end

    def discovery
      Rails.cache.read(cache_key) || refresh!
    end

    def refresh!
      discovered = OpenIDConnect::Discovery::Provider::Config.discover!(DsKeycloak.config.issuer)
      payload = {
        "endpoints" => discovered.as_json.stringify_keys.slice(*ENDPOINT_KEYS),
        "jwks" => discovered.jwks.as_json,
      }
      Rails.cache.write(cache_key, payload, expires_in: CACHE_TTL)
      payload
    end

    def cache_key = "ds_keycloak:discovery:#{DsKeycloak.config.issuer}"
  end
end
