# frozen_string_literal: true

require "test_helper"

class MaintenanceTest < FederationTest
  test "purge : garde la dernière image de démarche envoyée et le dernier événement reçu" do
    procedure = create_procedure!
    shared = share!(procedure)
    old = 200.days.ago
    DsFederation::OutboxEvent.record!(shared_procedure: shared, event_type: "procedure.updated", payload: { snapshot: { "a" => 1 } })
    DsFederation::OutboxEvent.record!(shared_procedure: shared, event_type: "dossier.updated", payload: {})
    DsFederation::OutboxEvent.record!(shared_procedure: shared, event_type: "dossier.updated", payload: {})
    shared.outbox_events.update_all(status: "delivered", delivered_at: old)

    DsFederation::Receiver.new(shared_procedure: shared, origin: @partner).receive([1, 2].map { event_body(shared, _1) })
    shared.inbox_events.update_all(status: "applied", applied_at: old)

    result = DsFederation::Maintenance.purge!(90.days.ago)
    assert_equal({ outbox: 2, inbox: 1 }, result)
    assert_equal ["procedure.updated"], shared.outbox_events.pluck(:event_type)
    assert_equal [2], shared.inbox_events.pluck(:sequence)
    assert_equal 2, shared.last_received_sequence(@partner)
  end
end
