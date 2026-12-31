# frozen_string_literal: true

# Indication de l'instructeur, à la place de celle de DN : ses textes parlent de « référentiel ».
class DsAutoRemplissage::PrefilledBadgeComponent < ApplicationComponent
  def initialize(champ:)
    @champ = champ
  end

  private

  def service = DsAutoRemplissage.config.service_name
  def tooltip_id = "tooltip-prefilled-#{@champ.id}"
end
