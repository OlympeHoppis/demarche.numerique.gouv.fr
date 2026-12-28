# frozen_string_literal: true

module DsFederation
  # Tout se règle par variables d'environnement, pour n'avoir aucun fichier
  # à ajouter dans l'application hôte.
  class Configuration
    # Chemins (après /admin/procedures/<id>) encore modifiables par un administrateur sur une réplique :
    # instructeurs des groupes et réaffectation de dossiers, experts, exports et archives (consultation).
    DEFAULT_REPLICA_ADMIN_ALLOWED = [
      %q{\A/groupe_instructeurs/\d+/(add_instructeurs|remove_instructeur|reaffecter)\z},
      %q{\A/groupe_instructeurs/(add_instructeur_to_all_groupes|remove_instructeur_from_all_groupes)\z},
      %q{\A/experts(/\d+)?\z},
      %q{\A/exports/download\z},
      %q{\A/archives\z},
    ].join(",").freeze

    attr_accessor :enabled, :instance_id, :api_url, :private_key_pem,
      :mount_path, :file_mount_path, :queue_name, :admin_parent_controller, :token_ttl, :clock_skew, :max_batch_size, :http_timeout,
      :hidden_type_champs, :max_batch_bytes, :allow_http, :replica_admin_allowed, :upload_policy, :replica_graphql_allowed, :profile_email_change,
      :sharing_right, :manager_parent_controller, :files_url, :wso2_token_url, :wso2_basic,
      :purge_days, :alert_emails, :alert_delay

    def initialize
      @enabled = ENV.fetch("DS_FEDERATION_ENABLED", "false") == "true"
      @instance_id = ENV["DS_FEDERATION_INSTANCE_ID"]
      @api_url = ENV["DS_FEDERATION_API_URL"]
      # Les fichiers .env ne gèrent pas toujours les retours à la ligne : on accepte "\n" littéraux.
      @private_key_pem = ENV["DS_FEDERATION_PRIVATE_KEY"]&.gsub("\\n", "\n")
      @mount_path = ENV.fetch("DS_FEDERATION_MOUNT_PATH", "/api/federation")
      # API des fichiers : même chemin sur les deux instances (l'instance partenaire y est jointe
      # sur l'hôte de son DS_FEDERATION_API_URL).
      @file_mount_path = ENV.fetch("DS_FEDERATION_FILE_MOUNT_PATH", "/api/files").chomp("/")
      # Adresse publique de l'API des fichiers de cette instance, annoncée à l'appairage (GET /instance).
      # À régler quand l'instance est derrière une passerelle (WSO2) ; sinon l'hôte de DS_FEDERATION_API_URL + /api/files.
      @files_url = ENV["DS_FEDERATION_FILES_URL"].presence&.chomp("/")
      # Passerelle WSO2 devant l'API de l'instance PARTENAIRE (voir Wso2) : point /token et basic de sa passerelle.
      @wso2_token_url = ENV["DS_FEDERATION_WSO2_TOKEN_URL"].presence
      @wso2_basic = ENV["DS_FEDERATION_WSO2_BASIC"].to_s.strip.delete_prefix("Basic ").strip.presence
      @queue_name = ENV.fetch("DS_FEDERATION_QUEUE", "default") # file déjà écoutée par Sidekiq dans Démarches Numériques
      # Contrôleur dont hérite la page « Partage » : il fournit l'authentification
      # de l'administrateur, la mise en page et retrieve_procedure.
      @admin_parent_controller = ENV.fetch("DS_FEDERATION_ADMIN_PARENT_CONTROLLER", "Administrateurs::AdministrateurController")
      # Types ou catégories de champ retirés du menu de l'éditeur (voir TypeChampMasking).
      @hidden_type_champs = ENV.fetch("DS_FEDERATION_HIDDEN_TYPE_CHAMPS", "france_connect,rna,rnf,annuaire_education,epci")
        .split(",").map(&:strip).reject(&:empty?)
      @token_ttl = 5 * 60
      @clock_skew = 30
      @max_batch_size = 100
      # Taille maximale d'un envoi d'événements (images de dossiers volumineuses) : 5 Mo par défaut.
      # Le serveur web de l'instance partenaire doit accepter des corps au moins aussi gros.
      @max_batch_bytes = ENV.fetch("DS_FEDERATION_MAX_BATCH_BYTES", 5 * 1024 * 1024).to_i
      # Appairage d'une instance en http:// (sans chiffrement) : refusé en production sauf si autorisé.
      @allow_http = ENV["DS_FEDERATION_ALLOW_HTTP"] == "true"
      # Écritures encore permises aux administrateurs sur une réplique (voir ReplicaGuard) :
      # instructeurs des groupes et experts, propres à chaque instance.
      allowed = ENV.fetch("DS_FEDERATION_REPLICA_ADMIN_ALLOWED", DEFAULT_REPLICA_ADMIN_ALLOWED)
      @replica_admin_allowed = allowed == "none" ? [] : allowed.split(",").map(&:strip).reject(&:empty?).map { Regexp.new(_1) }
      @http_timeout = 10
      # Fichiers déposés dans l'interface pour une démarche partagée : mêmes règles que l'API des fichiers
      # (voir UploadPolicy). « shared » (défaut) ou « off ».
      @upload_policy = ENV.fetch("DS_FEDERATION_UPLOAD_POLICY", "shared")
      # Mutations GraphQL de démarche encore permises sur une réplique (voir GraphqlGuard) : aucune par défaut.
      # Changement d'adresse e-mail depuis le profil DN : « blocked » (défaut, adresse gérée par Keycloak) ou « allowed ».
      @profile_email_change = ENV.fetch("DS_FEDERATION_PROFILE_EMAIL_CHANGE", "blocked")
      # Activation du partage d'une démarche : « required » (défaut, droit donné par un super-admin dans le manager)
      # ou « everyone » (tout administrateur de la démarche).
      @sharing_right = ENV.fetch("DS_FEDERATION_SHARING_RIGHT", "required")
      # Contrôleur dont hérite l'action du manager qui donne ou retire ce droit (authentification du super-admin).
      @manager_parent_controller = ENV.fetch("DS_FEDERATION_MANAGER_PARENT_CONTROLLER", "Manager::ApplicationController")
      # Journaux d'échange (dossiers complets) supprimés après ce nombre de jours par la tâche nocturne ; 0 : jamais.
      @purge_days = ENV.fetch("DS_FEDERATION_PURGE_DAYS", 90).to_i
      # Destinataires des alertes, séparés par des virgules. Vide : tous les super-admins ; « none » : aucun courriel.
      @alert_emails = ENV["DS_FEDERATION_ALERT_EMAILS"].to_s.strip
      # Attente, en heures, au bout de laquelle un envoi ou une réception est signalé.
      @alert_delay = ENV.fetch("DS_FEDERATION_ALERT_DELAY_HOURS", 2).to_i.clamp(1..).hours
      @replica_graphql_allowed = ENV.fetch("DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED", "").split(",").map(&:strip).reject(&:empty?)
    end

    # Adresse publique de l'API des fichiers de cette instance.
    def public_files_url
      return files_url if files_url.present?
      return nil if api_url.blank?

      uri = URI.parse(api_url)
      uri.path = file_mount_path
      uri.query = nil
      uri.to_s
    end

    def sharing_right_required?
      sharing_right != "everyone"
    end

    def upload_policy_enabled?
      enabled && upload_policy != "off"
    end

    def http_allowed?
      allow_http || !(defined?(Rails) && Rails.env.production?)
    end

    def validate!
      missing = []
      missing << "DS_FEDERATION_INSTANCE_ID" if instance_id.blank?
      missing << "DS_FEDERATION_API_URL" if api_url.blank?
      missing << "DS_FEDERATION_PRIVATE_KEY" if private_key_pem.blank?
      raise Error, "Variables manquantes : #{missing.join(', ')}" if missing.any?
    end
  end
end
