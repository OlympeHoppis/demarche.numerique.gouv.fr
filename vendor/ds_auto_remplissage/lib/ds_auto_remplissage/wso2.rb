# frozen_string_literal: true

require "digest"

module DsAutoRemplissage
  # Jeton de la passerelle WSO2 placée devant le service : POST {AUTO_REMPLISSAGE_WSO2_TOKEN_URL} avec
  # « Authorization: Basic … » et grant_type=client_credentials.
  module Wso2
    EXPIRY_MARGIN = 60

    module_function

    def enabled?
      DsAutoRemplissage.config.wso2_token_url.present?
    end

    def access_token
      Rails.cache.read(cache_key) || request_token
    end

    def invalidate!
      Rails.cache.delete(cache_key)
    end

    def request_token
      uri = URI.parse(DsAutoRemplissage.config.wso2_token_url)
      request = Net::HTTP::Post.new(uri)
      request["Authorization"] = "Basic #{DsAutoRemplissage.config.wso2_basic_token}"
      request.set_form_data("grant_type" => "client_credentials")
      json = Http.json(uri, request)
      token = json["access_token"].presence if json.is_a?(Hash)
      raise Failure, "#{uri.host} : réponse sans jeton" if token.nil?

      # La durée varie d'un jeton à l'autre (expires_in, en secondes).
      ttl = json["expires_in"].to_i - EXPIRY_MARGIN
      Rails.cache.write(cache_key, token, expires_in: ttl) if ttl.positive?
      token
    end

    def cache_key
      config = DsAutoRemplissage.config
      "ds_auto_remplissage:wso2:#{Digest::SHA256.hexdigest("#{config.wso2_token_url}|#{config.wso2_basic_token}")}"
    end
  end
end
