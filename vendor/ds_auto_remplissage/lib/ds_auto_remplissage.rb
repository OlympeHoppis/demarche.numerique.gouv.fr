# frozen_string_literal: true

require "active_support"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/numeric/time"

require "ds_auto_remplissage/version"
require "ds_auto_remplissage/configuration"
require "ds_auto_remplissage/activation"
require "ds_auto_remplissage/configured_champs"
require "ds_auto_remplissage/http"
require "ds_auto_remplissage/wso2"
require "ds_auto_remplissage/api"
require "ds_auto_remplissage/annuaire"
require "ds_auto_remplissage/catalogue"
require "ds_auto_remplissage/champ_option"
require "ds_auto_remplissage/editor_params"
require "ds_auto_remplissage/user_data"
require "ds_auto_remplissage/autofill"
require "ds_auto_remplissage/hooks"
require "ds_auto_remplissage/engine"

# Auto-remplissage de champs du formulaire avec les données de l'usager.
# Interrupteur global : AUTO_REMPLISSAGE_ENABLED=true (voir Configuration et README).
module DsAutoRemplissage
  class << self
    def config
      @config ||= Configuration.new
    end

    def enabled?
      config.enabled
    end

    # Sans URL d'API (instance B), l'option est visible mais aucun champ n'est jamais rempli.
    def fills?
      enabled? && config.api_url.present?
    end
  end
end
