# frozen_string_literal: true

describe "Prénom et nom Keycloak à l'étape d'identité du dossier", type: :request do
  before do
    stub_keycloak
    keycloak_round_trip
  end

  let(:dossier) do
    get new_dossier_path(procedure_id: procedures.individual.id)
    expect(response).to redirect_to(%r{/dossiers/\d+/identite})
    Dossier.find(response.location[%r{/dossiers/(\d+)/}, 1])
  end

  # Choix « pour moi » / « pour un tiers » : DN affiche alors le formulaire d'identité.
  def choose(for_tiers:)
    get identite_dossier_path(dossier, format: :turbo_stream), params: { dossier: { for_tiers: for_tiers.to_s } }
    # Le formulaire arrive dans le <template> d'un turbo-stream, que Capybara tient pour invisible.
    Capybara.string(response.body.gsub(%r{</?template>}, ""))
  end

  it "propose le prénom et le nom de Keycloak, modifiables" do
    page = choose(for_tiers: false)

    expect(page).to have_field("dossier[individual_attributes][prenom]", with: "Camille", disabled: false)
    expect(page).to have_field("dossier[individual_attributes][nom]", with: "Agent", disabled: false)

    # Formulaire réaffiché (rechargement de la page) : toujours prérempli.
    get identite_dossier_path(dossier)
    expect(Capybara.string(response.body)).to have_field("dossier[individual_attributes][prenom]", with: "Camille")
  end

  it "les propose au mandataire sur un dossier pour un tiers, pas au bénéficiaire" do
    page = choose(for_tiers: true)

    expect(page).to have_field("dossier[mandataire_first_name]", with: "Camille")
    expect(page).to have_field("dossier[mandataire_last_name]", with: "Agent")
    expect(page).to have_field("dossier[individual_attributes][prenom]")
    expect(page).to have_no_field("dossier[individual_attributes][prenom]", with: "Camille")
  end

  it "garde ce que l'usager a déjà saisi" do
    dossier.individual.update_columns(prenom: "Dominique", nom: "Martin")

    page = choose(for_tiers: false)

    expect(page).to have_field("dossier[individual_attributes][prenom]", with: "Dominique")
    expect(page).to have_field("dossier[individual_attributes][nom]", with: "Martin")
  end
end
