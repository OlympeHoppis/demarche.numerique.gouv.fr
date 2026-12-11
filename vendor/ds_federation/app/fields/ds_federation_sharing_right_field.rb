# frozen_string_literal: true

require "administrate/field/base"

# Champ « Partage de démarches » de la fiche d'un administrateur dans le manager (voir DsFederation::AdminViews).
# Sa valeur est le DsFederation::SharingRight de l'administrateur, ou nil.
class DsFederationSharingRightField < Administrate::Field::Base
  def granted?
    data.present?
  end

  def administrateur
    resource
  end
end
