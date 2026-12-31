# frozen_string_literal: true

# Cohabitation avec la gem ds_auto_remplissage : l'instance B montre l'option mais ne remplit rien. Un dossier saisi
# sur B arrive donc sur A sans marque « prérempli ». Un dossier rempli sur A garde sa valeur d'origine quand il revient
# de B, qui ne la reçoit jamais.
describe "Dossier copié entre A et B, sur une démarche auto-remplie", skip: ("AUTO_REMPLISSAGE_ENABLED n'est pas activé" unless DsAutoRemplissage.enabled?) do
  let(:administrateur) { administrateurs.default }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Prénom" }],
           instructeurs: [administrateur.user.instructeur], administrateur:)
  end

  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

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

  scenario "un dossier rempli sur A et modifié sur B garde sur A sa valeur d'origine, jamais envoyée à B" do
    DsFederation::Sharing.share!(procedure, partner)
    shared = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)
    dossier = create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:)
    dossier.champ_data.sole.update!(value: "Jean", prefilled: true, prefilled_original_value: { "value" => "Jean" }, data: { "auto_remplissage" => "done" })
    DsFederation::Publisher.dossier_changed(dossier, "application_submitted")
    deliver_to_partner(procedure)
    received_by_b = fake_partner.last_dossier_snapshot
    expect(received_by_b["champs"].sole).not_to have_key("prefilled_original_value")

    # Seul l'état change sur B : la valeur est toujours celle du service.
    in_progress = from_b(received_by_b, "B-1", "state" => "en_instruction")
    expect(send_from_partner(shared, ["dossier.application_in_progress", { snapshot: in_progress }])).to eq(["accepted"])
    # Après les requêtes de B, qui passent par la même application.
    login_as administrateur.user, scope: :user
    visit instructeur_dossier_path(procedure, dossier)
    expect(dossier.reload).to be_en_instruction
    expect(page).to have_text("Donnée de serviceAdministratif, non modifiée")

    # La valeur change sur B.
    modified = from_b(in_progress, "B-2", "motivation" => nil)
    modified["champs"].sole["value"] = "Paul"
    expect(send_from_partner(shared, ["dossier.application_updated", { snapshot: modified }])).to eq(["accepted"])
    expect(dossier.reload.champ_data.sole).to have_attributes(value: "Paul", prefilled_original_value: { "value" => "Jean" })
    login_as administrateur.user, scope: :user
    visit instructeur_dossier_path(procedure, dossier)
    expect(page).to have_text("Donnée de serviceAdministratif modifiée par l’usager")

    # Champ que B ne présente plus comme prérempli : rien n'est rétabli.
    cleared = from_b(modified, "B-3", "motivation" => nil)
    cleared["champs"].sole["prefilled"] = nil
    send_from_partner(shared, ["dossier.application_updated", { snapshot: cleared }])
    expect(dossier.reload.champ_data.sole.prefilled_original_value).to be_nil
  end

  # Image que B renvoie, faite à partir de la dernière reçue.
  def from_b(snapshot, state_id, attributes)
    snapshot.deep_dup.merge("state_id" => state_id, "base_state_id" => snapshot["state_id"], "attributes" => snapshot["attributes"].merge(attributes))
  end
end
