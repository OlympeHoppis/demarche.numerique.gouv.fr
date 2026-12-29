# frozen_string_literal: true

# Outils des tests fonctionnels de la gem, chargés après rails_helper de Démarches Numériques.
#
# Ce processus joue l'instance A (instance-a.test). L'instance partenaire B (instance-b.test) est simulée :
# - ce que A envoie à B est intercepté par WebMock et enregistré (FakePartner) ;
# - ce que B envoie à A est une vraie requête HTTP signée avec la clé de B, jouée sur l'application.

# Tables de la gem : absentes du schéma de DN (db/schema.rb), créées ici dans la base de test si besoin.
# DN n'est pas modifié : rien n'est ajouté à son schéma ni à ses migrations.
# Chaque migration est jouée à chaque lancement ; une migration déjà passée (table ou colonne déjà là) est annulée
# en bloc par sa transaction, si bien qu'une migration ajoutée à la gem s'applique aussi à une base de test existante.
ActiveRecord::Migration.suppress_messages do
  Dir[File.expand_path("../db/migrate/*.rb", __dir__)].sort.each do |file|
    require file
    migration = File.basename(file, ".rb").sub(/\A\d+_/, "").camelize.constantize.new
    ActiveRecord::Base.transaction { migration.migrate(:up) }
  rescue ActiveRecord::StatementInvalid => e
    raise unless e.cause in PG::DuplicateTable | PG::DuplicateColumn
  end
end
ActiveRecord::Base.descendants.each(&:reset_column_information)

