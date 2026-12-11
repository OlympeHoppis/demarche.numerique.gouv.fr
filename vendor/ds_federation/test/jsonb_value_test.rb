# frozen_string_literal: true

require "test_helper"

class JsonbValueTest < FederationTest
  test "forme stable et empreinte indépendante des jetons de téléchargement" do
    a = { b: [1, { "signed_id" => "x", "checksum" => "c" }], a: Time.utc(2026, 1, 1) }
    b = { "a" => "2026-01-01T00:00:00.000Z", "b" => [1, { "checksum" => "c", "signed_id" => "y" }] }
    assert_equal DsFederation::JsonbValue.digest(a), DsFederation::JsonbValue.digest(b)
    assert_equal({ "a" => 1, "b" => { "c" => 2, "d" => 3 } }, DsFederation::JsonbValue.normalize({ b: { d: 3, c: 2 }, a: 1 }))
    assert_equal DsFederation::ProcedureExtras.normalize({ z: 1, a: [2] }), DsFederation::JsonbValue.normalize({ "a" => [2], "z" => 1 })
  end
end

class SnapshotDedupeTest < FederationTest
  test "une image relue depuis l'outbox (jsonb) a la même empreinte que l'image d'origine" do
    shared = share!(create_procedure!)
    snapshot = { "attributes" => { "auto_archive_on" => Date.new(2027, 1, 31), "closed_at" => Time.current }, "files" => [{ "signed_id" => "x" }] }
    event = DsFederation::OutboxEvent.record!(shared_procedure: shared, event_type: "procedure.updated", payload: { snapshot: snapshot })
    stored = DsFederation::OutboxEvent.find(event.id).body.dig("payload", "snapshot")
    assert DsFederation::Publisher.same_as_last_sent?(shared, snapshot.deep_merge("files" => [{ "signed_id" => "y" }]))
    assert_equal DsFederation::JsonbValue.digest(snapshot), DsFederation::JsonbValue.digest(stored)
  end
end
