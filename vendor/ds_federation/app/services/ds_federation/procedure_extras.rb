# frozen_string_literal: true

module DsFederation
  # Lot 5 : éléments de la démarche rangés hors de la table procedures.
  #   zones (ministères), étiquettes de catégorie (procedure_tags), message affiché après le dépôt,
  #   référentiels externes des champs, coordonnées des groupes d'instructeurs.
  # Chaque élément est ignoré si la version installée de DS ne le connaît pas.
  module ProcedureExtras
    REFERENTIEL_ATTRIBUTES = %w[
      type name mode hint headers url_tiptap test_data_tiptap autocomplete_configuration
      authentication_method authentication_data digest last_response
    ].freeze
    # contact_link : DS du 2026-12-10, un lien vers une page de contact peut remplacer l'e-mail.
    CONTACT_ATTRIBUTES = %w[nom email contact_link telephone horaires adresse].freeze
    MESSAGE_ATTRIBUTES = %w[message_on_submit_by_usager json_body].freeze

    module_function

    def table?(name)
      DsModels.table?(name)
    end

    # ------------------------------------------------------------------ image

    def build(procedure, revision)
      data = {}
      if procedure.respond_to?(:zones) && defined?(::Zone)
        data[:zones] = procedure.zones.map(&:acronym).sort
        data[:zone] = ::Zone.find_by(id: procedure[:zone_id])&.acronym if procedure.has_attribute?(:zone_id)
      end
      data[:procedure_tags] = procedure.procedure_tags.map(&:name).sort if procedure.respond_to?(:procedure_tags)
      if revision.has_attribute?(:dossier_submitted_message_id) && defined?(::DossierSubmittedMessage)
        message = ::DossierSubmittedMessage.find_by(id: revision[:dossier_submitted_message_id])
        data[:dossier_submitted_message] = message && normalize(message.attributes_before_type_cast.slice(*MESSAGE_ATTRIBUTES)
                                                                         .transform_values { json_value(_1) })
      end
      data[:referentiels] = referentiels(revision) if defined?(::Referentiel)
      data
    end

    def contact_information(groupe)
      return nil unless defined?(::ContactInformation) && table?("contact_informations")

      ::ContactInformation.find_by(groupe_instructeur_id: groupe.id)&.attributes&.slice(*CONTACT_ATTRIBUTES)
    end

    # { stable_id => référentiel exporté } pour les champs qui en utilisent un.
    def referentiels(revision)
      revision.type_de_champs.each_with_object({}) do |tdc, acc|
        next unless tdc.has_attribute?(:referentiel_id) && tdc[:referentiel_id]

        ref = ::Referentiel.find_by(id: tdc[:referentiel_id])
        acc[tdc.stable_id.to_s] = export_referentiel(ref) if ref
      end
    end

    # Valeurs lues par le modèle : authentication_data est chiffré avec la clé de chaque instance.
    def export_referentiel(ref)
      attrs = REFERENTIEL_ATTRIBUTES.select { ref.has_attribute?(_1) }.to_h { [_1, ref.public_send(_1)] }
      items = table?("referentiel_items") ? item_rows(ref.id).map { _1.slice("data", "option") } : []
      normalize(attrs.merge("items" => items))
    end

    def item_rows(referentiel_id)
      ActiveRecord::Base.connection.select_all(
        ActiveRecord::Base.sanitize_sql(["SELECT id, data, option FROM referentiel_items WHERE referentiel_id = ? ORDER BY id", referentiel_id])
      ).to_a.map { |r| r.merge("data" => json_value(r["data"]), "option" => json_value(r["option"])) }
    end

    def item_ids(referentiel_id)
      return [] unless referentiel_id && table?("referentiel_items")

      ActiveRecord::Base.connection.select_values(
        ActiveRecord::Base.sanitize_sql(["SELECT id FROM referentiel_items WHERE referentiel_id = ? ORDER BY id", referentiel_id])
      ).map(&:to_i)
    end

    def json_value(value)
      JsonbValue.parse_lenient(value)
    end

    # Forme JSON stable (clés triées) pour comparer deux images.
    def normalize(value)
      JsonbValue.normalize(value)
    end

    # ---------------------------------------------------------------- import

    def apply!(procedure, snapshot)
      extras = snapshot["extras"]
      return unless extras.is_a?(Hash)

      sync_zones!(procedure, extras)
      sync_tags!(procedure, extras)
      sync_dossier_submitted_message!(procedure, extras)
      sync_referentiels!(procedure, extras)
    end

    def sync_zones!(procedure, extras)
      return unless extras.key?("zones") && procedure.respond_to?(:zones) && defined?(::Zone)

      procedure.zones = ::Zone.where(acronym: extras["zones"]).to_a
      if extras.key?("zone") && procedure.has_attribute?(:zone_id)
        procedure.update_columns(zone_id: ::Zone.find_by(acronym: extras["zone"])&.id)
      end
    end

    def sync_tags!(procedure, extras)
      return unless extras.key?("procedure_tags") && procedure.respond_to?(:procedure_tags) && defined?(::ProcedureTag)

      tags = extras["procedure_tags"].map do |name|
        ::ProcedureTag.where("lower(name) = ?", name.downcase).first || ::ProcedureTag.create!(name:)
      end
      procedure.procedure_tags = tags
    end

    # Posé sur la version publiée et le brouillon (même message des deux côtés).
    def sync_dossier_submitted_message!(procedure, extras)
      return unless extras.key?("dossier_submitted_message") && defined?(::DossierSubmittedMessage)

      revisions = [procedure.draft_revision, procedure.published_revision].compact.uniq
      return unless revisions.first&.has_attribute?(:dossier_submitted_message_id)

      wanted = extras["dossier_submitted_message"]
      message_id = nil
      if wanted
        current = revisions.filter_map { ::DossierSubmittedMessage.find_by(id: _1[:dossier_submitted_message_id]) }.first
        same = current && normalize(current.attributes_before_type_cast.slice(*MESSAGE_ATTRIBUTES).transform_values { json_value(_1) }) == normalize(wanted)
        message_id = if same
          current.id
        else
          message = ::DossierSubmittedMessage.new(wanted.slice(*(MESSAGE_ATTRIBUTES & ::DossierSubmittedMessage.column_names)))
          message.save!(validate: false)
          message.id
        end
      end
      revisions.each { _1.update_columns(dossier_submitted_message_id: message_id) }
    end

    # Le référentiel est recréé ici (nouvel identifiant) si son contenu diffère du référentiel local,
    # puis rattaché à tous les enregistrements du champ (brouillon et version publiée).
    def sync_referentiels!(procedure, extras)
      return unless extras.key?("referentiels") && defined?(::Referentiel)

      wanted = extras["referentiels"] || {}
      tdcs = DsModels.types_de_champ_of(procedure)
      return unless tdcs.klass.column_names.include?("referentiel_id")

      stable_ids = tdcs.distinct.pluck(:stable_id)
      stable_ids.each do |stable_id|
        rows = tdcs.where(stable_id:)
        data = wanted[stable_id.to_s]
        if data.nil?
          rows.where.not(referentiel_id: nil).update_all(referentiel_id: nil) if referentiel_type?(rows)
          next
        end

        current = ::Referentiel.find_by(id: rows.where.not(referentiel_id: nil).pick(:referentiel_id))
        next if current && export_referentiel(current) == normalize(data)

        rows.update_all(referentiel_id: create_referentiel!(data).id)
      end
    end

    # Ne retire un référentiel que des champs qui peuvent en porter un.
    def referentiel_type?(rows)
      rows.where(type_champ: %w[referentiel drop_down_list multiple_drop_down_list]).exists?
    end

    def create_referentiel!(data)
      klass = data["type"].to_s.safe_constantize
      klass = ::Referentiel unless klass && klass <= ::Referentiel
      ref = klass.new
      (REFERENTIEL_ATTRIBUTES - ["type"]).each do |attr|
        ref.public_send("#{attr}=", data[attr]) if data.key?(attr) && ref.has_attribute?(attr)
      end
      ref.save!(validate: false)
      items = (data["items"] || []).map do |item|
        { referentiel_id: ref.id, data: item["data"] || {}, option: item["option"] || {}, created_at: Time.current, updated_at: Time.current }
      end
      if items.any? && table?("referentiel_items")
        ActiveRecord::Base.connection.execute(ActiveRecord::Base.sanitize_sql([
          "INSERT INTO referentiel_items (referentiel_id, data, option, created_at, updated_at) " \
          "SELECT * FROM jsonb_to_recordset(CAST(? AS jsonb)) AS t(referentiel_id bigint, data jsonb, option jsonb, created_at timestamp, updated_at timestamp)",
          items.to_json,
        ]))
      end
      ref
    end

    def sync_contact_information!(groupe, data)
      return unless defined?(::ContactInformation) && table?("contact_informations")

      if data.nil?
        ::ContactInformation.where(groupe_instructeur_id: groupe.id).delete_all
      else
        contact = ::ContactInformation.find_or_initialize_by(groupe_instructeur_id: groupe.id)
        # Une instance sans la colonne contact_link ignore ce champ au lieu d'échouer.
        contact.assign_attributes(data.slice(*(CONTACT_ATTRIBUTES & ::ContactInformation.column_names)))
        contact.save!(validate: false) if contact.changed?
      end
    end

    # ---------------------------------------------- valeurs des listes déroulantes

    # Une liste déroulante alimentée par un référentiel enregistre l'identifiant de la ligne choisie :
    # on l'échange sous forme de position dans le référentiel.
    def export_item_positions(revision_id, stable_id, value)
      ids = item_ids(referentiel_id_for(revision_id, stable_id))
      return nil if ids.empty? || value.blank?

      values, multiple = split_value(value)
      positions = values.map { ids.index(_1.to_i) }
      return nil if positions.any?(&:nil?)

      { "positions" => positions, "multiple" => multiple }
    end

    def import_item_positions(revision_id, stable_id, data)
      ids = item_ids(referentiel_id_for(revision_id, stable_id))
      values = data["positions"].map { ids[_1]&.to_s }
      return nil if values.any?(&:nil?)

      data["multiple"] ? values.to_json : values.first
    end

    def split_value(value)
      parsed = json_value(value)
      parsed.is_a?(Array) ? [parsed, true] : [[value], false]
    end

    def referentiel_id_for(revision_id, stable_id)
      revision = ::ProcedureRevision.find_by(id: revision_id)
      return nil unless revision

      tdc = revision.type_de_champs.find { _1.stable_id.to_s == stable_id.to_s }
      return tdc[:referentiel_id] if tdc&.has_attribute?(:referentiel_id) && tdc[:referentiel_id]
      return nil unless ::TypeDeChamp.column_names.include?("referentiel_id")

      # Dossier déposé sur une version plus ancienne du formulaire : référentiel le plus récent du champ.
      DsModels.types_de_champ_of(revision.procedure).where(stable_id:).where.not(referentiel_id: nil).order(id: :desc).pick(:referentiel_id)
    end
  end
end
