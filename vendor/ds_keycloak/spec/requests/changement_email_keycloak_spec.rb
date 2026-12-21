# frozen_string_literal: true

describe "Changement d'adresse électronique dans Keycloak", type: :request do
  let!(:user) { create(:user, email: "agent@exemple.fr") }

  def connect_as(email:, sub: "kc-sub-1")
    stub_keycloak(email:, sub:)
    keycloak_round_trip
  end

  it "rattache un compte existant à son identifiant Keycloak à la première connexion" do
    expect { connect_as(email: "agent@exemple.fr") }.not_to change(User, :count)

    expect(response).to redirect_to(root_path)
    expect(DsKeycloak::Identity.find_by!(sub: "kc-sub-1").user).to eq(user)
  end

  it "garde le même compte et met à jour son adresse quand elle change dans Keycloak" do
    dossier = create(:dossier, user:)
    connect_as(email: "agent@exemple.fr")
    delete destroy_user_session_path

    expect { connect_as(email: "Nouvelle.Adresse@exemple.fr") }.not_to change(User, :count)

    expect(response).to redirect_to(root_path)
    user.reload
    expect(user.email).to eq("nouvelle.adresse@exemple.fr")
    expect(user.unconfirmed_email).to be_nil
    expect(user.dossiers).to contain_exactly(dossier)
    expect(user.user_sessions.last).to be_present
  end

  it "refuse la connexion si la nouvelle adresse appartient à un autre compte, sans fusion" do
    connect_as(email: "agent@exemple.fr")
    delete destroy_user_session_path
    other = create(:user, email: "autre@exemple.fr")

    expect { connect_as(email: "autre@exemple.fr") }.not_to change(User, :count)

    expect(response).to redirect_to(new_user_session_path)
    expect(flash[:alert]).to include("déjà utilisée par un autre compte")
    expect(user.reload.email).to eq("agent@exemple.fr")
    expect(other.reload.email).to eq("autre@exemple.fr")
  end

  it "ne connecte pas un autre compte Keycloak qui reprend l'ancienne adresse d'un compte déjà rattaché" do
    connect_as(email: "agent@exemple.fr", sub: "kc-sub-1")
    delete destroy_user_session_path

    connect_as(email: "agent@exemple.fr", sub: "kc-sub-2")

    expect(response).to redirect_to(new_user_session_path)
    expect(flash[:alert]).to include("déjà utilisée par un autre compte")
    expect(DsKeycloak::Identity.where(sub: "kc-sub-2")).to be_empty
  end

  it "refait le lien quand le compte DN rattaché a été supprimé" do
    connect_as(email: "agent@exemple.fr")
    delete destroy_user_session_path
    User.find_by!(email: "agent@exemple.fr").destroy!

    expect { connect_as(email: "agent@exemple.fr") }.to change(User, :count).by(1)

    expect(DsKeycloak::Identity.find_by!(sub: "kc-sub-1").user.email).to eq("agent@exemple.fr")
  end
end
