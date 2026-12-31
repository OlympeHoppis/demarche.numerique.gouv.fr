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

      # Panne passagère (réseau, serveur indisponible, horloge, passerelle) : un nouvel essai plus tard peut réussir.
      def transient?
        status.nil? || status >= 500 || [401, 408, 429].include?(status) || !Client.partner_error?(body)
      end
    end

    Response = Struct.new(:status, :json) do
      # Refus prononcé par l'instance partenaire elle-même, et non par la passerelle placée devant elle.
      def refused_by_partner? = Client.partner_error?(json)
    end

    # Les refus de la gem portent toujours un code : {"error":"not_found"}. Un 404 de WSO2 (route supprimée, API non
    # déployée), une page de maintenance ou une page d'erreur de Démarches Numériques n'en ont pas.
    def self.partner_error?(json)
      json.is_a?(Hash) && json["error"].is_a?(String) && json["error"].match?(/\A[a-z_]+\z/)
    end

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

    # --- Fichiers (API /api/files de l'instance partenaire) : contenu seul, décrit par l'annonce de l'image.

    # Contenu du fichier, écrit au fil de l'eau dans un fichier temporaire (pas de copie complète en mémoire).
    # Renvoie [Tempfile rembobiné, en-têtes utiles] ; l'appelant ferme le fichier.
    # Lève Failure si la réponse n'est pas 200 ou si le fichier dépasse max_bytes.
    def file_content(token, max_bytes:)
      tempfile = Tempfile.new("ds_federation", binmode: true)
      headers = {}
      request(:get, CGI.escape(token), raw: true, base_url: @instance.files_base_url, prefix: Token::FILES_PREFIX) do |res|
        status = res.code.to_i
        unless status == 200
          json = (JSON.parse(res.body) rescue {})
          raise file_failure(status, json)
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
      req = Net::HTTP::Get.new(uri, "Accept" => "application/json")
      # Derrière une passerelle WSO2, même la lecture publique de l'identité demande son jeton.
      req["Authorization"] = "Bearer #{Wso2.access_token}" if Wso2.enabled?
      timeout = DsFederation.config.http_timeout
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout, read_timeout: timeout) do |http|
        http.request(req)
      end
      raise Failure.new("GET #{uri} a répondu #{res.code}", status: res.code.to_i, body: res.body) unless res.is_a?(Net::HTTPSuccess)

      JSON.parse(res.body)
    rescue *NETWORK_ERRORS => e
      raise Failure.new("#{uri} injoignable : #{e.class} #{e.message}")
    end

    private

    def file_failure(status, json)
      detail = json.is_a?(Hash) ? (json["detail"] || json["error"]) : nil
      Failure.new("fichier refusé par #{@instance.identifier} : HTTP #{status}#{" #{json['error']}" if json.is_a?(Hash) && json['error']}" \
                  "#{" — #{detail}" if detail}", status: status, body: json)
    end

    # Toujours un objet : une page HTML ou un JSON d'une autre forme est rendu sous « raw ».
    def parse(body)
      return {} if body.blank?

      json = JSON.parse(body) rescue nil
      json.is_a?(Hash) ? json : { "raw" => body.dup.force_encoding(Encoding::UTF_8).scrub }
    end

    # Avec un bloc : la réponse est passée au bloc avant lecture du corps (téléchargement en flux).
    # base_url : adresse de base (par défaut l'api_url de l'instance) ; prefix : préfixe par défaut qui la remplace
    # dans le chemin signé (voir Token.canonical_path).
    # Un 401 derrière une passerelle WSO2 peut venir d'un jeton révoqué avant son terme (passerelle redémarrée) :
    # le jeton est redemandé et l'appel rejoué une fois.
    def request(method, path, retry_unauthorized: Wso2.enabled?, **options, &block)
      retried = false
      if block
        wrapped = lambda do |res|
          if retry_unauthorized && res.code.to_i == 401
            retried = true
          else
            yield(res)
          end
        end
      end
      response = perform(method, path, **options, &wrapped)
      retried ||= retry_unauthorized && !block && response.status == 401
      retried ? request(method, path, retry_unauthorized: false, **options, &block) : response
    end

    def perform(method, path, params: {}, body: "", raw: false, base_url: nil, prefix: Token::API_PREFIX, &block)
      base = URI.parse(base_url || @instance.api_url)
      uri = base.dup
      relative = "/#{path.delete_prefix('/')}"
      uri.path = base.path.chomp("/") + relative
      uri.query = URI.encode_www_form(params) if params.any?

      token = Token.issue(audience: @instance.identifier, method: method, path: prefix + relative, body: body)
      req = (method == :get ? Net::HTTP::Get : Net::HTTP::Post).new(uri)
      req[Token::HEADER] = token
      # Passerelle WSO2 devant l'instance partenaire : son jeton dans « Authorization ».
      # Sans passerelle, le jeton de l'instance y est aussi, pour les instances en protocole 1.3.
      req["Authorization"] = "Bearer #{Wso2.enabled? ? Wso2.access_token : token}"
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
          http.request(req) do |res|
            Wso2.invalidate! if res.code.to_i == 401 && Wso2.enabled?
            yield(res)
          end
          return nil
        end

        res = http.request(req)
        Wso2.invalidate! if res.code.to_i == 401 && Wso2.enabled?
        Response.new(res.code.to_i, parse(res.body))
      end
    rescue *NETWORK_ERRORS => e
      raise Failure.new("#{@instance.identifier} injoignable : #{e.class} #{e.message}")
    end
  end
end
