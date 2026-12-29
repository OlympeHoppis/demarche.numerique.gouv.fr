# frozen_string_literal: true

# Types de champ retirés de l'éditeur même sur une instance reliée à Internet (DS_OFFLINE_ENABLED absent).
describe "Types de champ retirés sur une instance reliée à Internet" do
  def configuration(env = {}) = DsOffline::Configuration.new(env)

  it "sont FranceConnect, RNA, RNF, annuaire de l'éducation et EPCI par défaut" do
    expect(configuration.types_de_champ_a_masquer).to eq(%w[france_connect rna rnf annuaire_education epci])
  end

  it "s'ajoutent à ceux de l'instance hors ligne" do
    expect(configuration("DS_OFFLINE_ENABLED" => "true").types_de_champ_a_masquer).to include("carte", "siret", "epci")
  end

  it "se règlent, et l'ancien nom venu de ds_federation est encore lu" do
    expect(configuration("DS_FEDERATION_HIDDEN_TYPE_CHAMPS" => "").types_de_champ_a_masquer).to eq([])
    expect(configuration("DS_FEDERATION_HIDDEN_TYPE_CHAMPS" => "iban").types_de_champ_a_masquer).to eq(["iban"])
    expect(configuration("DS_FEDERATION_HIDDEN_TYPE_CHAMPS" => "iban", "DS_OFFLINE_TYPES_DE_CHAMP_RETIRES" => "epci").types_de_champ_a_masquer).to eq(["epci"])
  end

  it "une catégorie retire tous ses types ; les autres accroches ne sont pas posées" do
    allow(DsOffline).to receive_messages(config: configuration, enabled?: false)
    masques = []
    taches = []
    allow(DsOffline::Hooks).to receive(:prepend_once) { |target, mod| (mod == DsOffline::Hooks::TypeDeChampMasque ? masques : taches) << target }

    DsOffline::Hooks.install!

    france_connect = TypeDeChamp.type_champs.keys.map { TypeDeChamp.find_sti_class(it) }.filter { it.category == TypeDeChamp::FRANCE_CONNECT }
    expect(france_connect).not_to be_empty
    expect(masques).to include(*france_connect.map(&:singleton_class), TypesDeChamp::EpciTypeDeChamp.singleton_class)
    expect(masques).not_to include(TypesDeChamp::CarteTypeDeChamp.singleton_class)
    expect(taches).to eq([])
  end
end
