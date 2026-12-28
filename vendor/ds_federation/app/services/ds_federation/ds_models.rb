# frozen_string_literal: true

module DsFederation
  # Classes et tables de Démarches Numériques utilisées à plusieurs endroits de la gem.
  module DsModels
    module_function

    # Les champs d'un dossier.
    def champ_class = ::ChampData

    # Valeur stockée dans active_storage_attachments.record_type pour un champ.
    def champ_record_type = champ_class.polymorphic_name

    # Existence d'une table, mémorisée par le cache de schéma (pas de requête à chaque appel).
    def table?(name)
      ActiveRecord::Base.connection.schema_cache.data_source_exists?(name)
    end

    # Annotation privée du flux principal (les modifications en cours non soumises restent locales).
    def private_main_champ?(champ) = champ[:private] && champ[:stream] == "main"

    def types_de_champ_of(procedure) = ::TypeDeChamp.where(procedure_id: procedure.id)

    def procedure_id_of_type_de_champ(id) = ::TypeDeChamp.where(id:).pick(:procedure_id)

    # Démarches dont un champ utilise ce référentiel.
    def procedure_ids_of_referentiel(referentiel_id) = ::TypeDeChamp.where(referentiel_id:).distinct.pluck(:procedure_id)

    # Démarche d'un ou plusieurs dossiers.
    def procedure_ids_of_dossiers(dossier_ids)
      ::Dossier.where(id: dossier_ids).joins(:revision).pluck("procedure_revisions.procedure_id")
    end
  end
end
