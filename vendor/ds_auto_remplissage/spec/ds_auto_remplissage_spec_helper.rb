# frozen_string_literal: true

# Table de la gem : absente du schéma de DN (db/schema.rb), créée ici dans la base de test si besoin.
# Une migration déjà passée (table déjà là) est annulée en bloc par sa transaction.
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

# Faux service : la liste des données, telle que décrite par le contrat de GET /api/public/administres/bloc-donnees.
module DsAutoRemplissageSpecHelpers
  CATALOGUE_URL = "https://api.exemple.test/api/public/administres/bloc-donnees"
  CATALOGUE = [
    {
      blockId: "1", displayName: "État civil",
      dataList: [
        { name: "prenom", label: "Prénom", type: "TEXT", values: [{ source: "RH", order: 1 }] },
        { name: "nom", label: "Nom de naissance", type: "TEXT", values: [{ source: "RH", order: 1 }] },
        { name: "naissance", label: "Date de naissance", type: "DATE", values: [{ source: "RH", order: 1 }] },
      ],
    },
    { blockId: "2", displayName: "Coordonnées", dataList: [{ name: "adresse", label: "Adresse postale", type: "TEXT", values: [] }] },
  ].freeze

  def stub_catalogue(status: 200)
    stub_request(:get, CATALOGUE_URL).to_return(status:, body: status == 200 ? CATALOGUE.to_json : "")
  end

  API_URL = "https://api.exemple.test/api/public/administres"
  ANNUAIRE_URL = "https://annuaire.exemple.test/soap"

  # Annuaire, compte et blocs d'un usager. values : { "1" => { "prenom" => "Jean" } }
  def stub_user_data(values, uid: "jean.dupont", account: { status: 200, body: { touaStatus: "ACCEPTED" }.to_json })
    data = CGI.escapeHTML("<data><userdata><uid>#{uid}</uid></userdata></data>")
    status = "<demandeRecue>true</demandeRecue><demandeRealisee>true</demandeRealisee><codeErreur>0</codeErreur>"
    stub_request(:post, ANNUAIRE_URL).to_return(body: "<e><response>#{status}<xml>#{data}</xml></response></e>")
    stub_request(:get, "#{API_URL}/#{uid}").to_return(account)
    values.each do |block_id, names|
      list = names.map { |name, value| { name:, type: "TEXT", values: [{ order: 2, value: "secours" }, { order: 1, value:, error: true }] } }
      stub_request(:get, "#{API_URL}/#{uid}/bloc-donnees/#{block_id}").to_return(body: { blockId: block_id, dataList: list }.to_json)
    end
  end

  def source(block_id, name) = DsAutoRemplissage::Catalogue.value_for(block_id, name)
end

RSpec.configure do |config|
  config.include DsAutoRemplissageSpecHelpers
  config.before { DsAutoRemplissage::Catalogue.refresh! }
end
