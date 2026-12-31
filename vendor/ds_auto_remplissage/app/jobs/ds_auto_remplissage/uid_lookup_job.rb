# frozen_string_literal: true

# Cherche l'UID de l'usager dès la page « commencer » : il est déjà en cache quand le brouillon s'ouvre.
# Un échec est sans suite : l'annuaire est rappelé à l'ouverture du brouillon.
class DsAutoRemplissage::UidLookupJob < ApplicationJob
  discard_on ActiveJob::DeserializationError

  def perform(user)
    DsAutoRemplissage::UserData.uid_of(user)
  rescue DsAutoRemplissage::Failure => e
    Rails.logger.info("[ds_auto_remplissage] UID non trouvé à l'avance : #{e.message}")
  end
end
