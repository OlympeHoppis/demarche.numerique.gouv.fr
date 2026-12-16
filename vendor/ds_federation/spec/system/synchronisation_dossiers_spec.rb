# frozen_string_literal: true

# Synchronisation des dossiers entre l'instance A (ce processus) et l'instance B (simulée) :
# - démarche partagée depuis A : ce que fait l'instructeur de A part vers B ;
# - démarche partagée depuis B : B crée la réplique sur A par l'API, puis y envoie un dossier,
#   que l'instructeur de A instruit ; sur A, l'administration de la réplique est en consultation.
describe "Synchronisation des dossiers entre les instances" do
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

  context "démarche partagée depuis A" do
    # Partage d'abord (une démarche ayant déjà des dossiers ne se partage pas), dépôt ensuite.
    let!(:dossier) do
      DsFederation::Sharing.share!(procedure, partner)
      create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:)
    end

    scenario "l'instructeur de A instruit le dossier et écrit à l'usager : B reçoit chaque fois le dossier à jour" do
      login_as instructeur.user, scope: :user

      visit instructeur_procedures_path
      expect(page).to have_text("Partagée")

      visit instructeur_dossier_path(procedure, dossier)
      click_on "Passer en instruction"
      expect(page).to have_text("Dossier passé en instruction")

      deliver_to_partner(procedure)
      snapshot = fake_partner.last_dossier_snapshot
      expect(snapshot.dig("attributes", "state")).to eq("en_instruction")
      expect(snapshot["user_email"]).to eq(dossier.user.email)

      visit messagerie_instructeur_dossier_path(procedure, dossier)
      fill_in "commentaire_body", with: "Bonjour, il manque le procès-verbal de l'assemblée générale."
      click_on "Envoyer le message"
      expect(page).to have_text("Message envoyé")

      shared = deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot["commentaires"].map { it["body"] })
        .to include("Bonjour, il manque le procès-verbal de l'assemblée générale.")
      expect(shared.outbox_events.where.not(status: "delivered")).to be_empty
    end
  end

  context "démarche partagée depuis B (réplique sur A)" do
    let(:shared_id) { "sp_#{SecureRandom.uuid}" }

    # Ce que B envoie : l'image de sa démarche (ici celle de `procedure`, sur laquelle B s'appuie).
    def create_replica!
      status, json = partner_request(:post, "/api/federation/shared_procedures",
                                     { shared_id:, snapshot: DsFederation::ProcedureSnapshot.build(procedure) })
      expect(status).to eq(201), json.inspect
      Procedure.find(json.fetch("procedure_id"))
    end

    # Image d'un dossier tel que B l'enverrait : identifiants partagés propres à B.
    def dossier_from_partner(template, message:)
      snapshot = DsFederation::DossierSnapshot.build(template, "sd_#{SecureRandom.uuid}").as_json
      snapshot["commentaires"] = [
        {
          "shared_id" => "sm_#{SecureRandom.uuid}", "body" => message, "author_kind" => "usager_ou_systeme",
          "email" => template.user.email, "created_at" => Time.current.as_json, "updated_at" => Time.current.as_json, "attachments" => [],
        },
      ]
      snapshot
    end

    scenario "B crée la réplique et envoie un dossier : l'instructeur de A le voit et l'instruit, B reçoit la décision" do
      replica = create_replica!
      shared = DsFederation::SharedProcedure.find_by!(shared_id:)
      expect(shared.origin_instance).to eq(partner)
      expect(replica.administrateurs).to include(administrateur)

      template = create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:)
      DsFederation::DsModels.champ_class.where(dossier_id: template.id, private: false).sole.update_column(:value, "Les amis du quartier")
      snapshot = dossier_from_partner(template, message: "Dossier déposé sur l'instance B")

      status, json = partner_request(:post, "/api/federation/shared_procedures/#{shared_id}/events",
                                     { events: [partner_event(shared, 1, type: "dossier.application_submitted", payload: { snapshot: })] })
      expect(status).to eq(200)
      expect(json["results"].map { it["status"] }).to eq(["accepted"])
      apply_received(shared)
      expect(shared.inbox_events.pluck(:status)).to eq(["applied"])

      copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
      expect(copy).to be_en_construction

      login_as instructeur.user, scope: :user
      visit instructeur_procedure_path(replica, statut: "a-suivre")
      expect(page).to have_text("Partagée (réplique)")
      expect(page).to have_text("1 à suivre")

      visit instructeur_dossier_path(replica, copy)
      expect(page).to have_text("Les amis du quartier")
      click_on "Passer en instruction"
      expect(page).to have_text("Dossier passé en instruction")

      visit messagerie_instructeur_dossier_path(replica, copy)
      expect(page).to have_text("Dossier déposé sur l'instance B")

      deliver_to_partner(replica)
      sent = fake_partner.last_dossier_snapshot
      expect(sent["shared_id"]).to eq(snapshot["shared_id"])
      expect(sent.dig("attributes", "state")).to eq("en_instruction")
    end

    scenario "sur A, la réplique est en consultation pour l'administrateur" do
      replica = create_replica!
      login_as administrateur.user, scope: :user

      visit ds_federation_procedure_share_path(replica)
      expect(page).to have_text("Réplique d'une démarche de instance-b.test")
      expect(page).to have_text("l'administration est en consultation")

      visit admin_procedure_path(replica)
      expect(page).to have_text("Gérée depuis instance-b.test")

      visit edit_admin_procedure_path(replica)
      fill_in "procedure_libelle", with: "Libellé modifié sur la réplique"
      click_on "Enregistrer"
      expect(page).to have_text("Cette démarche est une réplique : elle se modifie uniquement sur son instance d'origine.")
      expect(replica.reload.libelle).not_to eq("Libellé modifié sur la réplique")
    end
  end
end
