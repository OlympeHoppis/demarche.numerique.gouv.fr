# frozen_string_literal: true

# Parcours complets de personnes connectées par Keycloak : dépôt d'un dossier, espaces selon le rôle, déconnexion.
describe "Parcours d'une personne connectée par Keycloak", type: :request do
  let(:procedure) do
    create(:procedure, :published, :with_service, :for_individual, public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }])
  end

  it "un nouvel usager part de la démarche, se connecte et dépose son dossier" do
    stub_keycloak(email: "nouvel-usager@exemple.fr")
    keycloak_round_trip("/commencer/#{procedure.path}/france_connect")
    expect(response).to redirect_to("/commencer/#{procedure.path}")
    follow_redirect!
    expect(Capybara.string(response.body)).to have_link("Commencer un dossier")

    get new_dossier_path(procedure_id: procedure.id)
    dossier = User.find_by!(email: "nouvel-usager@exemple.fr").dossiers.sole
    expect(response).to redirect_to(identite_dossier_path(dossier))

    patch update_identite_dossier_path(dossier), params: {
      dossier: { for_tiers: "false", individual_attributes: { gender: "Mme", prenom: "Camille", nom: "Agent" } },
    }
    expect(response).to redirect_to(brouillon_dossier_path(dossier))

    get brouillon_dossier_path(dossier)
    field = Capybara.string(response.body).find_field("Nom de l'association")
    patch brouillon_dossier_path(dossier, format: :turbo_stream), params: { field[:name] => "Les amis du quartier" }
    post brouillon_dossier_path(dossier)

    expect(dossier.reload).to be_en_construction
    expect(dossier.individual).to have_attributes(prenom: "Camille", nom: "Agent")
    expect(dossier.public_flat_champs.map(&:to_s)).to include("Les amis du quartier")
  end

  it "l'administrateur arrive dans son espace, avec ses démarches" do
    administrateur = administrateurs.default
    stub_keycloak(email: administrateur.email, acr: "gold")
    keycloak_round_trip

    get admin_procedures_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(CGI.escapeHTML(administrateur.procedures.publiees.first.libelle))
  end

  it "l'expert invité retrouve ses avis" do
    expert = create(:expert)
    create(:avis, experts_procedure: create(:experts_procedure, expert:, procedure:), claimant: instructeurs.default,
                  dossier: create(:dossier, :en_construction, :with_individual, procedure:))
    stub_keycloak(email: expert.email)
    keycloak_round_trip

    get expert_all_avis_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(CGI.escapeHTML(procedure.libelle))
  end

  it "un simple usager n'entre ni dans l'espace administrateur ni dans l'espace instructeur" do
    stub_keycloak(email: "simple-usager@exemple.fr", acr: "gold")
    keycloak_round_trip

    [admin_procedures_path, instructeur_procedures_path].each do |path|
      get path
      expect(response).to be_redirect, path
    end
  end

  it "après la déconnexion, une page protégée redemande la connexion" do
    stub_keycloak
    keycloak_round_trip
    get dossiers_path
    expect(response).to have_http_status(:ok)

    delete destroy_user_session_path
    get dossiers_path
    expect(response).to redirect_to(new_user_session_path)
  end
end
