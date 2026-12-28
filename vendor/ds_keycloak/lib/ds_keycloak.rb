# frozen_string_literal: true

require "ds_keycloak/version"
require "ds_keycloak/configuration"
require "ds_keycloak/profile_email_guard"
require "ds_keycloak/engine"

# Connexion Keycloak (OpenID Connect) à la place de FranceConnect et ProConnect.
# Active dès que KEYCLOAK_ISSUER est renseigné (voir Configuration et README).
module DsKeycloak
  class << self
    def config
      @config ||= Configuration.new
    end

    def reset_config!
      @config = Configuration.new
    end

    def enabled?
      config.enabled?
    end

    def exclusive?
      enabled? && config.exclusive
    end
  end
end
