# frozen_string_literal: true

# Banc d'essai : application Rails minimale + faux schéma de Démarches Numériques (test/support/fake_ds.rb).
# Les deux instances (A = cette instance, B = partenaire) partagent la même base : B n'existe
# que par sa clé de signature, utilisée pour fabriquer les requêtes qu'elle enverrait.
require "openssl"
require "tmpdir"

ENV["RAILS_ENV"] = "test"
ENV["DS_FEDERATION_ENABLED"] = "true"
ENV["DS_FEDERATION_INSTANCE_ID"] = "instance-a.test"
ENV["DS_FEDERATION_API_URL"] = "http://a.test/api/federation"
ENV["DS_FEDERATION_PRIVATE_KEY"] = OpenSSL::PKey::EC.generate("prime256v1").to_pem
ENV["DATABASE_URL"] = ENV.fetch("DS_FEDERATION_TEST_DATABASE_URL", "postgres://postgres@localhost/ds_federation_test")

require "rails"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "active_job/railtie"
require "pg"

# Création de la base si besoin.
db_url = URI.parse(ENV["DATABASE_URL"])
admin = PG.connect(host: db_url.host, port: db_url.port || 5432, user: db_url.user, password: db_url.password, dbname: "postgres")
db_name = db_url.path.delete_prefix("/")
admin.exec("CREATE DATABASE #{PG::Connection.quote_ident(db_name)}") if admin.exec_params("SELECT 1 FROM pg_database WHERE datname = $1", [db_name]).ntuples.zero?
admin.close

require "ds_federation"

# Acronymes de Démarches Numériques (config/initializers/inflections.rb) : un fichier json_value.rb y devient
# JSONValue, pas JsonValue. Les reproduire ici fait échouer le chargement des noms incompatibles.
ActiveSupport::Inflector.inflections(:en) do |inflect|
  %w[AAH AEEH ARS API ASN1 IP JSON LLM OpenAI RIB RNA RNF URL SVA SVR FAQ FAQs OCR].each { inflect.acronym(_1) }
end
require_relative "support/fake_ds"

module Dummy
  class Application < Rails::Application
    config.load_defaults Rails::VERSION::STRING.to_f
    config.root = File.expand_path("dummy", __dir__) # pas la racine de la gem : ses routes seraient chargées deux fois
    config.eager_load = false
    config.i18n.default_locale = :fr # comme DN
    config.i18n.available_locales = [:fr, :en]
    config.i18n.fallbacks = [:en] # messages de Rails, que seul DN traduit en français
    config.secret_key_base = "0" * 64
    config.logger = Logger.new(ENV["DS_FEDERATION_TEST_LOG"] || File::NULL)
    config.cache_store = :memory_store
    config.active_job.queue_adapter = :test
    config.active_storage.service = :test
    config.active_storage.service_configurations = { "test" => { "service" => "Disk", "root" => Dir.mktmpdir("ds_federation_storage") } }
    config.hosts.clear
  end
end
Rails.application.initialize!
FakeDs.declare_attachments!
DsFederation::UploadPolicy.install! # rejoué : les pièces jointes n'existaient pas encore au premier passage

ActiveRecord::Migration.verbose = false
conn = ActiveRecord::Base.connection
%w[
  ds_federation_failed_publications ds_federation_sharing_rights ds_federation_share_requests ds_federation_inbox_events ds_federation_outbox_events ds_federation_shared_records ds_federation_shared_procedures
  ds_federation_instances active_storage_attachments active_storage_variant_records active_storage_blobs
].each do |table|
  conn.drop_table(table, if_exists: true, force: :cascade)
end
conn.create_table :active_storage_blobs do |t|
  t.string :key, null: false
  t.string :filename, null: false
  t.string :content_type
  t.text :metadata
  t.string :service_name, null: false
  t.bigint :byte_size, null: false
  t.string :checksum
  t.datetime :created_at, null: false
