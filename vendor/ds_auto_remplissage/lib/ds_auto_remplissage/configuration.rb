# frozen_string_literal: true

module DsAutoRemplissage
  # Réglages lus dans l'environnement au démarrage (voir env.example).
  class Configuration
    DEFAULT_SERVICE_NAME = "serviceAdministratif"

    attr_accessor :enabled, :service_name, :api_url

    def initialize(env = ENV)
      @enabled = %w[true 1 enabled oui].include?(env["AUTO_REMPLISSAGE_ENABLED"].to_s.strip.downcase)
      @service_name = env["AUTO_REMPLISSAGE_SERVICE_NAME"].to_s.strip.presence || DEFAULT_SERVICE_NAME
      @api_url = env["AUTO_REMPLISSAGE_API_URL"].to_s.strip.presence
    end
  end
end
