# frozen_string_literal: true

require "ds_keycloak/client"
require "ds_keycloak/id_token_store"
require "ds_keycloak/login_button"
require "ds_keycloak/hooks"

module DsKeycloak
  class Engine < ::Rails::Engine
    # Tâche de copie de la migration : bin/rails ds_keycloak:install:migrations
    engine_name "ds_keycloak"

    # Les routes sont ajoutées par la gem elle-même, avant celles de l'application :
    # aucune modification de config/routes.rb dans Démarches Numériques.
    initializer "ds_keycloak.routes" do |app|
      next unless DsKeycloak.enabled?

      app.routes.prepend do
        get "keycloak/login", to: "ds_keycloak/sessions#login", as: :ds_keycloak_login
        get "keycloak/callback", to: "ds_keycloak/sessions#callback", as: :ds_keycloak_callback
        # Appelée par Keycloak, de serveur à serveur, quand une session y est fermée (« Backchannel logout URL » du client).
        post "keycloak/backchannel_logout", to: "ds_keycloak/backchannel_logouts#create", as: :ds_keycloak_backchannel_logout

        # Entrées de FranceConnect et de ProConnect : toutes mènent à Keycloak.
        # Les pages « commencer » de DN mémorisent la démarche puis y renvoient : le retour se fait donc sur la démarche.
        %w[france_connect france_connect_plus pro_connect pro_connect/login pro_connect/required].each do |path|
          get path, to: "ds_keycloak/sessions#login", as: nil
        end
        # Retours de FranceConnect et de ProConnect désactivés.
        %w[france_connect/callback france_connect_plus/callback pro_connect/callback].each do |path|
          get path, to: redirect("/keycloak/login"), as: nil
        end

        # Connexion exclusive : plus de mot de passe, d'inscription ni de réinitialisation dans DN.
        if DsKeycloak.exclusive?
          %w[users/sign_in users/sign_up users/password/new users/password/edit].each do |path|
            get path, to: "ds_keycloak/sessions#login", as: nil
          end
          %w[users/sign_in users users/password].each do |path|
            post path, to: redirect("/keycloak/login", status: 303), as: nil
          end
          match "users/password", to: redirect("/keycloak/login", status: 303), via: [:put, :patch], as: nil

          # Liens d'activation et d'invitation d'expert : DN y fait choisir un mot de passe, puis ouvre une session.
          %w[users/activate gestionnaires/activate].each do |path|
            get path, to: "ds_keycloak/sessions#login", as: nil
            patch path, to: redirect("/keycloak/login", status: 303), as: nil
          end
          match "procedures/:procedure_id/avis/:id/sign_up", to: "ds_keycloak/sessions#expert_invitation", via: [:get, :post], as: nil
        end
      end
    end

    initializer "ds_keycloak.profile_email_guard" do |app|
      app.middleware.use DsKeycloak::ProfileEmailGuard if DsKeycloak.enabled? && DsKeycloak.config.profile_email_change == "blocked"
    end

    # Bloc FranceConnect des pages de DN remplacé par le bouton Keycloak (voir app/view_overrides).
    # Posé après les chemins de l'application pour passer devant ses vues.
    config.after_initialize do
      if DsKeycloak.enabled?
        overrides = DsKeycloak::Engine.root.join("app/view_overrides").to_s
        ActiveSupport.on_load(:action_controller) do
          prepend_view_path(overrides) if respond_to?(:prepend_view_path) && view_paths.map(&:to_s).exclude?(overrides)
        end
      end
    end

    # Accroches posées une fois les routes chargées : les contrôleurs de DN ont besoin des aides de Devise
    # (current_user…), définies par devise_for au chargement des routes.
    config.after_routes_loaded do
      DsKeycloak::Hooks.install! if DsKeycloak.enabled?
    end

    # Les jetons de Keycloak ne doivent pas apparaître dans les journaux.
    initializer "ds_keycloak.filter_parameters" do |app|
      app.config.filter_parameters += [:id_token_hint, :logout_token]
    end
  end
end
