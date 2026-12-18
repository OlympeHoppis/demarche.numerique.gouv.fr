# frozen_string_literal: true

module DsFederation
  module Remote
    # Hérite d'ActionController::API et non de l'ApplicationController de Démarches Numériques :
    # aucune session, aucun cookie, aucun filtre de l'application hôte.
    class BaseController < ActionController::API
      before_action :authenticate_instance!

      attr_reader :current_instance

      rescue_from ActiveRecord::RecordNotFound do
        render json: { error: "not_found" }, status: :not_found
      end

      private

      def authenticate_instance!
        # Derrière une passerelle WSO2, « Authorization » porte le jeton de la passerelle : celui de l'instance
        # arrive dans X-DS-Federation-Token. Sans passerelle, il peut encore arriver dans « Authorization ».
        token = request.headers[Token::HEADER].presence || request.authorization.to_s[/\ABearer (.+)\z/, 1]
        @current_instance = Token.verify!(token: token, method: request.request_method,
                                          path: Token.canonical_path(request.path), body: request.raw_post)
        # Une écriture par minute au plus, pas une par requête.
        if @current_instance.last_seen_at.nil? || @current_instance.last_seen_at < 1.minute.ago
          @current_instance.update_column(:last_seen_at, Time.current)
        end
      rescue Token::Invalid => e
        Rails.logger.warn("[ds_federation] authentification refusée : #{e.message}")
        render json: { error: "unauthorized", detail: e.message }, status: :unauthorized
      end
    end
  end
end
