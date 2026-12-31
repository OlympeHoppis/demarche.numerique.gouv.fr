# frozen_string_literal: true

describe DsAutoRemplissage::UserData do
  let(:user) { users.usager }

  it "exige un courriel vérifié par Keycloak" do
    allow(DsKeycloak).to receive(:enabled?).and_return(true)
    allow(DsKeycloak::Identity).to receive_messages(table_exists?: true, exists?: true)
    expect(described_class.mail_of(user)).to eq(user.email)

    allow(DsKeycloak.config).to receive(:require_verified_email).and_return(false)
    expect(described_class.mail_of(user)).to be_nil

    allow(DsKeycloak.config).to receive(:require_verified_email).and_return(true)
    allow(DsKeycloak::Identity).to receive(:exists?).and_return(false)
    expect(described_class.mail_of(user)).to be_nil
    expect { described_class.fetch(user, ["1"]) }.to raise_error(DsAutoRemplissage::NotConcerned)
  end

  it "garde l'UID en cache, par courriel" do
    allow(DsAutoRemplissage.config).to receive(:keycloak_required).and_return(false)
    allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    allow(DsAutoRemplissage::Annuaire).to receive(:uid).and_return("premier", "second")

    expect(Array.new(2) { described_class.uid_of(user) }).to eq(%w[premier premier])
    user.email = "autre@exemple.fr"
    expect(described_class.uid_of(user)).to eq("second")
  end

  it "échappe les identifiants dans l'adresse" do
    request = stub_request(:get, "#{DsAutoRemplissageSpecHelpers::API_URL}/a%2F..%2Fb/bloc-donnees/1%3Fx").to_return(body: "{}")
    DsAutoRemplissage::Api.data_block("a/../b", "1?x")
    expect(request).to have_been_requested
  end

  it "respecte un délai global, même si chaque appel est assez rapide" do
    allow(DsAutoRemplissage.config).to receive(:keycloak_required).and_return(false)
    stub_user_data({ "1" => { "prenom" => "Jean" } })
    allow(DsAutoRemplissage::Annuaire).to receive(:uid) { sleep(0.1) && "jean.dupont" }
    started = DsAutoRemplissage::Http.now

    expect { DsAutoRemplissage::Http.until(started + 0.05) { described_class.fetch(user, ["1"]) } }
      .to raise_error(DsAutoRemplissage::Failure, /délai global/)
    expect(DsAutoRemplissage::Http.deadline).to be_nil
  end
end
