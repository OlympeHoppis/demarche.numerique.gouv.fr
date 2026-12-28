# frozen_string_literal: true

# Fin de l'instruction et suivi d'un dossier partagé : décisions, demande de correction, annotations privées,
# archivage et corbeille. Dans chaque sens, seule l'instance où l'action a lieu prévient l'usager.
describe "Décisions et suivi des dossiers d'une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           private_type_de_champs: [{ type: :text, libelle: "Avis du service" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
  end

  def sent_attributes = fake_partner.last_dossier_snapshot["attributes"]

  context "démarche partagée depuis A" do
    let(:state) { :en_instruction }
    let!(:dossier) do
      DsFederation::Sharing.share!(procedure, partner)
      create(:dossier, state, :with_individual, procedure:)
    end

    before { login_as instructeur.user, scope: :user }

    # La fenêtre « Rendre une décision » se charge en turbo-stream (JS de DN) : le formulaire est demandé puis
    # envoyé tel que DN le produit.
    def decide(operation, motivation)
      page.driver.submit(:post, instruction_modal_instructeur_dossier_path(procedure, dossier, operation, format: :turbo_stream), {})
      form = Nokogiri::HTML5.fragment(page.driver.response.body.gsub(%r{</?template>}, "")).at_css("form#instruction-form")
      expect(form.at_css("textarea")["name"]).to eq("dossier[motivation]")
      action = form.at_css("input[name=process_action]")["value"]
      page.driver.submit(:post, form["action"], { process_action: action, dossier: { motivation: } })
    end

    {
      "accept" => ["accepte", "Projet utile au quartier."], "refuse" => ["refuse", "Budget incomplet."],
      "without-continuation" => ["sans_suite", "Demande en double."],
    }.each do |operation, (decision, motivation)|
      scenario "la décision « #{decision} » part vers B avec sa motivation et l'historique" do
        visit instructeur_dossier_path(procedure, dossier)
        decide(operation, motivation)
        expect(page).to have_text("Le dossier a bien été traité")

        deliver_to_partner(procedure)
        expect(sent_attributes).to include("state" => decision)
        expect(fake_partner.last_dossier_snapshot["traitements"].last)
          .to include("state" => decision, "motivation" => motivation, "instructeur_email" => instructeur.email)
      end
    end

    scenario "l'annotation privée enregistrée part vers B" do
      visit annotations_privees_instructeur_dossier_path(procedure, dossier)
      field = find_field("Avis du service")
      page.driver.submit(:patch, annotations_instructeur_dossier_path(procedure, dossier, format: :turbo_stream), { field[:name] => "Favorable" })

      deliver_to_partner(procedure)
      annotation = fake_partner.last_dossier_snapshot["champs"].find { it["value"] == "Favorable" }
      expect(annotation["private"]).to be_in([true, "t"])
    end

    context "dossier en construction" do
      let(:state) { :en_construction }

      scenario "la demande de correction part vers B, rattachée à son message" do
        visit instructeur_dossier_path(procedure, dossier)
        page.driver.submit(:post, pending_correction_instructeur_dossier_path(procedure, dossier),
                           { dossier: { motivation: "Corrigez le nom de l'association.", justificatif_motivation: "" }, reason: "incorrect" })
        expect(dossier.reload).to be_pending_correction

        deliver_to_partner(procedure)
        sent = fake_partner.last_dossier_snapshot
        message = sent["commentaires"].find { it["body"].include?("Corrigez le nom de l'association.") }
        expect(sent["corrections"].sole).to include("reason" => "incorrect", "commentaire_shared_id" => message["shared_id"], "resolved_at" => nil)
      end
    end

    context "dossier traité" do
      let(:state) { :accepte }

      scenario "l'archivage puis la mise à la corbeille partent vers B" do
        visit instructeur_dossier_path(procedure, dossier)
        click_on "Déplacer dans “à archiver“"
        find("button[type='submit'][form='modal-archive-#{dossier.id}-form']").click
        expect(dossier.reload).to be_archived
        deliver_to_partner(procedure)
        expect(sent_attributes).to include("archived" => true)

        visit instructeur_dossier_path(procedure, dossier)
        click_on "Mettre à la corbeille"
        expect(dossier.reload.hidden_by_administration_at).to be_present
        deliver_to_partner(procedure)
        expect(sent_attributes["hidden_by_administration_at"]).to be_present
      end
    end
  end

  context "démarche partagée depuis B (réplique sur A)" do
    let(:usager) { users.usager }

    def copy_of(replica) = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })

    scenario "la décision prise sur B s'affiche à l'usager de A, sans second e-mail" do
      replica, shared = create_replica_from_partner!(procedure)
      template = create(:dossier, :en_instruction, :with_individual, procedure:, user: usager)
      snapshot = partner_dossier_snapshot(template)
      send_from_partner(shared, ["dossier.application_review_started", { snapshot: }])
      expect(copy_of(replica)).to be_en_instruction

      decided = snapshot.merge(
        "attributes" => snapshot["attributes"].merge("state" => "refuse", "processed_at" => Time.current.as_json),
        "traitements" => snapshot["traitements"] + [
          snapshot["traitements"].last.merge("state" => "refuse", "motivation" => "Budget incomplet.",
                                             "processed_at" => Time.current.as_json, "instructeur_email" => "instructeur-b@exemple.fr"),
        ]
      )
      ActiveJob::Base.queue_adapter.enqueued_jobs.clear
      ActionMailer::Base.deliveries.clear
      expect(send_from_partner(shared, ["dossier.application_rejected", { snapshot: decided }])).to eq(["accepted"])

      copy = copy_of(replica)
      expect(copy).to be_refuse
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(ActiveJob::Base.queue_adapter.enqueued_jobs.map { it["job_class"] }.grep(/Mail/)).to be_empty

      login_as usager, scope: :user
      visit dossier_path(copy)
      expect(page).to have_text("Budget incomplet.")
    end

    scenario "le dossier mis à la corbeille sur B disparaît du suivi de l'instructeur de A" do
      replica, shared = create_replica_from_partner!(procedure)
      template = create(:dossier, :accepte, :with_individual, procedure:)
      snapshot = partner_dossier_snapshot(template)
      send_from_partner(shared, ["dossier.application_approved", { snapshot: }])
      login_as instructeur.user, scope: :user
      visit instructeur_procedure_path(replica, statut: "traites")
      expect(page).to have_text("1 traité")

      hidden = snapshot.merge("attributes" => snapshot["attributes"].merge("hidden_by_administration_at" => Time.current.as_json, "hidden_by_reason" => "instructeur_request"))
      expect(send_from_partner(shared, ["dossier.updated", { snapshot: hidden }])).to eq(["accepted"])

      visit instructeur_procedure_path(replica, statut: "traites")
      expect(page).to have_text("0 traité")
    end
  end
end
