# frozen_string_literal: true

module DsFederation
  # Vrai pendant l'application d'un événement reçu : les points d'accroche
  # n'émettent alors aucun événement (pas de boucle A -> B -> A).
  class Current < ActiveSupport::CurrentAttributes
    attribute :applying
    # Fichiers non recopiés pendant l'application d'un événement (refusés par FilePolicy).
    attribute :file_notes

    def self.applying?
      !!applying
    end
  end
end
