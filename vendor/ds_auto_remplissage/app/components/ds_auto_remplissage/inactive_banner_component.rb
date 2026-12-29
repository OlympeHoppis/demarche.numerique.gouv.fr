# frozen_string_literal: true

# Bandeau rouge de la page de gestion : des champs utilisent l'auto-remplissage, mais il n'est pas actif
# pour cette démarche (désactivée par un super-admin, ou clonée et jamais activée).
class DsAutoRemplissage::InactiveBannerComponent < ApplicationComponent
  def initialize(procedure:)
    @procedure = procedure
  end

  def render?
    DsAutoRemplissage.fills? &&
      !DsAutoRemplissage::Activation.active?(@procedure) &&
      DsAutoRemplissage::ConfiguredChamps.any?(@procedure)
  end

  private

  def service_name = DsAutoRemplissage.config.service_name
end
