# frozen_string_literal: true

module DsFederation
  # Événement à envoyer à l'instance partenaire.
  # À créer dans la même transaction que l'action métier (outbox transactionnelle).
  class OutboxEvent < ApplicationRecord
    belongs_to :shared_procedure

    scope :pending, -> { where(status: "pending").order(:sequence) }

    validates :event_id, :event_type, :sequence, presence: true

    # Avec un bloc, le contenu (payload) est calculé après la réservation du numéro de séquence,
    # sous le verrou de la démarche : deux images concurrentes partent dans l'ordre où elles ont été prises.
    def self.record!(shared_procedure:, event_type:, subject: nil, actor: nil, payload: {})
      sequence = shared_procedure.next_sequence!
      payload = yield if block_given?
      event_id = Ulid.generate
      body = {
        event_id: event_id,
        protocol_version: PROTOCOL_VERSION,
        shared_procedure_id: shared_procedure.shared_id,
        origin_instance: DsFederation.config.instance_id,
        sequence: sequence,
        occurred_at: Time.current.utc.iso8601(3),
        type: event_type,
        subject: subject,
        actor: actor,
        payload: payload,
      }.compact
      event = create!(shared_procedure:, event_id:, sequence:, event_type:, body:)
      DeliverJob.enqueue_after_commit(shared_procedure)
      event
    end
  end
end
