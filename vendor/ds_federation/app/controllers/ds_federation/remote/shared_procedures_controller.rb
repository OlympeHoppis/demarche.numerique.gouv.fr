# frozen_string_literal: true

module DsFederation
  module Remote
    # Création de la réplique d'une démarche partagée par une instance partenaire.
    class SharedProceduresController < BaseController
      def create
        shared_id = params.require(:shared_id).to_s
        snapshot = params.require(:snapshot).to_unsafe_h

        existing = SharedProcedure.find_by(shared_id: shared_id)
        if existing
          # Requête rejouée : la réplique existe déjà.
          return render json: description(existing), status: :ok if existing.partner_instance == current_instance

          return render json: { error: "conflict", detail: "identifiant de partage déjà utilisé" }, status: :conflict
        end

        procedure = ProcedureImporter.create!(snapshot)
        shared = SharedProcedure.create!(shared_id: shared_id, procedure_id: procedure.id,
          origin_instance: current_instance, partner_instance: current_instance)
        render json: description(shared), status: :created
      rescue Error, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
        Rails.logger.warn("[ds_federation] réplique refusée : #{e.class} #{e.message}")
        render json: { error: "unprocessable", detail: e.message }, status: :unprocessable_content
      end

      # Numéro et adresse de la démarche ici, pour la page « Partage » de l'instance partenaire.
      def show
        shared = SharedProcedure.find_by!(shared_id: params[:shared_id].to_s, partner_instance: current_instance)
        render json: description(shared)
      end

      private

      def description(shared)
        procedure = shared.procedure
        { shared_id: shared.shared_id, procedure_id: shared.procedure_id, path: procedure.try(:path) }
      end
    end
  end
end
