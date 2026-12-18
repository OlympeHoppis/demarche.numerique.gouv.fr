# frozen_string_literal: true

# Règles décidées pour les démarches partagées et garde-fous posés par la gem dans Démarches Numériques :
# conflits (l'instance d'origine l'emporte), adresse e-mail gérée par le fournisseur de connexion,
# API GraphQL sur une réplique, types de champ masqués dans l'éditeur.
describe "Règles et garde-fous des démarches partagées" do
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

  def shared_dossier!
    DsFederation::Sharing.share!(procedure, partner)
    create(:dossier, :en_construction, :with_individual, procedure:)
  end

  scenario "conflit : A (origine) garde son passage en instruction, et seul le nouveau message de B, fait en même temps, est gardé" do
    dossier = shared_dossier!
    shared = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)
    DsFederation::Publisher.dossier_changed(dossier, "application_submitted")
    deliver_to_partner(procedure)
    seen_by_b = fake_partner.last_dossier_snapshot

    # Sur A, l'instructeur passe le dossier en instruction…
    login_as instructeur.user, scope: :user
    visit instructeur_dossier_path(procedure, dossier)
    click_on "Passer en instruction"
    expect(page).to have_text("Dossier passé en instruction")

    # … pendant que B, qui n'a pas encore reçu ce changement, classe le dossier sans suite et écrit à l'usager.
    concurrent = seen_by_b.merge(
      "state_id" => "B-1", "base_state_id" => seen_by_b["state_id"],
      "attributes" => seen_by_b["attributes"].merge("state" => "sans_suite", "motivation" => "Classé sur B"),
      "commentaires" => seen_by_b["commentaires"] + [
        {
          "shared_id" => "sm_#{SecureRandom.uuid}", "body" => "Message écrit sur B", "author_kind" => "instructeur",
          "email" => "instructeur-b@exemple.fr", "created_at" => Time.current.as_json, "updated_at" => Time.current.as_json, "attachments" => [],
        },
      ]
    )
    expect(send_from_partner(shared, ["dossier.application_dismissed", { snapshot: concurrent }])).to eq(["accepted"])

    expect(dossier.reload).to be_en_instruction
    expect(dossier.motivation).to be_nil
    record = DsFederation::SharedRecord.find_by!(record_type: "Dossier", record_id: dossier.id)
    expect(record.version_vector["conflicts"]).to eq(1)

    visit messagerie_instructeur_dossier_path(procedure, dossier)
    expect(page).to have_text("Message écrit sur B")

    # L'image de A, partie entre-temps, aligne B sur la version d'origine.
    deliver_to_partner(procedure)
    expect(fake_partner.last_dossier_snapshot.dig("attributes", "state")).to eq("en_instruction")
  end

  context "adresse e-mail des usagers" do
    scenario "le changement d'adresse depuis le profil DN est refusé" do
      login_as users.usager, scope: :user
      visit profil_path
      fill_in "user_email", with: "nouvelle-adresse@exemple.fr"
      click_on "Changer mon adresse"

      expect(page).to have_text("L’adresse e-mail de votre compte est gérée par votre fournisseur de connexion")
      expect(users.usager.reload.email).to eq("usager@exemple.fr")
    end

    scenario "adresse changée chez le fournisseur de connexion : B reçoit le dossier avec l'ancienne et la nouvelle adresse" do
      dossier = shared_dossier!
      previous = dossier.user.email
      # Mise à jour faite à la connexion par le fournisseur d'identité (Keycloak), sans reconfirmation.
      dossier.user.skip_reconfirmation!
      dossier.user.update!(email: "nouvelle-adresse@exemple.fr")

      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot).to include("user_email" => "nouvelle-adresse@exemple.fr", "user_previous_email" => previous)
    end

    scenario "adresse changée sur B : sur A, le dossier reste au même compte, que l'usager retrouve" do
      replica, shared = create_replica_from_partner!(procedure)
      usager = create(:user, email: "ancienne-adresse@exemple.fr")
      template = create(:dossier, :en_construction, :with_individual, procedure:, user: usager)
      first = partner_dossier_snapshot(template)
      expect(send_from_partner(shared, ["dossier.application_submitted", { snapshot: first }])).to eq(["accepted"])
      copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
      expect(copy.user).to eq(usager)

      renamed = first.merge("user_email" => "nouvelle-adresse@exemple.fr", "user_previous_email" => "ancienne-adresse@exemple.fr")
      expect(send_from_partner(shared, ["dossier.application_updated", { snapshot: renamed }])).to eq(["accepted"])
      expect(copy.reload.user).to eq(usager)
      expect(usager.reload.email).to eq("ancienne-adresse@exemple.fr")

      login_as usager, scope: :user
      visit dossiers_path
      expect(page).to have_text("Aide aux associations")
      expect(page).to have_link(href: dossier_path(copy))
    end
  end

  context "service de la démarche (0.16.0)" do
    def last_procedure_snapshot
      fake_partner.events.reverse.find { it["type"].start_with?("procedure.") }&.dig("payload", "snapshot")
    end

    scenario "sur une réplique, le service ne se modifie pas et ne se remplace pas" do
      replica, = create_replica_from_partner!(procedure)
      service = replica.service
      other = create(:service, administrateur:, nom: "Service propre à cette instance")
      login_as administrateur.user, scope: :user

      visit edit_admin_service_path(service, procedure_id: replica.id)
      page.driver.submit :patch, admin_service_path(service, procedure_id: replica.id), { service: { nom: "Renommé sur la réplique" } }
      expect(page).to have_text("il se modifie uniquement sur l'instance d'origine de la démarche")
      expect(service.reload.nom).not_to eq("Renommé sur la réplique")

      page.driver.submit :patch, add_to_procedure_admin_services_path(procedure_id: replica.id), { procedure: { service_id: other.id } }
      expect(replica.reload.service).to eq(service)

      # Un service qu'aucune réplique n'utilise reste modifiable.
      page.driver.submit :patch, admin_service_path(other), { service: { nom: "Service renommé" } }
      expect(other.reload.nom).to eq("Service renommé")
    end

    scenario "sur l'instance d'origine, le service modifié ou remplacé part vers B" do
      DsFederation::Sharing.share!(procedure, partner)
      deliver_to_partner(procedure)

      procedure.service.update!(telephone: "01 02 03 04 05")
      deliver_to_partner(procedure)
      expect(last_procedure_snapshot.dig("service", "telephone")).to eq("01 02 03 04 05")

      login_as administrateur.user, scope: :user
      other = create(:service, administrateur:, nom: "Nouveau service")
      page.driver.submit :patch, add_to_procedure_admin_services_path(procedure_id: procedure.id), { procedure: { service_id: other.id } }
      expect(procedure.reload.service).to eq(other)
      deliver_to_partner(procedure)
      expect(last_procedure_snapshot.dig("service", "nom")).to eq("Nouveau service")
    end
  end

  scenario "sur une réplique, le manager ne supprime pas la démarche (0.16.0)" do
    replica, = create_replica_from_partner!(procedure)
    login_as create(:super_admin), scope: :super_admin

    page.driver.submit :post, discard_manager_procedure_path(replica), {}
    expect(page).to have_text("elle se modifie uniquement sur son instance d'origine")
    expect(replica.reload).not_to be_discarded
  end

  scenario "les autres paramètres modifiés sur A partent vers B (0.16.0)" do
    DsFederation::Sharing.share!(procedure, partner)
    deliver_to_partner(procedure)

    procedure.update!(rdv_enabled: true, pro_connect_restriction: "instructeurs")
    deliver_to_partner(procedure)
    attributes = fake_partner.events.reverse.find { it["type"].start_with?("procedure.") }.dig("payload", "snapshot", "attributes")
    expect(attributes).to include("rdv_enabled" => true, "pro_connect_restriction" => "instructeurs")
  end

  context "API GraphQL de DS" do
    let(:token) do
      api_token, secret = APIToken.generate(administrateur)
      api_token.update!(write_access: true)
      secret
    end

    def graphql(query)
      session = ActionDispatch::Integration::Session.new(Rails.application)
      session.post "/api/v2/graphql", params: { query: }.to_json,
                                      headers: { "Authorization" => "Bearer token=#{token}", "Content-Type" => "application/json" }
      JSON.parse(session.response.body)
    end

    def rename(procedure, title)
      graphql(<<~GQL).dig("data", "demarcheModifierParametres")
        mutation { demarcheModifierParametres(input: { demarche: { number: #{procedure.id} }, title: "#{title}" }) {
          demarche { title } errors { message } } }
      GQL
    end

    scenario "sur une réplique, la modification de la démarche par l'API est refusée" do
      replica, = create_replica_from_partner!(procedure)
      replica.administrateurs << administrateur unless replica.administrateurs.include?(administrateur)

      result = rename(replica, "Titre modifié sur la réplique")
      expect(result["errors"].map { it["message"] }.join).to include("réplique")
      expect(replica.reload.libelle).to eq("Aide aux associations")
    end

    scenario "sur l'instance d'origine, la modification par l'API part vers B" do
      DsFederation::Sharing.share!(procedure, partner)

      result = rename(procedure, "Aide aux associations sportives")
      expect(result["errors"]).to be_blank
      expect(procedure.reload.libelle).to eq("Aide aux associations sportives")

      deliver_to_partner(procedure)
      updated = fake_partner.events.reverse.find { it["type"] == "procedure.updated" }
      expect(updated.to_json).to include("Aide aux associations sportives")
    end
  end

  scenario "éditeur du formulaire : les types de champ masqués (RNA, RNF, EPCI…) ne sont pas proposés" do
    brouillon = create(:procedure, :with_type_de_champ, administrateur:)
    login_as administrateur.user, scope: :user

    visit champs_admin_procedure_path(brouillon)
    html = page.html
    expect(html).to include("Texte court")
    expect(html).not_to include("RNA (Répertoire national des associations)")
    expect(html).not_to include("RNF (Répertoire national des fondations)")
    expect(html).not_to include("EPCI")
  end
end
