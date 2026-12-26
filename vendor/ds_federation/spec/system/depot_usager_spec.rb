# frozen_string_literal: true

# Parcours de l'usager sur une démarche partagée : le dossier déposé sur A part vers B, que A soit
# l'instance d'origine de la démarche ou celle qui a reçu la réplique.
describe "Dépôt d'un dossier par l'usager sur une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:usager) { users.usager }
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

  def new_brouillon(procedure)
    create(:dossier, :brouillon, :with_individual, procedure:, user: usager)
  end

  def fill_and_submit(dossier, name)
    visit brouillon_dossier_path(dossier)
    fill_in "Nom de l'association", with: name
    # L'enregistrement automatique du brouillon est fait par le JS de DN : sans navigateur, on l'envoie nous-mêmes.
    champ_field = find_field("Nom de l'association")
    page.driver.submit(:patch, brouillon_dossier_path(dossier, format: :turbo_stream), { champ_field[:name] => name })
    visit brouillon_dossier_path(dossier)
    click_on "Déposer le dossier"
    expect(dossier.reload).to be_en_construction
  end

  scenario "un brouillon ne part pas ; le dossier déposé part vers B avec l'identité et les réponses" do
    DsFederation::Sharing.share!(procedure, partner)
    dossier = new_brouillon(procedure)
    login_as usager, scope: :user
    deliver_to_partner(procedure)
    expect(fake_partner.last_dossier_snapshot).to be_nil

    fill_and_submit(dossier, "Les amis du quartier")

    shared = deliver_to_partner(procedure)
    sent = fake_partner.last_dossier_snapshot
    expect(sent.dig("attributes", "state")).to eq("en_construction")
    expect(sent["user_email"]).to eq(usager.email)
    expect(sent["individual"]).to include("nom" => dossier.individual.nom, "prenom" => dossier.individual.prenom)
    expect(sent["champs"].map { it["value"] }).to include("Les amis du quartier")
    expect(shared.outbox_events.where.not(status: "delivered")).to be_empty
  end

  scenario "sur une réplique, le dossier déposé sur A part vers B, instance d'origine" do
    replica, = create_replica_from_partner!(procedure)
    dossier = new_brouillon(replica)
    login_as usager, scope: :user

    fill_and_submit(dossier, "Club de lecture")

    deliver_to_partner(replica)
    expect(fake_partner.last_dossier_snapshot["champs"].map { it["value"] }).to include("Club de lecture")
  end

  scenario "l'usager répond dans la messagerie : son message part vers B" do
    DsFederation::Sharing.share!(procedure, partner)
    dossier = create(:dossier, :en_construction, :with_individual, procedure:, user: usager)
    login_as usager, scope: :user

    visit messagerie_dossier_path(dossier)
    fill_in "commentaire_body", with: "Voici le complément demandé."
    click_on_send_message
    expect(page).to have_text("Voici le complément demandé.")

    deliver_to_partner(procedure)
    message = fake_partner.last_dossier_snapshot["commentaires"].find { it["body"] == "Voici le complément demandé." }
    expect(message).to include("author_kind" => "usager_ou_systeme", "email" => usager.email)
  end
end
