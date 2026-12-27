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

  # Requêtes vers l'annuaire, la passerelle WSO2 et le service. Le certificat TLS est toujours vérifié.
  module Http
    ERRORS = [SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError,
              Net::HTTPBadResponse, URI::InvalidURIError].freeze

    module_function

    # Renvoie le JSON d'une réponse 200 ; lève Failure sinon.
    def json(uri, request)
      request["Accept"] = "application/json"
      status, body = call(uri, request, timeout: DsAutoRemplissage.config.api_timeout)
      raise Failure.new("#{uri.host} a répondu #{status}", status:) unless status == 200

      JSON.parse(body)
    rescue JSON::ParserError => e
      raise Failure, "#{uri.host} : réponse illisible, #{e.class}"
    end

    # [statut, corps]. ca_file : fichier d'une autorité de certification interne, à la place de celles du système.
    def call(uri, request, timeout:, ca_file: nil)
      options = { use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout, ca_file: }.compact
      response = Net::HTTP.start(uri.host, uri.port, **options) do |http|
        # Un second essai automatique doublerait le délai maximal.
        http.max_retries = 0
        http.request(request)
      end
      [response.code.to_i, response.body.to_s]
    rescue *ERRORS => e
      raise Failure, "#{uri.host} injoignable : #{e.class}"
    end
  end
end
