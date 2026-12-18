# frozen_string_literal: true

module DsFederation
  module Remote
    # État de santé de l'API de fédération, pour la passerelle WSO2 : GET /api/federation/health.
    # Aucune authentification de l'application (seule la passerelle contrôle l'accès).
    # Réponse : {"status":"ok"} (200) ou {"status":"ko"} (503), toujours avec Content-Length.
    # Rien d'autre n'est exposé : ni la cause d'un échec, ni l'identité ou la configuration de l'instance.
    class HealthController < BaseController
      skip_before_action :authenticate_instance!

      def show
        ok = healthy?
        body = JSON.generate(status: ok ? "ok" : "ko")
        response.headers["Content-Length"] = body.bytesize.to_s
        response.headers["Cache-Control"] = "no-store"
        render json: body, status: ok ? :ok : :service_unavailable
      end

      private

      # La fédération est active, l'instance a son identité et sa clé, et sa base répond.
      def healthy?
        config = DsFederation.config
        return false unless config.enabled && config.instance_id.present? && config.api_url.present?

        Keys.jwk
        Instance.connection.select_value("SELECT 1").to_i == 1
      rescue StandardError => e
        Rails.logger.warn("[ds_federation] santé : #{e.class} #{e.message}")
        false
      end
    end
  end
end
