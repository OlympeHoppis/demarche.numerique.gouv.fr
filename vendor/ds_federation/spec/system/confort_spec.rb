# frozen_string_literal: true

# Confort et complétude (0.19.0) : pastilles des instructeurs, recherche, invités, conservation, courriels d'expiration, conflits.
describe "Suivi des dossiers reçus (0.19.0)" do
  include ActiveJob::TestHelper

  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           private_type_de_champs: [{ type: :text, libelle: "Avis du service" }], instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
  end

  def shared_procedure = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)

  # Dossier déposé ici (A, origine) et envoyé à B.
  def share!(state = :en_construction, **attributes)
    DsFederation::Sharing.share!(procedure, partner)
    create(:dossier, state, :with_individual, :with_populated_champs, procedure:, **attributes).tap { send!(it) }
  end

  def send!(dossier)
    DsFederation::Publisher.dossier_changed(dossier, "updated")
    deliver_to_partner(procedure)
  end

  def record_of(dossier) = DsFederation::SharedRecord.find_by!(record_type: "Dossier", record_id: dossier.id)

  # Réponse de B, faite sur la dernière image reçue de A.
  def reply(**attributes)
    last = fake_partner.last_dossier_snapshot
    last.deep_dup.merge("state_id" => DsFederation::Ulid.generate, "base_state_id" => last["state_id"])
      .tap { it["attributes"].merge!(attributes.stringify_keys) }
  end

  def message(body, **options)
    {
      "shared_id" => "sm_#{SecureRandom.uuid}", "author_kind" => "usager_ou_systeme", "email" => "usager@example.org", "body" => body,
      "created_at" => Time.current.as_json, "updated_at" => Time.current.as_json, "attachments" => [],
    }.merge(options.stringify_keys)
  end

  def invite(email, **options)
    {
      "shared_id" => "si_#{SecureRandom.uuid}", "email" => email, "message" => "Pouvez-vous m'aider ?", "email_sender" => "usager@example.org",
      "created_at" => Time.current.as_json,
    }.merge(options.stringify_keys)
  end

  def badges(dossier) = DossierNotification.where(dossier:, instructeur:).pluck(:notification_type)

  def receive!(snapshot, shared: shared_procedure, event: "dossier.updated")
    send_from_partner(shared, [event, { snapshot: }])
    expect(shared.inbox_events.where(status: "rejected").pluck(:rejection_reason)).to eq([])
  end

  def all_notifications!(procedure) = create(:instructeurs_procedure, instructeur:, procedure:, **InstructeursProcedure::NOTIFICATION_COLUMNS.values.index_with("all"))

  def emails = ActionMailer::Base.deliveries

  def deliver_emails(&) = perform_enqueued_jobs(only: ActionMailer::Base.descendants.map(&:delivery_job).uniq, &)

  def invited(dossier) = Invite.unscoped.where(dossier_id: dossier.id).order(:email).pluck(:email)

  context "pastilles des instructeurs" do
    scenario "dossier déposé puis modifié sur l'autre instance, message, avis, correction, annotation : pastilles, sans courriel" do
      replica, shared = create_replica_from_partner!(procedure)
      all_notifications!(replica)
      snapshot = partner_dossier_snapshot(create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:))

      expect do
        deliver_emails do
          receive!(snapshot, shared:, event: "dossier.application_submitted")
          copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
          expect(badges(copy)).to eq(["dossier_depose"])

          later = 1.minute.from_now.as_json
          correction = message("À corriger", author_kind: "instructeur", email: "autre-instructeur@example.org")
          snapshot["attributes"].merge!("last_champ_updated_at" => later, "last_champ_private_updated_at" => later)
          snapshot["commentaires"] = [message("Bonjour"), correction]
          snapshot["corrections"] = [{ "commentaire_shared_id" => correction["shared_id"], "reason" => "incorrect", "created_at" => later }]
          snapshot["avis"] = [
            {
              "shared_id" => "sa_1", "expert_email" => "expert@example.org", "claimant_type" => "Instructeur", "claimant_email" => instructeur.email,
                                            "confidentiel" => false, "created_at" => later, "updated_at" => later, "files" => [],
            },
          ]
          receive!(snapshot, shared:)
          expect(badges(copy)).to match_array(%w[dossier_depose dossier_modifie message annotation_instructeur attente_correction attente_avis])

          # Vues par l'instructeur : la même image renvoyée ne les réveille pas.
          DossierNotification.where(dossier: copy).delete_all
          receive!(snapshot, shared:, event: "dossier.resync")
          expect(badges(copy)).to eq([])

          snapshot["avis"].first["answer"] = "Favorable"
          receive!(snapshot, shared:)
          expect(badges(copy)).to eq(["avis_externe"])
        end
      end.not_to change { emails.size }
    end

    scenario "un message de l'instructeur lui-même ne le prévient pas" do
      dossier = share!
      all_notifications!(procedure)
      receive!(reply.merge("commentaires" => [message("Fait depuis B", author_kind: "instructeur", email: instructeur.email)]))
      expect(badges(dossier)).not_to include("message")
    end

    scenario "un message gardé d'une version écartée prévient aussi" do
      dossier = share!
      all_notifications!(procedure)
      late = reply.merge("commentaires" => [message("Trop tard ?")])
      dossier.update!(archived: true)
      receive!(late)
      expect(badges(dossier)).to include("message")
    end
  end

  scenario "un dossier reçu se retrouve par la recherche" do
    replica, shared = create_replica_from_partner!(procedure)
    snapshot = partner_dossier_snapshot(create(:dossier, :en_construction, :with_individual, :with_populated_champs, procedure:))
    snapshot["champs"].find { !it["private"] }["value"] = "Quetzalcoatl"
    # Le délai entre deux indexations est retenu dans Redis, que les lancements des tests se partagent.
    allow_any_instance_of(Dossier).to receive(:debounce_index_search_terms_flag).and_return(double(marked?: false, mark: true))
    receive!(snapshot, shared:)
    perform_enqueued_jobs(only: DossierIndexSearchTermsJob)

    copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
    expect(DossierSearchService.matching_dossiers(Dossier.where(id: copy.id), "Quetzalcoatl")).to eq([copy.id])
  end

  scenario "champ SIRET : l'établissement est gardé, puis remplacé sans laisser d'orphelin" do
    procedure.draft_revision.add_type_de_champ(type_champ: :siret, libelle: "Siret")
    procedure.publish_revision!(administrateur)
    dossier = share!
    champ = -> { dossier.reload.champ_data.find_by!(type: "Champs::SiretChamp") }
    first = champ.call.etablissement || create(:etablissement, siret: "44011762001530").tap { champ.call.update!(etablissement: it, value: it.siret) }
    send!(dossier)
    2.times { receive!(reply); DsFederation::Publisher.dossier_changed(dossier, "updated", force: true); deliver_to_partner(procedure) }
    expect(champ.call.etablissement_id).to eq(first.id)

    changed = reply.tap { |s| s["champs"].find { it["type"] == "Champs::SiretChamp" }["etablissement"]["siret"] = "13002526500013" }
    receive!(changed)
    expect(champ.call.etablissement.siret).to eq("13002526500013")
    expect(Etablissement.where(id: first.id)).to be_empty
  end

  context "invités" do
    scenario "invité ici : envoyé ; invité là-bas : ajouté sans courriel ; retiré là-bas : retiré ici" do
      dossier = share!
      Invite.create!(dossier:, email: "ami@example.org", email_sender: dossier.user.email, message: "Bonjour")
      deliver_to_partner(procedure)
      expect(fake_partner.events.last["type"]).to eq("dossier.invites_updated")
      expect(fake_partner.last_dossier_snapshot["invites"].sole).to include("email" => "ami@example.org", "message" => "Bonjour")

      user = create(:user, email: "comptable@example.org")
      snapshot = reply.tap { it["invites"] += [invite(user.email)] }
      expect { deliver_emails { receive!(snapshot) } }.not_to change { emails.size }
      expect(invited(dossier)).to eq(["ami@example.org", "comptable@example.org"])
      expect(user.invite?(dossier)).to be(true)

      DsFederation::Publisher.dossier_changed(dossier, "updated", force: true)
      deliver_to_partner(procedure)
      receive!(reply.tap { |s| s["invites"].reject! { it["email"] == "ami@example.org" } })
      expect(invited(dossier)).to eq(["comptable@example.org"])
    end

    scenario "une invitation antérieure à la 0.19.0 reste, et une image d'une version plus ancienne n'en retire aucune" do
      dossier = share!
      Invite.insert_all([{ dossier_id: dossier.id, email: "ancien@example.org" }])
      receive!(reply)
      expect(invited(dossier)).to eq(["ancien@example.org"])

      send!(dossier)
      receive!(reply.except("invites"))
      expect(invited(dossier)).to eq(["ancien@example.org"])
    end

    scenario "modification simultanée : le nouvel invité de B est gardé et renvoyé, celui que A a retiré ne revient pas" do
      dossier = share!
      gone = Invite.create!(dossier:, email: "retire@example.org", email_sender: dossier.user.email)
      deliver_to_partner(procedure)
      late = reply.tap { it["invites"] += [invite("nouveau@example.org")] }
      gone.destroy!
      deliver_to_partner(procedure)
      receive!(late)
      expect(invited(dossier)).to eq(["nouveau@example.org"])

      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot["invites"].pluck("email")).to eq(["nouveau@example.org"])
    end

    scenario "même personne invitée des deux côtés : la réplique reprend l'identifiant de l'origine" do
      replica, shared = create_replica_from_partner!(procedure)
      snapshot = partner_dossier_snapshot(create(:dossier, :en_construction, :with_individual, procedure:))
      receive!(snapshot, shared:)
      copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
      Invite.create!(dossier: copy, email: "ami@example.org", email_sender: copy.user.email)

      theirs = invite("ami@example.org")
      receive!(snapshot.merge("invites" => [theirs]), shared:)
      expect(DsFederation::SharedRecord.find_by!(record_type: "Invite", record_id: Invite.find_by!(dossier: copy).id).shared_id).to eq(theirs["shared_id"])
      receive!(snapshot.merge("invites" => []), shared:)
      expect(invited(copy)).to eq([])
    end
  end

  context "conservation" do
    scenario "prolongée ici : envoyée ; prolongée là-bas : l'échéance change ici et l'avertissement ne vaut plus" do
      dossier = share!(:accepte)
      dossier.extend_conservation(1.month)
      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot.dig("attributes", "conservation_extension")).to eq("P1M")

      dossier.update_columns(termine_close_to_expiration_notice_sent_at: 1.week.ago, hidden_by_expired_at: 1.day.ago)
      DossierNotification.create_notifications_for_non_customisable_type(dossier.tap(&:update_expired_at), :dossier_expirant)
      receive!(reply(conservation_extension: "P3M"))

      dossier.reload
      expect(dossier).to have_attributes(conservation_extension: 3.months, termine_close_to_expiration_notice_sent_at: nil, hidden_by_expired_at: nil)
      expect(dossier.expired_at).to be_within(1.minute).of(dossier.processed_at + (procedure.duree_conservation_dossiers_dans_ds + 3).months)
      expect(badges(dossier)).not_to include("dossier_expirant")
    end

    scenario "une image sans prolongation nouvelle ne remet pas l'échéance à zéro" do
      dossier = share!(:accepte)
      dossier.update_columns(termine_close_to_expiration_notice_sent_at: 1.week.ago)
      receive!(reply)
      expect(dossier.reload.termine_close_to_expiration_notice_sent_at).to be_present
    end
  end

  context "courriels d'expiration" do
    def expire!(dossier) = dossier.update_columns(expired_at: 1.day.from_now, processed_at: 1.year.ago)

    def notice_recipients
      emails.clear
      deliver_emails { Expired::DossiersDeletionService.new.send_termine_expiration_notices }
      emails.flat_map(&:to)
    end

    scenario "l'usager est prévenu par l'instance où il a déposé, l'instructeur par la sienne" do
      here = share!(:accepte)
      instructeur.follow(here)
      there = partner_dossier_snapshot(create(:dossier, :accepte, :with_individual, procedure:, user: create(:user, email: "depose-sur-b@example.org")))
      Dossier.where(user: User.find_by!(email: "depose-sur-b@example.org")).destroy_all
      receive!(there)
      copy = User.find_by!(email: "depose-sur-b@example.org").dossiers.sole
      instructeur.follow(copy)
      [here, copy].each { expire!(it) }

      expect(notice_recipients).to contain_exactly(here.user.email, instructeur.email)
      # L'échéance court quand même : chaque instance supprime sa copie.
      expect(copy.reload.termine_close_to_expiration_notice_sent_at).to be_present
    end

    scenario "lieu de dépôt inconnu (avant la 0.19.0) : l'instance d'origine prévient" do
      dossier = share!(:accepte)
      record_of(dossier).tap { |r| r.update_columns(version_vector: r.version_vector.except("deposited")) }
      expire!(dossier)
      expect(DsFederation::Expiration.mailed_here(Dossier.where(id: dossier.id))).to eq([dossier])

      shared_procedure.update_columns(origin_instance_id: partner.id)
      expect(DsFederation::Expiration.mailed_here(Dossier.where(id: dossier.id))).to be_empty
    end
  end

  scenario "la page « Partage » liste les dossiers en conflit et ce qui a été écarté" do
    dossier = share!
    late = reply(state: "en_instruction").tap { |s| s["champs"].find { !it["private"] }["value"] = "Valeur secrète de B" }
    dossier.update!(archived: true)
    receive!(late)

    login_as administrateur.user, scope: :user
    visit "/admin/procedures/#{procedure.id}/partage"
    expect(page).to have_text("Modifications simultanées")
    row = find("tr", text: "№ #{dossier.id}")
    expect(row).to have_text("état du dossier").and have_text("archivage ou corbeille").and have_text("formulaire")
    expect(page).to have_no_text("Valeur secrète de B")
  end
end
