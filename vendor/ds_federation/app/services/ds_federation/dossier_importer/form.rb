# frozen_string_literal: true

module DsFederation
  class DossierImporter
    # Demandeur, formulaire et annotations privées, avec leurs pièces jointes, établissements et zones de carte.
    module Form
      private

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
        original_values = prefilled_original_values(scope)
        old_ids = scope.pluck(:id)
        known_etablissements = existing_etablissements(scope)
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
            row["etablissement_id"] = sync_champ_etablissement!(data, known_etablissements)
          end
          id = klass.insert_all([row], returning: [:id]).rows.first.first

          DossierSnapshot::CHAMP_JSON_COLUMNS.each do |column|
            next unless columns.include?(column) && !data[column].nil?

            klass.where(id: id).update_all(["#{column} = CAST(? AS jsonb)", data[column].to_json])
          end

          original = original_values[row.values_at("type", "stable_id", "row_id")] if row["prefilled"]
          klass.where(id: id).update_all(["prefilled_original_value = CAST(? AS jsonb)", original.to_json]) if original

          (data["geo_areas"] || []).each do |area|
            geo_areas_sql([
              "INSERT INTO geo_areas (champ_id, cadastre_error, cadastre_state, geo_reference_id, geometry, properties, source, uuid, created_at, updated_at) " \
              "VALUES (?, ?, ?, ?, CAST(? AS jsonb), CAST(? AS jsonb), ?, ?, NOW(), NOW())",
              id, area["cadastre_error"], area["cadastre_state"], area["geo_reference_id"],
              area["geometry"]&.to_json, area["properties"]&.to_json, area["source"], area["uuid"],
            ])
          end

          attach_files!(klass.find(id), data["attachments"] || [], known_blobs)
        end
        remove_unused_etablissements!(known_etablissements.values)
      end

      # Valeurs d'origine des champs préremplis ici (service, référentiel). Elles ne sont jamais envoyées à l'autre
      # instance, donc absentes de l'image reçue : sans cela, DN ne saurait plus si la valeur a été modifiée.
      def prefilled_original_values(scope)
        return {} unless scope.klass.column_names.include?("prefilled_original_value")

        scope.where.not(prefilled_original_value: nil).pluck(:type, :stable_id, :row_id, :prefilled_original_value)
          .to_h { |*key, original| [key, original] }
      end

      # Établissements des champs SIRET remplacés : { [stable_id, row_id] => établissement }.
      def existing_etablissements(scope)
        return {} unless scope.klass.column_names.include?("etablissement_id")

        rows = scope.where.not(etablissement_id: nil).pluck(:stable_id, :row_id, :etablissement_id)
        etablissements = rows.any? ? ::Etablissement.where(id: rows.map(&:last)).index_by(&:id) : {}
        rows.to_h { |stable_id, row_id, id| [[stable_id.to_s, row_id.to_s], etablissements[id]] }.compact
      end

      # Même SIRET qu'avant : l'établissement est gardé, avec les exercices et attestations qu'il a ici.
      def sync_champ_etablissement!(data, known)
        key = [data["stable_id"].to_s, data["row_id"].to_s]
        same = known[key]&.siret == data.dig("etablissement", "siret")
        etablissement = (known.delete(key) if same) || ::Etablissement.new
        etablissement.assign_attributes(etablissement_attributes(data["etablissement"]))
        etablissement.save!(validate: false)
        etablissement.id
      end

      # Sans cela, chaque changement de SIRET reçu laisserait un établissement orphelin.
      def remove_unused_etablissements!(etablissements)
        return if etablissements.empty?

        used = DsModels.champ_class.where(etablissement_id: etablissements.map(&:id)).pluck(:etablissement_id)
        etablissements.each { _1.destroy! if _1.dossier_id.nil? && used.exclude?(_1.id) }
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
    end
  end
end
