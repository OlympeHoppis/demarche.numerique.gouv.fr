# frozen_string_literal: true

require "test_helper"

class ReceiverTest < FederationTest
  setup do
    @shared = share!(create_procedure!, origin: @partner)
    @receiver = DsFederation::Receiver.new(shared_procedure: @shared, origin: @partner)
  end

  test "événements acceptés dans l'ordre, puis doublons reconnus" do
    events = [event_body(@shared, 2), event_body(@shared, 1)]
    result = @receiver.receive(events)
    assert_equal %w[accepted accepted], result.statuses.map { _1[:status] }
    assert_not result.gap?
    assert_enqueued_jobs 1, only: DsFederation::ApplyJob

    again = @receiver.receive(events)
    assert_equal %w[duplicate duplicate], again.statuses.map { _1[:status] }
    assert_equal 2, @shared.inbox_events.count
  end

  test "trou de séquence : séquence attendue renvoyée" do
    result = @receiver.receive([event_body(@shared, 2)])
    assert result.gap?
    assert_equal 1, result.expected_sequence
  end

  test "un ancien événement purgé puis renvoyé est un doublon, pas un trou" do
    @receiver.receive([event_body(@shared, 1), event_body(@shared, 2)])
    @shared.inbox_events.where(sequence: 1).delete_all
    result = @receiver.receive([event_body(@shared, 1)])
    assert_equal "duplicate", result.statuses.first[:status]
    assert_not result.gap?
  end

  test "événement d'une autre instance ou d'une autre démarche : refusé" do
    result = @receiver.receive([event_body(@shared, 1, origin: "intrus.test")])
    assert_equal "rejected", result.statuses.first[:status]
    bad = event_body(@shared, 1).merge("shared_procedure_id" => "sp_autre")
    assert_equal "rejected", @receiver.receive([bad]).statuses.first[:status]
  end
end
