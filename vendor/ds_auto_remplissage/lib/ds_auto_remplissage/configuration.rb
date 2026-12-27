# frozen_string_literal: true

module DsAutoRemplissage
  # Réglages lus dans l'environnement au démarrage (voir env.example).
  class Configuration
    DEFAULT_SERVICE_NAME = "serviceAdministratif"
    DEFAULT_API_TIMEOUT = 3.0

    attr_accessor :enabled, :service_name, :api_url, :api_key, :api_timeout, :wso2_token_url, :wso2_basic_token

    def initialize(env = ENV)
      @enabled = %w[true 1 enabled oui].include?(env["AUTO_REMPLISSAGE_ENABLED"].to_s.strip.downcase)
      @service_name = value(env, "SERVICE_NAME") || DEFAULT_SERVICE_NAME
      # Hôte du service, sans le chemin : la gem ajoute /api/public/administres/…
      @api_url = value(env, "API_URL")&.chomp("/")
      @api_key = value(env, "API_KEY")
      timeout = value(env, "API_TIMEOUT").to_f
      @api_timeout = timeout.positive? ? timeout : DEFAULT_API_TIMEOUT
      # Sans adresse de jeton, aucun jeton n'est demandé (bouchon de développement).
      @wso2_token_url = value(env, "WSO2_TOKEN_URL")
      @wso2_basic_token = value(env, "WSO2_BASIC_TOKEN")&.delete_prefix("Basic ")
    end

    private

    def value(env, name)
      env["AUTO_REMPLISSAGE_#{name}"].to_s.strip.presence
    end
  end
end
