# frozen_string_literal: true

module DsAutoRemplissage
  # Réglages lus dans l'environnement au démarrage (voir env.example).
  class Configuration
    DEFAULT_SERVICE_NAME = "serviceAdministratif"
    DEFAULT_TIMEOUT = 3.0
    DEFAULT_IHM_URL = "https://service-administratif.gouv.fr"

    attr_accessor :enabled, :service_name, :api_url, :api_key, :api_timeout, :wso2_token_url, :wso2_basic_token,
                  :annuaire_url, :annuaire_namespace, :annuaire_login, :annuaire_password, :annuaire_timeout, :annuaire_ca_file, :keycloak_required, :ihm_url

    def initialize(env = ENV)
      @enabled = %w[true 1 enabled oui].include?(env["AUTO_REMPLISSAGE_ENABLED"].to_s.strip.downcase)
      @service_name = value(env, "SERVICE_NAME") || DEFAULT_SERVICE_NAME
      # Hôte du service, sans le chemin : la gem ajoute /api/public/administres/…
      @api_url = value(env, "API_URL")&.chomp("/")
      @api_key = value(env, "API_KEY")
      @api_timeout = timeout(env, "API_TIMEOUT")
      # Sans adresse de jeton, aucun jeton n'est demandé (bouchon de développement).
      @wso2_token_url = value(env, "WSO2_TOKEN_URL")
      @wso2_basic_token = value(env, "WSO2_BASIC_TOKEN")&.delete_prefix("Basic ")
      @annuaire_url = value(env, "ANNUAIRE_URL")
      @annuaire_namespace = value(env, "ANNUAIRE_NAMESPACE") || @annuaire_url
      @annuaire_login = value(env, "ANNUAIRE_LOGIN")
      @annuaire_password = value(env, "ANNUAIRE_PASSWORD")
      @annuaire_timeout = timeout(env, "ANNUAIRE_TIMEOUT")
      @annuaire_ca_file = value(env, "ANNUAIRE_CA_FILE")
      @ihm_url = value(env, "IHM_URL") || DEFAULT_IHM_URL
      @keycloak_required = value(env, "KEYCLOAK_REQUIRED") != "false"
    end

    private

    def timeout(env, name)
      seconds = value(env, name).to_f
      seconds.positive? ? seconds : DEFAULT_TIMEOUT
    end

    def value(env, name)
      env["AUTO_REMPLISSAGE_#{name}"].to_s.strip.presence
    end
  end
end
