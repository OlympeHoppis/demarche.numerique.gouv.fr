# frozen_string_literal: true

describe Users::DossiersController, type: :controller do
  render_views

  let(:procedure) do
    create(:procedure, :published, :for_individual, public_type_de_champs: [
      { type: :text, libelle: "Prénom" }, { type: :textarea, libelle: "Adresse postale" }, { type: :text, libelle: "Libre" },
    ])
  end
  let(:user) { create(:user) }
  let(:dossier) { create(:dossier, :with_individual, procedure:, user:) }
  let(:banner) { "Vos informations n’ont pas pu être reprises automatiquement." }

  before do
    configure(0, "1", "prenom")
    configure(1, "2", "adresse")
    Flipper.enable(:auto_remplissage, procedure)
    allow(DsAutoRemplissage.config).to receive(:keycloak_required).and_return(false)
    sign_in(user)
  end

  def configure(index, block_id, name)
    type_de_champ = procedure.published_revision.public_root_type_de_champs[index]
    type_de_champ.update_column(:options, type_de_champ.options.merge("auto_remplissage_enabled" => true, "auto_remplissage_block_id" => block_id, "auto_remplissage_name" => name))
  end

  def open_brouillon = get(:brouillon, params: { id: dossier.id })
  def champs = Dossier.find(dossier.id).public_root_champs
  def values = champs.map(&:value)

  it "remplit les champs vides une seule fois, avec le message et la restitution de DN" do
    stub_user_data({ "1" => { "prenom" => "Jean" }, "2" => { "adresse" => "1 rue de la Paix" } })

    open_brouillon
    expect(values).to eq(["Jean", "1 rue de la Paix", nil])
    expect(champs.first).to have_attributes(prefilled: true, prefilled_original_value: { "value" => "Jean" })
    expect(response.body).to include("Jean", "Donnée remplie automatiquement.")
    expect(response.body).not_to include(banner)

    Dossier.find(dossier.id).then { it.champ_for_update(it.revision.public_root_type_de_champs.first, updated_by: user.email).update!(value: "") }
    open_brouillon
    expect(values.first).to be_blank
    expect(a_request(:post, DsAutoRemplissageSpecHelpers::ANNUAIRE_URL)).to have_been_made.once
  end

  it "ne remplace pas une saisie, et ne demande que les blocs utiles" do
    stub_user_data({ "2" => { "adresse" => "1 rue de la Paix" } })
    dossier.champ_for_update(dossier.revision.public_root_type_de_champs.first, updated_by: user.email).update!(value: "Paul")

    open_brouillon
    expect(values).to eq(["Paul", "1 rue de la Paix", nil])
    expect(champs.first.prefilled).to be_falsey
  end

  it "affiche le formulaire vide et un bandeau si une étape échoue, sans nouvel essai" do
    stub_user_data({ "1" => { "prenom" => "Jean" } })
    stub_request(:get, "#{DsAutoRemplissageSpecHelpers::API_URL}/jean.dupont/bloc-donnees/2").to_return(status: 500)
    expect(Sentry).to receive(:capture_message)
      .with("Auto-remplissage : données de l'usager indisponibles", extra: { error: "api.exemple.test a répondu 500", status: 500 }).once

    # En arrivant de l'étape d'identité, DN affiche déjà un message : le bandeau ne doit pas s'effacer devant lui.
    get(:brouillon, params: { id: dossier.id }, flash: { notice: "Identité enregistrée" })
    expect(response).to have_http_status(:ok)
    expect(values).to all(be_blank)
    expect(response.body).to include("Identité enregistrée", banner)
    expect(response.body).not_to include("Donnée remplie automatiquement.")

    open_brouillon
    expect(response.body).not_to include(banner)
  end

  it "propose de créer un compte s'il n'existe pas ou si les conditions ne sont pas acceptées, sans alerter Sentry" do
    expect(Sentry).not_to receive(:capture_message)
    [{ status: 404 }, { status: 200, body: { touaStatus: "PENDING" }.to_json }].each do |account|
      stub_user_data({}, account:)
      other = create(:dossier, :with_individual, procedure:, user:)
      get(:brouillon, params: { id: other.id })
      expect(response).to redirect_to("/dossiers/#{other.id}/auto-remplissage")
    end
  end

  it "affiche une information, sans page « pas de compte », pour un usager absent de l'annuaire" do
    stub_request(:post, DsAutoRemplissageSpecHelpers::ANNUAIRE_URL).to_return(status: 404)

    open_brouillon
    expect(response.body).to include(banner)
  end

  # Sans requête simulée, le moindre appel ferait échouer WebMock : le bandeau s'afficherait.
  context "sans aucun appel ni bandeau" do
    after do
      open_brouillon
      expect(response).to have_http_status(:ok)
      expect(values).to all(be_blank)
      expect(response.body).not_to include(banner)
      expect(a_request(:any, /exemple\.test/)).not_to have_been_made
    end

    it("pour un invité") { create(:invite, dossier:, user: create(:user)).then { sign_in(it.user) } }
    it "pour un dossier déposé pour un tiers" do
      dossier.update_columns(for_tiers: true, mandataire_first_name: "A", mandataire_last_name: "B")
      dossier.individual.update_columns(notification_method: "no_notification")
    end
    it("si la démarche est désactivée") { Flipper.disable(:auto_remplissage, procedure) }
    it("sans URL d'API (instance B)") { allow(DsAutoRemplissage.config).to receive(:api_url).and_return(nil) }
  end
end
