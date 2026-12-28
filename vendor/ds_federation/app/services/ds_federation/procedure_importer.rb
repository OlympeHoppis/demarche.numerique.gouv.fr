# frozen_string_literal: true

module DsFederation
  # Crée ou met à jour la réplique locale d'une démarche à partir d'une image (ProcedureSnapshot).
  # Passe par les méthodes métier de Démarches Numériques (add_type_de_champ, publish_revision!…)
  # plutôt que par des écritures SQL directes, sauf pour les colonnes JSON brutes.
  class ProcedureImporter
    class Failure < Error; end

    # À la création, les fichiers ne sont pas recopiés : l'instance d'origine n'a pas encore enregistré
    # le partage et refuserait leur téléchargement. Elle envoie juste après un procedure.updated complet.
    def self.create!(snapshot)
      new(snapshot, origin: nil, with_files: false).create!
    end

    def self.update!(procedure, snapshot, origin: nil)
      new(snapshot, origin: origin, with_files: !origin.nil?).update!(procedure)
    end

    def initialize(snapshot, origin: nil, with_files: false)
      @origin = origin
      @with_files = with_files
      @snapshot = snapshot.deep_stringify_keys
      if @snapshot["format_version"].to_i != ProcedureSnapshot::FORMAT_VERSION
        raise Failure, "format d'image de démarche non pris en charge : #{@snapshot['format_version']}"
      end
    end

    def create!
      Current.set(applying: true) do
        ::Procedure.transaction do
          administrateurs = find_or_create_administrateurs
          procedure = ::Procedure.new(attributes.merge(administrateurs: administrateurs))
          procedure.draft_revision = procedure.revisions.build
          procedure.save!

          sync!(procedure, administrateurs.first)
          procedure
        end
      end
    end

    def update!(procedure)
      Current.set(applying: true) do
        ::Procedure.transaction do
          administrateurs = find_or_create_administrateurs
          missing = administrateurs - procedure.administrateurs.to_a
          procedure.administrateurs << missing if missing.any?
          procedure.update!(attributes)

          sync!(procedure, administrateurs.first)
          procedure
        end
      end
    end

    private

    def attributes
      columns = ::Procedure.column_names
      (@snapshot["attributes"] || {}).select { |k, _| columns.include?(k) && ProcedureSnapshot::SYNCED_ATTRIBUTES.include?(k) }
    end

    def sync!(procedure, administrateur)
      sync_service!(procedure, administrateur)
      sync_form!(procedure.draft_revision)
      sync_groupes!(procedure, administrateur)
      sync_labels!(procedure)
      sync_mail_templates!(procedure)
      sync_attestation_templates!(procedure)
      sync_files!(procedure)
      sync_publication!(procedure.reload, administrateur)
      sync_type_de_champ_files!(procedure)
      sync_missing_natures!(procedure)
      ProcedureExtras.apply!(procedure.reload, @snapshot)
    end

    # Modèles de pièce jointe et notices explicatives des champs, posés sur tous les enregistrements
    # du champ (même stable_id) de la démarche, brouillon comme version publiée. Après la publication,
    # qui peut créer de nouveaux enregistrements.
    def sync_type_de_champ_files!(procedure)
      return unless @with_files

      Array(@snapshot.dig("form", "types_de_champ")).each do |data|
        next unless data.key?("files")

        DsModels.types_de_champ_of(procedure).where(stable_id: data["stable_id"]).find_each do |tdc|
          Files.replace!(origin: @origin, record_type: "TypeDeChamp", record_id: tdc.id,
                         files: data["files"], names: ProcedureSnapshot::TYPE_DE_CHAMP_FILES)
        end
      end
    end

    # Répliques d'avant 0.17.0, créées sans la nature des pièces jointes : elle est posée aussi sur les champs des
    # versions précédentes, encore utilisées par les dossiers déjà déposés.
    def sync_missing_natures!(procedure)
      return unless ::TypeDeChamp.column_names.include?("nature")

      Array(@snapshot.dig("form", "types_de_champ")).each do |data|
        next if data["nature"].blank?

        DsModels.types_de_champ_of(procedure).where(stable_id: data["stable_id"], type_champ: data["type_champ"], nature: nil)
          .update_all(nature: data["nature"])
      end
    end

    # Étiquettes : rapprochées par leur nom. Une étiquette disparue de l'origine est supprimée ici.
    def sync_labels!(procedure)
      return unless @snapshot.key?("labels") && defined?(::Label)

      wanted = @snapshot["labels"].index_by { _1["name"] }
      ::Label.where(procedure_id: procedure.id).where.not(name: wanted.keys).destroy_all
      wanted.each_value do |data|
        label = ::Label.find_or_initialize_by(procedure_id: procedure.id, name: data["name"])
        label.assign_attributes(data.slice("color", "position").select { |k, _| label.has_attribute?(k) })
        label.save!(validate: false)
      end
    end

    def sync_mail_templates!(procedure)
      (@snapshot["mail_templates"] || {}).each do |table, rows|
        next unless ProcedureSnapshot::MAIL_TABLES.include?(table)

        TableCopy.replace!(table, procedure.id, rows)
      end
    end

    # Modèles d'attestation et leurs images (logo, signature).
    def sync_attestation_templates!(procedure)
      return unless @snapshot.key?("attestation_templates") && TableCopy.table?("attestation_templates")

      known = existing_attestation_blobs(procedure)
      old_ids = TableCopy.rows("attestation_templates", procedure.id).map { _1["id"] }
      ActiveStorage::Attachment.where(record_type: "AttestationTemplate", record_id: old_ids).delete_all
      TableCopy.replace!("attestation_templates", procedure.id, @snapshot["attestation_templates"]).each do |data, id|
        files = Array(data["_files"])
        next if files.empty?
        next Rails.logger.info("[ds_federation] images d'attestation recopiées au prochain envoi") unless @with_files

        Files.attach!(origin: @origin, record_type: "AttestationTemplate", record_id: id, files: files, known: known)
      end
    end

    def existing_attestation_blobs(procedure)
      ids = TableCopy.rows("attestation_templates", procedure.id).map { _1["id"] }
      ActiveStorage::Attachment.where(record_type: "AttestationTemplate", record_id: ids).includes(:blob).map(&:blob).index_by(&:checksum)
    end

    # Logo, notice et délibération de la démarche.
    def sync_files!(procedure)
      return unless @with_files && @snapshot.key?("files")

      Files.replace!(origin: @origin, record_type: procedure.class.polymorphic_name, record_id: procedure.id,
                     files: @snapshot["files"], names: ProcedureSnapshot::PROCEDURE_FILES)
    end

    # Comptes administrateurs retrouvés par e-mail. Absents : créés sans mot de passe utilisable
    # (comptes miroirs). La personne pourra s'y connecter en réinitialisant son mot de passe.
    def find_or_create_administrateurs
      emails = Array(@snapshot["administrateurs"]).map { Accounts.normalize(_1) }.reject(&:blank?).uniq
      raise Failure, "aucun administrateur dans l'image de la démarche" if emails.empty?

      emails.map { Accounts.find_or_create_administrateur!(_1) }
    end

    def sync_service!(procedure, administrateur)
      data = @snapshot["service"]
      return if data.blank?

      service = ::Service.find_or_initialize_by(administrateur: administrateur, nom: data["nom"])
      service.assign_attributes(data.slice(*ProcedureSnapshot::SERVICE_ATTRIBUTES))
      if service.save
        procedure.update!(service: service) if procedure.service_id != service.id
      else
        Rails.logger.warn("[ds_federation] service non recopié : #{service.errors.full_messages.to_sentence}")
      end
    end

    # Reconstruit le formulaire du brouillon pour qu'il soit identique à celui reçu.
    def sync_form!(revision)
      form = @snapshot["form"] || {}
      wanted = form["types_de_champ"] || []
      return if same_form?(revision, wanted)

      # 1. Retirer les champs actuels (un bloc répétable part avec ses enfants).
      revision.type_de_champs.reject(&:enclosing_repetition).map(&:stable_id).each do |stable_id|
        revision.remove_type_de_champ(stable_id)
      end

      # 2. Les ajouter dans l'ordre du document, avec leurs stable_id d'origine.
      last_in_block = {}
      wanted.each do |tdc|
        block = tdc["parent_stable_id"] || (tdc["private"] ? :private : :public)
        params = tdc.slice(*ProcedureSnapshot::TYPE_DE_CHAMP_ATTRIBUTES).symbolize_keys.merge(
          stable_id: tdc["stable_id"],
          options: local_options(tdc),
          parent_stable_id: tdc["parent_stable_id"],
          after_stable_id: last_in_block[block]
        )
        added = revision.add_type_de_champ(params)
        if added.errors.any? || added.stable_id != tdc["stable_id"]
          raise Failure, "champ « #{tdc['libelle']} » (#{tdc['stable_id']}) : #{added.errors.full_messages.to_sentence.presence || 'stable_id différent'}"
        end

        last_in_block[block] = tdc["stable_id"]
      end

      # 3. Les conditions, une fois tous les champs présents (elles se référencent entre elles).
      revision.reload
      wanted.each do |tdc|
        next if tdc["condition"].nil?

        local = revision.type_de_champ(tdc["stable_id"])
        ::TypeDeChamp.where(id: local.id).update_all(["condition = CAST(? AS jsonb)", tdc["condition"].to_json])
      end

      write_raw_json(revision, "ineligibilite_rules", form["ineligibilite_rules"])
      revision.update_columns(form.slice("ineligibilite_enabled", "ineligibilite_message").compact.merge(updated_at: Time.current))
    end

    def local_options(tdc)
      options = tdc["options"] || {}
      DossierLinks.dossier_link?(tdc) ? DossierLinks.import_options(options) : options
    end

    def same_form?(revision, wanted)
      # Les fichiers des champs (modèles de PJ) sont recopiés à part : hors de la comparaison.
      current = ProcedureSnapshot.form(revision)[:types_de_champ].map { _1.except("files").compact }
      current == wanted.map { _1.except("files").compact }
    end

    def sync_groupes!(procedure, administrateur)
      groupes = @snapshot["groupe_instructeurs"] || []
      shared = SharedProcedure.find_by(procedure_id: procedure.id)
      groupes.each do |data|
        groupe = find_or_create_groupe!(procedure, shared, data)
        groupe.update_columns(closed: !!data["closed"])
        write_raw_json(groupe, "routing_rule", data["routing_rule"])
        ProcedureExtras.sync_contact_information!(groupe, data["contact_information"]) if data.key?("contact_information")
        procedure.update!(defaut_groupe_instructeur: groupe) if data["defaut"]
      end

      # Les instructeurs restent propres à chaque instance. Pour que la démarche puisse
      # être publiée, l'administrateur instruit le groupe par défaut s'il est vide.
      defaut = procedure.reload.defaut_groupe_instructeur
      if defaut && defaut.instructeurs.empty? && administrateur.respond_to?(:instructeur) && administrateur.instructeur
        defaut.instructeurs << administrateur.instructeur
      end
    end

    # Groupe désigné par son identifiant partagé (renommage suivi), sinon par son libellé.
    def find_or_create_groupe!(procedure, shared, data)
      known = shared && SharedRecord.lookup(shared, data["shared_id"], "GroupeInstructeur")
      groupe = known && procedure.groupe_instructeurs.find_by(id: known.record_id)
      groupe ||= procedure.groupe_instructeurs.find_or_create_by!(label: data["label"])
      groupe.update!(label: data["label"]) if groupe.label != data["label"]
      if shared && data["shared_id"].present? && known.nil?
        SharedRecord.find_or_create_by!(record_type: "GroupeInstructeur", record_id: groupe.id) do |r|
          r.shared_procedure = shared
          r.shared_id = data["shared_id"]
        end
      end
      groupe
    end

    def sync_publication!(procedure, administrateur)
      target = @snapshot["aasm_state"].to_s
      return unless target == "publiee"

      if procedure.brouillon? || procedure.respond_to?(:close?) && procedure.close? || procedure.respond_to?(:depubliee?) && procedure.depubliee?
        procedure.publish_or_reopen!(administrateur, publication_path(procedure))
      elsif procedure.respond_to?(:draft_changed?) && procedure.draft_changed?
        procedure.publish_revision!(administrateur)
      end
    end

    # Même adresse que sur l'instance d'origine si elle est libre ici.
    # Sinon une adresse dérivée : on ne dépublie jamais une autre démarche de cette instance.
    def publication_path(procedure)
      wanted = @snapshot["path"].presence
      return procedure.path if wanted.nil?
      return wanted if !procedure.respond_to?(:path_available?) || procedure.path_available?(wanted)

      "#{wanted}-partagee"
    end

    def write_raw_json(record, column, value)
      return unless record.has_attribute?(column)

      sql = value.nil? ? ["#{column} = NULL"] : ["#{column} = CAST(? AS jsonb)", value.to_json]
      record.class.where(id: record.id).update_all(sql)
    end
  end
end
