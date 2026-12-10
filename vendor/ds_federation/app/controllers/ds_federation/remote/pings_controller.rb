# frozen_string_literal: true

module DsFederation
  module Remote
    # Vérifie de bout en bout l'appairage et l'authentification.
    class PingsController < BaseController
      def create
        render json: { pong: true, instance_id: DsFederation.config.instance_id, you_are: current_instance.identifier, at: Time.current.utc.iso8601 }
      end
    end
  end
end
