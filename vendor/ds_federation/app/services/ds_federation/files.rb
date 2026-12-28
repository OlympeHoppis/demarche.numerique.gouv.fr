# frozen_string_literal: true

module DsFederation
  # Pièces jointes (ActiveStorage) dans les images : description à l'envoi, recopie à la réception.
  # Aucun fichier n'est poussé : l'image annonce chaque fichier par un jeton et l'instance qui la reçoit
  # vient chercher le contenu sur l'API /api/files de l'instance d'origine (GET /api/files/:jeton, corps brut).
  # L'annonce (nom, type, taille, MD5), arrivée dans un appel signé, tient lieu de métadonnées.
  # Un fichier déjà reçu de la même instance avec la même empreinte est réutilisé sans téléchargement.
  #
  # Contrôles (FilePolicy) : JPEG, PNG, PDF, texte, 8 Mo au plus. Un fichier hors règle n'est pas recopié :
  # l'événement est appliqué sans lui et la page Partage le signale. Un fichier dont le contenu ne correspond
  # pas à ce qui était annoncé (taille, empreintes MD5 et SHA-256, type réel) fait échouer l'application :
  # nouvel essai automatique, puis événement refusé avec le motif.
  module Files
    class Failure < Error; end

    # Contenu reçu différent de ce qui était annoncé : traité comme une panne passagère (nouvel essai), ou ignoré
    # si une image plus récente du même objet est déjà arrivée (voir ApplyJob).
    class IntegrityError < Client::Failure; end

    # Marque posée sur les fichiers reçus : seuls ceux-là peuvent être réutilisés sans téléchargement.
    ORIGIN_METADATA = "ds_federation_origin"

    module_function

    def describe(record_type, record_id, names: nil)
      describe_many(record_type, [record_id], names: names)[record_id] || []
    end

    # Description des pièces jointes de plusieurs objets en une requête : { record_id => [fichiers] }.
    def describe_many(record_type, record_ids, names: nil)
      return {} if record_ids.empty?

      scope = ActiveStorage::Attachment.where(record_type: record_type, record_id: record_ids)
      scope = scope.where(name: names) if names
      scope.includes(:blob).order(:id).group_by(&:record_id).transform_values do |attachments|
        attachments.map { |attachment| describe_blob(attachment.name, attachment.blob) }
      end
    end

    def describe_blob(name, blob)
      {
        "name" => name,
        "signed_id" => BlobToken.generate(blob),
        "filename" => blob.filename.to_s,
        "content_type" => blob.content_type,
        "byte_size" => blob.byte_size,
        "checksum" => blob.checksum,
        # Filigrane déjà posé ici : l'instance qui reçoit le fichier n'en ajoute pas un second.
        "watermarked" => blob.try(:watermarked_at).present? || nil,
      }.compact
    end

    # Démarches auxquelles appartient un fichier, par les objets auxquels il est joint.
    def procedure_ids_of(blob)
      ActiveStorage::Attachment.where(blob_id: blob.id).pluck(:record_type, :record_id)
        .flat_map { |type, id| procedure_ids_for(type, id) }.compact.uniq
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

    # Fichier reçu d'une autre instance (et non déposé ici).
    def received?(blob)
      blob.metadata.is_a?(Hash) && blob.metadata[ORIGIN_METADATA].present?
    end

    # Remplace les pièces jointes `names` de l'objet par celles reçues (les autres ne sont pas touchées).
    # Les fichiers inchangés (même nom, même empreinte) restent en place.
    def replace!(origin:, record_type:, record_id:, files:, names:)
      files = Array(files).filter { names.include?(_1["name"]) }
      existing = ActiveStorage::Attachment.where(record_type: record_type, record_id: record_id, name: names).includes(:blob).to_a
      known = existing.map(&:blob).index_by(&:checksum)

      keep = []
      files.each do |file|
        match = existing.find { |a| a.name == file["name"] && a.blob.checksum == file["checksum"] && !keep.include?(a) }
        keep << (match || attach_one!(origin, record_type, record_id, file, known))
      end
      keep.compact!
      ActiveStorage::Attachment.where(id: (existing - keep).map(&:id)).delete_all
    end

    # Ajoute des pièces jointes à un objet qui vient d'être créé.
    def attach!(origin:, record_type:, record_id:, files:, known: {})
      Array(files).each { attach_one!(origin, record_type, record_id, _1, known) }
    end

    # Renvoie la pièce jointe créée, ou nil si le fichier est refusé par FilePolicy (noté pour la page Partage).
    def attach_one!(origin, record_type, record_id, file, known)
      FilePolicy.check_description!(filename: file["filename"], content_type: file["content_type"], byte_size: file["byte_size"])
      blob = known[file["checksum"]] || reuse_blob(origin, file) || download!(origin, file)
      mark_watermarked!(blob) if file["watermarked"]
      ActiveStorage::Attachment.create!(name: file["name"], record_type: record_type, record_id: record_id, blob: blob)
    rescue FilePolicy::Refused => e
      note_refused(e)
      nil
    end

    def mark_watermarked!(blob)
      return unless blob.has_attribute?(:watermarked_at) && blob.watermarked_at.nil? && received?(blob)

      blob.update_columns(watermarked_at: Time.current)
    end

    def note_refused(error)
      Rails.logger.warn("[ds_federation] fichier non recopié : #{error.message}")
      Current.file_notes = (Current.file_notes || []) + [error.message]
    end

    # Même contenu déjà reçu de cette instance : pas de nouveau téléchargement.
    # On ne réutilise pas n'importe quel fichier local de même empreinte : une instance partenaire
    # pourrait sinon se faire rattacher un fichier qu'elle ne possède pas, puis le télécharger.
    def reuse_blob(origin, file)
      return nil if file["checksum"].blank? || origin.nil?

      ActiveStorage::Blob.where(checksum: file["checksum"], byte_size: file["byte_size"]).order(:id).limit(20)
        .find { _1.metadata.is_a?(Hash) && _1.metadata[ORIGIN_METADATA] == origin.identifier }
    end

    # Contenu seul, comparé à l'annonce reçue dans l'image (signée par l'instance d'origine) :
    # taille, MD5, SHA-256 de l'en-tête et type réel vérifiés avant de garder le fichier.
    def download!(origin, file)
      raise Failure, "instance d'origine inconnue pour télécharger #{file['filename']}" if origin.nil?

      tempfile, headers = fetch_content(origin, file)
      begin
        sha256 = verify_content!(file, headers, tempfile)
        ActiveStorage::Blob.create_and_upload!(io: tempfile, filename: file["filename"].to_s, content_type: FilePolicy.normalize_type(file["content_type"]),
                                               metadata: { ORIGIN_METADATA => origin.identifier, "sha256" => sha256 })
      ensure
        tempfile.close!
      end
    end

    def fetch_content(origin, file)
      origin.client.file_content(file["signed_id"], max_bytes: file["byte_size"].to_i)
    rescue Client::Failure => e
      # Refus de règle par l'instance d'origine : même traitement qu'un refus local.
      code = e.body.is_a?(Hash) ? e.body["error"].to_s : ""
      raise FilePolicy::Refused.new(code, e.message) if code.start_with?("file_") && code != "file_not_found"
      # Fichier retiré ou agrandi par l'instance d'origine depuis l'annonce : une image à jour va suivre.
      raise IntegrityError, "#{file['filename']} : #{e.message}" if [404, 413].include?(e.status)

      raise
    end

    def verify_content!(file, headers, tempfile)
      name = file["filename"]
      size = tempfile.size
      raise IntegrityError, "#{name} : #{size} octets reçus au lieu de #{file['byte_size']}" if size != file["byte_size"].to_i

      sha256 = Digest::SHA256.file(tempfile.path).hexdigest
      unless headers["sha256"].to_s.match?(/\A\h{64}\z/)
        raise IntegrityError, "#{name} : empreinte SHA-256 absente de la réponse"
      end
      raise IntegrityError, "#{name} : empreinte SHA-256 du contenu reçu différente de celle annoncée" if headers["sha256"] != sha256

      md5 = Digest::MD5.file(tempfile.path).base64digest
      raise IntegrityError, "#{name} : empreinte MD5 du contenu reçu différente de celle annoncée" if file["checksum"].present? && md5 != file["checksum"]

      if headers["content_type"].present? &&
         FilePolicy.normalize_type(headers["content_type"]) != FilePolicy.normalize_type(file["content_type"])
        raise IntegrityError, "#{name} : type #{headers['content_type']} reçu au lieu de #{file['content_type']}"
      end

      FilePolicy.check_content!(filename: name, content_type: file["content_type"], head: tempfile.read(64), io: tempfile)
      tempfile.rewind
      sha256
    end
  end
end
