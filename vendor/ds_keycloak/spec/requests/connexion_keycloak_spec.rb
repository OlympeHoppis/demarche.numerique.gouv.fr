# frozen_string_literal: true

describe "Connexion Keycloak à la place de FranceConnect et ProConnect", type: :request do
  include Devise::Test::IntegrationHelpers

  before { stub_keycloak }

  describe "pages de connexion" do
    it "affiche un seul bouton Keycloak, sans FranceConnect ni ProConnect" do
      get "/users/sign_in", params: { with_proconnect: true }

      page = Capybara.string(response.body)
      expect(page).to have_link("Se connecter avec Keycloak", count: 1)
      expect(page).to have_no_text("FranceConnect")
      expect(page).to have_no_text("ProConnect")
      # Connexion par mot de passe conservée hors mode exclusif.
      expect(page).to have_field("Adresse électronique")
      expect(page).to have_button("Se connecter")
    end

    it "remplace aussi le bouton de la page d'inscription" do
      get "/users/sign_up"

      page = Capybara.string(response.body)
      expect(page).to have_link("Se connecter avec Keycloak", count: 1)
      expect(page).to have_no_text("FranceConnect")
    end

    it "remplace FranceConnect et ProConnect sur la page « commencer » d'une démarche" do
      get "/commencer/#{procedures.individual.path}"

      page = Capybara.string(response.body)
      expect(page).to have_link("Se connecter avec Keycloak", count: 1, href: "/commencer/#{procedures.individual.path}/france_connect")
      expect(page).to have_no_text("FranceConnect")
      expect(page).to have_no_text("ProConnect")
    end

    it "mène les adresses de FranceConnect et de ProConnect à Keycloak" do
      ["/france_connect", "/france_connect_plus", "/pro_connect", "/pro_connect/login", "/pro_connect/required"].each do |path|
        get path
        expect(response).to redirect_to(a_string_starting_with("#{DsKeycloakSpecHelpers::OIDC}/auth?")), path
      end
    end
  end

  describe "aller-retour avec Keycloak" do
    it "demande les bons paramètres à Keycloak" do
      query = keycloak_round_trip

      expect(query).to include("client_id" => "demarches", "response_type" => "code",
                               "redirect_uri" => "http://www.example.com/keycloak/callback")
      expect(query.fetch("scope").split).to contain_exactly("openid", "email", "profile")
    end

    it "crée le compte à la première connexion et ouvre la session" do
      expect { keycloak_round_trip }.to change { User.where(email: "agent@exemple.fr").count }.by(1)

      expect(response).to redirect_to(root_path)
      user = User.find_by!(email: "agent@exemple.fr")
      expect(user).to be_confirmed
      expect(user.email_verified_at).to be_present
      expect(user.user_sessions.last).to be_via_password
    end

    it "rattache la connexion au compte existant de même adresse" do
      user = create(:user, email: "agent@exemple.fr")

      expect { keycloak_round_trip }.not_to change(User, :count)
      get "/profil"
      expect(response).to have_http_status(:ok)
      expect(user.user_sessions.reload.last).to be_present
    end

    it "revient sur la démarche après un départ depuis « commencer »" do
      procedure = procedures.individual
      keycloak_round_trip("/commencer/#{procedure.path}/france_connect")

      expect(response).to redirect_to("/commencer/#{procedure.path}")
    end

    it "refuse un state qui ne correspond pas" do
      expect { keycloak_round_trip(state: "falsifie") }.not_to change(User, :count)

      expect(response).to redirect_to(new_user_session_path)
      expect(flash[:alert]).to include("a expiré ou n’est pas valide")
      expect(@keycloak_token_requests).to be_empty
    end

    it "refuse une adresse non vérifiée dans Keycloak" do
      stub_keycloak(email_verified: false)

      expect { keycloak_round_trip }.not_to change(User, :count)
      expect(flash[:alert]).to include("n’est pas vérifiée")
    end

    it "refuse un id_token dont le nonce ne correspond pas" do
      get "/keycloak/login"
      state = Rack::Utils.parse_query(URI(response.location).query).fetch("state")
      @keycloak_nonce = "autre-nonce"

      expect { get "/keycloak/callback", params: { code: "kc-code", state: } }.not_to change(User, :count)
      expect(flash[:alert]).to include("momentanément indisponible")
    end

    it "revient sur la page de connexion quand l'usager annule chez Keycloak" do
      get "/keycloak/login"
      get "/keycloak/callback", params: { error: "access_denied" }

      expect(response).to redirect_to(new_user_session_path)
      expect(flash[:alert]).to include("annulée")
    end
  end

  describe "instructeur" do
    let(:instructeur) { create(:instructeur, email: "agent@exemple.fr", bypass_email_login_token: false) }

    before { instructeur }

    it "garde le lien de confirmation par e-mail sans double facteur" do
      keycloak_round_trip
      get "/procedures"

      expect(response).to be_redirect
      expect(URI(response.location).path).to eq("/lien-envoye")
    end

    it "en est dispensé quand Keycloak atteste d'un double facteur" do
      stub_keycloak(acr: "gold")
      keycloak_round_trip
      get "/procedures"

      expect(response).to have_http_status(:ok)
    end
  end

  describe "déconnexion" do
    let(:cache) { ActiveSupport::Cache::MemoryStore.new }

    before { allow(Rails).to receive(:cache).and_return(cache) }

    def id_token_hint = Rack::Utils.parse_query(URI(response.location).query)["id_token_hint"]

    it "accepte un jeton d'identité plus gros qu'un cookie, et le rend à Keycloak (0.2.2)" do
      stub_keycloak(groups: Array.new(150) { "/ministere/direction-#{it}/bureau-des-aides" })
      keycloak_round_trip
      expect(response).to redirect_to("/")
      get "/dossiers"
      expect(response).to have_http_status(:ok)

      delete "/users/sign_out"
      expect(id_token_hint.bytesize).to be > 4096
    end

    it "passe quand même par Keycloak si le jeton n'est plus dans le cache" do
      keycloak_round_trip
      cache.clear
      delete "/users/sign_out"

      expect(response.location).to start_with("#{DsKeycloakSpecHelpers::OIDC}/logout?")
      expect(id_token_hint).to be_nil
    end

    it "ferme aussi la session Keycloak" do
      keycloak_round_trip
      delete "/users/sign_out"

      expect(response).to have_http_status(:see_other)
      logout = URI(response.location)
      expect("#{logout.scheme}://#{logout.host}#{logout.path}").to eq("#{DsKeycloakSpecHelpers::OIDC}/logout")
      expect(Rack::Utils.parse_query(logout.query)).to include("client_id" => "demarches", "post_logout_redirect_uri" => "http://www.example.com/")
      expect(Rack::Utils.parse_query(logout.query)["id_token_hint"]).to be_present
    end

    it "ne touche pas à la déconnexion d'un compte connecté par mot de passe" do
      sign_in(create(:user))
      delete "/users/sign_out"

      expect(response.location).not_to include("sso.test")
    end
  end

  describe "mode exclusif" do
    around do |example|
      DsKeycloak.config.exclusive = true
      Rails.application.reload_routes!
      example.run
    ensure
      DsKeycloak.config.exclusive = false
      Rails.application.reload_routes!
    end

    it "envoie connexion, inscription et mot de passe oublié vers Keycloak" do
      ["/users/sign_in", "/users/sign_up", "/users/password/new"].each do |path|
        get path
        expect(response).to redirect_to(a_string_starting_with("#{DsKeycloakSpecHelpers::OIDC}/auth?")), path
      end
    end

    it "refuse la connexion par mot de passe" do
      user = create(:user, password: "un mot de passe très solide 2026")
      post "/users/sign_in", params: { user: { email: user.email, password: "un mot de passe très solide 2026" } }

      expect(response).to redirect_to("/keycloak/login")
      get "/profil"
      expect(response).not_to have_http_status(:ok)
    end

    it "refuse la création de compte" do
      expect { post "/users", params: { user: { email: "nouveau@exemple.fr", password: "un mot de passe très solide 2026" } } }
        .not_to change(User, :count)
      expect(response).to redirect_to("/keycloak/login")
    end

    it "n'affiche pas, une fois connecté, l'alerte « vous devez vous connecter » d'une page visitée déconnecté" do
      get "/profil"
      expect(response).to redirect_to(new_user_session_path)
      get "/users/sign_in"
      expect(response).to redirect_to(a_string_starting_with("#{DsKeycloakSpecHelpers::OIDC}/auth?"))
      @keycloak_nonce = Rack::Utils.parse_query(URI(response.location).query).fetch("nonce")
      get "/keycloak/callback", params: { code: "kc-code", state: Rack::Utils.parse_query(URI(response.location).query).fetch("state") }

      expect(response).to redirect_to("/profil")
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(I18n.t("devise.failure.unauthenticated"))
    end

    it "affiche l'erreur sans boucler vers Keycloak" do
      get "/keycloak/login"
      get "/keycloak/callback", params: { error: "access_denied" }

      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to include("Réessayer avec Keycloak")
    end
  end
end
