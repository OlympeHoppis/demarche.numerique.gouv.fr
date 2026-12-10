# frozen_string_literal: true

module DsFederation
  # Pièces jointes (ActiveStorage) dans les images : description à l'envoi, recopie à la réception.
  # Un fichier déjà reçu de la même instance avec la même empreinte est réutilisé ; sinon il est
  # téléchargé depuis l'instance d'origine (GET /blobs/:jeton), en flux, et son empreinte est vérifiée.
  module Files
    class Failure < Error; end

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
      ActiveStorage::Attachment.where(id: (existing - keep).map(&:id)).delete_all
    end

    # Ajoute des pièces jointes à un objet qui vient d'être créé.
    def attach!(origin:, record_type:, record_id:, files:, known: {})
      Array(files).each { attach_one!(origin, record_type, record_id, _1, known) }
    end

    def attach_one!(origin, record_type, record_id, file, known)
      blob = known[file["checksum"]] || reuse_blob(origin, file) || download!(origin, file)
      ActiveStorage::Attachment.create!(name: file["name"], record_type: record_type, record_id: record_id, blob: blob)
    end

    # Même contenu déjà reçu de cette instance : pas de nouveau téléchargement.
    # On ne réutilise pas n'importe quel fichier local de même empreinte : une instance partenaire
    # pourrait sinon se faire rattacher un fichier qu'elle ne possède pas, puis le télécharger.
    def reuse_blob(origin, file)
      return nil if file["checksum"].blank? || origin.nil?

      ActiveStorage::Blob.where(checksum: file["checksum"], byte_size: file["byte_size"]).order(:id).limit(20)
        .find { _1.metadata.is_a?(Hash) && _1.metadata[ORIGIN_METADATA] == origin.identifier }
    end

    def download!(origin, file)
      raise Failure, "instance d'origine inconnue pour télécharger #{file['filename']}" if origin.nil?

      max_bytes = file["byte_size"].to_i.positive? ? file["byte_size"].to_i : nil
      tempfile = origin.client.download("blobs/#{file['signed_id']}", max_bytes: max_bytes)
      begin
        checksum = Digest::MD5.file(tempfile.path).base64digest
        if file["checksum"].present? && checksum != file["checksum"]
          raise Failure, "pièce jointe #{file['filename']} : empreinte différente après téléchargement"
        end

        ActiveStorage::Blob.create_and_upload!(io: tempfile, filename: file["filename"].to_s, content_type: file["content_type"],
                                               metadata: { ORIGIN_METADATA => origin.identifier })
      ensure
        tempfile.close!
      end
    end
  end
end
