# frozen_string_literal: true

# Modifications de l'auto-remplissage, à la suite de celles que DN liste avant une publication.
class DsAutoRemplissage::RevisionChangesComponent < ApplicationComponent
  def initialize(changes:)
    @changes = changes
  end

  private

  def message(change)
    key = if change.to.nil?
      ".removed"
    else
      change.from.nil? ? ".added" : ".changed"
    end
    t(key, label: change.label, service: DsAutoRemplissage.config.service_name)
  end
end
