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
    with_applier(->(event) { seen << event.sequence }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal [1, 2], seen
    assert_equal %w[applied applied], @shared.inbox_events.order(:sequence).pluck(:status)
  end

  test "panne passagère : l'événement reste à appliquer et un nouvel essai est programmé" do
    with_applier(->(_) { raise DsFederation::Client::Failure.new("injoignable") }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[received received], @shared.inbox_events.order(:sequence).pluck(:status)
    assert_match(/nouvel essai/, @shared.inbox_events.find_by(sequence: 1).rejection_reason)
    assert_enqueued_jobs 1, only: DsFederation::ApplyJob
  end

  test "erreur définitive : l'événement est refusé et bloque les suivants" do
    with_applier(->(e) { raise ArgumentError, "image invalide" if e.sequence == 1 }) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_equal %w[rejected received], @shared.inbox_events.order(:sequence).pluck(:status)
    assert_enqueued_jobs 0, only: DsFederation::ApplyJob
  end

  test "une erreur annule aussi les écritures de l'événement" do
    with_applier(lambda do |e|
      User.create!(email: "ecrit-puis-annule@example.org")
      raise ArgumentError, "échec" if e.sequence == 1
    end) { DsFederation::ApplyJob.perform_now(@shared.id) }
    assert_not User.exists?(email: "ecrit-puis-annule@example.org")
  end
end
