# frozen_string_literal: true

require "net/http"
require "json"
require "uri"
require "digest"

module DsFederation
  # Jeton d'accès à la passerelle WSO2 placée devant l'API de l'instance partenaire.
  #
  # Chaque instance a sa propre passerelle : l'instance A appelle B à travers la passerelle de B, avec l'adresse
  # de son point /token et le basic que B lui a remis, et inversement. Ces deux valeurs sont donc réglées sur
  # chaque instance pour joindre l'autre :
  #   DS_FEDERATION_WSO2_TOKEN_URL : adresse complète du point /token de la passerelle de l'instance partenaire ;
  #   DS_FEDERATION_WSO2_BASIC     : identifiants client encodés en base64 (« client_id:secret »), avec ou sans « Basic ».
  # Sans DS_FEDERATION_WSO2_TOKEN_URL, aucune passerelle : les appels partent directement vers l'instance partenaire.
  #
  # POST /token avec l'en-tête « Authorization: Basic … » et grant_type=client_credentials. Réponse JSON :
  # { "access_token": "…", "token_type": "Bearer", "expires_in": 3600 }. Le jeton est gardé en cache jusqu'à
  # 60 secondes avant son expiration, puis redemandé.
  module Wso2
    # Toujours passagère : l'instance partenaire n'a pas été jointe, elle n'a donc rien refusé.
    class Failure < Client::Failure
      def transient? = true
    end

    EXPIRY_MARGIN = 60

    module_function

    def enabled?
      DsFederation.config.wso2_token_url.present?
    end

    # Jeton d'accès courant, depuis le cache ou demandé à la passerelle.
    def access_token
      cached = cache_read
      return cached if cached.present?

      token, expires_in = fetch
      cache_write(token, expires_in)
      token
    end

    # Jeton refusé par la passerelle (révoqué, passerelle redémarrée) : le prochain appel en redemande un.
    def invalidate!
      Rails.cache.delete(cache_key)
    rescue StandardError
      nil
    end

    def fetch
      config = DsFederation.config
      raise Failure, "DS_FEDERATION_WSO2_BASIC manquant pour la passerelle #{config.wso2_token_url}" if config.wso2_basic.blank?

      uri = URI.parse(config.wso2_token_url)
      req = Net::HTTP::Post.new(uri)
      req["Authorization"] = "Basic #{config.wso2_basic}"
      req["Accept"] = "application/json"
      req.set_form_data("grant_type" => "client_credentials")

      timeout = config.http_timeout
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout) do |http|
        http.request(req)
      end
      json = (JSON.parse(res.body.to_s) rescue {})
      unless res.code.to_i == 200 && json.is_a?(Hash) && json["access_token"].present?
        raise Failure.new("passerelle WSO2 #{uri.host} : jeton refusé (HTTP #{res.code})", status: res.code.to_i, body: json)
      end

      [json["access_token"], json["expires_in"].to_i]
    rescue *Client::NETWORK_ERRORS => e
      raise Failure.new("passerelle WSO2 #{uri&.host} injoignable : #{e.class} #{e.message}")
    end

    def cache_key
      config = DsFederation.config
      "ds_federation:wso2:#{Digest::SHA256.hexdigest("#{config.wso2_token_url}|#{config.wso2_basic}")}"
    end

    def cache_read
      Rails.cache.read(cache_key)
    rescue StandardError
      nil
    end

    def cache_write(token, expires_in)
      ttl = expires_in - EXPIRY_MARGIN
      Rails.cache.write(cache_key, token, expires_in: ttl) if ttl.positive?
    rescue StandardError => e
      Rails.logger.warn("[ds_federation] cache du jeton WSO2 indisponible : #{e.class} #{e.message}")
    end
  end
end
