# frozen_string_literal: true

# Défauts relevés par la revue du 2026-12-28 et corrigés en 0.17.0 : un scénario par correction.
describe "Fiabilité de la synchronisation (0.17.0)" do
  include ActiveJob::TestHelper

  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:types_de_champ) { [{ type: :text, libelle: "Nom de l'association" }] }
  let(:procedure) do
    create(:procedure, :published, :for_individual, libelle: "Aide aux associations", public_type_de_champs: types_de_champ,
           private_type_de_champs: [{ type: :text, libelle: "Avis du service" }], instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }
  let(:photo) { Rails.root.join("spec/fixtures/files/image-rotated.jpg").binread }

  before do
    pair_partner!
    fake_partner
    allow(ClamavService).to receive(:safe_file?).and_return(true)
  end

  def shared_procedure = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)

  def share!(state = :en_construction, **options)
    DsFederation::Sharing.share!(procedure, partner)
    create(:dossier, state, :with_individual, procedure:, **options)
  end

  def copies(replica) = Dossier.joins(:revision).where(procedure_revisions: { procedure_id: replica.id })

  def record_of(dossier) = DsFederation::SharedRecord.find_by!(record_type: "Dossier", record_id: dossier.id)

  def attach_photo(dossier)
    commentaire = build(:commentaire, dossier:, instructeur:, body: "Photo du local")
    commentaire.piece_jointe.attach(io: StringIO.new(photo), filename: "local.jpg", content_type: "image/jpeg")
    commentaire.save!
    commentaire.piece_jointe.first.blob
  end

  def photo_sent_to_partner
    fake_partner.last_dossier_snapshot["commentaires"].find { it["body"] == "Photo du local" }["attachments"].sole
  end

  context "titre d'identité (n° 1)" do
    let(:types_de_champ) do
      [
        { type: :piece_justificative, libelle: "Carte d'identité", nature: "titre_identite" },
        { type: :piece_justificative, libelle: "RIB", nature: "rib" },
        { type: :piece_justificative, libelle: "Statuts" },
      ]
    end

    def natures(replica) = replica.reload.published_revision.type_de_champs.map(&:nature)

    scenario "la réplique garde la nature des pièces jointes" do
      replica, = create_replica_from_partner!(procedure)

      expect(natures(replica)).to eq(procedure.published_revision.type_de_champs.map(&:nature))
      expect(replica.published_revision.type_de_champs.first).to be_titre_identite
    end

    scenario "une réplique créée avant la correction la reçoit au prochain envoi, dossiers déjà déposés compris" do
      replica, shared = create_replica_from_partner!(procedure)
      TypeDeChamp.where(procedure_id: replica.id).update_all(nature: nil)
      old_revision = replica.published_revision

      snapshot = DsFederation::ProcedureSnapshot.build(procedure)
      snapshot[:form][:types_de_champ].each { it["files"] = [] } # modèles que le partenaire simulé ne sert pas
      send_from_partner(shared, ["procedure.updated", { snapshot: }])

      expect(shared.inbox_events.pluck(:status, :rejection_reason)).to eq([["applied", nil]])
      expect(natures(replica).first(2)).to eq(["titre_identite", "rib"])
      expect(old_revision.reload.type_de_champs.first).to be_titre_identite
    end

    scenario "effacé après la décision, le titre d'identité n'est plus annoncé à l'autre instance" do
      dossier = share!(:en_instruction)
      champ = dossier.public_flat_champs.first
      champ.piece_justificative_file.attach(io: StringIO.new(photo), filename: "cni.jpg", content_type: "image/jpeg")
      champ.piece_justificative_file.first.blob.update!(metadata: { "processed" => true })
      DsFederation::Publisher.dossier_changed(dossier, "application_updated")
      deliver_to_partner(procedure)
      sent = -> { fake_partner.last_dossier_snapshot["champs"].find { it["stable_id"].to_i == champ.stable_id }.to_h["attachments"].to_a }
      expect(sent.call.sole["filename"]).to eq("cni.jpg")

      perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { Dossier.find(dossier.id).accepter!(instructeur:, motivation: "Complet") }
      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot.dig("attributes", "state")).to eq("accepte")
      expect(sent.call).to be_empty
    end

    scenario "un titre d'identité déjà filigrané n'est pas filigrané une seconde fois sur la réplique", :external_deps do
      replica, shared = create_replica_from_partner!(procedure)
      snapshot = partner_dossier_snapshot(create(:dossier, :en_construction, :with_individual, procedure:))
      stable_id = procedure.published_revision.type_de_champs.first.stable_id
      file = fake_partner.serve_file(name: "piece_justificative_file", filename: "cni.jpg", content: photo, content_type: "image/jpeg")
      snapshot["champs"].reject! { it["stable_id"].to_i == stable_id }
      snapshot["champs"] << {
        "type" => "Champs::PieceJustificativeChamp", "stable_id" => stable_id, "private" => false,
                              "attachments" => [file.merge("watermarked" => true)],
      }
      send_from_partner(shared, ["dossier.application_submitted", { snapshot: }])

      blob = copies(replica).sole.champ_data.find { it.stable_id == stable_id }.piece_justificative_file.first.blob
      expect(WatermarkService).not_to receive(:new)
      expect(blob).not_to be_watermark_pending
      BlobProcessorJob.perform_now(blob)
      expect(blob.reload.virus_scanner).to be_safe
    end
  end

  context "image réécrite par DN après son dépôt (n° 2)" do
    scenario "l'envoi attend la fin du traitement, puis annonce la photo redressée", :external_deps do
      blob = attach_photo(share!)
      deliver_to_partner(procedure)
      expect(fake_partner.event_types.grep(/\Adossier\./)).to be_empty

      BlobProcessorJob.perform_now(blob)
      expect(blob.reload.checksum).not_to eq(Digest::MD5.base64digest(photo))
      expect(enqueued_jobs.map { it["job_class"] }).to include("DsFederation::DeliverJob")
      deliver_to_partner(procedure)

      expect(photo_sent_to_partner).to include("byte_size" => blob.byte_size, "checksum" => blob.checksum)
      status, content = partner_request(:get, "/api/files/#{CGI.escape(photo_sent_to_partner['signed_id'])}", raw: true)
      expect(status).to eq(200)
      expect(Digest::MD5.base64digest(content)).to eq(photo_sent_to_partner["checksum"])
    end

    scenario "traitement trop long : l'envoi part, et une image à jour suit quand la photo change", :external_deps do
      blob = attach_photo(share!)
      travel(11.minutes) { deliver_to_partner(procedure) }
      expect(photo_sent_to_partner["checksum"]).to eq(Digest::MD5.base64digest(photo))

      BlobProcessorJob.perform_now(blob)
      deliver_to_partner(procedure)
      expect(photo_sent_to_partner["checksum"]).to eq(blob.reload.checksum)
    end

    scenario "à la réception, une annonce périmée est remplacée par l'image suivante au lieu de bloquer la démarche" do
      replica, shared = create_replica_from_partner!(procedure)
      template = create(:dossier, :en_construction, :with_individual, procedure:)
      file = fake_partner.serve_file(name: "piece_jointe", filename: "local.jpg", content: photo, content_type: "image/jpeg")
      snapshot = partner_dossier_snapshot(template, commentaires: [{ body: "Photo du local", attachments: [file] }])
      stale = snapshot.deep_dup
      stale["commentaires"].first["attachments"] = [file.merge("byte_size" => photo.bytesize - 10, "checksum" => "perimee")]

      send_from_partner(shared, ["dossier.message_posted", { snapshot: stale }])
      expect(shared.inbox_events.pluck(:status)).to eq(["received"])
      expect(copies(replica)).to be_empty

      send_from_partner(shared, ["dossier.files_updated", { snapshot: }])
      expect(shared.inbox_events.order(:sequence).pluck(:status)).to eq(["applied", "applied"])
      expect(copies(replica).sole.commentaires.sole.piece_jointe.first.checksum).to eq(file["checksum"])
    end
  end

  scenario "réponse 401 de l'autre instance : l'envoi reste en attente et repart seul (n° 3)" do
    dossier = share!
    DsFederation::Publisher.dossier_changed(dossier, "application_submitted")
    stub_request(:post, %r{instance-b\.test/api/federation/shared_procedures/[^/]+/events}).to_return(status: 401, body: '{"fault":"invalid credentials"}')
    deliver_to_partner(procedure)
    expect(shared_procedure.outbox_events.pluck(:status).uniq).to eq(["pending"])
    expect(shared_procedure.outbox_events.last.last_error).to include("401")

    fake_partner.install!(self)
    deliver_to_partner(procedure)
    expect(shared_procedure.outbox_events.pluck(:status, :last_error).uniq).to eq([["delivered", nil]])
  end

  context "décisions automatiques réservées à l'instance d'origine (n° 4)" do
    let(:sva_procedure) { create(:procedure, :published, :sva, :for_individual, administrateur:, instructeurs: [instructeur]) }
    let(:declarative_procedure) do
      create(:procedure, :published, :for_individual, declarative_with_state: "accepte", administrateur:, instructeurs: [instructeur])
    end

    def overdue_dossier(procedure)
      create(:dossier, :en_instruction, :with_individual, procedure:).tap do
        it.update_columns(sva_svr_decision_on: Date.current, depose_at: 3.months.ago, en_construction_at: 3.months.ago)
      end
    end

    scenario "SVA échu : l'origine accepte le dossier, pas la réplique, qui n'envoie aucun courriel" do
      original = overdue_dossier(sva_procedure)
      replica, shared = create_replica_from_partner!(sva_procedure)
      send_from_partner(shared, ["dossier.application_review_started", { snapshot: partner_dossier_snapshot(original) }])
      copy = copies(replica).sole

      clear_enqueued_jobs
      ProcedureSVASVRProcessDossierJob.perform_now(copy)
      expect(copy.reload).to be_en_instruction
      expect(enqueued_jobs.map { it["job_class"] }.grep(/Mail/)).to be_empty

      ProcedureSVASVRProcessDossierJob.perform_now(original)
      expect(original.reload).to be_accepte
    end

    scenario "la date de la décision automatique est recopiée, et une image qui l'ignore ne l'efface pas" do
      original = overdue_dossier(sva_procedure)
      ProcedureSVASVRProcessDossierJob.perform_now(original)
      replica, shared = create_replica_from_partner!(sva_procedure)
      snapshot = partner_dossier_snapshot(original.reload)
      send_from_partner(shared, ["dossier.application_approved", { snapshot: }])
      decided_at = original.sva_svr_decision_triggered_at
      expect(copies(replica).sole.sva_svr_decision_triggered_at).to be_within(1.second).of(decided_at)

      snapshot["attributes"]["sva_svr_decision_triggered_at"] = nil
      send_from_partner(shared, ["dossier.updated", { snapshot: }])
      expect(copies(replica).sole.sva_svr_decision_triggered_at).to be_within(1.second).of(decided_at)
    end

    scenario "démarche déclarative : le dossier déposé sur la réplique attend la décision de l'origine" do
      replica, = create_replica_from_partner!(declarative_procedure)
      dossier = create(:dossier, :brouillon, :with_individual, procedure: replica)
      dossier.passer_en_construction!
      ProcessStalledDeclarativeDossierJob.perform_now(dossier)
      expect(dossier.reload).to be_en_construction
    end

    scenario "démarche déclarative : l'origine décide dès qu'elle reçoit le dossier déposé sur la réplique" do
      template = create(:dossier, :en_construction, :with_individual, procedure: declarative_procedure)
      snapshot = partner_dossier_snapshot(template)
      template.destroy!
      DsFederation::Sharing.share!(declarative_procedure, partner)
      shared = DsFederation::SharedProcedure.find_by!(procedure_id: declarative_procedure.id)

      perform_enqueued_jobs(only: ProcessStalledDeclarativeDossierJob) do
        send_from_partner(shared, ["dossier.application_submitted", { snapshot: }])
      end
      expect(copies(declarative_procedure).sole).to be_accepte
      deliver_to_partner(declarative_procedure)
      expect(fake_partner.last_dossier_snapshot.dig("attributes", "state")).to eq("accepte")
    end
  end

  context "décision de la réplique et changement simultané de l'origine (n° 5)" do
    let(:label) { procedure.labels.first || create(:label, procedure:, name: "Urgent") }

    def decision_of_partner(seen_by_b)
      now = Time.current.as_json
      seen_by_b.except("compatible_state_ids").merge(
        "state_id" => "B-1", "base_state_id" => seen_by_b["state_id"],
        "attributes" => seen_by_b["attributes"].merge("state" => "accepte", "processed_at" => now),
        "traitements" => seen_by_b["traitements"] + [
          seen_by_b["traitements"].last.merge("state" => "accepte", "motivation" => "Accepté sur B", "processed_at" => now,
                                              "instructeur_email" => "instructeur-b@exemple.fr"),
        ]
      )
    end

    def dossier_seen_by_b
      dossier = share!(:en_instruction)
      DsFederation::Publisher.dossier_changed(dossier, "application_review_started")
      deliver_to_partner(procedure)
      [dossier, fake_partner.last_dossier_snapshot]
    end

    scenario "A n'a posé qu'une étiquette, écrit une annotation et archivé : la décision de B est gardée, avec ces éléments" do
      dossier, seen_by_b = dossier_seen_by_b
      DossierLabel.create!(dossier:, label:)
      dossier.private_flat_champs.first.update!(value: "Favorable")
      dossier.update!(archived: true, archived_at: Time.current)
      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot["compatible_state_ids"]).to include(seen_by_b["state_id"])

      send_from_partner(shared_procedure, ["dossier.application_approved", { snapshot: decision_of_partner(seen_by_b) }])

      dossier = Dossier.find(dossier.id)
      expect(shared_procedure.inbox_events.pluck(:status, :rejection_reason)).to eq([["applied", nil]])
      expect(dossier).to be_accepte
      expect(dossier.traitements.last.motivation).to eq("Accepté sur B")
      expect(dossier.labels).to eq([label])
      expect(dossier).to be_archived
      expect(dossier.private_flat_champs.first.value).to eq("Favorable")
      expect(record_of(dossier).version_vector["conflicts"]).to be_nil

      # Le résultat réuni repart vers B.
      deliver_to_partner(procedure)
      expect(fake_partner.last_dossier_snapshot).to include("base_state_id" => "B-1", "labels" => [label.name])
      expect(fake_partner.last_dossier_snapshot.dig("attributes", "state")).to eq("accepte")
    end

    scenario "A a aussi écrit à l'usager : la version de A l'emporte, comme avant" do
      dossier, seen_by_b = dossier_seen_by_b
      DossierLabel.create!(dossier:, label:)
      create(:commentaire, dossier:, instructeur:, body: "Il manque une pièce.")

      send_from_partner(shared_procedure, ["dossier.application_approved", { snapshot: decision_of_partner(seen_by_b) }])
      expect(dossier.reload).to be_en_instruction
      expect(record_of(dossier).version_vector["conflicts"]).to eq(1)
    end

    scenario "sur la réplique, l'étiquette venue de l'origine n'annule pas la décision que l'origine n'a pas encore reçue" do
      replica, shared = create_replica_from_partner!(procedure)
      replica_label = replica.labels.first || create(:label, procedure: replica, name: label.name)
      template = create(:dossier, :en_instruction, :with_individual, procedure:)
      first = partner_dossier_snapshot(template).merge("state_id" => "A-1", "base_state_id" => nil)
      send_from_partner(shared, ["dossier.application_review_started", { snapshot: first }])
      copy = copies(replica).sole
      copy.accepter!(instructeur:, motivation: "Accepté ici")
      copy.reload

      labelled = first.merge("state_id" => "A-2", "base_state_id" => "A-1", "compatible_state_ids" => ["A-1"], "labels" => [replica_label.name])
      send_from_partner(shared, ["dossier.labels_updated", { snapshot: labelled }])
      expect(copy.reload).to be_accepte
      expect(copy.labels).to eq([replica_label])

      # Changement de fond sur l'origine : elle l'emporte.
      changed = labelled.merge("state_id" => "A-3", "base_state_id" => "A-2", "compatible_state_ids" => nil)
      send_from_partner(shared, ["dossier.application_updated", { snapshot: changed }])
      expect(copy.reload).to be_en_instruction
    end
  end

  scenario "un dossier supprimé ici n'est pas recréé par les événements suivants (n° 6)" do
    replica, shared = create_replica_from_partner!(procedure)
    snapshot = partner_dossier_snapshot(create(:dossier, :en_construction, :with_individual, procedure:))
    send_from_partner(shared, ["dossier.application_submitted", { snapshot: }])
    copies(replica).sole.destroy!

    2.times { send_from_partner(shared, ["dossier.updated", { snapshot: snapshot.merge("labels" => []) }]) }
    expect(copies(replica)).to be_empty
    expect(shared.inbox_events.pluck(:status).uniq).to eq(["applied"])
  end

  scenario "le verrou de la réplique ne se contourne pas en changeant l'écriture de l'adresse (n° 14)" do
    replica, = create_replica_from_partner!(procedure)
    login_as administrateur.user, scope: :user
    id = replica.id.to_s
    ["#{id}-x", "%#{id[0].ord.to_s(16)}#{id[1..]}", "/#{id}", "#{id}%2Fexperts"].each do |written|
      page.driver.submit :patch, "/admin/procedures/#{written}", { procedure: { libelle: "Renommée sur la réplique" } }
      expect(replica.reload.libelle).to eq("Aide aux associations"), written
    end
    page.driver.submit :patch, "/admin/services/#{replica.service.id}-x", { service: { nom: "Renommé" } } if replica.service
    expect(replica.reload.service&.nom).not_to eq("Renommé")

    login_as create(:super_admin), scope: :super_admin
    page.driver.submit :post, "/manager/procedures/#{id}-x/hide_as_template", {}
    expect(page).to have_text("elle se modifie uniquement sur son instance d'origine")
    expect(replica.reload.hidden_at_as_template).to be_nil
  end

  context "partenaire enregistré une seconde fois (n° 15)" do
    def register_with(key)
      stub_request(:get, "#{DsFederationSpecHelpers::PARTNER_API_URL}/instance").to_return_json(body: {
        instance_id: DsFederationSpecHelpers::PARTNER_ID, api_url: DsFederationSpecHelpers::PARTNER_API_URL,
        protocol_version: DsFederation::PROTOCOL_VERSION, jwks: DsFederation::Keys.public_jwks(OpenSSL::PKey::EC.new(key)),
      })
      DsFederation::Instance.register!(DsFederationSpecHelpers::PARTNER_API_URL)
    end

    scenario "avec une autre clé, il repasse en attente d'approbation" do
      previous = partner.key_fingerprints
      expect(register_with(OpenSSL::PKey::EC.generate("prime256v1").to_pem)).to have_attributes(status: "pending", approved_at: nil)
      expect(partner.reload.key_fingerprints).not_to eq(previous)
    end

    scenario "avec la même clé et la même adresse, il reste approuvé" do
      expect(register_with(DsFederationSpecHelpers::PARTNER_KEY)).to be_active
    end
  end
end
