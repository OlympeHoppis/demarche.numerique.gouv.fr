# frozen_string_literal: true

module DsFederation
  module Remote
    class EventsController < BaseController
      before_action :load_shared_procedure

      # Rattrapage : journal des événements émis par cette instance.
      def index
        after = params.fetch(:after, 0).to_i
        limit = params.fetch(:limit, DsFederation.config.max_batch_size).to_i.clamp(1, DsFederation.config.max_batch_size)
        events = @shared_procedure.outbox_events.where("sequence > ?", after).order(:sequence).limit(limit)
        render json: { events: events.map(&:body), last_sequence: @shared_procedure.last_sequence }
      end

      # Réception d'un lot d'événements.
      def create
        # Les événements sont du JSON ; aucun fichier n'est accepté ici (ni ailleurs dans l'API).
        unless request.media_type == "application/json"
          return render json: { error: "unsupported_media_type", detail: "corps JSON attendu" }, status: :unsupported_media_type
        end

        events = params.require(:events)
        unless events.is_a?(Array) && events.all? { _1.is_a?(ActionController::Parameters) }
          return render json: { error: "bad_request", detail: "events doit être une liste d'objets" }, status: :bad_request
        end
        if events.size > DsFederation.config.max_batch_size
          return render json: { error: "batch_too_large", max: DsFederation.config.max_batch_size }, status: :payload_too_large
        end

        result = Receiver.new(shared_procedure: @shared_procedure, origin: current_instance)
          .receive(events.map { |e| e.to_unsafe_h.deep_stringify_keys })
        render json: result.to_h, status: result.gap? ? :conflict : :ok
      end

      private

      def load_shared_procedure
        @shared_procedure = SharedProcedure.find_by!(shared_id: params[:shared_id], partner_instance: current_instance)
      end
    end
  end
end
