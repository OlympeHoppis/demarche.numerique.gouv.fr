# frozen_string_literal: true

module DsFederation
  # Vrai pendant l'application d'un événement reçu : les points d'accroche
  # n'émettent alors aucun événement (pas de boucle A -> B -> A).
  class Current < ActiveSupport::CurrentAttributes
    attribute :applying
    # Fichiers non recopiés pendant l'application d'un événement (refusés par FilePolicy).
    attribute :file_notes
    # Ancienne adresse des usagers dont l'adresse vient de changer ({ user_id => e-mail }), jointe aux images de dossiers.
    attribute :previous_user_emails
    # États de partage des démarches, lus une fois par requête pour les badges (voir SharingStatus).
    attribute :sharing_kinds

    def self.applying?
      !!applying
    end
  end
end
