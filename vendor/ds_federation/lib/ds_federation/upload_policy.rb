# frozen_string_literal: true

module DsFederation
  # Applique les règles des fichiers échangés (FilePolicy : JPEG, PNG, PDF, texte, 8 Mo,
  # contenu conforme) aux fichiers déposés dans l'interface, pour les démarches partagées,
  # sans toucher au code de Démarches Numériques.
  #
  # - Une validation est ajoutée aux pièces jointes des dossiers (champs et annotations privées),
  #   aux fichiers de la messagerie, des avis d'experts et au justificatif de décision.
  #   Seuls les fichiers nouvellement déposés (identifiant signé d'envoi direct ou fichier
  #   téléversé) sont contrôlés : les fichiers déjà présents et les copies de fichiers existants
  #   (clonage, réplication) ne le sont pas.
  # - Les indications de l'interface (formats acceptés, attribut accept, taille maximale)
  #   sont restreintes de la même façon (Attachment::Validation de DS).
  #
  # Réglage : DS_FEDERATION_UPLOAD_POLICY = shared (défaut, démarches partagées) ou off.
  module UploadPolicy
    # Modèle DS => pièces jointes contrôlées.
    TARGETS = {
      "Champs::PieceJustificativeChamp" => %i[piece_justificative_file],
      "Commentaire" => %i[piece_jointe],
      "Avis" => %i[piece_justificative_file introduction_file],
      "Dossier" => %i[justificatif_motivation],
    }.freeze

    module_function

    def install!
      return [] unless DsFederation.config.upload_policy_enabled?

      installed = TARGETS.filter_map do |class_name, attributes|
        klass = class_name.safe_constantize
        next warn_missing(class_name) unless klass && klass < ActiveRecord::Base

        attributes = attributes.select { klass.method_defined?(_1) }
        next if attributes.empty?

        install_validation!(klass, attributes)
        class_name
      end
      install_hints!
      installed
    end

    def install_validation!(klass, attributes)
      flag = :@ds_federation_upload_policy
      return if klass.instance_variable_get(flag) # to_prepare rejoué en développement

      klass.instance_variable_set(flag, true)
      attributes.each do |attribute|
        klass.validate(if: -> { attachment_changes.key?(attribute.to_s) && DsFederation::UploadPolicy.checked_context?(validation_context) }) do
          DsFederation::UploadPolicy.validate_attachment(self, attribute)
        end
      end
    end

    def install_hints!
      return warn_missing("Attachment::Validation") unless (klass = "Attachment::Validation".safe_constantize)

      klass.prepend(Hints) unless klass < Hints
    end

    # Contrôles de DS sur les champs du dossier (« champs_private_completeness »…, par ex. avant d'afficher la
    # fenêtre de décision) : ils valident tout le dossier, mais une erreur de fichier n'y a pas sa place. DS
    # prendrait le refus du justificatif pour des annotations privées mal remplies.
    def checked_context?(context)
      Array(context).none? { _1.to_s.start_with?("champs_") }
    end

    # Ajoute une erreur par fichier refusé. Appelée par la validation installée sur le modèle.
    def validate_attachment(record, attribute)
      return if DsFederation::Current.applying? # réplication : FilePolicy est déjà appliquée par Files
      return unless shared?(record)

      refused = []
      new_uploads(record, attribute).each do |blob, attachable|
        check!(blob, attachable)
      rescue FilePolicy::Refused => e
        details = e.details.transform_values { _1.is_a?(Integer) ? ActiveSupport::NumberHelper.number_to_human_size(_1) : _1 }
        record.errors.add(attribute, :"ds_federation_#{e.code}", **details)
        refused << attachable
      end
      drop_refused!(record, attribute, refused) if refused.any?
    end

    # Les fichiers refusés sont retirés de l'enregistrement : quand DS réaffiche le formulaire avec l'erreur
    # (messagerie…), il ne les y remet pas, et ils ne repartent pas avec l'envoi suivant.
    def drop_refused!(record, attribute, refused)
      change = record.attachment_changes[attribute.to_s]
      if change.respond_to?(:attachables)
        kept = change.attachables.reject { |a| refused.any? { _1.equal?(a) } }
        record.public_send("#{attribute}=", kept)
      else
        record.public_send("#{attribute}=", nil)
      end
    rescue StandardError => e
      Rails.logger.warn("[ds_federation] fichier refusé non retiré du formulaire : #{e.class} #{e.message}")
    end

    # Fichiers déposés : identifiant signé d'un envoi direct (chaîne), fichier téléversé ou { io: }.
    # Un ActiveStorage::Blob passé tel quel est la copie d'un fichier existant : non contrôlé.
    def new_uploads(record, attribute)
      change = record.attachment_changes[attribute.to_s]
      return [] unless change

      subchanges = change.respond_to?(:subchanges, true) ? change.send(:subchanges) : [change]
      subchanges.filter_map do |sub|
        next unless sub.respond_to?(:attachable) # suppression (DeleteOne/DeleteMany) : rien à contrôler

        attachable = sub.attachable
        next if attachable.nil? || attachable.is_a?(::ActiveStorage::Blob)
        next unless sub.attachment&.new_record?

        [sub.blob, attachable]
      end
    end

    def check!(blob, attachable)
      filename = blob.filename.to_s
      content_type = blob.content_type
      FilePolicy.check_description!(filename:, content_type:, byte_size: blob.byte_size)

      with_content(blob, attachable) do |io|
        next if io.nil?

        head = io.read(16).to_s
        io.rewind
        FilePolicy.check_content!(filename:, content_type:, head:, io:)
      end
    end

    # Contenu du fichier : celui du fichier téléversé, ou celui déjà envoyé au stockage (envoi direct).
    def with_content(blob, attachable)
      io = case attachable
           when Hash then attachable[:io]
           else attachable.try(:tempfile) || attachable.try(:to_io)
      end
      if io
        io.rewind if io.respond_to?(:rewind)
        return yield io
      end
      return yield nil unless blob.persisted?

      # Texte : tout le contenu est examiné (8 Mo au plus) ; autres types : les premiers octets suffisent.
      text = FilePolicy.normalize_type(blob.content_type).start_with?("text/")
      yield StringIO.new(text ? blob.download : blob.download_chunk(0...16))
    rescue ActiveStorage::FileNotFoundError
      raise FilePolicy::Refused.new("file_not_found", "#{blob.filename} : fichier introuvable", filename: blob.filename.to_s)
    end

    # La démarche du dossier auquel appartient l'enregistrement est-elle partagée ?
    def shared?(record)
      procedure_id = procedure_id_for(record)
      return false unless procedure_id

      SharedProcedure.active.where(procedure_id:).exists?
    end

    def procedure_id_for(record)
      dossier = record.is_a?(::Dossier) ? record : record.try(:dossier)
      return unless dossier

      dossier.try(:revision)&.procedure_id || dossier.try(:procedure)&.id
    rescue StandardError
      nil
    end

    def warn_missing(what)
      Rails.logger.warn("[ds_federation] contrôle des fichiers déposés : #{what} absent de cette version de DS")
      nil
    end

    # Indications de l'interface (Attachment::Validation de DS) pour les démarches partagées.
    module Hints
      def accept_attribute
        types = ds_federation_allowed_types
        return super unless types

        content_types_with_extensions(types)
      end

      def allowed_extensions
        types = ds_federation_allowed_types
        return super unless types

        @allowed_extensions ||= self.class.extensions_for(types)
      end

      def max_file_size
        return super unless ds_federation_restricted?

        [super, FilePolicy::MAX_BYTES].compact.min
      end

      private

      def ds_federation_restricted?
        return @ds_federation_restricted if defined?(@ds_federation_restricted)

        @ds_federation_restricted = DsFederation.config.upload_policy_enabled? && DsFederation::UploadPolicy.shared?(record)
      end

      # Types autorisés par DS (champ, nature imposée…) restreints à ceux de FilePolicy.
      def ds_federation_allowed_types
        return unless ds_federation_restricted?

        own = champ.present? ? champ.allowed_content_types : (send(:has_content_type_validator?) ? send(:content_type_validator_list) : nil)
        allowed = FilePolicy::TYPES.keys
        restricted = own.present? ? (own.map { FilePolicy.normalize_type(_1) } & allowed) : allowed
        restricted.presence || allowed
      end
    end
  end
end
