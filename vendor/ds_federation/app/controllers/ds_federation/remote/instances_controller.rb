# frozen_string_literal: true

module DsFederation
  module Remote
    # Identité publique de l'instance : identifiant, version du protocole, clés publiques.
    class InstancesController < BaseController
      skip_before_action :authenticate_instance!

      def show
        render json: {
          instance_id: DsFederation.config.instance_id,
          api_url: DsFederation.config.api_url,
          files_url: DsFederation.config.public_files_url,
          protocol_version: PROTOCOL_VERSION,
          gem_version: VERSION,
          jwks: Keys.public_jwks,
        }
      end
    end
  end
end
