# frozen_string_literal: true

module DsFederation
  # Crée ou met à jour la copie locale d'un dossier à partir de son image (DossierSnapshot).
  # Les changements d'état sont recopiés tels quels, sans rejouer les transitions :
  # pas d'e-mail ni d'attestation générés ici, l'instance d'origine s'en est chargée.
  class DossierImporter
    class Failure < Error; end

    def self.apply!(shared_procedure:, origin:, snapshot:)
      new(shared_procedure, origin, snapshot).apply!
    end

    def initialize(shared_procedure, origin, snapshot)
      @shared_procedure = shared_procedure
      @origin = origin
      @snapshot = snapshot.deep_stringify_keys
      if @snapshot["format_version"].to_i != DossierSnapshot::FORMAT_VERSION
        raise Failure, "format d'image de dossier non pris en charge : #{@snapshot['format_version']}"
      end
    end

    def apply!
      procedure = @shared_procedure.procedure or raise Failure, "démarche locale introuvable"

      Current.set(applying: true) do
        ::Dossier.transaction do
          shared_id = @snapshot["shared_id"].to_s
          raise Failure, "identifiant de dossier invalide : #{shared_id.first(80)}" unless shared_id.start_with?("sd_")

          record = SharedRecord.lookup(@shared_procedure, shared_id, "Dossier")
          dossier = record ? record.record : create_dossier!(procedure)
          if dossier.nil?
            # Supprimé ici (fin de conservation, demande de l'usager…) : il n'est pas recréé.
            Rails.logger.info("[ds_federation] dossier #{shared_id} supprimé ici : image ignorée")
            return nil
          end
          if dossier.revision&.procedure_id != procedure.id
            raise Failure, "le dossier #{shared_id} n'appartient pas à la démarche #{@shared_procedure.shared_id}"
          end
          @notifications = Notifications.state_of(dossier, created: record.nil?)
          expiration = Expiration.state_of(dossier)
          record ||= SharedRecord.create!(shared_procedure: @shared_procedure, shared_id: shared_id, record: dossier,
                                          version_vector: { "deposited" => "there" })
          record.lock!

          if Conflicts.keep_local_decision?(@shared_procedure, record, dossier, @snapshot)
            Rails.logger.info("[ds_federation] dossier #{shared_id} : décision prise ici gardée, seuls les éléments secondaires sont repris")
            apply_secondary!(dossier)
            follow_up(dossier)
            return dossier
          end

          stale = Conflicts.stale?(@shared_procedure, record, @snapshot)
          keep_secondary = stale && Conflicts.keep_partner_decision?(record, dossier, @snapshot)
          if stale && !keep_secondary
            # Modification concurrente perdue (la version de l'instance d'origine l'emporte) : on ne garde
            # que les nouveaux messages, avis et invités, qui s'ajoutent sans rien écraser.
            Rails.logger.warn("[ds_federation] dossier #{shared_id} : modification concurrente de #{@origin&.identifier} ignorée, " \
                              "la version de l'instance d'origine l'emporte")
            sync_commentaires!(dossier, only_new: true)
            sync_avis!(dossier, only_new: true)
            invited = Invites.sync!(@shared_procedure, dossier, @snapshot["invites"], only_new: true)
            Conflicts.discarded!(record, @snapshot, dossier)
            follow_up(dossier)
            send_back(dossier) if invited # la réplique retire les invités absents de l'image de l'origine
            return dossier
          end

          update_dossier!(dossier, procedure, record, except: keep_secondary ? Conflicts::SECONDARY_ATTRIBUTES : [])
          sync_individual!(dossier)
          sync_etablissement!(dossier)
          sync_champs!(dossier, only: keep_secondary ? :public : nil)
          sync_traitements!(dossier)
          sync_commentaires!(dossier)
          sync_labels!(dossier) unless keep_secondary
          sync_avis!(dossier)
          sync_by_commentaire!("DossierCorrection", "corrections", DossierSnapshot::CORRECTION_COLUMNS, dossier)
          sync_by_commentaire!("DossierPendingResponse", "pending_responses", DossierSnapshot::PENDING_RESPONSE_COLUMNS, dossier)
          sync_justificatif!(dossier)
          sync_attestation!(dossier)
          Invites.sync!(@shared_procedure, dossier, @snapshot["invites"])
          Expiration.restart!(dossier.reload, expiration)
          update_expiration!(dossier)
          # L'état reçu devient l'état connu des deux côtés : la prochaine modification locale sera envoyée.
          Conflicts.applied!(record, @snapshot, dossier)
          follow_up(dossier)
          after_apply(dossier, merged: keep_secondary)
          dossier
        end
      end
    end

    private

    # Éléments secondaires seulement (voir Conflicts) : étiquettes, annotations privées, archivage.
    def apply_secondary!(dossier)
      columns = ::Dossier.column_names & Conflicts::SECONDARY_ATTRIBUTES
      dossier.update_columns((@snapshot["attributes"] || {}).slice(*columns).merge("updated_at" => Time.current))
      sync_champs!(dossier, only: :private)
      sync_labels!(dossier)
    end

    # Suites données par l'instance d'origine, une fois l'image enregistrée.
    def after_apply(dossier, merged:)
      return unless @shared_procedure.origin_here?

      ActiveRecord.after_all_transactions_commit { AutomaticDecisions.process_later(dossier) }
      # Décision de la réplique et éléments secondaires d'ici réunis : le résultat est renvoyé à la réplique.
      send_back(dossier) if merged
    end

    def send_back(dossier)
      ActiveRecord.after_all_transactions_commit do
        Current.set(applying: false) { Publisher.dossier_changed(dossier, "updated", force: true) }
      end
    end

    # Ce que DN fait après une action locale : pastilles des instructeurs et index de recherche (différé par DN).
    def follow_up(dossier)
      Notifications.refresh!(dossier, @notifications)
      return unless dossier.respond_to?(:index_search_terms_later)

      ActiveRecord.after_all_transactions_commit do
        dossier.index_search_terms_later
      rescue StandardError => e
        Publisher.report(e, "dossier #{dossier.id} : recherche non réindexée")
      end
    end

    def create_dossier!(procedure)
      revision = procedure.published_revision || procedure.draft_revision
      check_state!(@snapshot.dig("attributes", "state"))
      dossier = ::Dossier.new(revision: revision, user: aliased_owner || find_or_create_user, state: @snapshot.dig("attributes", "state"))
      dossier.save!(validate: false)
      dossier
    end

    def update_dossier!(dossier, procedure, record, except: [])
      columns = ::Dossier.column_names - except
      attributes = (@snapshot["attributes"] || {}).select { |k, _| columns.include?(k) && DossierSnapshot::DOSSIER_ATTRIBUTES.include?(k) }
      attributes.reject! { |k, v| v.nil? && DossierSnapshot::ONCE_ATTRIBUTES.include?(k) }
      check_state!(attributes["state"]) if attributes.key?("state")
      groupe = procedure.groupe_instructeurs.find_by(label: @snapshot["groupe_instructeur_label"]) || procedure.defaut_groupe_instructeur
      attributes["groupe_instructeur_id"] = groupe&.id if columns.include?("groupe_instructeur_id")
      attributes["updated_at"] = Time.current
      # Transfert du dossier à un autre usager : le propriétaire suit l'image (sauf changement d'adresse, voir owner_for).
      user = owner_for(dossier, record)
      attributes["user_id"] = user.id if dossier.user_id != user.id
      dossier.update_columns(attributes)
    end

    # L'état est recopié sans transition : il doit au moins être un état connu de Démarches Numériques.
    def check_state!(state)
      states = ::Dossier.respond_to?(:aasm) ? ::Dossier.aasm.states.map { _1.name.to_s } : nil
      raise Failure, "état de dossier inconnu : #{state.to_s.first(40)}" if states && !states.include?(state.to_s)
    end

    # Les comptes ne changent jamais à cause d'un changement d'adresse fait sur l'autre instance (l'identité est
    # gérée par le fournisseur de connexion de chaque instance, par ex. Keycloak) : le dossier reste à son
    # propriétaire, et la nouvelle adresse est retenue comme alias de ce compte pour ce dossier.
    # Un vrai transfert (autre personne, sans ancienne adresse) change toujours le propriétaire.
    def owner_for(dossier, record)
      owner = dossier.user
      return aliased_owner || find_or_create_user if owner.nil?

      email = Accounts.normalize(@snapshot["user_email"])
      return owner if Accounts.normalize(owner.email) == email

      aliases = Array(record.version_vector.to_h["user_email_aliases"])
      previous = Accounts.normalize(@snapshot["user_previous_email"])
      if previous.present? && (Accounts.normalize(owner.email) == previous || aliases.include?(previous))
        record.update_columns(version_vector: record.version_vector.to_h.merge("user_email_aliases" => (aliases + [email]).uniq))
        return owner
      end
      return owner if aliases.include?(email)

      aliased_owner || find_or_create_user
    end

    # Compte local déjà associé à cette adresse par un changement d'adresse reçu (autre dossier du même usager).
    def aliased_owner
      email = Accounts.normalize(@snapshot["user_email"])
      return nil if email.blank?

      record = SharedRecord.where(record_type: "Dossier")
                           .where("version_vector -> 'user_email_aliases' @> ?::jsonb", [email].to_json)
                           .order(:id).last
      record && ::Dossier.find_by(id: record.record_id)&.user
    end

    def find_or_create_user
      raise Failure, "dossier sans usager" if @snapshot["user_email"].blank?

      @user ||= Accounts.find_or_create_user!(@snapshot["user_email"])
    end

    def sync_individual!(dossier)
      data = @snapshot["individual"]
      return if data.blank? || !dossier.respond_to?(:individual)

      individual = dossier.individual || dossier.build_individual
      individual.assign_attributes(data.slice(*(DossierSnapshot::INDIVIDUAL_ATTRIBUTES & individual.class.column_names)))
      individual.save!(validate: false)
    end

    def sync_etablissement!(dossier)
      data = @snapshot["etablissement"]
      return if data.blank? || !dossier.respond_to?(:etablissement)

      etablissement = dossier.etablissement || dossier.build_etablissement
      etablissement.assign_attributes(etablissement_attributes(data))
      etablissement.save!(validate: false)
    end

    # Remplace les champs du flux principal par ceux reçus. Les pièces jointes déjà présentes
    # (même empreinte) sont réutilisées, les autres sont téléchargées depuis l'instance d'origine.
    # only : :public (formulaire) ou :private (annotations) pour ne toucher qu'à une partie.
    def sync_champs!(dossier, only: nil)
      klass = DsModels.champ_class
      columns = klass.column_names
      scope = klass.where(dossier_id: dossier.id)
      scope = scope.where(stream: "main") if columns.include?("stream")
      scope = scope.where(private: only == :private) if only

      known_blobs = existing_blobs(scope)
      old_ids = scope.pluck(:id)
      ActiveStorage::Attachment.where(record_type: DsModels.champ_record_type, record_id: old_ids).delete_all
      geo_areas_sql(["DELETE FROM geo_areas WHERE champ_id IN (?)", old_ids]) if old_ids.any?
      klass.where(id: old_ids).delete_all

      (@snapshot["champs"] || []).each do |data|
        next if only && Conflicts.private_champ?(data) != (only == :private)

        row = data.slice(*(DossierSnapshot::CHAMP_COLUMNS & columns))
        # Le type (STI) vient de l'autre instance : uniquement une classe de champ.
        raise Failure, "type de champ refusé : #{row['type'].to_s.first(80)}" if row.key?("type") && !row["type"].to_s.match?(/\AChamps::\w+\z/)
        row["dossier_id"] = dossier.id
        row["value"] = DossierLinks.import_value(data["dossier_link_shared_id"]) if data.key?("dossier_link_shared_id")
        if data["referentiel_items"]
          local = ProcedureExtras.import_item_positions(dossier.revision_id, data["stable_id"], data["referentiel_items"])
          row["value"] = local if local
        end
        row["stream"] = "main" if columns.include?("stream")
        row["created_at"] = row["updated_at"] = Time.current
        if data["etablissement"].present? && columns.include?("etablissement_id") && defined?(::Etablissement)
          etablissement = ::Etablissement.new(etablissement_attributes(data["etablissement"]))
          etablissement.save!(validate: false)
          row["etablissement_id"] = etablissement.id
        end
        id = klass.insert_all([row], returning: [:id]).rows.first.first

        DossierSnapshot::CHAMP_JSON_COLUMNS.each do |column|
          next unless columns.include?(column) && !data[column].nil?

          klass.where(id: id).update_all(["#{column} = CAST(? AS jsonb)", data[column].to_json])
        end

        (data["geo_areas"] || []).each do |area|
          geo_areas_sql([
            "INSERT INTO geo_areas (champ_id, cadastre_error, cadastre_state, geo_reference_id, geometry, properties, source, uuid, created_at, updated_at) " \
            "VALUES (?, ?, ?, ?, CAST(? AS jsonb), CAST(? AS jsonb), ?, ?, NOW(), NOW())",
            id, area["cadastre_error"], area["cadastre_state"], area["geo_reference_id"],
            area["geometry"]&.to_json, area["properties"]&.to_json, area["source"], area["uuid"]
          ])
        end

        attach_files!(klass.find(id), data["attachments"] || [], known_blobs)
      end
    end

    # Historique des décisions : remplacé par celui de l'instance émettrice, qui contient déjà
    # les décisions reçues de cette instance (les dossiers circulent dans les deux sens).
    def sync_traitements!(dossier)
      return unless defined?(::Traitement) && @snapshot.key?("traitements")

      columns = ::Traitement.column_names
      ::Traitement.where(dossier_id: dossier.id).delete_all
      rows = @snapshot["traitements"].map do |data|
        row = data.slice(*(DossierSnapshot::TRAITEMENT_COLUMNS & columns))
        row["dossier_id"] = dossier.id
        row["revision_id"] = dossier.revision_id if columns.include?("revision_id")
        row
      end
      ::Traitement.insert_all(rows) if rows.any?
    end

    # Messagerie : ajout des messages inconnus, mise à jour des messages connus (suppression
    # logique par exemple). Insertion directe : aucun e-mail n'est renvoyé par cette instance.
    def sync_commentaires!(dossier, only_new: false)
      return unless defined?(::Commentaire) && @snapshot.key?("commentaires")

      columns = ::Commentaire.column_names
      @snapshot["commentaires"].each do |data|
        row = data.slice(*(DossierSnapshot::COMMENTAIRE_COLUMNS & columns))
        row["body"] = row["body"].to_s if columns.include?("body")
        record = SharedRecord.lookup(@shared_procedure, data["shared_id"], "Commentaire")

        if record
          ::Commentaire.where(id: record.record_id, dossier_id: dossier.id).update_all(row.except("created_at", "seen_by_recipient_at")) unless only_new
          next
        end

        row["dossier_id"] = dossier.id
        row.merge!(commentaire_author(data, columns))
        row["created_at"] ||= Time.current
        row["updated_at"] ||= row["created_at"]
        id = ::Commentaire.insert_all([row], returning: [:id]).rows.first.first
        SharedRecord.create!(shared_procedure: @shared_procedure, shared_id: data["shared_id"], record_type: "Commentaire", record_id: id)
        attach_to!("Commentaire", id, data["attachments"] || [], {})
      end
    end

    # Auteur du message : l'instructeur est rapproché par e-mail et créé s'il n'existe pas ici,
    # sans quoi son message apparaîtrait comme écrit par l'usager.
    def commentaire_author(data, columns)
      email = data["email"].to_s.strip
      attributes = { "email" => email }
      case data["author_kind"]
      when "instructeur"
        instructeur = find_or_create_instructeur(email)
        attributes["instructeur_id"] = instructeur&.id if columns.include?("instructeur_id")
      when "expert"
        expert = Accounts.find_expert(email)
        attributes["expert_id"] = expert&.id if expert && columns.include?("expert_id")
      end
      attributes
    end

    def find_or_create_instructeur(email)
      Accounts.find_or_create_instructeur(email)
    end

    # Étiquettes : rapprochées par leur nom (les étiquettes elles-mêmes viennent de la démarche).
    def sync_labels!(dossier)
      return unless @snapshot.key?("labels") && defined?(::DossierLabel) && defined?(::Label)

      procedure_id = @shared_procedure.procedure_id
      label_ids = ::Label.where(procedure_id: procedure_id, name: @snapshot["labels"]).pluck(:id)
      missing = @snapshot["labels"] - ::Label.where(id: label_ids).pluck(:name)
      Rails.logger.warn("[ds_federation] étiquettes inconnues ici : #{missing.join(', ')}") if missing.any?
      ::DossierLabel.where(dossier_id: dossier.id).where.not(label_id: label_ids).delete_all
      present = ::DossierLabel.where(dossier_id: dossier.id).pluck(:label_id)
      rows = (label_ids - present).map { { dossier_id: dossier.id, label_id: _1, created_at: Time.current, updated_at: Time.current } }
      ::DossierLabel.insert_all(rows) if rows.any?
    end

    # Avis d'experts : ajout ou mise à jour par identifiant partagé, sans e-mail.
    # L'expert est rattaché à la démarche ici s'il ne l'était pas (compte créé au besoin, sans mot de passe utilisable).
    def sync_avis!(dossier, only_new: false)
      return unless @snapshot.key?("avis") && defined?(::Avis)

      columns = ::Avis.column_names
      @snapshot["avis"].each do |data|
        row = data.slice(*(DossierSnapshot::AVIS_COLUMNS & columns))
        record = SharedRecord.lookup(@shared_procedure, data["shared_id"], "Avis")
        if record
          next if only_new

          ::Avis.where(id: record.record_id, dossier_id: dossier.id).update_all(row.except("created_at"))
          avis_id = record.record_id
        else
          row["dossier_id"] = dossier.id
          row["experts_procedure_id"] = experts_procedure_for(data["expert_email"]).id
          row.merge!(avis_claimant(data))
          row["created_at"] ||= Time.current
          row["updated_at"] ||= row["created_at"]
          avis_id = ::Avis.insert_all([row], returning: [:id]).rows.first.first
          SharedRecord.create!(shared_procedure: @shared_procedure, shared_id: data["shared_id"], record_type: "Avis", record_id: avis_id)
        end
        Files.replace!(origin: @origin, record_type: "Avis", record_id: avis_id, files: data["files"], names: DossierSnapshot::AVIS_FILES)
      end
    end

    def experts_procedure_for(email)
      expert = Accounts.find_or_create_expert!(email)
      ::ExpertsProcedure.find_or_create_by!(expert_id: expert.id, procedure_id: @shared_procedure.procedure_id)
    end

    def avis_claimant(data)
      email = data["claimant_email"].to_s.strip.downcase
      claimant =
        if data["claimant_type"] == "Expert"
          Accounts.find_expert(email)
        else
          find_or_create_instructeur(email)
        end
      claimant ||= find_or_create_instructeur(email) # repli : l'avis doit avoir un demandeur
      raise Failure, "demandeur de l'avis #{email} introuvable" if claimant.nil?

      { "claimant_id" => claimant.id, "claimant_type" => claimant.class.polymorphic_name }
    end

    # Demandes de correction / attentes de réponse : retrouvées par le message qui les porte.
    def sync_by_commentaire!(class_name, key, columns, dossier)
      klass = class_name.safe_constantize
      return unless klass && @snapshot.key?(key)

      columns &= klass.column_names
      @snapshot[key].each do |data|
        commentaire_id = SharedRecord.lookup(@shared_procedure, data["commentaire_shared_id"], "Commentaire")&.record_id
        next if commentaire_id.nil?

        values = data.slice(*columns)
        if (existing = klass.find_by(dossier_id: dossier.id, commentaire_id: commentaire_id))
          existing.update_columns(values.except("created_at"))
        else
          klass.insert_all([values.merge("dossier_id" => dossier.id, "commentaire_id" => commentaire_id,
                                         "created_at" => values["created_at"] || Time.current, "updated_at" => Time.current)])
        end
      end
    end

    def sync_justificatif!(dossier)
      return unless @snapshot.key?("justificatif")

      Files.replace!(origin: @origin, record_type: dossier.class.polymorphic_name, record_id: dossier.id,
                     files: @snapshot["justificatif"], names: ["justificatif_motivation"])
    end

    # Attestation de décision : le PDF de l'instance qui a décidé (pas de régénération ici).
    def sync_attestation!(dossier)
      return unless @snapshot.key?("attestation") && defined?(::Attestation)

      data = @snapshot["attestation"]
      if data.nil?
        ::Attestation.where(dossier_id: dossier.id).find_each { |a| ActiveStorage::Attachment.where(record_type: "Attestation", record_id: a.id).delete_all }
        ::Attestation.where(dossier_id: dossier.id).delete_all
        return
      end

      attestation = ::Attestation.where(dossier_id: dossier.id).order(:created_at, :id).last
      unless attestation
        id = ::Attestation.insert_all([{ dossier_id: dossier.id, title: data["title"], created_at: data["created_at"] || Time.current,
                                         updated_at: Time.current }], returning: [:id]).rows.first.first
        attestation = ::Attestation.find(id)
      end
      attestation.update_columns(title: data["title"]) if attestation.has_attribute?(:title) && attestation.title != data["title"]
      Files.replace!(origin: @origin, record_type: "Attestation", record_id: attestation.id, files: data["files"], names: ["pdf"])
    end

    # Date d'expiration calculée localement, comme le fait Démarches Numériques à chaque transition.
    def update_expiration!(dossier)
      return unless ::Dossier.column_names.include?("expired_at") && dossier.respond_to?(:expiration_date)

      dossier.reload
      expired_at = dossier.expiration_date
      dossier.update_column(:expired_at, expired_at)
    rescue StandardError => e
      Rails.logger.warn("[ds_federation] dossier #{dossier.id} : date d'expiration non calculée : #{e.message}")
      fallback = @snapshot.dig("attributes", "expired_at")
      dossier.update_column(:expired_at, fallback) if fallback
    end

    # Colonnes d'établissement reçues, sans identifiants (ils sont propres à chaque instance).
    def etablissement_attributes(data)
      data.to_h.except(*DossierSnapshot::IGNORED_ETABLISSEMENT_COLUMNS).slice(*::Etablissement.column_names)
    end

    def geo_areas_sql(sql)
      return unless DsModels.table?("geo_areas")

      ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql(sql))
    end

    def existing_blobs(scope)
      ActiveStorage::Attachment.where(record_type: DsModels.champ_record_type, record_id: scope.select(:id))
        .includes(:blob).map(&:blob).index_by(&:checksum)
    end

    def attach_files!(champ, files, known_blobs)
      attach_to!(DsModels.champ_record_type, champ.id, files, known_blobs)
    end

    def attach_to!(record_type, record_id, files, known_blobs)
      Files.attach!(origin: @origin, record_type: record_type, record_id: record_id, files: files, known: known_blobs)
    end
  end
end
