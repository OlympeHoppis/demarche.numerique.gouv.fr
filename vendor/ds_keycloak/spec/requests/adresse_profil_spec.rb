# frozen_string_literal: true

# Adresse e-mail gérée par Keycloak : pas de changement depuis le profil DN.
describe "Changement d'adresse depuis le profil DN" do
  let(:usager) { users.usager }

  before { login_as usager, scope: :user }

  it "est refusé, avec une explication sur le profil" do
    patch "/update_email", params: { user: { email: "nouvelle-adresse@exemple.fr" } }

    expect(response).to redirect_to("/profil")
    follow_redirect!
    expect(response.body).to include("gérée par votre fournisseur de connexion")
    expect(usager.reload).to have_attributes(email: "usager@exemple.fr", unconfirmed_email: nil)
  end

  it "est refusé aussi pour une fusion de comptes et pour un appel JSON" do
    post "/accept_merge"
    expect(response).to redirect_to("/profil")

    patch "/update_email", as: :json
    expect(response).to have_http_status(:forbidden)
  end

  it "laisse le reste du profil accessible" do
    get "/profil"
    expect(response).to have_http_status(:ok)
  end

  describe "réglage" do
    around do |example|
      saved = ENV.to_h.slice("KEYCLOAK_PROFILE_EMAIL_CHANGE", "DS_FEDERATION_PROFILE_EMAIL_CHANGE")
      example.run
    ensure
      %w[KEYCLOAK_PROFILE_EMAIL_CHANGE DS_FEDERATION_PROFILE_EMAIL_CHANGE].each { ENV[it] = saved[it] }
    end

    it "bloque par défaut, et lit encore l'ancien nom venu de ds_federation" do
      expect(DsKeycloak::Configuration.new.profile_email_change).to eq("blocked")
      ENV["DS_FEDERATION_PROFILE_EMAIL_CHANGE"] = "allowed"
      expect(DsKeycloak::Configuration.new.profile_email_change).to eq("allowed")
      ENV["KEYCLOAK_PROFILE_EMAIL_CHANGE"] = "blocked"
      expect(DsKeycloak::Configuration.new.profile_email_change).to eq("blocked")
    end
  end
end
