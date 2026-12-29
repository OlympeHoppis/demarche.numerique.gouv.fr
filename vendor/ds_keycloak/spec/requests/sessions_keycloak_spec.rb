# frozen_string_literal: true

describe "Sessions et invitations Keycloak (0.3.0)", type: :request do
  before { stub_keycloak(sid: "kc-session-1") }

  let(:user) { User.find_by!(email: "agent@exemple.fr") }

  def logout_token(key: signing_jwk, **claims)
    payload = {
      iss: DsKeycloakSpecHelpers::ISSUER, aud: "demarches", iat: Time.current.to_i, exp: 2.minutes.from_now.to_i, jti: SecureRandom.uuid,
      sub: "kc-sub-1", sid: "kc-session-1", events: { "http://schemas.openid.net/event/backchannel-logout" => {} },
    }.merge(claims).compact
    JSON::JWT.new(payload).sign(key, :RS256).to_s
  end

  # Keycloak appelle DN sans les cookies du navigateur.
  def keycloak_closes(token)
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.post("/keycloak/backchannel_logout", params: { logout_token: token })
    session.response.status
  end

  def signed_in?
    get "/profil"
    response.status == 200
  end

  describe "PKCE" do
    it "envoie l'empreinte à l'aller et le secret au retour" do
      query = keycloak_round_trip
      verifier = Rack::Utils.parse_query(@keycloak_token_requests.sole.body).fetch("code_verifier")

      expect(verifier.length).to be_between(43, 128)
      expect(query).to include("code_challenge_method" => "S256",
                               "code_challenge" => Base64.urlsafe_encode64(Digest::SHA256.digest(verifier), padding: false))
    end
  end

  describe "session fermée dans Keycloak" do
    it "ferme la session DN qu'elle avait ouverte, et elle seule" do
      keycloak_round_trip
      other = user.open_user_session!("autre navigateur")
      expect(signed_in?).to be(true)

      expect(keycloak_closes(logout_token)).to eq(200)
      expect(signed_in?).to be(false)
      expect(other.reload).not_to be_unusable
    end

    it "sans sid, ferme toutes les sessions Keycloak de la personne" do
      keycloak_round_trip
      expect(keycloak_closes(logout_token(sid: nil))).to eq(200)
      expect(signed_in?).to be(false)
    end

    it "accepte une session inconnue sans rien fermer" do
      keycloak_round_trip
      expect(keycloak_closes(logout_token(sid: "autre"))).to eq(200)
      expect(signed_in?).to be(true)
    end

    it "refuse un jeton qui ne vient pas du royaume ou n'est pas un jeton de déconnexion" do
      keycloak_round_trip
      stranger = JSON::JWK.new(OpenSSL::PKey::RSA.generate(2048)).tap { it[:kid] = "kc-key-1" }
      unsigned = JSON::JWT.new(JSON::JWT.decode(logout_token, :skip_verification).to_h).to_s
      [
        logout_token(key: stranger), logout_token(iss: "https://ailleurs.test"), logout_token(aud: "autre-client"),
        logout_token(iat: 1.hour.ago.to_i), logout_token(events: nil), logout_token(nonce: "n"), logout_token(sid: nil, sub: nil),
        unsigned, "n'importe quoi", "",
      ].each { |token| expect(keycloak_closes(token)).to eq(400) }
      expect(signed_in?).to be(true)
    end

    it "n'interroge pas Keycloak à chaque jeton signé d'une clé inconnue" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      unknown = JSON::JWK.new(OpenSSL::PKey::RSA.generate(2048)).tap { it[:kid] = "inconnue" }
      3.times { expect(keycloak_closes(logout_token(key: unknown))).to eq(400) }
      expect(WebMock).to have_requested(:get, "#{DsKeycloakSpecHelpers::OIDC}/certs").twice
    end

    it "oublie les sessions finies à la connexion suivante" do
      keycloak_round_trip
      delete "/users/sign_out"
      keycloak_round_trip
      expect(DsKeycloak::Session.where(user_id: user.id).count).to eq(1)
    end
  end

  describe "mode exclusif : activation et invitation" do
    around do |example|
      DsKeycloak.config.exclusive = true
      Rails.application.reload_routes!
      example.run
    ensure
      DsKeycloak.config.exclusive = false
      Rails.application.reload_routes!
    end

    it "le lien d'activation mène à Keycloak et n'ouvre pas de session par mot de passe" do
      instructeur = create(:instructeur, email: "agent@exemple.fr")
      token = instructeur.user.send(:set_reset_password_token)
      expect do
        patch "/users/activate", params: { user: { reset_password_token: token, password: "un mot de passe très solide 2026" } }
      end.not_to change { instructeur.user.reload.encrypted_password }
      expect(response).to redirect_to("/keycloak/login")
      expect(signed_in?).to be(false)

      keycloak_round_trip("/users/activate?token=#{token}")
      expect(signed_in?).to be(true)
    end

    it "l'expert invité passe par Keycloak et arrive sur l'avis" do
      procedure = create(:procedure, :published)
      expert = create(:expert, user: create(:user, email: "agent@exemple.fr"))
      avis = create(:avis, dossier: create(:dossier, :en_construction, procedure:), claimant: create(:instructeur),
                           experts_procedure: create(:experts_procedure, expert:, procedure:))
      path = "/procedures/#{procedure.id}/avis/#{avis.id}/sign_up"

      expect { post path, params: { user: { password: "un mot de passe très solide 2026" } } }.not_to change { expert.user.reload.encrypted_password }
      keycloak_round_trip("#{path}?email=agent@exemple.fr")
      expect(response).to redirect_to("/procedures/#{procedure.id}/avis/#{avis.id}")
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "le lien de confirmation confirme l'adresse sans ouvrir de session" do
      pending = create(:user, :unconfirmed)
      get "/users/confirmation", params: { confirmation_token: pending.confirmation_token }
      expect(pending.reload).to be_confirmed
      expect(signed_in?).to be(false)
    end
  end
end
