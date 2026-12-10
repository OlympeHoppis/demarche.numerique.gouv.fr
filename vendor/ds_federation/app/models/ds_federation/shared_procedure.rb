# frozen_string_literal: true

module DsFederation
  # Lien entre une démarche locale et sa réplique sur l'instance partenaire.
  class SharedProcedure < ApplicationRecord
    belongs_to :origin_instance, class_name: "DsFederation::Instance", optional: true # nil = démarche créée ici
    belongs_to :partner_instance, class_name: "DsFederation::Instance"
    has_many :outbox_events, dependent: :restrict_with_error
    has_many :inbox_events, dependent: :restrict_with_error
    has_many :shared_records, dependent: :restrict_with_error

    validates :shared_id, presence: true, uniqueness: true
    validates :status, inclusion: { in: %w[active suspended] }

    before_validation { self.shared_id ||= "sp_#{SecureRandom.uuid}" }

    scope :active, -> { where(status: "active") }

    def procedure
      ::Procedure.find_by(id: procedure_id) if procedure_id
    end

    def origin_here?
      origin_instance_id.nil?
    end

    # Réserve le prochain numéro de séquence (verrou de ligne : ordre strict, sans trou).
    def next_sequence!
      with_lock do
        increment!(:last_sequence)
        last_sequence
      end
    end

    # Dernière séquence appliquée depuis une instance donnée.
    def last_received_sequence(instance)
      inbox_events.where(origin_instance: instance).maximum(:sequence) || 0
    end
  end
end
