# frozen_string_literal: true

require "net/http"
require "json"
require "uri"
require "tempfile"
require "cgi"

module DsFederation
  # Client HTTP vers une instance partenaire. Chaque requête est signée (voir Token).
  class Client
    class Failure < Error
      attr_reader :status, :body

      def initialize(message, status: nil, body: nil)
        super(message)
        @status = status
        @body = body
      end

      # Panne passagère (réseau, serveur indisponible, horloge) : un nouvel essai plus tard peut réussir.
      def transient?
        status.nil? || status >= 500 || [401, 408, 429].include?(status)
      end
    end

    Response = Struct.new(:status, :json)

    NETWORK_ERRORS = [SocketError, SystemCallError, IOError, EOFError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError].freeze

    def initialize(instance)
      @instance = instance
    end

    def get(path, params = {})
      request(:get, path, params: params)
    end

    def post(path, payload)
      request(:post, path, body: JSON.generate(payload))
    end

    # --- Fichiers (API /api/file de l'instance partenaire) : métadonnées, puis contenu.

    # Description d'un fichier annoncé par son jeton. Lève Failure (avec le code d'erreur de l'API) si refusé.
    def file_metadata(token)
      response = request(:get, "#{CGI.escape(token)}/metadata", base_path: DsFederation.config.file_mount_path)
      return response.json if response.status == 200

      raise file_failure("métadonnées", response.status, response.json)
    end

    # Contenu du fichier, écrit au fil de l'eau dans un fichier temporaire (pas de copie complète en mémoire).
    # Renvoie [Tempfile rembobiné, en-têtes utiles] ; l'appelant ferme le fichier.
    # Lève Failure si la réponse n'est pas 200 ou si le fichier dépasse max_bytes.
    def file_content(token, max_bytes:)
      tempfile = Tempfile.new("ds_federation", binmode: true)
      headers = {}
      request(:get, "#{CGI.escape(token)}/content", raw: true, base_path: DsFederation.config.file_mount_path) do |res|
        status = res.code.to_i
        unless status == 200
          json = (JSON.parse(res.body) rescue {})
          raise file_failure("contenu", status, json)
        end

        headers = { "content_type" => res["Content-Type"], "content_length" => res["Content-Length"], "sha256" => res["X-Content-SHA256"] }
        written = 0
        res.read_body do |chunk|
          written += chunk.bytesize
          raise Failure.new("fichier plus gros qu'annoncé (plus de #{max_bytes} octets)", status: 413) if written > max_bytes

          tempfile.write(chunk)
        end
      end
      tempfile.flush
      tempfile.rewind
      [tempfile, headers]
    rescue StandardError
      tempfile&.close!
      raise
    end

    # Lecture publique de l'identité d'une instance, avant appairage.
    def self.fetch_identity(api_url)
      uri = URI.join(api_url.end_with?("/") ? api_url : "#{api_url}/", "instance")
      timeout = DsFederation.config.http_timeout
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout) do |http|
        http.request(Net::HTTP::Get.new(uri, "Accept" => "application/json"))
      end
      raise Failure.new("GET #{uri} a répondu #{res.code}", status: res.code.to_i, body: res.body) unless res.is_a?(Net::HTTPSuccess)

      JSON.parse(res.body)
    rescue *NETWORK_ERRORS => e
      raise Failure.new("#{uri} injoignable : #{e.class} #{e.message}")
    end

    private

    def file_failure(step, status, json)
      detail = json.is_a?(Hash) ? (json["detail"] || json["error"]) : nil
      Failure.new("fichier (#{step}) refusé par #{@instance.identifier} : HTTP #{status}#{" #{json['error']}" if json.is_a?(Hash) && json['error']}" \
                  "#{" — #{detail}" if detail}", status: status, body: json)
    end

    # Avec un bloc : la réponse est passée au bloc avant lecture du corps (téléchargement en flux).
    # base_path : chemin de base sur l'hôte de l'instance (par défaut celui de son api_url).
    def request(method, path, params: {}, body: "", raw: false, base_path: nil, &block)
      base = URI.parse(@instance.api_url)
      uri = base.dup
      uri.path = [(base_path || base.path).chomp("/"), path.delete_prefix("/")].join("/")
      uri.query = URI.encode_www_form(params) if params.any?

      token = Token.issue(audience: @instance.identifier, method: method, path: uri.path, body: body)
      req = (method == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
      req["Authorization"] = "Bearer #{token}"
      req["Accept"] = raw ? "*/*" : "application/json"
      if method == :post
        req["Content-Type"] = "application/json"
        req.body = body
      end

      timeout = DsFederation.config.http_timeout
      Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout) do |http|
        # Pas de nouvel essai automatique de Net::HTTP : le jeton est à usage unique.
        http.max_retries = 0
        if block
          http.request(req, &block)
          return nil
        end

        res = http.request(req)
        json = res.body.present? ? (JSON.parse(res.body) rescue { "raw" => res.body }) : {}
        Response.new(res.code.to_i, json)
      end
    rescue *NETWORK_ERRORS => e
      raise Failure.new("#{@instance.identifier} injoignable : #{e.class} #{e.message}")
    end
  end
end
