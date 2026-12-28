# frozen_string_literal: true

require "test_helper"

class DeliverJobTest < FederationTest
  # Client simulé : chaque appel renvoie la réponse calculée par le bloc à partir des événements envoyés.
  class FakeClient
    attr_reader :calls

    def initialize(&responder)
      @responder = responder
      @calls = []
    end

    def post(_path, payload)
      @calls << payload[:events].map { _1["sequence"] }
      status, json = @responder.call(payload[:events], @calls.size)
      DsFederation::Client::Response.new(status, json)
    end
  end

  setup do
    @procedure = create_procedure!
    @shared = share!(@procedure)
  end

  def record(n, size: 10)
    n.times { DsFederation::OutboxEvent.record!(shared_procedure: @shared, event_type: "test.ping", payload: { data: "x" * size }) }
  end

  def run_with(client)
    clear_enqueued_jobs
    DsFederation::Instance.stub_any_instance_client(client) { DsFederation::DeliverJob.perform_now(@shared.id) }
  end

  def accept_all
    -> (events, _) { [200, { "results" => events.map { { "event_id" => _1["event_id"], "status" => "accepted" } } }] }
  end

  test "envoi groupé et marquage des événements livrés" do
    record(3)
    client = FakeClient.new(&accept_all)
    run_with(client)
    assert_equal [[1, 2, 3]], client.calls
    assert_equal 3, @shared.outbox_events.where(status: "delivered").count
  end

  test "les lots sont limités en taille" do
    record(4, size: 1000)
    DsFederation.config.max_batch_bytes = 3000
    client = FakeClient.new(&accept_all)
    run_with(client)
    assert_equal [[1, 2], [3, 4]], client.calls
  ensure
    DsFederation.config.max_batch_bytes = 5 * 1024 * 1024
  end

  test "événement refusé puis trou de séquence : envoi suspendu, sans boucle" do
    record(3)
    client = FakeClient.new do |events, _|
      results = events.map do |e|
        e["sequence"] == 1 ? { "event_id" => e["event_id"], "status" => "rejected", "reason" => "invalide" } : nil
      end.compact
      [409, { "results" => results, "expected_sequence" => 1 }]
    end
    run_with(client)
    assert_equal 1, client.calls.size
    assert_equal "failed", @shared.outbox_events.find_by(sequence: 1).status
    assert_enqueued_jobs 0, only: DsFederation::DeliverJob
  end

  test "trou de séquence chez le partenaire : renvoi depuis la séquence attendue" do
    record(3)
    @shared.outbox_events.where(sequence: [1, 2]).update_all(status: "delivered")
    client = FakeClient.new do |events, call|
      if call == 1
        [409, { "results" => [], "expected_sequence" => 2 }]
      else
        accept_all.call(events, call)
      end
    end
    run_with(client)
    assert_equal [[3], [2, 3]], client.calls
    assert_equal 3, @shared.outbox_events.where(status: "delivered").count
  end

  test "413 : nouvel essai événement par événement" do
    record(2)
    client = FakeClient.new { |events, call| events.size > 1 ? [413, {}] : accept_all.call(events, call) }
    run_with(client)
    assert_equal [[1, 2], [1], [2]], client.calls
  end

  test "partenaire injoignable : nouvel essai programmé" do
    record(1)
    client = Object.new
    def client.post(*) = raise(DsFederation::Client::Failure, "injoignable")
    run_with(client)
    assert_enqueued_jobs 1, only: DsFederation::DeliverJob
    assert_equal "pending", @shared.outbox_events.first.status
  end
end

# Remplace le client HTTP de toutes les instances le temps d'un bloc.
class DsFederation::Instance
  def self.stub_any_instance_client(client)
    original = instance_method(:client)
    define_method(:client) { client }
    yield
  ensure
    define_method(:client, original)
  end
end
