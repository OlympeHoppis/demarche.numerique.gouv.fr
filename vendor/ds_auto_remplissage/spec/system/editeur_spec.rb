# frozen_string_literal: true

# Parcours de l'administrateur dans Chromium : l'éditeur enregistre et se rafraîchit avec le JavaScript de DN.
describe "Auto-remplissage dans l'éditeur", js: true do
  let(:procedure) { create(:procedure, public_type_de_champs: [{ type: :text, libelle: "Votre prénom" }]) }

  before do
    stub_catalogue
    Flipper.enable(:auto_remplissage, procedure)
    login_as procedure.administrateurs.first.user, scope: :user
    visit champs_admin_procedure_path(procedure)
  end

  def switch = find("label", exact_text: "Auto-remplissage par serviceAdministratif").click
  def champ = Procedure.find(procedure.id).draft_revision.public_root_type_de_champs.first

  scenario "l'administrateur active l'option, choisit une donnée, puis retire l'option" do
    expect(page).to have_field("Libellé du champ", with: "Votre prénom", exact: true)

    switch
    expect(page).to have_no_field("Libellé du champ", exact: true)
    select "Prénom", from: "Libellé du champ : donnée à reprendre"
    expect(page).to have_text("Complété automatiquement par le service serviceAdministratif")
    expect(champ).to have_attributes(libelle: "Prénom", auto_remplissage_name: "prenom")

    switch
    expect(page).to have_field("Libellé du champ", with: "", exact: true)
    expect(champ.auto_remplissage_enabled?).to be(false)
  end

  scenario "l'administrateur réessaie après une panne" do
    stub_catalogue(status: 503)
    switch
    expect(page).to have_text("la liste des données est indisponible")

    stub_catalogue
    click_on "Réessayer"
    expect(page).to have_select("Libellé du champ : donnée à reprendre", with_options: ["Prénom", "Adresse postale"])
  end
end
