# frozen_string_literal: true

require "test_helper"

class ApplyJobTest < FederationTest
  setup do
    @shared = share!(create_procedure!, origin: @partner)
    DsFederation::Receiver.new(shared_procedure: @shared, origin: @partner).receive([1, 2].map { event_body(@shared, _1) })
    clear_enqueued_jobs
  end

  def with_applier(behaviour)
    original = DsFederation::Applier.method(:apply!)
    DsFederation::Applier.define_singleton_method(:apply!, &behaviour)
    yield
  ensure
    DsFederation::Applier.define_singleton_method(:apply!, original)
  end

  test "événements appliqués dans l'ordre" do
    seen = []
    with_applier(-> (event) { seen << event.sequence }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal [1, 2], seen
    assert_equal %w[applied applied], @shared.inbox_events.order(:sequence).pluck(:status)
  end

  test "panne passagère : l'événement reste à appliquer et un nouvel essai est programmé" do
    with_applier(-> (_) { raise DsFederation::Client::Failure.new("injoignable") }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[received received], @shared.inbox_events.order(:sequence).pluck(:status)
    assert_match(/nouvel essai/, @shared.inbox_events.find_by(sequence: 1).rejection_reason)
    assert_enqueued_jobs 1, only: DsFederation::ApplyJob
  end

  # Événements d'un même dossier (d1…) ou de la démarche, sans contenu réel : l'application est simulée.
  def receive(*subjects)
    from = @shared.last_received_sequence(@partner)
    events = subjects.each_with_index.map do |subject, i|
      type = subject == :procedure ? "procedure.updated" : "dossier.updated"
      event_body(@shared, from + i + 1, type:, payload: { "snapshot" => { "shared_id" => "sd_#{subject}" } })
    end
    DsFederation::Receiver.new(shared_procedure: @shared, origin: @partner).receive(events)
    clear_enqueued_jobs
  end

  def statuses = @shared.inbox_events.order(:sequence).where("sequence > 2").pluck(:status)

  test "erreur définitive : seul l'objet concerné est touché" do
    receive(:d1, :d2)
    with_applier(-> (e) { raise ArgumentError, "image invalide" if e.sequence == 3 }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[rejected applied], statuses
    assert_enqueued_jobs 0, only: DsFederation::ApplyJob
  end

  test "l'image suivante du même dossier remplace celle qui a été refusée" do
    receive(:d1, :d1)
    seen = []
    with_applier(-> (e) { seen << e.sequence; raise ArgumentError if e.sequence == 3 }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal [1, 2, 3, 4], seen
    assert_equal %w[applied applied], statuses
  end

  test "l'image suivante échoue aussi : les deux restent refusées" do
    receive(:d1, :d1)
    with_applier(-> (e) { raise ArgumentError if e.sequence > 2 }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[rejected rejected], statuses
  end

  test "image de démarche refusée : les dossiers suivants attendent, puis passent avec l'image suivante" do
    receive(:d1, :procedure, :d2)
    applier = -> (e) { raise ArgumentError if e.sequence == 4 }
    with_applier(applier) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[applied rejected received], statuses
    assert_enqueued_jobs 0, only: DsFederation::ApplyJob

    receive(:procedure)
    with_applier(applier) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[applied applied applied applied], statuses
  end

  test "panne passagère sur un dossier : les autres continuent, la suite du même dossier attend" do
    receive(:d1, :d2, :d1)
    applier = -> (e) { raise DsFederation::Client::Failure.new("injoignable") if e.sequence == 3 }
    with_applier(applier) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[received applied received], statuses
    assert_enqueued_jobs 1, only: DsFederation::ApplyJob
  end

  test "tâche horaire : pas de nouvelle série d'essais" do
    with_applier(-> (_) { raise DsFederation::Client::Failure.new("injoignable") }) { DsFederation::ApplyJob.perform_now(@shared.id, once: true) }
    assert_enqueued_jobs 0, only: DsFederation::ApplyJob
  end

  test "instance partenaire injoignable : on s'arrête après trois échecs de suite" do
    receive(:d1, :d2, :d3)
    seen = []
    with_applier(-> (e) { seen << e.sequence; raise DsFederation::Client::Failure.new("injoignable") }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal [1, 2, 3], seen
  end

  test "une erreur annule aussi les écritures de l'événement" do
    with_applier(lambda do |e|
      next unless e.sequence == 1

      User.create!(email: "ecrit-puis-annule@example.org")
      raise ArgumentError, "échec"
    end) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_not User.exists?(email: "ecrit-puis-annule@example.org")
  end
end