end
conn.create_table :active_storage_attachments do |t|
  t.string :name, null: false
  t.references :record, null: false, polymorphic: true, index: false
  t.references :blob, null: false
  t.datetime :created_at, null: false
end
conn.create_table :active_storage_variant_records do |t|
  t.belongs_to :blob, null: false
  t.string :variation_digest, null: false
end
FakeDs.create_schema!(conn)
require_relative "../db/migrate/20261206000001_create_ds_federation_tables"
CreateDsFederationTables.new.migrate(:up)
require_relative "../db/migrate/20261211000001_create_ds_federation_sharing_settings"
CreateDsFederationSharingSettings.new.migrate(:up)
require_relative "../db/migrate/20261218000001_add_files_url_to_ds_federation_instances"
AddFilesUrlToDsFederationInstances.new.migrate(:up)
require_relative "../db/migrate/20261229000001_create_ds_federation_failed_publications"
CreateDsFederationFailedPublications.new.migrate(:up)
ActiveRecord::Base.descendants.each(&:reset_column_information)
conn.schema_cache.clear!

require "minitest/autorun"
require "minitest/mock"
require "active_job/test_helper"

class FederationTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  PARTNER_KEY = OpenSSL::PKey::EC.generate("prime256v1").to_pem

  setup do
    tables = ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]
    ActiveRecord::Base.connection.execute("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE")
    Rails.cache.clear
    DsFederation::Current.reset
    clear_enqueued_jobs
    @partner = DsFederation::Instance.create!(identifier: "instance-b.test", api_url: "http://b.test/api/federation",
                                              status: "active", public_jwks: DsFederation::Keys.public_jwks(OpenSSL::PKey::EC.new(PARTNER_KEY)))
  end

  # Exécute le bloc comme si l'on était l'instance B (identifiant et clé de signature de B).
  def as_partner
    config = DsFederation.config
    saved = [config.instance_id, config.private_key_pem]
    config.instance_id = "instance-b.test"
    config.private_key_pem = PARTNER_KEY
    yield
  ensure
    config.instance_id, config.private_key_pem = saved
  end

  # Démarche locale (A) avec un dossier déposé, un champ et un message.
  def create_dossier!(procedure: nil, state: "en_construction")
    procedure ||= create_procedure!
    user = User.find_or_create_by!(email: "usager@example.org")
    dossier = Dossier.create!(revision: procedure.published_revision, user: user, groupe_instructeur: procedure.defaut_groupe_instructeur,
                              state: state, depose_at: Time.current)
    ChampData.create!(dossier_id: dossier.id, type: "Champs::TextChamp", stable_id: 1, value: "bonjour")
    Commentaire.create!(dossier: dossier, body: "Premier message", email: "usager@example.org")
    dossier
  end

  def create_procedure!(libelle: "Démarche")
    procedure = Procedure.create!(libelle: libelle)
    revision = ProcedureRevision.create!(procedure: procedure)
    groupe = GroupeInstructeur.create!(procedure: procedure, label: "défaut")
    procedure.update!(published_revision: revision, draft_revision: revision, defaut_groupe_instructeur: groupe)
    procedure
  end

  def share!(procedure, origin: nil, shared_id: nil)
    DsFederation::SharedProcedure.create!(procedure_id: procedure.id, partner_instance: @partner, origin_instance: origin,
                                          shared_id: shared_id || "sp_#{SecureRandom.uuid}")
  end

  def event_body(shared, sequence, type: "test.ping", origin: "instance-b.test", payload: {})
    {
      "event_id" => "ev-#{shared.id}-#{sequence}-#{SecureRandom.hex(3)}", "protocol_version" => DsFederation::PROTOCOL_VERSION,
      "shared_procedure_id" => shared.shared_id, "origin_instance" => origin, "sequence" => sequence,
      "type" => type, "payload" => payload,
    }
  end
end
