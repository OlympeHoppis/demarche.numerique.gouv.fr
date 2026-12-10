# frozen_string_literal: true

module DsFederation
  # Pièces jointes (ActiveStorage) dans les images : description à l'envoi, recopie à la réception.
  # Aucun fichier n'est poussé : l'image annonce chaque fichier par un jeton et l'instance qui la reçoit
  # vient le chercher sur l'API /api/file de l'instance d'origine, en deux appels (métadonnées, puis contenu).
  # Un fichier déjà reçu de la même instance avec la même empreinte est réutilisé sans téléchargement.
  #
  # Contrôles (FilePolicy) : JPEG, PNG, PDF, texte, 8 Mo au plus. Un fichier hors règle n'est pas recopié :
  # l'événement est appliqué sans lui et la page Partage le signale. Un fichier dont le contenu ne correspond
  # pas à ce qui était annoncé (taille, empreintes MD5 et SHA-256, type réel) fait échouer l'application :
  # nouvel essai automatique, puis événement refusé avec le motif.
  module Files
    class Failure < Error; end

    # Contenu reçu différent de ce qui était annoncé : traité comme une panne passagère (nouvel essai).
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
      }
    end

    # Remplace les pièces jointes `names` de l'objet par celles reçues (les autres ne sont pas touchées).
    # Les fichiers inchangés (même nom, même empreinte) restent en place.
    def replace!(origin:, record_type:, record_id:, files:, names:)
      files = Array(files).select { names.include?(_1["name"]) }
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
      ActiveStorage::Attachment.create!(name: file["name"], record_type: record_type, record_id: record_id, blob: blob)
    rescue FilePolicy::Refused => e
      note_refused(e)
      nil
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

    # 1. métadonnées : comparées à l'annonce reçue dans l'image (signée par l'instance d'origine) ;
    # 2. contenu : taille, MD5, SHA-256 et type réel vérifiés avant de garder le fichier.
    def download!(origin, file)
      raise Failure, "instance d'origine inconnue pour télécharger #{file['filename']}" if origin.nil?

      meta = fetch_metadata(origin, file)
      tempfile, headers = origin.client.file_content(file["signed_id"], max_bytes: meta["byte_size"].to_i)
      begin
        verify_content!(file, meta, headers, tempfile)
        ActiveStorage::Blob.create_and_upload!(io: tempfile, filename: file["filename"].to_s, content_type: meta["content_type"],
                                               metadata: { ORIGIN_METADATA => origin.identifier, "sha256" => meta["sha256"] })
      ensure
        tempfile.close!
      end
    end

    def fetch_metadata(origin, file)
      meta = origin.client.file_metadata(file["signed_id"])
    rescue Client::Failure => e
      # Refus de règle par l'instance d'origine : même traitement qu'un refus local.
      code = e.body.is_a?(Hash) ? e.body["error"].to_s : ""
      raise FilePolicy::Refused.new(code, e.message) if code.start_with?("file_") && code != "file_not_found"

      raise
    else
      FilePolicy.check_description!(filename: meta["filename"], content_type: meta["content_type"], byte_size: meta["byte_size"])
      differences = []
      differences << "taille #{meta['byte_size']} au lieu de #{file['byte_size']}" if meta["byte_size"].to_i != file["byte_size"].to_i
      differences << "empreinte MD5 différente" if file["checksum"].present? && meta["checksum_md5"] != file["checksum"]
      if FilePolicy.normalize_type(meta["content_type"]) != FilePolicy.normalize_type(file["content_type"])
        differences << "type #{meta['content_type']} au lieu de #{file['content_type']}"
      end
      differences << "empreinte SHA-256 absente" unless meta["sha256"].to_s.match?(/\A\h{64}\z/)
      if differences.any?
        raise IntegrityError, "#{file['filename']} : les métadonnées ne correspondent pas au fichier annoncé (#{differences.join(', ')})"
      end

      meta
    end

    def verify_content!(file, meta, headers, tempfile)
      name = file["filename"]
      size = tempfile.size
      raise IntegrityError, "#{name} : #{size} octets reçus au lieu de #{meta['byte_size']}" if size != meta["byte_size"].to_i

      sha256 = Digest::SHA256.file(tempfile.path).hexdigest
      raise IntegrityError, "#{name} : empreinte SHA-256 du contenu reçu différente de celle annoncée" if sha256 != meta["sha256"]
      if headers["sha256"].present? && headers["sha256"] != sha256
        raise IntegrityError, "#{name} : empreinte SHA-256 de l'en-tête différente du contenu reçu"
      end

      md5 = Digest::MD5.file(tempfile.path).base64digest
      raise IntegrityError, "#{name} : empreinte MD5 du contenu reçu différente de celle annoncée" if file["checksum"].present? && md5 != file["checksum"]

      FilePolicy.check_content!(filename: name, content_type: meta["content_type"], head: tempfile.read(64), io: tempfile)
      tempfile.rewind
    end
  end
end
