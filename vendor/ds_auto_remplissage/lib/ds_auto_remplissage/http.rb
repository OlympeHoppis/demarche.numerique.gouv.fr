# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module DsAutoRemplissage
  # Appel impossible ou réponse inutilisable. Le message ne contient ni secret, ni donnée personnelle.
  class Failure < StandardError
    attr_reader :status

    def initialize(message, status: nil)
      super(message)
      @status = status
    end
  end

  # Requêtes JSON vers la passerelle WSO2 et le service, avec le délai maximal réglé pour la gem.
  module Http
    ERRORS = [SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError,
              Net::HTTPBadResponse, URI::InvalidURIError, JSON::ParserError].freeze

    module_function

    # Renvoie le JSON d'une réponse 200 ; lève Failure sinon.
    def json(uri, request)
      timeout = DsAutoRemplissage.config.api_timeout
      request["Accept"] = "application/json"
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout) do |http|
        # Un second essai automatique doublerait le délai maximal.
        http.max_retries = 0
        http.request(request)
      end
      status = response.code.to_i
      raise Failure.new("#{uri.host} a répondu #{status}", status:) unless status == 200

      JSON.parse(response.body)
    rescue *ERRORS => e
      raise Failure, "#{uri.host} injoignable ou réponse illisible : #{e.class}"
    end
  end
end
