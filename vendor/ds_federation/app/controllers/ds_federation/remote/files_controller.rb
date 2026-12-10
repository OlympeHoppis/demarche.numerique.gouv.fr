# frozen_string_literal: true

module DsFederation
  module Remote
    # API des fichiers, sous DS_FEDERATION_FILE_MOUNT_PATH (par défaut /api/file).
    #
    # Les fichiers ne sont jamais poussés d'une instance vers l'autre : une image (démarche ou dossier)
    # annonce ses fichiers par un jeton, et l'instance qui la reçoit vient les chercher, en deux appels :
    #   GET /api/file/:token/metadata  → description du fichier (JSON) et empreintes
    #   GET /api/file/:token/content   → le fichier seul (corps brut, pas de multipart)
    # Aucun point d'accès n'accepte de fichier en entrée.
    #
    # Le fichier doit appartenir à une démarche partagée avec l'instance qui le demande,
    # et respecter FilePolicy (JPEG, PNG, PDF, texte, 8 Mo au plus, contenu conforme au type).
    class FilesController < BaseController
      before_action :load_blob

      def metadata
        render json: {
          filename: @blob.filename.to_s,
          content_type: @type,
          byte_size: @blob.byte_size,
          checksum_md5: @blob.checksum,
          sha256: sha256_hex,
          content_url: request.path.sub(%r{/metadata\z}, "/content"),
        }
      end

      def content
        response.headers["Content-Type"] = @type
        response.headers["Content-Length"] = @blob.byte_size.to_s
        response.headers["Content-Disposition"] =
          ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename: @blob.filename.sanitized)
        response.headers["Repr-Digest"] = "sha-256=:#{[[sha256_hex].pack('H*')].pack('m0')}:"
        response.headers["X-Content-SHA256"] = sha256_hex
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Cache-Control"] = "no-store"
        response.headers["Last-Modified"] = @blob.created_at.httpdate
        self.status = 200
        # Envoi en flux, morceau par morceau : le fichier n'est jamais chargé entier en mémoire.
        self.response_body = Enumerator.new { |out| @blob.download { |chunk| out << chunk } }
      end

      private

      def load_blob
        @blob = BlobToken.find(params[:token])
        return file_error(404, "file_not_found", "fichier inconnu ou jeton expiré") if @blob.nil? || !shared_with_caller?(@blob)

        @type = FilePolicy.check_description!(filename: @blob.filename.to_s, content_type: @blob.content_type, byte_size: @blob.byte_size)
        FilePolicy.check_content!(filename: @blob.filename.to_s, content_type: @type, head: head_bytes)
      rescue FilePolicy::Refused => e
        status = { "file_too_large" => 413, "file_content_mismatch" => 422 }.fetch(e.code, 415)
        file_error(status, e.code, e.message)
      end

      def file_error(status, code, detail)
        render json: { error: code, detail: detail }, status: status
      end

      def head_bytes
        @blob.service.download_chunk(@blob.key, 0...[@blob.byte_size, 64 * 1024].min)
      end

      # SHA-256 du contenu, calculé en flux et mémorisé (le contenu d'un blob ne change pas).
      def sha256_hex
        @sha256_hex ||= Rails.cache.fetch("ds_federation:sha256:#{@blob.key}", expires_in: 30.days) do
          digest = Digest::SHA256.new
          @blob.download { |chunk| digest << chunk }
          digest.hexdigest
        end
      end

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
