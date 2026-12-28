# frozen_string_literal: true

module DsFederation
  # Fichiers annoncés par un événement à envoyer.
  #
  # Démarches Numériques réécrit certaines images après leur dépôt (photo redressée, filigrane d'un titre d'identité) :
  # la taille et l'empreinte notées à la création de l'événement ne sont alors plus les bonnes, et l'instance qui le
  # reçoit refuserait le fichier. L'envoi attend donc la fin de ce traitement, puis relit la description des fichiers.
  module AnnouncedFiles
    REWRITTEN_TYPES = %w[image/jpeg image/jpg image/png].freeze
    # Au-delà (antivirus arrêté, file bloquée…), l'événement part quand même. Si l'image change ensuite, Hooks renvoie
    # une image à jour de l'objet concerné, qui remplace la première.
    MAX_WAIT = 10.minutes

    module_function

    # Heure jusqu'à laquelle attendre, ou nil si l'événement peut partir.
    def wait_until(event)
      blobs = blobs_of(event.body).values.select { rewritable?(_1) }
      return nil if blobs.empty?

      attached_at = ActiveStorage::Attachment.where(blob_id: blobs.map(&:id)).group(:blob_id).maximum(:created_at)
      deadline = blobs.map { (attached_at[_1.id] || _1.created_at) + MAX_WAIT }.max
      deadline if deadline.future?
    end

    # Remet à jour la description des fichiers ; un fichier supprimé depuis n'est plus annoncé.
    def refresh!(event)
      blobs = blobs_of(event.body)
      return if blobs.empty? && files_in(event.body).empty?

      body = rewrite(event.body, blobs)
      event.update_columns(body: body) if body != event.body
    end

    def rewritable?(blob)
      REWRITTEN_TYPES.include?(blob.content_type.to_s) && !blob.metadata.to_h["processed"] && !Files.received?(blob)
    end

    # { jeton => fichier } des fichiers annoncés qui existent encore.
    def blobs_of(body)
      ids = files_in(body).to_h { [_1["signed_id"], BlobToken.blob_id(_1["signed_id"])] }.compact
      found = ActiveStorage::Blob.where(id: ids.values.uniq).index_by(&:id)
      ids.transform_values { found[_1] }.compact
    end

    def files_in(value)
      case value
      when Hash then file?(value) ? [value] : value.values.flat_map { files_in(_1) }
      when Array then value.flat_map { files_in(_1) }
      else []
      end
    end

    def rewrite(value, blobs)
      case value
      when Hash then value.transform_values { rewrite(_1, blobs) }
      when Array
        value.filter_map do |item|
          next rewrite(item, blobs) unless file?(item)

          blob = blobs[item["signed_id"]]
          # Jeton expiré : la description est laissée telle quelle.
          next (BlobToken.blob_id(item["signed_id"]) ? nil : item) if blob.nil?

          Files.describe_blob(item["name"], blob).merge("signed_id" => item["signed_id"])
        end
      else value
      end
    end

    def file?(value)
      value.is_a?(Hash) && value.key?("signed_id") && value.key?("checksum") && value.key?("byte_size")
    end
  end
end
