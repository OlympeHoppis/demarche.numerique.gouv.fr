# frozen_string_literal: true

module DsAutoRemplissage
  class Engine < ::Rails::Engine
    # Page « pas de compte » : routes ajoutées par la gem, sans modifier config/routes.rb dans DN.
    initializer "ds_auto_remplissage.routes" do |app|
      next unless DsAutoRemplissage.enabled?

      app.routes.prepend do
        scope "dossiers/:dossier_id/auto-remplissage", controller: "ds_auto_remplissage/accounts" do
          get "", action: :show, as: :ds_auto_remplissage_account
          post "continuer", action: :retry, as: :ds_auto_remplissage_retry
          post "ignorer", action: :skip, as: :ds_auto_remplissage_skip
        end
      end
    end

    # Les classes de DN sont chargées par Zeitwerk : les accroches sont posées une fois l'application prête,
    # et de nouveau à chaque rechargement en développement.
    config.to_prepare do
      DsAutoRemplissage::Hooks.install_clone!
      DsAutoRemplissage::Hooks.install_options!
      if DsAutoRemplissage.enabled?
        DsAutoRemplissage::Hooks.install_banner!
        DsAutoRemplissage::Hooks.install_editor!
        DsAutoRemplissage::Hooks.install_user_pages!
      end
    end

    config.after_routes_loaded do
      DsAutoRemplissage::Hooks.routes_loaded! if DsAutoRemplissage.enabled?
    end

    config.after_initialize do
      DsAutoRemplissage::Activation.declare! if DsAutoRemplissage.enabled?
    end
  end
end
