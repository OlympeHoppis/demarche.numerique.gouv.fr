# frozen_string_literal: true

require "ds_offline/hooks"

module DsOffline
  class Engine < ::Rails::Engine
    # Les classes de DN (types de champ, tâches, composants) sont chargées par Zeitwerk :
    # les accroches sont posées une fois l'application prête, et de nouveau à chaque rechargement en développement.
    config.to_prepare do
      DsOffline::Hooks.install! if DsOffline.enabled?
    end

    # Bouton du menu La Suite dans l'en-tête de DN remplacé par un gabarit vide (voir app/view_overrides).
    config.after_initialize do
      if DsOffline.enabled? && DsOffline.config.masquer_la_suite
        overrides = DsOffline::Engine.root.join("app/view_overrides").to_s
        ActiveSupport.on_load(:action_controller) do
          prepend_view_path(overrides) if respond_to?(:prepend_view_path) && view_paths.map(&:to_s).exclude?(overrides)
        end
      end
    end
  end
end
