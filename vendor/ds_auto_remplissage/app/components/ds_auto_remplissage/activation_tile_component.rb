# frozen_string_literal: true

# Tuile « Auto-remplissage » de la page de gestion, dans « Autres paramètres ».
class DsAutoRemplissage::ActivationTileComponent < ApplicationComponent
  def initialize(procedure:)
    @procedure = procedure
  end

  # Sans URL d'API (instance B), l'auto-remplissage ne peut pas être activé.
  def render? = DsAutoRemplissage::ActivationRequest.available?

  private

  def badge
    return { label: t(".active"), variant: :success } if DsAutoRemplissage::Activation.active?(@procedure)

    pending = DsAutoRemplissage::ActivationRequest.last_pending(@procedure)
    pending ? { label: t(".pending", date: l(pending.created_at.to_date)), variant: :info } : { label: t(".inactive") }
  end
end
