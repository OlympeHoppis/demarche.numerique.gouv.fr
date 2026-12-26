# frozen_string_literal: true

# Ce que voient l'administrateur et l'instructeur sur une instance sans accès à Internet.
describe "Interface d'une instance hors ligne" do
  let(:administrateur) { administrateurs.default }

  before { login_as administrateur.user, scope: :user }

  # Types de champ proposés par les listes de l'éditeur (composant React de DN).
  def proposed_types = page.html.scan(/&quot;value&quot;:&quot;(\w+)&quot;/).flatten.uniq

  scenario "l'éditeur du formulaire ne propose que les types de champ utilisables hors ligne" do
    brouillon = create(:procedure, :with_type_de_champ, administrateur:)

    visit champs_admin_procedure_path(brouillon)

    expect(proposed_types).to include("text", "piece_justificative", "address")
    expect(proposed_types).not_to include("carte", "siret", "rna", "rnf", "annuaire_education")
  end

  scenario "un champ Carte posé avant reste dans le formulaire, avec son type" do
    procedure = create(:procedure, administrateur:, public_type_de_champs: [{ type: :carte, libelle: "Plan du terrain" }])

    visit champs_admin_procedure_path(procedure)

    expect(page).to have_field(with: "Plan du terrain")
    expect(proposed_types).to include("carte")
  end

  scenario "les pages de l'administrateur et de l'instructeur ne chargent pas le menu « La Suite »" do
    [admin_procedures_path, instructeur_procedures_path].each do |path|
      visit path
      expect(page).to have_current_path(path, ignore_query: true)
      expect(page).to have_css("header")
      expect(page.html).not_to include("static.suite.anct.gouv.fr", "lasuite.numerique.gouv.fr"), path
      expect(page).to have_no_css("[id^='lasuite-gaufre']")
    end
  end
end
