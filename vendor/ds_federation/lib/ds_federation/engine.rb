# frozen_string_literal: true

module DsFederation
  class Engine < ::Rails::Engine
    isolate_namespace DsFederation

    # Les routes sont ajoutées par la gem elle-même :
    # aucune modification de config/routes.rb dans l'application.
    initializer "ds_federation.routes" do |app|
      if DsFederation.enabled?
        mount_path = DsFederation.config.mount_path
        app.routes.prepend do
          mount DsFederation::Engine => mount_path, as: "ds_federation"

          # API des fichiers (contenu seul), à part de l'API des événements.
          scope path: DsFederation.config.file_mount_path, module: "ds_federation/remote", as: "ds_federation_files" do
            get ":token", to: "files#content", constraints: { token: %r{[^/]+} }, as: :content
          end

          # Page « Partage » d'une démarche, à côté des pages d'administration existantes.
          get "admin/procedures/:procedure_id/partage", to: "ds_federation_admin/shares#show", as: :ds_federation_procedure_share
          post "admin/procedures/:procedure_id/partage", to: "ds_federation_admin/shares#create"

          # Droit de partage d'un administrateur, depuis sa fiche du manager.
          post "manager/administrateurs/:administrateur_id/partage", to: "ds_federation_manager/sharing_rights#create", as: :ds_federation_manager_sharing_right
          delete "manager/administrateurs/:administrateur_id/partage", to: "ds_federation_manager/sharing_rights#destroy"

          # Supervision des démarches partagées, dans le manager.
          get "manager/demarches_partagees", to: "ds_federation_manager/supervision#index", as: :ds_federation_supervision
          post "manager/demarches_partagees", to: "ds_federation_manager/supervision#update"
        end
      end
    end

    # Réplique en consultation seule pour les administrateurs (voir ReplicaGuard).
    initializer "ds_federation.replica_guard" do |app|
      app.middleware.use DsFederation::ReplicaGuard if DsFederation.enabled?
    end

    # Adresse e-mail gérée par le fournisseur de connexion : pas de changement depuis le profil (voir ProfileEmailGuard).
    # Indépendant du partage : s'applique même si la fédération est désactivée.
    initializer "ds_federation.profile_email_guard" do |app|
      app.middleware.use DsFederation::ProfileEmailGuard if DsFederation.config.profile_email_change == "blocked"
    end

    # Les images de démarches et de dossiers contiennent des données personnelles :
    # elles ne doivent pas apparaître dans les journaux des requêtes.
    initializer "ds_federation.filter_parameters" do |app|
      app.config.filter_parameters += [:snapshot]
    end

    # Points d'accroche sur le code de Démarches Numériques (voir lib/ds_federation/hooks.rb).
    config.to_prepare do
      # DN programme les tâches déjà chargées (Cron::CronJob.descendants) et retire les autres de Redis : celles de la gem
      # doivent être connues même quand le code n'est pas chargé en bloc (bin/rails jobs:schedule).
      if DsFederation.enabled? && "Cron::CronJob".safe_constantize
        Cron::DsFederationHourlyJob
        Cron::DsFederationNightlyJob
      end
      DsFederation::Hooks.install! if DsFederation.enabled?
      # Décisions automatiques réservées à l'instance d'origine (voir AutomaticDecisions).
      DsFederation::AutomaticDecisions.install! if DsFederation.enabled?
      # Courriels d'expiration : une seule instance écrit à l'usager (voir Expiration).
      DsFederation::Expiration.install! if DsFederation.enabled?
      # Fichiers déposés dans l'interface pour une démarche partagée (voir UploadPolicy).
      DsFederation::UploadPolicy.install! if DsFederation.enabled?
      # Réplique : mutations GraphQL de démarche refusées (voir GraphqlGuard).
      DsFederation::GraphqlGuard.install! if DsFederation.enabled?
      # Carte « Partage », badges des listes, droit de partage dans le manager (voir AdminViews).
      DsFederation::AdminViews.install! if DsFederation.enabled?
      # Indépendant du partage : s'applique même si la fédération est désactivée.
      DsFederation::TypeChampMasking.install!
    end

    # Carte « Partage » : accroche du contrôleur de DN, posée une fois les routes chargées (voir AdminViews.routes_loaded!).
    config.after_routes_loaded do
      DsFederation::AdminViews.routes_loaded! if DsFederation.enabled?
    end
  end
end
