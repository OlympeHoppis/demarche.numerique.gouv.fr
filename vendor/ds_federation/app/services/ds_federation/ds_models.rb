# frozen_string_literal: true

module DsFederation
  # Accès aux classes et tables de Démarches Numériques dont le nom a changé selon les versions.
  module DsModels
    module_function

    # Les champs d'un dossier : ChampData dans les versions récentes, Champ avant.
    def champ_class
      defined?(::ChampData) ? ::ChampData : ::Champ
    end

    # Valeur stockée dans active_storage_attachments.record_type pour un champ.
    def champ_record_type
      champ_class.respond_to?(:polymorphic_name) ? champ_class.polymorphic_name : champ_class.name
    end

    # Existence d'une table, mémorisée par le cache de schéma (pas de requête à chaque appel).
    def table?(name)
      ActiveRecord::Base.connection.schema_cache.data_source_exists?(name)
    end

    # Annotation privée du flux principal (les modifications en cours non soumises restent locales).
    def private_main_champ?(champ)
      (champ.try(:private) || champ.try(:private?)) && (!champ.has_attribute?(:stream) || champ[:stream] == "main")
    end

    # Enregistrements TypeDeChamp d'une démarche (DS récent : colonne procedure_id ; sinon via les révisions).
    def types_de_champ_of(procedure)
      if ::TypeDeChamp.column_names.include?("procedure_id")
        ::TypeDeChamp.where(procedure_id: procedure.id)
      else
        ::TypeDeChamp.where(revision_id: procedure.revisions.select(:id))
      end
    end

    def procedure_id_of_type_de_champ(id)
      tdc = ::TypeDeChamp.find_by(id: id)
      return nil if tdc.nil?

      tdc.has_attribute?(:procedure_id) ? tdc.procedure_id : ::ProcedureRevision.where(id: tdc.try(:revision_id)).pick(:procedure_id)
    end

    # Démarches dont un champ utilise ce référentiel.
    def procedure_ids_of_referentiel(referentiel_id)
      klass = ::TypeDeChamp
      return [] unless klass.column_names.include?("referentiel_id")

      if klass.column_names.include?("procedure_id")
        klass.where(referentiel_id:).distinct.pluck(:procedure_id)
      else
        ::ProcedureRevision.where(id: klass.where(referentiel_id:).select(:revision_id)).distinct.pluck(:procedure_id)
      end
    end

    # Démarche d'un ou plusieurs dossiers.
    def procedure_ids_of_dossiers(dossier_ids)
      ::Dossier.where(id: dossier_ids).joins(:revision).pluck("procedure_revisions.procedure_id")
    end
  end
end
