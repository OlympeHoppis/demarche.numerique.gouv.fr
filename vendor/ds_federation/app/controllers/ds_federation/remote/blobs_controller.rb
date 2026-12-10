# frozen_string_literal: true

module DsFederation
  module Remote
    # Téléchargement d'une pièce jointe par l'instance partenaire.
    # Le jeton n'est donné qu'à l'instance partenaire, dans un événement signé, et on vérifie en plus
    # que le fichier appartient à une démarche partagée avec elle (dossier, message, avis, attestation,
    # justificatif, fichiers et modèles d'attestation de la démarche).
    class BlobsController < BaseController
      def show
        blob = BlobToken.find(params[:signed_id])
        return render(json: { error: "not_found" }, status: :not_found) if blob.nil? || !shared_with_caller?(blob)

        # Envoi en flux, morceau par morceau : le fichier n'est jamais chargé entier en mémoire.
        response.headers["Content-Type"] = blob.content_type.presence || "application/octet-stream"
        response.headers["Content-Disposition"] =
          ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename: blob.filename.sanitized)
        response.headers["Content-Length"] = blob.byte_size.to_s
        response.headers["Cache-Control"] = "no-store"
        response.headers["Last-Modified"] = blob.created_at.httpdate
        self.status = 200
        self.response_body = Enumerator.new { |out| blob.download { |chunk| out << chunk } }
      end

      private

      def shared_with_caller?(blob)
        procedure_ids = ActiveStorage::Attachment.where(blob_id: blob.id).pluck(:record_type, :record_id)
          .flat_map { |type, id| procedure_ids_for(type, id) }.compact.uniq
        SharedProcedure.active.where(procedure_id: procedure_ids, partner_instance: current_instance).exists?
      end

      def procedure_ids_for(type, id)
        case type
        when DsModels.champ_record_type then DsModels.procedure_ids_of_dossiers(DsModels.champ_class.where(id: id).select(:dossier_id))
        when "Dossier" then DsModels.procedure_ids_of_dossiers([id])
        when "Commentaire", "Avis", "Attestation"
          klass = type.safe_constantize
          klass ? DsModels.procedure_ids_of_dossiers(klass.where(id: id).select(:dossier_id)) : []
        when "Procedure" then [id]
        when "TypeDeChamp" then [DsModels.procedure_id_of_type_de_champ(id)]
        when "AttestationTemplate" then defined?(::AttestationTemplate) ? ::AttestationTemplate.where(id: id).pluck(:procedure_id) : []
        else []
        end
      end
    end
  end
end
