# frozen_string_literal: true

# Nouvelle version d'une démarche partagée, dans les deux sens, et événement refusé : la page « Partage » le montre
# et les autres événements continuent.
describe "Nouvelles versions et erreurs de synchronisation d'une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
  end

  def add_champ_to_draft(libelle)
    procedure.draft_revision.add_type_de_champ(type_champ: :text, libelle:)
    procedure.reload
  end

  scenario "démarche partagée depuis A : les modifications publiées par l'administrateur partent vers B, pas le brouillon" do
    DsFederation::Sharing.share!(procedure, partner)
    add_champ_to_draft("Numéro de compte")
    deliver_to_partner(procedure)
    expect(fake_partner.events.to_json).not_to include("Numéro de compte")

    login_as administrateur.user, scope: :user
    visit admin_procedure_path(procedure)
    find("#publish-procedure-link").click
    expect(procedure.reload.published_revision.public_type_de_champs.map(&:libelle)).to include("Numéro de compte")

    deliver_to_partner(procedure)
    published = fake_partner.events.find { it["type"] == "procedure.revision_published" }
    expect(published["payload"].to_json).to include("Numéro de compte")
  end

  scenario "démarche partagée depuis B : la nouvelle version arrive sur A, et l'usager de A voit le nouveau champ" do
    replica, shared = create_replica_from_partner!(procedure)
    add_champ_to_draft("Numéro de compte")
    procedure.publish_revision!(administrateur)
    snapshot = DsFederation::ProcedureSnapshot.build(procedure.reload)

    expect(send_from_partner(shared, ["procedure.revision_published", { snapshot: }])).to eq(["accepted"])
    expect(shared.inbox_events.pluck(:status)).to eq(["applied"])

    dossier = create(:dossier, :brouillon, :with_individual, procedure: replica.reload, user: users.usager)
    login_as users.usager, scope: :user
    visit brouillon_dossier_path(dossier)
    expect(page).to have_field("Nom de l'association")
    expect(page).to have_field("Numéro de compte")
  end

  scenario "un événement refusé ne retient que son dossier et s'affiche sur la page « Partage »" do
    replica, shared = create_replica_from_partner!(procedure)
    send_from_partner(shared,
                      ["dossier.updated", {}],
                      ["procedure.closed", { aasm_state: "close", closing_reason: "other", closing_details: "Fin" }])
    expect(shared.inbox_events.order(:sequence).pluck(:status)).to eq(["rejected", "applied"])
    expect(replica.reload).to be_close

    login_as administrateur.user, scope: :user
    visit ds_federation_procedure_share_path(replica)
    expect(page).to have_text("image de dossier absente")
  end
end
