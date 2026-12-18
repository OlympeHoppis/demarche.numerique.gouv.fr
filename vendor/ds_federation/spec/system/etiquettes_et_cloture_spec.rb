# frozen_string_literal: true

# Étiquettes des dossiers (rapprochées par leur nom) et état de publication d'une démarche partagée
# (clôture, réouverture, décidées par l'instance d'origine seulement).
describe "Étiquettes et clôture d'une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, :with_labels, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
  end

  # Le formulaire des étiquettes s'envoie seul en JavaScript (autosubmit) : sans navigateur, on l'envoie nous-mêmes.
  def toggle_label(name)
    click_on "Ajouter un label"
    check name, allow_label_click: true
    form = find("form[action*='dossier_labels']")
    page.driver.submit(:post, form[:action], Capybara::RackTest::Form.new(page.driver, form.native).params(nil))
  end

  scenario "démarche partagée depuis A : l'étiquette posée par l'instructeur part vers B" do
    DsFederation::Sharing.share!(procedure, partner)
    dossier = create(:dossier, :en_construction, :with_individual, procedure:)
    login_as instructeur.user, scope: :user

    visit instructeur_dossier_path(procedure, dossier)
    toggle_label("À relancer")
    expect(dossier.reload.labels.map(&:name)).to eq(["À relancer"])

    deliver_to_partner(procedure)
    expect(fake_partner.last_dossier_snapshot["labels"]).to eq(["À relancer"])
  end

  scenario "démarche partagée depuis B : l'étiquette posée sur B apparaît sur le dossier de A" do
    replica, shared = create_replica_from_partner!(procedure)
    expect(replica.labels.map(&:name)).to match_array(procedure.labels.map(&:name))
    template = create(:dossier, :en_construction, :with_individual, procedure:)
    snapshot = partner_dossier_snapshot(template).merge("labels" => ["Complet"])
    expect(send_from_partner(shared, ["dossier.labels_updated", { snapshot: }])).to eq(["accepted"])

    copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
    expect(copy.labels.map(&:name)).to eq(["Complet"])
    login_as instructeur.user, scope: :user
    visit instructeur_dossier_path(replica, copy)
    expect(page).to have_css(".fr-tag", text: "Complet")
  end

  scenario "démarche partagée depuis A : la clôture faite par l'administrateur part vers B, avec son motif" do
    DsFederation::Sharing.share!(procedure, partner)
    login_as administrateur.user, scope: :user

    visit admin_procedure_close_path(procedure)
    select "Autre"
    fill_in "Message d’information remplaçant la démarche", with: "La démarche est remplacée par un formulaire papier."
    within("form[action='#{admin_procedure_archive_path(procedure)}']") { click_on "Clore la démarche" }
    expect(page).to have_text(/cette démarche est close/i)

    deliver_to_partner(procedure)
    closed = fake_partner.events.find { it["type"] == "procedure.closed" }
    expect(closed["payload"]).to include("aasm_state" => "close", "closing_details" => "La démarche est remplacée par un formulaire papier.")
  end

  scenario "démarche partagée depuis B : clôture et réouverture viennent de B ; l'administrateur de A ne peut pas clore" do
    replica, shared = create_replica_from_partner!(procedure)
    login_as administrateur.user, scope: :user

    visit admin_procedure_close_path(replica)
    within("form[action='#{admin_procedure_archive_path(replica)}']") { click_on "Clore la démarche" }
    expect(page).to have_text("Cette démarche est une réplique : elle se modifie uniquement sur son instance d'origine.")
    expect(replica.reload).to be_publiee

    expect(send_from_partner(shared, ["procedure.closed", { aasm_state: "close", closing_reason: "other", closing_details: "Fin du dispositif" }]))
      .to eq(["accepted"])
    expect(replica.reload).to be_close
    expect(replica.closing_details).to eq("Fin du dispositif")

    expect(send_from_partner(shared, ["procedure.reopened", { aasm_state: "publiee" }])).to eq(["accepted"])
    expect(replica.reload).to be_publiee
    expect(shared.inbox_events.pluck(:status)).to all(eq("applied"))
  end
end
