# frozen_string_literal: true

# Pannes de la passerelle WSO2 qui ressemblent à une réponse de l'instance partenaire (0.20.2).
# Le détail des réponses possibles est dans test/wso2_test.rb ; ici, la reprise dans le vrai Démarches Numériques.
describe "Reprise après une panne de la passerelle" do
  include ActiveJob::TestHelper

  let(:administrateur) { administrateurs.default }
  let(:procedure) { create(:procedure, :published, :for_individual, libelle: "Aide aux associations", administrateur:) }
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }
  let(:maintenance) { { status: 200, body: "<html>Maintenance en cours</html>", headers: { "Content-Type" => "text/html" } } }
  let(:route_supprimee) { { status: 404, body: '{"code":"404","type":"Status report","message":"Not Found"}' } }

  before do
    pair_partner!
    fake_partner
    allow(ClamavService).to receive(:safe_file?).and_return(true)
  end

  def outage!(response) = stub_request(:any, %r{\Ahttp://instance-b\.test/}).to_return(response)
  def problems = DsFederation::Supervision.rows.sole.problems

  # Ce que fait la tâche horaire de la gem.
  def hourly! = perform_enqueued_jobs(only: [DsFederation::DeliverJob, DsFederation::ApplyJob]) { DsFederation::Maintenance.deliver_pending! }

  scenario "envoi : page de maintenance puis route supprimée, tout repart à la tâche horaire suivante" do
    DsFederation::Sharing.share!(procedure, partner)
    dossier = create(:dossier, :en_construction, :with_individual, procedure:)
    DsFederation::Publisher.dossier_changed(dossier, "application_submitted")
    shared = DsFederation::SharedProcedure.find_by!(procedure_id: procedure.id)

    [maintenance, route_supprimee].each do |response|
      WebMock.reset_executed_requests!
      outage!(response)
      deliver_to_partner(procedure)
      expect(a_request(:post, %r{/events\z})).to have_been_made.once
      expect(shared.outbox_events.pluck(:status).uniq).to eq(["pending"])
      expect(problems).to be_empty
    end

    fake_partner.install!(self)
    clear_enqueued_jobs
    hourly!
    expect(shared.outbox_events.pluck(:status, :last_error).uniq).to eq([["delivered", nil]])
    expect(fake_partner.last_dossier_snapshot).to be_present
  end

  scenario "pièce jointe : accès refusé par la passerelle ou page de maintenance, le dossier arrive une fois la panne réglée" do
    replica, shared = create_replica_from_partner!(procedure)
    template = create(:dossier, :en_construction, :with_individual, procedure:)
    pdf = fake_partner.serve_file(name: "piece_jointe", filename: "statuts.pdf", content: "%PDF-1.7\ncontenu\n%%EOF", content_type: "application/pdf")
    snapshot = partner_dossier_snapshot(template, commentaires: [{ body: "Statuts", attachments: [pdf] }])

    outage!({ status: 403, body: '{"code":"900908","message":"Resource forbidden"}' })
    send_from_partner(shared, ["dossier.application_submitted", { snapshot: }])
    expect(shared.inbox_events.pluck(:status)).to eq(["received"])
    outage!(maintenance)
    apply_received(shared)
    expect(shared.inbox_events.pluck(:status)).to eq(["received"])

    fake_partner.install!(self)
    clear_enqueued_jobs
    hourly!
    expect(shared.inbox_events.pluck(:status, :rejection_reason)).to eq([["applied", nil]])
    copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
    expect(copy.commentaires.sole.piece_jointe.first.filename.to_s).to eq("statuts.pdf")
  end

  scenario "partage : une page de maintenance n'est pas prise pour la création de la réplique" do
    outage!(maintenance)
    expect { DsFederation::Sharing.share!(procedure, partner) }.to raise_error(DsFederation::Sharing::Failure, /HTTP 200/)
    expect(DsFederation::SharedProcedure.exists?(procedure_id: procedure.id)).to be(false)

    fake_partner.install!(self)
    expect(DsFederation::Sharing.share!(procedure, partner)).to be_persisted
  end
end
