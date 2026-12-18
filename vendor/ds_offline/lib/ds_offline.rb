# frozen_string_literal: true

require "ds_offline/version"
require "ds_offline/configuration"
require "ds_offline/engine"

# Démarches Numériques sur un réseau sans accès à Internet.
# Active dès que DS_OFFLINE_ENABLED=true (voir Configuration et README).
module DsOffline
  class << self
    def config
      @config ||= Configuration.new
    end

    def reset_config!
      @config = Configuration.new
    end

    def enabled?
      config.enabled
    end
  end
end
