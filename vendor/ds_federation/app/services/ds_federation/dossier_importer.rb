# frozen_string_literal: true

module DsFederation
  # Crée ou met à jour la copie locale d'un dossier à partir de son image (DossierSnapshot).
  # Les changements d'état sont recopiés tels quels, sans rejouer les transitions :
  # pas d'e-mail ni d'attestation générés ici, l'instance d'origine s'en est chargée.
  class DossierImporter
    class Failure < Error; end

    include Owner
    include Form
    include Messages
    include Reviews
    include Decision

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
            discard!(dossier, record)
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

    # Modification concurrente perdue (la version de l'instance d'origine l'emporte) : on ne garde
    # que les nouveaux messages, avis et invités, qui s'ajoutent sans rien écraser.
    def discard!(dossier, record)
      Rails.logger.warn("[ds_federation] dossier #{record.shared_id} : modification concurrente de #{@origin&.identifier} ignorée, " \
                        "la version de l'instance d'origine l'emporte")
      sync_commentaires!(dossier, only_new: true)
      sync_avis!(dossier, only_new: true)
      invited = Invites.sync!(@shared_procedure, dossier, @snapshot["invites"], only_new: true)
      Conflicts.discarded!(record, @snapshot, dossier)
      follow_up(dossier)
      send_back(dossier) if invited # la réplique retire les invités absents de l'image de l'origine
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
      attributes = (@snapshot["attributes"] || {}).filter { |k, _| columns.include?(k) && DossierSnapshot::DOSSIER_ATTRIBUTES.include?(k) }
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

    def attach_files!(champ, files, known_blobs)
      attach_to!(DsModels.champ_record_type, champ.id, files, known_blobs)
    end

    def attach_to!(record_type, record_id, files, known_blobs)
      Files.attach!(origin: @origin, record_type: record_type, record_id: record_id, files: files, known: known_blobs)
    end
  end
end
