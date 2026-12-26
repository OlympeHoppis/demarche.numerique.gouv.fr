# frozen_string_literal: true

# Éditeur de formulaire joué dans Chromium : la liste des types de champ est un composant React.
describe "Éditeur de formulaire hors ligne dans un navigateur", js: true do
  let(:procedure) { create(:procedure, administrateur: administrateurs.default) }

  before { login_as administrateurs.default.user, scope: :user }

  def search_type_de_champ(libelle)
    find_by_id(find("label", exact_text: "Type de champ", match: :first)["for"]).click
    find(".select-popover").find("input").set(libelle)
  end

  scenario "l'administrateur ajoute un champ sans pouvoir choisir la Carte, sauf si un super-admin la rend à sa démarche" do
    visit champs_admin_procedure_path(procedure)
    add_champ
    fill_in "Libellé du champ", with: "Plan du terrain"
    expect(page).to have_content("Formulaire enregistré")

    search_type_de_champ("Pièce")
    expect(page).to have_css("[role='option']", exact_text: "Pièce à joindre")
    find(".select-popover").find("input").set("Carte")
    expect(page).to have_no_css("[role='option']", exact_text: "Carte")

    Flipper.enable(:ds_offline_carte, procedure)
    visit champs_admin_procedure_path(procedure)
    select_type_de_champ("Carte")
    wait_until { procedure.draft_revision.reload.public_root_type_de_champs.first.carte? }
  end
end
