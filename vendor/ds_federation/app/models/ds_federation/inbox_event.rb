# frozen_string_literal: true

module DsFederation
  # Événement reçu d'une instance partenaire. L'unicité (instance, event_id) garantit l'idempotence.
  # Statuts : received (à appliquer), applied, rejected (erreur), ignored (écarté à la main dans le manager).
  class InboxEvent < ApplicationRecord
    belongs_to :origin_instance, class_name: "DsFederation::Instance"
    belongs_to :shared_procedure

    validates :event_id, :event_type, :sequence, presence: true

    # Objet concerné. Un événement refusé ne retient que cet objet, et l'image suivante du même objet le remplace.
    def subject_key
      return "procedure" if procedure_image?
      return "status" if ProcedureStatus::EVENTS.include?(event_type)

      id = dossier_shared_id
      id ? "dossier:#{id}" : "event:#{event_id}"
    end

    # Image de la démarche : les dossiers qui suivent s'appuient sur elle.
    def procedure_image?
      Applier::PROCEDURE_EVENTS.include?(event_type)
    end

    def dossier_shared_id
      event_type.start_with?("dossier.") ? snapshot["shared_id"].presence&.to_s : nil
    end

    def snapshot
      image = body.is_a?(Hash) ? body.dig("payload", "snapshot") : nil
      image.is_a?(Hash) ? image : {}
    end
  end
end
