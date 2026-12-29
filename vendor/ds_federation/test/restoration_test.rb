# frozen_string_literal: true

require "test_helper"

# Une seule des deux instances restaurée depuis une sauvegarde (0.20.1). Le partenaire est joué par le vrai Receiver,
# sur une seconde démarche partagée de la même base (« mirror »).
class RestorationTest < FederationTest
  class ReceivingClient
    attr_reader :statuses

    def initialize(mirror, partner)
      @receiver = DsFederation::Receiver.new(shared_procedure: mirror, origin: partner)
      @changes = { "shared_procedure_id" => mirror.shared_id, "origin_instance" => partner.identifier }
      @statuses = []
    end

    def post(_path, payload)
      result = @receiver.receive(payload[:events].map { _1.deep_stringify_keys.merge(@changes) })
      @statuses << (result.gap? ? 409 : 200)
      DsFederation::Client::Response.new(@statuses.last, JSON.parse(result.to_h.to_json))
    end
  end

  setup do
    @shared = share!(create_procedure!)
    @mirror = share!(create_procedure!, origin: @partner)
    @client = ReceivingClient.new(@mirror, @partner)
  end

  def record(*names, type: "test.ping")
    names.map { DsFederation::OutboxEvent.record!(shared_procedure: @shared, event_type: type, payload: { name: _1 }) }
  end

  def deliver
    original = DsFederation::Instance.instance_method(:client)
    client = @client
    DsFederation::Instance.define_method(:client) { client }
    DsFederation::DeliverJob.perform_now(@shared.id)
  ensure
    DsFederation::Instance.define_method(:client, original)
  end

  # Remet les envois de cette instance dans l'état qu'ils ont au moment de l'appel, après le bloc.
  def restore_after
    rows = DsFederation::OutboxEvent.where(shared_procedure_id: @shared.id).map(&:attributes)
    last = @shared.reload.last_sequence
    yield
    DsFederation::OutboxEvent.where(shared_procedure_id: @shared.id).delete_all
    DsFederation::OutboxEvent.insert_all!(rows) if rows.any?
    @shared.update_columns(last_sequence: last)
  end

  def received = @mirror.inbox_events.order(:sequence).map { _1.body.dig("payload", "name") }

  test "après une restauration, les nouveaux envois repartent après le dernier numéro reçu par l'autre instance" do
    record("a", "b")
    deliver
    restore_after do
      record("perdu 1", "perdu 2", "perdu 3")
      deliver
    end

    record("nouveau 1", "nouveau 2")
    deliver
    assert_equal ["a", "b", "perdu 1", "perdu 2", "perdu 3", "nouveau 1", "nouveau 2"], received
    assert_equal [1, 2, 6, 7], @shared.outbox_events.order(:sequence).pluck(:sequence)
    assert_equal [6, 7], @shared.outbox_events.order(:sequence).last(2).map { _1.body["sequence"] }
    assert_equal ["delivered"], @shared.outbox_events.distinct.pluck(:status)
    assert_equal 7, @shared.reload.last_sequence

    record("suite")
    deliver
    assert_equal "suite", received.last
  end

  test "plus de nouveaux envois que d'envois perdus : aucun n'est ignoré" do
    record("a")
    deliver
    restore_after do
      record("perdu 1", "perdu 2")
      deliver
    end

    record("n1", "n2", "n3", "n4", "n5")
    deliver
    assert_equal %w[n1 n2 n3 n4 n5], received.last(5)
    assert_equal 8, @shared.reload.last_sequence
  end

  test "un envoi en attente dans la sauvegarde et livré depuis est reconnu, seuls les suivants changent de numéro" do
    record("a")
    deliver
    record("en attente")
    restore_after do
      record("perdu")
      deliver
    end

    record("nouveau")
    deliver
    assert_equal ["a", "en attente", "perdu", "nouveau"], received
    assert_equal [1, 2, 4], @shared.outbox_events.order(:sequence).pluck(:sequence)
  end

  test "un numéro repris est reconnu même si l'événement d'origine a été purgé" do
    record("a")
    deliver
    travel(1.minute) { restore_after { record("perdu 1", "perdu 2") && deliver } }
    DsFederation::InboxEvent.where(shared_procedure_id: @mirror.id, sequence: ..2).delete_all

    travel(1.hour) do
      record("nouveau")
      deliver
    end
    assert_equal ["perdu 2", "nouveau"], received
  end

  test "un renvoi ordinaire, même d'un événement purgé, reste un doublon" do
    record("a", "b", "c")
    deliver
    DsFederation::InboxEvent.where(shared_procedure_id: @mirror.id, sequence: 1).delete_all
    @shared.outbox_events.update_all(status: "pending")
    @client.statuses.clear
    deliver
    assert_equal [200], @client.statuses
    assert_equal %w[b c], received
    assert_equal 3, @shared.reload.last_sequence
  end

  test "l'instance restaurée retrouve ce que l'autre lui avait envoyé depuis la sauvegarde" do
    record("a", "b", "c")
    deliver
    DsFederation::InboxEvent.where(shared_procedure_id: @mirror.id, sequence: 2..).delete_all # le partenaire est restauré
    record("d")
    deliver
    assert_equal %w[a b c d], received
  end
end
