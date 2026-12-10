# frozen_string_literal: true

module DsFederation
  # Événement reçu d'une instance partenaire. L'unicité (instance, event_id) garantit l'idempotence.
  class InboxEvent < ApplicationRecord
    belongs_to :origin_instance, class_name: "DsFederation::Instance"
    belongs_to :shared_procedure

    validates :event_id, :event_type, :sequence, presence: true
  end
end
