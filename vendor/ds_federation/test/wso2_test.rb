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
    # Pannes simulées : réponse [statut, type, corps] rendue à la place de l'application, ou du point /token.
    attr_accessor :outage, :token_outage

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

    attr_reader :refused

    private

    def faulty((status, type, body)) = [status, { "Content-Type" => type }, body]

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
        return faulty(@token_outage) if @token_outage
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

      if @outage
        @refused = @refused.to_i + 1
        raise IOError, "boucle : plus de 20 appels" if @refused > 20

        return faulty(@outage)
      end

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

  # --- Pannes de la passerelle qui ressemblent à une réponse de l'instance partenaire (0.20.2)

  MAINTENANCE = "<html><body>Maintenance en cours</body></html>"
  OUTAGES = {
    "404 WSO2, route supprimée" => [404, "application/json", '{"code":"404","type":"Status report","message":"Not Found","description":"The requested resource is not available."}'],
    "404 WSO2, ancien format" => [404, "application/json", '{"fault":{"code":900906,"message":"No matching resource found in the API for the given request"}}'],
    "404 en page HTML" => [404, "text/html", MAINTENANCE],
    "422 en page HTML" => [422, "text/html", MAINTENANCE],
    "403 WSO2" => [403, "application/json", '{"code":"900908","message":"Resource forbidden"}'],
    "302 vers une page de maintenance" => [302, "text/html", ""],
    "200 en page HTML" => [200, "text/html", MAINTENANCE],
    "200 vide" => [200, "text/plain", ""],
    "200 en JSON inattendu" => [200, "application/json", '["maintenance"]'],
    "200 en JSON sans statut" => [200, "application/json", '{"results":[]}'],
    "409 en page HTML" => [409, "text/html", MAINTENANCE],
  }.freeze

  def shared_through_gateway
    shared = DsFederation::SharedProcedure.create!(shared_id: "sp_#{SecureRandom.uuid}", procedure_id: create_procedure!.id, partner_instance: @self)
    2.times { DsFederation::OutboxEvent.record!(shared_procedure: shared, event_type: "test.ping", payload: {}) }
    clear_enqueued_jobs
    shared
  end

  OUTAGES.each do |name, outage|
    test "envoi, #{name} : un seul appel, l'envoi attend et repart seul" do
      shared = shared_through_gateway
      @gateway.outage = outage
      DsFederation::DeliverJob.perform_now(shared.id)
      assert_equal 1, @gateway.refused
      assert_equal %w[pending pending], shared.outbox_events.pluck(:status)
      assert_match(/HTTP #{outage[0]}/, shared.outbox_events.first.last_error)
      assert_enqueued_jobs 1, only: DsFederation::DeliverJob

      @gateway.outage = nil
      DsFederation::DeliverJob.perform_now(shared.id)
      assert_equal [["delivered", nil]] * 2, shared.outbox_events.pluck(:status, :last_error)
    end
  end

  test "partage inconnu de l'instance partenaire (son propre 404) : refus définitif, comme avant" do
    shared = shared_through_gateway
    @gateway.outage = [404, "application/json", '{"error":"not_found"}']
    DsFederation::DeliverJob.perform_now(shared.id)
    assert_equal %w[failed failed], shared.outbox_events.pluck(:status)
    assert_enqueued_jobs 0, only: DsFederation::DeliverJob
  end

  # Fichier annoncé à recevoir à travers la passerelle.
  def file_through_gateway
    shared = shared_through_gateway
    pdf = "%PDF-1.7\ncontenu\n%%EOF".b
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(pdf), filename: "piece.pdf", content_type: "application/pdf", identify: false)
    ActiveStorage::Attachment.create!(name: "justificatif_motivation", record: create_dossier!(procedure: Procedure.find(shared.procedure_id)), blob:)
    DsFederation::Files.describe_blob("justificatif_motivation", blob)
  end

  OUTAGES.each do |name, outage|
    test "fichier, #{name} : panne passagère" do
      file = file_through_gateway
      @gateway.outage = outage
      error = assert_raises(DsFederation::Client::Failure) { DsFederation::Files.download!(@self, file) }
      assert error.transient?, error.message

      @gateway.outage = nil
      assert_equal file["checksum"], DsFederation::Files.download!(@self, file).checksum
    end
  end

  {
    "200 en page HTML" => [200, "text/html", MAINTENANCE], "404" => [404, "text/html", MAINTENANCE],
    "403" => [403, "text/html", MAINTENANCE], "200 en JSON inattendu" => [200, "application/json", "[]"],
  }.each do |name, outage|
    test "point /token, #{name} : panne passagère, pour un envoi comme pour un fichier" do
      file = file_through_gateway
      shared = DsFederation::SharedProcedure.last
      clear_enqueued_jobs
      @gateway.token_outage = outage
      error = assert_raises(DsFederation::Client::Failure) { DsFederation::Files.download!(@self, file) }
      assert error.transient?, error.message
      DsFederation::DeliverJob.perform_now(shared.id)
      assert_equal ["pending"], shared.outbox_events.pluck(:status).uniq
      assert_enqueued_jobs 1, only: DsFederation::DeliverJob
    end
  end
end
