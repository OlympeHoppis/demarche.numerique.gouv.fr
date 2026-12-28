# frozen_string_literal: true

module DsFederation
  # Réplique d'une démarche partagée : l'administration y est en consultation seule (règle du 2026-12-10).
  # Toute requête d'écriture (POST, PATCH, PUT, DELETE) sur /admin/procedures/<id>/… d'une réplique est refusée,
  # quel que soit le contrôleur de Démarches Numériques qui la traiterait. La démarche se modifie sur l'instance d'origine.
  #
  # Services (0.16.0) : un service appartient à l'administrateur et se modifie hors de /admin/procedures, sur
  # /admin/services/<id>. Sur la réplique, la modification et la suppression d'un service utilisé par une réplique sont
  # refusées, de même que l'affectation d'un autre service à une réplique (/admin/services/add_to_procedure).
  #
  # Manager : sur la réplique, un super-administrateur ne modifie pas non plus la démarche depuis
  # /manager/procedures/<id>, quelle que soit l'action.
  #
  # Les identifiants sont lus comme le font le routeur et ActiveRecord (0.17.0) : « 17-x », « %317 » ou « //17 »
  # désignent la démarche 17.
  #
  # Exceptions réglables (DS_FEDERATION_REPLICA_ADMIN_ALLOWED, expressions séparées par des virgules, appliquées
  # au chemin après /admin/procedures/<id>) : par défaut, la gestion des instructeurs des groupes et la liste
  # des experts, qui restent propres à chaque instance. Valeur « none » : aucune exception.
  class ReplicaGuard
    PATH = %r{\A/admin/procedures/([^/]+)(/.*)?\z}
    SERVICE_PATH = %r{\A/admin/services/([^/]+)\z}
    SERVICE_ASSIGN_PATH = "/admin/services/add_to_procedure"
    MANAGER_PATH = %r{\A/manager/procedures/([^/]+)(/.*)?\z}
    WRITE_METHODS = %w[POST PATCH PUT DELETE].freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      request = ActionDispatch::Request.new(env)
      return @app.call(env) unless WRITE_METHODS.include?(request.request_method)

      procedure_id, = replica_write(request)
      if procedure_id
        log(request, "la réplique #{procedure_id}")
        return refuse(request, message(request, :procedure), "/admin/procedures/#{procedure_id}")
      end

      match = MANAGER_PATH.match(path_of(request))
      if match && replica?(id_of(match[1]))
        log(request, "la réplique #{id_of(match[1])} (manager)")
        return refuse(request, message(request, :procedure), "/manager/procedures/#{id_of(match[1])}")
      end

      service_id = replica_service_write(request)
      if service_id
        log(request, "le service #{service_id} d'une réplique")
        return refuse(request, message(request, :service), "/admin/services")
      end

      @app.call(env)
    end

    private

    def log(request, target)
      Rails.logger.info("[ds_federation] écriture refusée sur #{target} : #{request.request_method} #{request.path}")
    end

    # Chemin tel que le routeur de Rails le découpe (barres obliques en double retirées).
    def path_of(request)
      ActionDispatch::Journey::Router::Utils.normalize_path(request.path)
    end

    # Identifiant tel qu'ActiveRecord le lit : segment décodé, puis converti en entier (« 17-x » => 17).
    def id_of(segment)
      Rack::Utils.unescape_path(segment).to_i
    end

    def replica_write(request)
      match = PATH.match(path_of(request)) or return nil
      procedure_id = id_of(match[1])
      rest = match[2].to_s
      return nil if allowed?(rest)
      return nil unless replica?(procedure_id)

      [procedure_id, rest]
    end

    # Service d'une réplique modifié ou supprimé, ou autre service affecté à une réplique : id du service visé.
    def replica_service_write(request)
      return nil if !defined?(::Service) || !::Procedure.column_names.include?("service_id")

      path = path_of(request)
      if path == SERVICE_ASSIGN_PATH
        procedure_id = request.params["procedure_id"].to_s.to_i
        return nil unless replica?(procedure_id)

        ::Procedure.where(id: procedure_id).pick(:service_id) || procedure_id
      elsif (match = SERVICE_PATH.match(path))
        service_id = id_of(match[1])
        service_id if replica_procedures.exists?(service_id:)
      end
    end

    def replica?(procedure_id)
      SharedProcedure.where(procedure_id: procedure_id).where.not(origin_instance_id: nil).exists?
    end

    def replica_procedures
      ::Procedure.where(id: SharedProcedure.where.not(origin_instance_id: nil).select(:procedure_id))
    end

    def allowed?(rest)
      DsFederation.config.replica_admin_allowed.any? { rest.match?(_1) }
    end

    def message(request, key) = I18n.t("ds_federation.replica_guard.#{key}", locale: locale_of(request))

    # Le refus est rendu avant les contrôleurs de DN : la langue est lue comme ils le font
    # (choix gardé en cookie, langue du compte, puis langue du navigateur).
    def locale_of(request)
      accepted = Rack::Utils.q_values(request.accept_language.to_s.scrub).sort_by.with_index { |(_, quality), index| [-quality, index] }
        .map { |language, _| language.to_s.partition("-").first.downcase }
      [request.cookies["locale"], request.get_header("warden")&.user(:user)&.locale, *accepted]
        .filter_map { |value| I18n.available_locales.find { it.to_s == value.to_s } }.first || I18n.default_locale
    end

    def refuse(request, message, fallback_location)
      if request.format.json? || request.xhr?
        return [403, { "content-type" => "application/json" }, [JSON.generate(error: "replica_read_only", detail: message)]]
      end

      request.flash[:alert] = message
      request.commit_flash
      location = request.referer.presence || fallback_location
      # 303 : le navigateur (et Turbo) suit la redirection en GET.
      [303, { "location" => location, "content-type" => "text/html" }, []]
    rescue StandardError
      [403, { "content-type" => "text/plain; charset=utf-8" }, [message]]
    end
  end
end
