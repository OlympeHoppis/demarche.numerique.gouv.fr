# frozen_string_literal: true

module DsFederation
  # Réplique d'une démarche partagée : l'administration y est en consultation seule (règle du 2026-12-10).
  # Toute requête d'écriture (POST, PATCH, PUT, DELETE) sur /admin/procedures/<id>/… d'une réplique est refusée,
  # quel que soit le contrôleur de Démarches Numériques qui la traiterait. La démarche se modifie sur l'instance d'origine.
  #
  # Exceptions réglables (DS_FEDERATION_REPLICA_ADMIN_ALLOWED, expressions séparées par des virgules, appliquées
  # au chemin après /admin/procedures/<id>) : par défaut, la gestion des instructeurs des groupes et la liste
  # des experts, qui restent propres à chaque instance. Valeur « none » : aucune exception.
  class ReplicaGuard
    PATH = %r{\A/admin/procedures/(\d+)(/[^?]*)?\z}
    WRITE_METHODS = %w[POST PATCH PUT DELETE].freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      request = ActionDispatch::Request.new(env)
      procedure_id, rest = replica_write(request)
      return @app.call(env) if procedure_id.nil?

      Rails.logger.info("[ds_federation] écriture refusée sur la réplique #{procedure_id} : #{request.request_method} #{request.path}")
      refuse(request, procedure_id)
    end

    private

    def replica_write(request)
      return nil unless WRITE_METHODS.include?(request.request_method)

      match = PATH.match(request.path) or return nil
      procedure_id = match[1].to_i
      rest = match[2].to_s
      return nil if allowed?(rest)
      return nil unless SharedProcedure.where(procedure_id: procedure_id).where.not(origin_instance_id: nil).exists?

      [procedure_id, rest]
    end

    def allowed?(rest)
      DsFederation.config.replica_admin_allowed.any? { rest.match?(_1) }
    end

    def refuse(request, procedure_id)
      message = "Cette démarche est une réplique : elle se modifie uniquement sur son instance d'origine. " \
                "Ici, l'administration est en consultation."
      if request.format.json? || request.xhr?
        return [403, { "content-type" => "application/json" }, [JSON.generate(error: "replica_read_only", detail: message)]]
      end

      request.flash[:alert] = message
      request.commit_flash
      location = request.referer.presence || "/admin/procedures/#{procedure_id}"
      # 303 : le navigateur (et Turbo) suit la redirection en GET.
      [303, { "location" => location, "content-type" => "text/html" }, []]
    rescue StandardError
      [403, { "content-type" => "text/plain; charset=utf-8" }, [message]]
    end
  end
end
