# frozen_string_literal: true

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

  def source(block_id, name) = DsAutoRemplissage::Catalogue.value_for(block_id, name)
end

RSpec.configure do |config|
  config.include DsAutoRemplissageSpecHelpers
  config.before { DsAutoRemplissage::Catalogue.refresh! }
end
