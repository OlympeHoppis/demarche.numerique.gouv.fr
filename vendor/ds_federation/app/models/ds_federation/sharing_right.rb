# frozen_string_literal: true

module DsFederation
  # Droit d'activer le partage d'une démarche, donné à un administrateur par un super-admin.
  # Le retirer n'arrête pas les partages en place : il empêche seulement d'en activer de nouveaux.
  class SharingRight < ApplicationRecord
    validates :administrateur_id, presence: true, uniqueness: true

    def self.granted?(administrateur)
      return true unless DsFederation.config.sharing_right_required?
      return false if administrateur.nil?

      exists?(administrateur_id: administrateur.id)
    end
  end
end
