# frozen_string_literal: true

require "test_helper"
require "socket"
require "rack/mock"

# Passerelle WSO2 devant l'API de l'instance partenaire (0.14.0).
# Une fausse passerelle, sur un vrai port, délivre des jetons sur /token (basic exigé), consomme l'en-tête
# « Authorization », réécrit les chemins (/gw/federation → /api/federation, /gw/files → /api/files) et transmet
# à l'application. L'instance s'appelle elle-même à travers elle : le chemin complet (client, passerelle,
# vérification de la signature) est exercé.
class Wso2Test < FederationTest
  BASIC = ["client-b:secret-b"].pack("m0")

  class FakeGateway
    attr_reader :port, :token_calls, :forwarded
    attr_accessor :valid_tokens, :expires_in

    def initialize(app)
      @app = app
      @server = TCPServer.new("127.0.0.1", 0)
      @port = @server.addr[1]
      @token_calls = []
      @forwarded = []
      @valid_tokens = []
      @expires_in = 3600
      @thread = Thread.new { loop { serve(@server.accept) } rescue IOError }
    end

    def stop
      @server.close
      @thread.join(1)
    end

    private

    def serve(socket)
      line = socket.gets.to_s
      method, target, = line.split
      headers = {}
      while (header = socket.gets) && header != "\r\n"
        name, value = header.split(":", 2)
        headers[name.downcase] = value.to_s.strip
      end
      body = socket.read(headers["content-length"].to_i).to_s
      status, out_headers, out_body = route(method, target, headers, body)
      socket.write("HTTP/1.1 #{status} X\r\n")
      out_headers.merge("Content-Length" => out_body.bytesize.to_s, "Connection" => "close").each { socket.write("#{_1}: #{_2}\r\n") }
      socket.write("\r\n#{out_body}")
    ensure
      socket.close
    end

    def route(method, target, headers, body)
      if target == "/oauth2/token"
        @token_calls << [method, headers["authorization"], body]
        return [401, {}, "{}"] unless headers["authorization"] == "Basic #{BASIC}" && body == "grant_type=client_credentials"

        token = "wso2-#{@token_calls.size}"
        @valid_tokens << token
        return [
          200, { "Content-Type" => "application/json" },
          JSON.generate(access_token: token, token_type: "Bearer", expires_in: @expires_in, scope: "default"),
        ]
      end

      bearer = headers["authorization"].to_s.delete_prefix("Bearer ")
      return [401, { "Content-Type" => "application/json" }, '{"fault":"invalid credentials"}'] unless @valid_tokens.include?(bearer)

      path = target.sub(%r{\A/gw/federation}, "/api/federation").sub(%r{\A/gw/files}, "/api/files")
      env_headers = headers.except("authorization", "host", "content-length")
        .to_h { |k, v| [k == "content-type" ? "CONTENT_TYPE" : "HTTP_#{k.upcase.tr('-', '_')}", v] }
      env = Rack::MockRequest.env_for(path, { method: method, input: body }.merge(env_headers))
      @forwarded << [method, path, headers.key?("x-ds-federation-token")]
      status, out_headers, out_body = @app.call(env)
      chunks = +""
      out_body.each { chunks << _1 }
      out_body.close if out_body.respond_to?(:close)
      [status, out_headers.slice("content-type", "Content-Type", "x-content-sha256", "X-Content-SHA256"), chunks]
    end
  end

  setup do
    @gateway = FakeGateway.new(Rails.application)
    base = "http://127.0.0.1:#{@gateway.port}"
    config = DsFederation.config
    @saved = [config.wso2_token_url, config.wso2_basic]
    config.wso2_token_url = "#{base}/oauth2/token"
    config.wso2_basic = BASIC
    # Cette instance, vue à travers la passerelle : elle s'appelle elle-même.
    @self = DsFederation::Instance.create!(identifier: config.instance_id, api_url: "#{base}/gw/federation",
                                           files_url: "#{base}/gw/files", status: "active",
                                           public_jwks: DsFederation::Keys.public_jwks)
  end

  teardown do
    @gateway.stop
    DsFederation.config.wso2_token_url, DsFederation.config.wso2_basic = @saved
  end

  test "jeton demandé au point /token en basic, gardé en cache, puis l'appel passe la passerelle et la signature" do
    2.times do
      response = @self.client.post("ping", {})
      assert_equal 200, response.status, response.json.inspect
      assert_equal true, response.json["pong"]
    end
    assert_equal 1, @gateway.token_calls.size, "un seul jeton pour deux appels"
    method, authorization, body = @gateway.token_calls.first
    assert_equal ["POST", "Basic #{BASIC}", "grant_type=client_credentials"], [method, authorization, body]
    assert_equal [["POST", "/api/federation/ping", true]] * 2, @gateway.forwarded
  end

  test "jeton refusé par la passerelle : un autre est demandé et l'appel est rejoué une fois" do
    assert_equal 200, @self.client.post("ping", {}).status
    @gateway.valid_tokens.clear # passerelle redémarrée
    assert_equal 200, @self.client.post("ping", {}).status
    assert_equal 2, @gateway.token_calls.size
  end

  test "refus répété : un seul nouvel essai, puis 401 rendu à l'appelant" do
    @gateway.valid_tokens.define_singleton_method(:include?) { |_| false }
    assert_equal 401, @self.client.post("ping", {}).status
    assert_equal 2, @gateway.token_calls.size
  end

  test "jeton de courte durée : pas gardé au-delà de sa validité moins 60 s" do
    @gateway.expires_in = 30
    2.times { assert_equal 200, @self.client.post("ping", {}).status }
    assert_equal 2, @gateway.token_calls.size
  end

  test "basic refusé : erreur explicite, nouvel essai plus tard" do
    DsFederation.config.wso2_basic = ["autre:secret"].pack("m0")
    error = assert_raises(DsFederation::Wso2::Failure) { @self.client.post("ping", {}) }
    assert_match(/passerelle WSO2 127\.0\.0\.1 : jeton refusé \(HTTP 401\)/, error.message)
    assert error.transient?
  end

  test "fichier téléchargé à travers la passerelle, à l'adresse des fichiers annoncée à l'appairage" do
    procedure = create_procedure!
    DsFederation::SharedProcedure.create!(shared_id: "sp_#{SecureRandom.uuid}", procedure_id: procedure.id, partner_instance: @self)
    dossier = create_dossier!(procedure: procedure)
    pdf = "%PDF-1.7\ncontenu\n%%EOF".b
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(pdf), filename: "piece.pdf", content_type: "application/pdf", identify: false)
    ActiveStorage::Attachment.create!(name: "justificatif_motivation", record: dossier, blob: blob)

    DsFederation::Wso2.access_token
    @gateway.valid_tokens.clear # jeton révoqué : redemandé aussi pour un fichier
    file, headers = @self.client.file_content(DsFederation::BlobToken.generate(blob), max_bytes: pdf.bytesize)
    assert_equal pdf, file.read
    assert_equal Digest::SHA256.hexdigest(pdf), headers["sha256"]
    assert_equal "GET", @gateway.forwarded.last[0]
    assert_match(%r{\A/api/files/[^/]+\z}, @gateway.forwarded.last[1])
  ensure
    file&.close!
  end

  test "appairage : identité lue à travers la passerelle, adresse des fichiers retenue" do
    identity = DsFederation::Client.fetch_identity("http://127.0.0.1:#{@gateway.port}/gw/federation")
    assert_equal "instance-a.test", identity["instance_id"]
    assert_equal "http://a.test/api/files", identity["files_url"]
    assert_equal 1, @gateway.token_calls.size
  end

  test "signature liée au chemin par défaut : un préfixe de montage différent ne la change pas" do
    config = DsFederation.config
    config.stub(:mount_path, "/federation") do
      assert_equal "/api/federation/ping", DsFederation::Token.canonical_path("/federation/ping")
    end
    assert_equal "/api/files/abc", DsFederation::Token.canonical_path("/api/files/abc")
    assert_equal "/autre", DsFederation::Token.canonical_path("/autre")
  end

  test "sans passerelle, le jeton de l'instance part aussi dans Authorization (instances en 1.3)" do
    DsFederation.config.wso2_token_url = nil
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :post, path: "/api/federation/ping", body: "{}") }
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post("/api/federation/ping", params: "{}", headers: { "Authorization" => "Bearer #{jwt}", "Content-Type" => "application/json" })
    assert_equal 200, session.response.status
  end
end
