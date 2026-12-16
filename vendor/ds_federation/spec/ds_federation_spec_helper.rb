# frozen_string_literal: true

# Outils des tests fonctionnels de la gem, chargés après rails_helper de Démarches Numériques.
#
# Ce processus joue l'instance A (instance-a.test). L'instance partenaire B (instance-b.test) est simulée :
# - ce que A envoie à B est intercepté par WebMock et enregistré (FakePartner) ;
# - ce que B envoie à A est une vraie requête HTTP signée avec la clé de B, jouée sur l'application.

# Tables de la gem : absentes du schéma de DN (db/schema.rb), créées ici dans la base de test si besoin.
# DN n'est pas modifié : rien n'est ajouté à son schéma ni à ses migrations.
unless ActiveRecord::Base.connection.table_exists?(:ds_federation_sharing_rights)
  migrations = File.expand_path("../db/migrate", __dir__)
  ActiveRecord::Migration.suppress_messages do
    Dir[File.join(migrations, "*.rb")].sort.each do |file|
      require file
      File.basename(file, ".rb").sub(/\A\d+_/, "").camelize.constantize.new.migrate(:up)
    end
  end
  ActiveRecord::Base.descendants.each(&:reset_column_information)
end

module DsFederationSpecHelpers
  PARTNER_ID = "instance-b.test"
  PARTNER_API_URL = "http://instance-b.test/api/federation"
  PARTNER_KEY = OpenSSL::PKey::EC.generate("prime256v1").to_pem

  # Instance B telle qu'elle répondrait : enregistre ce que A lui envoie et accepte tout.
  class FakePartner
    attr_reader :replicas, :events
    attr_accessor :replica_procedure_id, :replica_path, :refuse_replica_with

    def initialize
      @replicas = []
      @events = []
      @replica_procedure_id = 4087
      @replica_path = "demarche-partagee"
    end

    def install!(spec)
      base = PARTNER_API_URL
      spec.stub_request(:post, "#{base}/shared_procedures").to_return { |request| create_replica(request) }
      spec.stub_request(:get, %r{\A#{Regexp.escape(base)}/shared_procedures/[^/]+\z}).to_return do |_request|
        json(200, procedure_id: replica_procedure_id, path: replica_path)
      end
      spec.stub_request(:post, %r{\A#{Regexp.escape(base)}/shared_procedures/[^/]+/events\z}).to_return { |request| receive_events(request) }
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
      events.concat(received)
      json(200, results: received.map { { event_id: it["event_id"], status: "accepted" } })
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

  # Requête de B vers l'API de A, signée avec la clé de B. Renvoie [statut HTTP, JSON].
  def partner_request(method, path, payload = nil)
    body = payload ? JSON.generate(payload) : ""
    audience = DsFederation.config.instance_id
    token = as_partner { DsFederation::Token.issue(audience:, method:, path:, body:) }
    session = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "Accept" => "application/json" }
    session.process(method, path, params: body, headers:)
    [session.response.status, session.response.body.present? ? JSON.parse(session.response.body) : {}]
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

  # Envoi à B de ce qui attend dans la file de A (ce que fait Sidekiq en production).
  def deliver_to_partner(procedure)
    shared = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)
    DsFederation::DeliverJob.perform_now(shared.id)
    shared
  end

  # Application des événements reçus de B (ce que fait Sidekiq en production).
  def apply_received(shared)
    DsFederation::ApplyJob.perform_now(shared.id)
  end
end

RSpec.configure do |config|
  config.include DsFederationSpecHelpers
end
