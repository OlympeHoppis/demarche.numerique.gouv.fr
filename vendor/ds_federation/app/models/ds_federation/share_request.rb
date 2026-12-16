# frozen_string_literal: true

module DsFederation
  # Partage activé sur une démarche pas encore publiée : la réplique est créée à la publication
  # (voir Sharing.fulfill_request). Tant que la démarche n'est pas publiée, le partage se désactive
  # en supprimant cette demande.
  class ShareRequest < ApplicationRecord
    belongs_to :partner_instance, class_name: "DsFederation::Instance"

    validates :procedure_id, presence: true, uniqueness: true
  end
end
