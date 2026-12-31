# frozen_string_literal: true

require "json"
require "net/http"
require "timeout"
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
    ERRORS = [
      SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError,
      Net::HTTPBadResponse, URI::InvalidURIError,
    ].freeze

    module_function

    # Échéance commune à tous les appels du bloc. Elle vaut pour le fil en cours : à transmettre à ceux qu'il ouvre.
    def until(deadline)
      previous = self.deadline
      Thread.current[:ds_auto_remplissage_deadline] = deadline
      yield
    ensure
      Thread.current[:ds_auto_remplissage_deadline] = previous
    end

    def deadline = Thread.current[:ds_auto_remplissage_deadline]
    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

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
      timeout = [timeout, deadline - now].min if deadline
      raise Failure, "délai global dépassé avant l'appel à #{uri.host}" unless timeout.positive?

      options = { use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout, ca_file: }.compact
      # Les délais de Net::HTTP valent pour chaque lecture : une réponse au compte-gouttes les dépasserait.
      response = Timeout.timeout(timeout) do
        Net::HTTP.start(uri.host, uri.port, **options) do |http|
          # Un second essai automatique doublerait le délai maximal.
          http.max_retries = 0
          http.request(request)
        end
      end
      [response.code.to_i, response.body.to_s]
    rescue *ERRORS => e
      raise Failure, "#{uri.host} injoignable : #{e.class}"
    end
  end
end
