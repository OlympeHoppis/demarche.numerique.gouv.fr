# frozen_string_literal: true

module DsKeycloak
  # Tout se règle par variables d'environnement, pour n'avoir aucun fichier à ajouter dans l'application hôte.
  class Configuration
    LOGIN_METHODS = %w[password pro_connect].freeze

    attr_accessor :issuer, :client_id, :client_secret, :redirect_uri, :post_logout_redirect_uri, :scopes,
      :exclusive, :provider_name, :require_verified_email, :mfa_acr_values, :mfa_amr_values, :session_login_method,
      :profile_email_change

    def initialize
      # URL du royaume, telle que publiée dans le champ « issuer » de la découverte OpenID Connect :
      # https://sso.exemple.fr/realms/<royaume>. La gem n'est active que si elle est renseignée.
      @issuer = ENV["KEYCLOAK_ISSUER"].presence&.chomp("/")
      @client_id = ENV["KEYCLOAK_CLIENT_ID"].presence
      @client_secret = ENV["KEYCLOAK_CLIENT_SECRET"].presence
      # Adresse de retour déclarée dans le client Keycloak (« Valid redirect URIs »).
      # Par défaut : <hôte de la requête>/keycloak/callback.
      @redirect_uri = ENV["KEYCLOAK_REDIRECT_URI"].presence
      # Adresse où Keycloak renvoie après la déconnexion (« Valid post logout redirect URIs »).
      # Par défaut : la racine du site.
      @post_logout_redirect_uri = ENV["KEYCLOAK_POST_LOGOUT_REDIRECT_URI"].presence
      @scopes = ENV.fetch("KEYCLOAK_SCOPES", "openid email profile").split(/[\s,]+/).reject(&:empty?)
      @scopes.unshift("openid") unless @scopes.include?("openid")
      # true : Keycloak est la seule connexion (pas de mot de passe ni de création de compte dans DN).
      @exclusive = ENV["KEYCLOAK_EXCLUSIVE"] == "true"
      # Nom affiché sur le bouton de connexion.
      @provider_name = ENV.fetch("KEYCLOAK_PROVIDER_NAME", "Keycloak")
      # Une adresse non vérifiée par Keycloak ne doit pas ouvrir le compte DN qui porte cette adresse.
      @require_verified_email = ENV.fetch("KEYCLOAK_REQUIRE_VERIFIED_EMAIL", "true") != "false"
      # Connexion à double facteur : dispense l'instructeur du lien de confirmation par e-mail
      # (appareil de confiance), comme ProConnect avec double authentification.
      @mfa_acr_values = list(ENV["KEYCLOAK_MFA_ACR_VALUES"])
      @mfa_amr_values = list(ENV.fetch("KEYCLOAK_MFA_AMR_VALUES", "mfa,otp,hwk"))
      # Méthode de connexion enregistrée sur la session DN : « password » (défaut) ou « pro_connect »
      # (Keycloak tient alors lieu de ProConnect pour les démarches réservées à ProConnect).
      @session_login_method = ENV.fetch("KEYCLOAK_SESSION_LOGIN_METHOD", "password")
      @session_login_method = "password" unless LOGIN_METHODS.include?(@session_login_method)
      # Changement d'adresse depuis le profil DN : « blocked » (défaut) ou « allowed » (voir ProfileEmailGuard).
      # DS_FEDERATION_PROFILE_EMAIL_CHANGE : nom du réglage avant la 0.4.0, encore lu.
      @profile_email_change = ENV["KEYCLOAK_PROFILE_EMAIL_CHANGE"].presence || ENV["DS_FEDERATION_PROFILE_EMAIL_CHANGE"].presence || "blocked"
    end

    def enabled?
      issuer.present?
    end

    def missing_settings
      { "KEYCLOAK_CLIENT_ID" => client_id, "KEYCLOAK_CLIENT_SECRET" => client_secret }.filter { |_, v| v.blank? }.keys
    end

    private

    def list(value)
      value.to_s.split(",").map(&:strip).reject(&:empty?)
    end
  end
end
