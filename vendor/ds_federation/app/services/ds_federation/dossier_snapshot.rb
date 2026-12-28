# frozen_string_literal: true

module DsFederation
  # Image complète d'un dossier déposé : état, dates, demandeur, champs (formulaire et annotations
  # privées) et références des pièces jointes. Les fichiers eux-mêmes sont téléchargés à part.
  module DossierSnapshot
    FORMAT_VERSION = 1

    DOSSIER_ATTRIBUTES = %w[
      state depose_at en_construction_at en_instruction_at processed_at motivation
      for_tiers mandataire_first_name mandataire_last_name autorisation_donnees
      last_champ_updated_at last_champ_private_updated_at identity_updated_at
      last_commentaire_updated_at last_commentaire_piece_jointe_updated_at sva_svr_decision_on expired_at
      declarative_triggered_at sva_svr_decision_triggered_at
      archived archived_at archived_by hidden_by_administration_at hidden_by_user_at hidden_by_reason
      conservation_extension
    ].freeze

    # Dates posées une seule fois par Démarches Numériques : une image qui ne les connaît pas ne les efface pas.
    ONCE_ATTRIBUTES = %w[declarative_triggered_at sva_svr_decision_triggered_at].freeze

    TRAITEMENT_COLUMNS = %w[state motivation processed_at instructeur_email checkpoint browser_name browser_version browser_supported].freeze
    AVIS_COLUMNS = %w[introduction answer question_label question_answer confidentiel reminded_at revoked_at created_at updated_at].freeze
    AVIS_FILES = %w[piece_justificative_file introduction_file].freeze
    JUSTIFICATIF_FILES = %w[justificatif_motivation].freeze
    CORRECTION_COLUMNS = %w[reason created_at resolved_at cancelled_at].freeze
    PENDING_RESPONSE_COLUMNS = %w[created_at responded_at].freeze
    COMMENTAIRE_COLUMNS = %w[body created_at updated_at discarded_at seen_by_recipient_at deletable].freeze

    # Colonnes JSON copiées telles qu'en base, sans les sérialiseurs de l'application.
    CHAMP_JSON_COLUMNS = %w[value_json data].freeze
    REFERENTIEL_LIST_CHAMPS = %w[Champs::DropDownListChamp Champs::MultipleDropDownListChamp].freeze
    CHAMP_COLUMNS = %w[type stable_id row_id private value external_id external_state prefilled updated_by value_updated_at].freeze

    INDIVIDUAL_ATTRIBUTES = %w[nom prenom gender birthdate email notification_method].freeze
    IGNORED_ETABLISSEMENT_COLUMNS = %w[id dossier_id created_at updated_at].freeze

    module_function

    def build(dossier, shared_id, shared_procedure: nil)
      snapshot = {
        format_version: FORMAT_VERSION,
        shared_id: shared_id,
        user_email: dossier.user&.email,
        groupe_instructeur_label: dossier.groupe_instructeur&.label,
        attributes: attributes(dossier),
        individual: dossier.try(:individual)&.attributes&.slice(*INDIVIDUAL_ATTRIBUTES),
        etablissement: etablissement(dossier.try(:etablissement)),
        champs: champs(dossier),
        traitements: traitements(dossier),
        commentaires: commentaires(dossier, shared_procedure),
        labels: labels(dossier),
        avis: avis(dossier, shared_procedure),
        invites: Invites.snapshot(dossier, shared_procedure),
        corrections: by_commentaire("DossierCorrection", dossier, CORRECTION_COLUMNS),
        pending_responses: by_commentaire("DossierPendingResponse", dossier, PENDING_RESPONSE_COLUMNS),
        justificatif: Files.describe(dossier.class.polymorphic_name, dossier.id, names: JUSTIFICATIF_FILES),
        attestation: attestation(dossier),
      }
      # Adresse de l'usager changée ou comptes fusionnés : l'autre instance peut renommer le compte (Accounts).
      previous = Current.previous_user_emails.to_h[dossier.user_id]
      snapshot[:user_previous_email] = previous if previous.present?
      snapshot.delete(:invites) if snapshot[:invites].nil?
      snapshot
    end

    # Prolongation de conservation : durée ISO 8601 (« P1M »), sans quoi JSON la réduirait à un nombre de secondes.
    def attributes(dossier)
      values = dossier.attributes.slice(*(DOSSIER_ATTRIBUTES & dossier.class.column_names))
      extension = values["conservation_extension"]
      values["conservation_extension"] = extension.iso8601 if extension.respond_to?(:iso8601)
      values
    end

    def labels(dossier)
      return [] unless defined?(::DossierLabel) && defined?(::Label)

      ::Label.joins(:dossier_labels).where(dossier_labels: { dossier_id: dossier.id }).order(:position, :id).pluck(:name)
    end

    # Avis d'experts : fusionnés par identifiant partagé, comme les messages.
    def avis(dossier, shared_procedure)
      return [] unless defined?(::Avis) && shared_procedure

      all = ::Avis.where(dossier_id: dossier.id).order(:created_at, :id).to_a
      ids = all.map(&:id)
      shared_ids = SharedRecord.ids_for!("Avis", ids, "sa", shared_procedure)
      files = Files.describe_many("Avis", ids, names: AVIS_FILES)
      all.map do |avis|
        avis.attributes.slice(*(AVIS_COLUMNS & ::Avis.column_names)).as_json.merge(
          "shared_id" => shared_ids[avis.id],
          "expert_email" => avis.try(:expert)&.user&.email,
          "claimant_type" => avis.try(:claimant_type),
          "claimant_email" => avis.try(:claimant)&.try(:email) || avis.try(:claimant)&.try(:user)&.email,
          "files" => files[avis.id] || []
        )
      end
    end

    # Demandes de correction et attentes de réponse : rattachées au message qui les porte.
    def by_commentaire(class_name, dossier, columns)
      klass = class_name.safe_constantize
      return [] unless klass && defined?(::Commentaire)

      rows = klass.where(dossier_id: dossier.id).where.not(commentaire_id: nil).order(:id).to_a
      shared_ids = SharedRecord.where(record_type: "Commentaire", record_id: rows.map(&:commentaire_id)).pluck(:record_id, :shared_id).to_h
      rows.filter_map do |row|
        shared_id = shared_ids[row.commentaire_id] or next

        row.attributes.slice(*(columns & klass.column_names)).as_json.merge("commentaire_shared_id" => shared_id)
      end
    end

    # Dernière attestation de décision (PDF généré par l'instance qui a pris la décision).
    def attestation(dossier)
      return nil unless defined?(::Attestation)

      attestation = ::Attestation.where(dossier_id: dossier.id).order(:created_at, :id).last
      return nil if attestation.nil?

      {
        "title" => attestation.try(:title), "created_at" => attestation.created_at.as_json,
        "files" => Files.describe("Attestation", attestation.id, names: ["pdf"]),
      }
    end

    # Historique des décisions (table traitements), dans l'ordre chronologique.
    def traitements(dossier)
      return [] unless defined?(::Traitement) && dossier.respond_to?(:traitements)

      columns = TRAITEMENT_COLUMNS & ::Traitement.column_names
      ::Traitement.where(dossier_id: dossier.id).order(:processed_at, :id).map { _1.attributes.slice(*columns).as_json }
    end

    # Messagerie. Chaque message reçoit un identifiant partagé à son premier envoi :
    # l'instance qui reçoit fusionne par cet identifiant (ajout ou mise à jour, jamais de suppression).
    def commentaires(dossier, shared_procedure)
      return [] unless defined?(::Commentaire) && shared_procedure

      all = ::Commentaire.where(dossier_id: dossier.id).order(:created_at, :id).to_a
      ids = all.map(&:id)
      shared_ids = SharedRecord.ids_for!("Commentaire", ids, "sm", shared_procedure)
      files = Files.describe_many("Commentaire", ids)
      columns = COMMENTAIRE_COLUMNS & ::Commentaire.column_names
      all.map do |commentaire|
        commentaire.attributes.slice(*columns).as_json.merge(
          "shared_id" => shared_ids[commentaire.id],
          "author_kind" => commentaire_author_kind(commentaire),
          "email" => commentaire.try(:email).presence || commentaire.read_attribute(:email),
          "attachments" => files[commentaire.id] || []
        )
      end
    end

    def commentaire_author_kind(commentaire)
      if commentaire.try(:instructeur_id).present? then "instructeur"
      elsif commentaire.try(:expert_id).present? then "expert"
      else "usager_ou_systeme"
      end
    end

    # Champs du flux principal. Pièces jointes, zones de carte et établissements lus en une requête
    # chacun pour tout le dossier (et non une par champ).
    def champs(dossier)
      klass = DsModels.champ_class
      columns = klass.column_names
      scope = klass.where(dossier_id: dossier.id)
      scope = scope.where(stream: "main") if columns.include?("stream")
      scope = scope.where(discarded_at: nil) if columns.include?("discarded_at")

      all = scope.order(:id).to_a
      ids = all.map(&:id)
      files = Files.describe_many(DsModels.champ_record_type, ids)
      areas = geo_areas(ids)
      etablissements = etablissements_by_id(all.filter_map { _1.attributes_before_type_cast["etablissement_id"] })

      all.map do |champ|
        raw = champ.attributes_before_type_cast
        row = raw.slice(*(CHAMP_COLUMNS & columns))
        CHAMP_JSON_COLUMNS.each do |column|
          row[column] = JsonbValue.parse(raw[column]) if columns.include?(column)
        end
        row["dossier_link_shared_id"] = DossierLinks.export_value(raw["value"]) if raw["type"] == DossierLinks::CHAMP_CLASS
        if REFERENTIEL_LIST_CHAMPS.include?(raw["type"]) && raw["value"].present?
          positions = ProcedureExtras.export_item_positions(dossier.revision_id, raw["stable_id"], raw["value"])
          row["referentiel_items"] = positions if positions
        end
        row["etablissement"] = etablissement(etablissements[raw["etablissement_id"].to_i]) if raw["etablissement_id"]
        row["attachments"] = files[champ.id] || []
        row["geo_areas"] = areas[champ.id] || []
        row
      end
    end

    def etablissements_by_id(ids)
      return {} if ids.empty? || !defined?(::Etablissement)

      ::Etablissement.where(id: ids).index_by(&:id)
    end

    # Zones des champs carte (table geo_areas), copiées telles qu'en base : { champ_id => [zones] }.
    def geo_areas(champ_ids)
      return {} if champ_ids.empty? || !DsModels.table?("geo_areas")

      ActiveRecord::Base.connection.select_all(
        ActiveRecord::Base.sanitize_sql([
          "SELECT champ_id, cadastre_error, cadastre_state, geo_reference_id, geometry, properties, source, uuid " \
          "FROM geo_areas WHERE champ_id IN (?) ORDER BY id", champ_ids,
        ])
      ).to_a.group_by { _1["champ_id"] }.transform_values do |rows|
        rows.map { |r| r.except("champ_id").merge("geometry" => JsonbValue.parse(r["geometry"]), "properties" => JsonbValue.parse(r["properties"])) }
      end
    end

    def etablissement(etablissement)
      return nil if etablissement.nil?

      etablissement.attributes.except(*IGNORED_ETABLISSEMENT_COLUMNS).as_json
    end
  end
end
