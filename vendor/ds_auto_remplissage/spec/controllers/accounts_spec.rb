# frozen_string_literal: true

# Page « pas de compte », jouée avec de vraies requêtes : brouillon, page, puis retour au brouillon.
describe "Page « pas de compte »", type: :request do
  let(:procedure) { create(:procedure, :published, :for_individual, public_type_de_champs: [{ type: :text, libelle: "Prénom" }]) }
  let(:user) { create(:user) }
  let(:dossier) { create(:dossier, :with_individual, procedure:, user:) }
  let(:page_path) { "/dossiers/#{dossier.id}/auto-remplissage" }
  let(:banner) { "Vos informations n’ont pas pu être reprises automatiquement." }

  before do
    type_de_champ = procedure.published_revision.public_root_type_de_champs.first
    type_de_champ.update_column(:options, type_de_champ.options.merge("auto_remplissage_enabled" => true, "auto_remplissage_block_id" => "1", "auto_remplissage_name" => "prenom"))
    Flipper.enable(:auto_remplissage, procedure)
    allow(DsAutoRemplissage.config).to receive(:keycloak_required).and_return(false)
    stub_user_data({ "1" => { "prenom" => "Jean" } }, account: { status: 404 })
    login_as(user, scope: :user)
    get "/dossiers/#{dossier.id}/brouillon"
  end

  def value = Dossier.find(dossier.id).public_root_champs.first.value
  def account_calls = a_request(:get, "#{DsAutoRemplissageSpecHelpers::API_URL}/jean.dupont")

  it "revient tant que l'usager n'a pas choisi, sans rappeler le service" do
    follow_redirect!
    expect(response.body).to include("Créez votre compte sur serviceAdministratif", "https://service-administratif.gouv.fr", "Continuer sans auto-remplissage")

    get "/dossiers/#{dossier.id}/brouillon"
    expect(response).to redirect_to(page_path)
    expect(account_calls).to have_been_made.once
  end

  it "remplit le formulaire avec « Continuer » une fois le compte créé" do
    stub_user_data({ "1" => { "prenom" => "Jean" } })
    post "#{page_path}/continuer"
    follow_redirect!

    expect(value).to eq("Jean")
    expect(response.body).to include("Donnée remplie automatiquement.")
    expect(response.body).not_to include(banner)
  end

  it "ouvre le formulaire vide, avec l'information, si le compte manque toujours" do
    post "#{page_path}/continuer"
    follow_redirect!
    expect(response.body).to include(banner)

    get "/dossiers/#{dossier.id}/brouillon"
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(banner)
    expect(value).to be_blank
  end

  it "retient « Continuer sans auto-remplissage »" do
    post "#{page_path}/ignorer"
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(banner)

    get page_path
    expect(response).to redirect_to("/dossiers/#{dossier.id}/brouillon")
    expect(account_calls).to have_been_made.once
  end

  it "est fermée à un invité et à tout autre usager" do
    invited = create(:invite, dossier:, user: create(:user)).user
    [invited, create(:user)].each do |other|
      [-> { get page_path }, -> { post "#{page_path}/continuer" }, -> { post "#{page_path}/ignorer" }].each do |request|
        # Une réponse 404 ne garde pas la session : connexion à refaire à chaque requête.
        login_as(other, scope: :user)
        request.call
        expect(response).to have_http_status(:not_found)
      end
    end
    expect(account_calls).to have_been_made.once
  end
end
