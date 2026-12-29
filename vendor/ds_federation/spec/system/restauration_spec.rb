# frozen_string_literal: true

# Instance A (origine) restaurée seule depuis une sauvegarde : ce que B a gardé ne doit pas être écrasé (0.20.1).
# La numérotation des envois est vérifiée avec le vrai Receiver dans test/restoration_test.rb.
describe "Restauration d'une seule instance (0.20.1)" do
  include ActiveJob::TestHelper

  let(:administrateur) { administrateurs.default }
  let(:procedure) do
    create(:procedure, :published, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [administrateur.user.instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }
  let(:shared) { DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id) }
  let!(:dossiers) do
    pair_partner!
    fake_partner
    DsFederation::Sharing.share!(procedure, partner)
    create_list(:dossier, 2, :en_instruction, :with_individual, procedure:).each do |dossier|
      DsFederation::Publisher.dossier_changed(dossier, "application_submitted")
    end
  end
  let(:kept) { dossiers.first }

  before do
    deliver_to_partner(procedure)
    shared.outbox_events.update_all(created_at: 1.day.ago)
    # Trois envois faits après la sauvegarde : B les a, A ne les connaît plus.
    fake_partner.received_before_restoration = shared.reload.last_sequence + 3
    fake_partner.events.clear
  end

  def record_of(dossier) = DsFederation::SharedRecord.find_by!(record_type: "Dossier", record_id: dossier.id)

  def problems = DsFederation::Supervision.rows.find { it.shared == shared }.problems

  # Version de B : dossier accepté après la sauvegarde, sur un état que A a oublié.
  def later_version(dossier)
    snapshot = DsFederation::DossierSnapshot.build(dossier.reload, record_of(dossier).shared_id, shared_procedure: shared).as_json
    snapshot["attributes"].merge!("state" => "accepte", "motivation" => "Accepté après la sauvegarde")
    snapshot.merge("state_id" => DsFederation::Ulid.generate, "base_state_id" => DsFederation::Ulid.generate)
  end

  def report_from_partner(snapshot)
    at = Time.current.utc.iso8601(3)
    allow(self).to receive(:partner_event).and_wrap_original { |original, *args, **options| original.call(*args, **options).merge("occurred_at" => at) }
    send_from_partner(shared, ["sync.report", { dossiers: [{ shared_id: snapshot["shared_id"], fingerprint: DsFederation::Fingerprint.of(snapshot) }] }])
  end

  # Premier envoi après la restauration : le relevé de la comparaison, comme avec le bouton « Comparer ».
  def compare_from_here
    DsFederation::ReconcileJob.perform_now(shared.id)
    deliver_to_partner(procedure)
  end

  def reported = fake_partner.events.filter { it["type"] == "sync.report" }.flat_map { it.dig("payload", "dossiers").pluck("shared_id") }

  scenario "les envois repartent après le dernier numéro reçu par B, sans annoncer l'ancienne version des dossiers" do
    first = shared.last_sequence + 1
    compare_from_here
    expect(fake_partner.events.pluck("sequence")).to eq([first + 3, first + 4])
    expect(fake_partner.event_types).to eq(["sync.skipped", "procedure.updated"])
    expect(problems).to eq(recovering: 2)

    compare_from_here
    expect(reported).to be_empty
  end

  scenario "la version de B, plus récente, est redemandée puis reprise ici" do
    snapshot = later_version(kept)
    compare_from_here
    report_from_partner(snapshot)
    deliver_to_partner(procedure)
    expect(fake_partner.events.last).to include("type" => "sync.request", "payload" => { "dossiers" => [snapshot["shared_id"]] })

    send_from_partner(shared, ["dossier.resync", { snapshot: }])
    expect(kept.reload).to have_attributes(state: "accepte", motivation: "Accepté après la sauvegarde")

    report_from_partner(snapshot)
    expect(problems).to eq(recovering: 1)
    compare_from_here
    expect(reported).to eq([snapshot["shared_id"]])
  end

  scenario "une ancienne demande de B, rejouée, ne renvoie pas l'ancienne version" do
    id = record_of(kept).shared_id
    # Avant que A ait découvert qu'elle a été restaurée, puis après.
    2.times do
      send_from_partner(shared, ["sync.request", { dossiers: [id] }])
      deliver_to_partner(procedure)
    end
    expect(fake_partner.event_types.filter { it.start_with?("dossier.") }).to be_empty
    expect(problems).to eq(recovering: 2)
  end

  scenario "un dossier modifié ici depuis la restauration suit la règle habituelle : A l'emporte" do
    snapshot = later_version(kept)
    kept.update!(archived: true)
    deliver_to_partner(procedure)
    expect(fake_partner.last_dossier_snapshot).to include("shared_id" => snapshot["shared_id"])
    expect(problems).to eq(recovering: 1)

    send_from_partner(shared, ["dossier.accepte", { snapshot: }])
    expect(kept.reload.state).to eq("en_instruction")
  end

  scenario "un écart qui résiste au renvoi, ou trop ancien, revient à la règle habituelle" do
    snapshot = later_version(kept)
    compare_from_here
    2.times { report_from_partner(snapshot) }
    expect(problems).to eq(recovering: 1, gaps: 1)

    travel(8.days) { expect(problems.keys).not_to include(:recovering) }
  end
end
