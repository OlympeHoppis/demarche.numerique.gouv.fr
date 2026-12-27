# frozen_string_literal: true

# Cohabitation avec la gem ds_auto_remplissage : l'instance B montre l'option mais ne remplit rien. Un dossier saisi
# sur B arrive donc sur A sans marque « prérempli », et A ne demande aucune donnée pour lui.
describe "Dossier copié de B vers A, sur une démarche auto-remplie", skip: ("AUTO_REMPLISSAGE_ENABLED n'est pas activé" unless DsAutoRemplissage.enabled?) do
  let(:administrateur) { administrateurs.default }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Prénom" }],
           instructeurs: [administrateur.user.instructeur], administrateur:)
  end

  before do
    pair_partner!
    fake_partner
    type_de_champ = procedure.published_revision.public_root_type_de_champs.first
    type_de_champ.update_column(:options, type_de_champ.options.merge("auto_remplissage_enabled" => true, "auto_remplissage_block_id" => "1", "auto_remplissage_name" => "prenom"))
  end

  scenario "la valeur saisie sur B n'est pas présentée comme une donnée du service" do
    replica, shared = create_replica_from_partner!(procedure)
    Flipper.enable(:auto_remplissage, replica)
    # L'option de l'administrateur suit la démarche, son activation non.
    expect(replica.published_revision.public_root_type_de_champs.first.options).to include("auto_remplissage_name" => "prenom")

    template = create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:)
    DsFederation::DsModels.champ_class.where(dossier_id: template.id, private: false).sole.update_column(:value, "Camille")
    send_from_partner(shared, ["dossier.application_submitted", { snapshot: partner_dossier_snapshot(template) }])

    copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
    expect(copy.public_root_champs.first).to have_attributes(value: "Camille", prefilled: be_blank, prefilled_original_value: nil)

    login_as administrateur.user, scope: :user
    visit instructeur_dossier_path(replica, copy)
    expect(page).to have_text("Camille")
    expect(page).to have_no_text("Donnée de")
    expect(page).to have_no_text("référentiel")
  end
end
