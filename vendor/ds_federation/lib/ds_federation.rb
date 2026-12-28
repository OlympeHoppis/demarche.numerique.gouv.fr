# frozen_string_literal: true

require "jwt"
require "ds_federation/version"

module DsFederation
  class Error < StandardError; end
end

require "ds_federation/configuration"
require "ds_federation/keys"
require "ds_federation/token"
require "ds_federation/client"
require "ds_federation/wso2"
require "ds_federation/advisory_lock"
require "ds_federation/replica_guard"
require "ds_federation/profile_email_guard"
require "ds_federation/current"
require "ds_federation/hooks"
require "ds_federation/automatic_decisions"
require "ds_federation/type_champ_masking"
require "ds_federation/upload_policy"
require "ds_federation/graphql_guard"
require "ds_federation/admin_views"
require "ds_federation/engine"

module DsFederation
  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end

    def enabled?
      config.enabled
    end
  end
end
