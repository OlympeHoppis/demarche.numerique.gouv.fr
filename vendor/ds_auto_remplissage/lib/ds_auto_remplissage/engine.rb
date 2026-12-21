# frozen_string_literal: true

module DsAutoRemplissage
  class Engine < ::Rails::Engine
    # Les classes de DN sont chargées par Zeitwerk : les accroches sont posées une fois l'application prête,
    # et de nouveau à chaque rechargement en développement.
    config.to_prepare do
      DsAutoRemplissage::Hooks.install_clone!
      DsAutoRemplissage::Hooks.install_banner! if DsAutoRemplissage.enabled?
    end

    config.after_initialize do
      DsAutoRemplissage::Activation.declare! if DsAutoRemplissage.enabled?
    end
  end
end