module DsFederationSpecHelpers
  PARTNER_ID = "instance-b.test"
  PARTNER_API_URL = "http://instance-b.test/api/federation"
  PARTNER_KEY = OpenSSL::PKey::EC.generate("prime256v1").to_pem

  # Instance B telle qu'elle répondrait : enregistre ce que A lui envoie et accepte tout.
  class FakePartner
    attr_reader :replicas, :events, :files
    attr_accessor :replica_procedure_id, :replica_path, :refuse_replica_with, :protocol_version
    # Dernier numéro reçu de A avant sa restauration : un événement inconnu qui le reprend est refusé, comme par Receiver.
    attr_accessor :received_before_restoration

    def initialize
      @replicas = []
      @events = []
      @replica_procedure_id = 4087
      @replica_path = "demarche-partagee"
      @files = {}
      @protocol_version = DsFederation::PROTOCOL_VERSION
    end

    # Fichier que B met à disposition (API /api/files de B). Renvoie sa description, à mettre dans une image de dossier.
    def serve_file(name:, filename:, content:, content_type:)
      token = "jeton-b-#{SecureRandom.hex(8)}"
      files[token] = { filename:, content: content.b, content_type: }
      {
        "name" => name, "signed_id" => token, "filename" => filename, "content_type" => content_type,
        "byte_size" => content.bytesize, "checksum" => Digest::MD5.base64digest(content),
      }
    end

    def install!(spec)
      base = PARTNER_API_URL
      spec.stub_request(:get, "#{base}/instance").to_return { |_request| json(200, instance_id: PARTNER_ID, protocol_version:) }
      spec.stub_request(:post, "#{base}/shared_procedures").to_return { |request| create_replica(request) }
      spec.stub_request(:get, %r{\A#{Regexp.escape(base)}/shared_procedures/[^/]+\z}).to_return do |_request|
        json(200, procedure_id: replica_procedure_id, path: replica_path)
      end
      spec.stub_request(:post, %r{\A#{Regexp.escape(base)}/shared_procedures/[^/]+/events\z}).to_return { |request| receive_events(request) }
      file_base = "http://instance-b.test#{DsFederation.config.file_mount_path}"
      spec.stub_request(:get, %r{\A#{Regexp.escape(file_base)}/[^/]+\z}).to_return { |request| file_response(request) }
    end

    def event_types = events.map { it["type"] }

    def last_dossier_snapshot
      events.reverse.find { it["type"].start_with?("dossier.") }&.dig("payload", "snapshot")
    end

    private

    def create_replica(request)
      body = JSON.parse(request.body)
      return json(422, error: "unprocessable", detail: refuse_replica_with) if refuse_replica_with

      replicas << body
      json(201, shared_id: body["shared_id"], procedure_id: replica_procedure_id, path: replica_path)
    end

    def receive_events(request)
      received = JSON.parse(request.body).fetch("events")
      last = received_before_restoration.to_i
      return json(409, results: [], expected_sequence: last + 1) if received.any? { it["sequence"] <= last }

      events.concat(received)
      json(200, results: received.map { { event_id: it["event_id"], status: "accepted" } })
    end

    def file_response(request)
      token = request.uri.path.split("/").last
      file = files[CGI.unescape(token)] or return json(404, error: "file_not_found")
      sha256 = Digest::SHA256.hexdigest(file[:content])
      { status: 200, body: file[:content], headers: { "Content-Type" => file[:content_type], "X-Content-SHA256" => sha256 } }
    end

    def json(status, payload)
      { status:, body: JSON.generate(payload), headers: { "Content-Type" => "application/json" } }
    end
  end

  # Appairage de l'instance B, tel que le fait la tâche ds_federation:instances:add puis :approve.
  def pair_partner!
    DsFederation::Instance.create!(identifier: PARTNER_ID, api_url: PARTNER_API_URL, status: "active", approved_at: Time.current,
                                   public_jwks: DsFederation::Keys.public_jwks(OpenSSL::PKey::EC.new(PARTNER_KEY)))
  end

  def fake_partner
    @fake_partner ||= FakePartner.new.tap { it.install!(self) }
  end

  # Requête de B vers l'API de A, signée avec la clé de B. Renvoie [statut HTTP, JSON] (ou le corps brut, raw: true).
  def partner_request(method, path, payload = nil, raw: false, signed: true)
    body = payload ? JSON.generate(payload) : ""
    audience = DsFederation.config.instance_id
    token = as_partner { DsFederation::Token.issue(audience:, method:, path:, body:) }
    session = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { "Content-Type" => "application/json", "Accept" => raw ? "*/*" : "application/json" }
    headers["Authorization"] = "Bearer #{token}" if signed
    session.process(method, path, params: body, headers:)
    response = session.response
    return [response.status, response.body] if raw

    [response.status, response.body.present? ? (JSON.parse(response.body) rescue { "raw" => response.body }) : {}]
  end

  def as_partner
    config = DsFederation.config
    saved = [config.instance_id, config.private_key_pem]
    config.instance_id = PARTNER_ID
    config.private_key_pem = PARTNER_KEY
    yield
  ensure
    config.instance_id, config.private_key_pem = saved
  end

  # Événement tel que B l'enverrait pour une démarche partagée.
  def partner_event(shared, sequence, type:, payload:)
    {
      "event_id" => "ev-b-#{sequence}-#{SecureRandom.hex(4)}", "protocol_version" => DsFederation::PROTOCOL_VERSION,
      "shared_procedure_id" => shared.shared_id, "origin_instance" => PARTNER_ID, "sequence" => sequence,
      "type" => type, "payload" => payload,
    }
  end

  # B crée sur A la réplique de sa démarche. L'image envoyée est celle de `procedure`, qui joue la démarche de B.
  def create_replica_from_partner!(procedure, shared_id: "sp_#{SecureRandom.uuid}")
    status, json = partner_request(:post, "/api/federation/shared_procedures",
                                   { shared_id:, snapshot: DsFederation::ProcedureSnapshot.build(procedure) })
    raise "réplique refusée par A : HTTP #{status} #{json}" unless status == 201

    [Procedure.find(json.fetch("procedure_id")), DsFederation::SharedProcedure.find_by!(shared_id:)]
  end

  # Image d'un dossier telle que B l'enverrait, faite à partir d'un dossier local (`template`),
  # avec des identifiants partagés propres à B. Messages et avis donnés à part (identifiants de B).
  def partner_dossier_snapshot(template, commentaires: [], avis: [])
    now = Time.current.as_json
    snapshot = DsFederation::DossierSnapshot.build(template, "sd_#{SecureRandom.uuid}").as_json
    snapshot["commentaires"] = commentaires.map do |commentaire|
      {
        "shared_id" => "sm_#{SecureRandom.uuid}", "author_kind" => "usager_ou_systeme", "email" => template.user.email,
        "created_at" => now, "updated_at" => now, "attachments" => [],
      }.merge(commentaire.deep_stringify_keys)
    end
    snapshot["avis"] = avis.map do |data|
      {
        "shared_id" => "sa_#{SecureRandom.uuid}", "confidentiel" => false, "claimant_type" => "Instructeur",
        "created_at" => now, "updated_at" => now, "files" => [],
      }.merge(data.deep_stringify_keys)
    end
    snapshot
  end

  # B envoie des événements ([type, payload]…) à A, qui les reçoit puis les applique. Renvoie les statuts de réception.
  def send_from_partner(shared, *events)
    @partner_sequences ||= Hash.new { |hash, id| hash[id] = shared.inbox_events.maximum(:sequence).to_i }
    bodies = events.map { |type, payload| partner_event(shared, @partner_sequences[shared.id] += 1, type:, payload:) }
    status, json = partner_request(:post, "/api/federation/shared_procedures/#{shared.shared_id}/events", { events: bodies })
    raise "événements refusés par A : HTTP #{status} #{json}" unless status == 200

    apply_received(shared)
    json["results"].map { it["status"] }
  end

  # Envoi à B de ce qui attend dans la file de A (ce que fait Sidekiq en production).
  def deliver_to_partner(procedure)
    shared = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)
    DsFederation::DeliverJob.perform_now(shared.id)
    shared
  end

  # Le bouton d'envoi de la messagerie est désactivé tant que le formulaire est vide ; c'est le JS de DN qui
  # l'active, absent du pilote rack_test.
  def click_on_send_message
    button = find_button("Envoyer le message", disabled: :all)
    button.native.remove_attribute("disabled")
    button.click
  end

  # Application des événements reçus de B (ce que fait Sidekiq en production).
  def apply_received(shared)
    DsFederation::ApplyJob.perform_now(shared.id)
  end
end

RSpec.configure do |config|
  config.include DsFederationSpecHelpers

  # Capybara ne remet à zéro que les sessions où « visit » a été appelé : après un page.driver.submit seul,
  # l'adresse précédente et les en-têtes passeraient au scénario suivant.
  config.after(type: :system) { page.driver.reset! if page.driver.is_a?(Capybara::RackTest::Driver) }
end
