# frozen_string_literal: true

module DsAutoRemplissage
  # Champs du formulaire usager pour lesquels un administrateur a choisi une donnée à reprendre.
  # Le choix est rangé dans types_de_champ.options (jsonb), sans migration.
  module ConfiguredChamps
    BLOCK_ID = "auto_remplissage_block_id"
    DATA_NAME = "auto_remplissage_name"
    TYPES = %w[text textarea].freeze

    module_function

    # Brouillon et version publiée : l'administrateur modifie l'un, les usagers remplissent l'autre.
    def any?(procedure)
      (procedure.public_draft_type_de_champs + procedure.public_published_type_de_champs).any? { configured?(_1) }
    end

    def configured?(type_de_champ)
      options = type_de_champ.options || {}
      TYPES.include?(type_de_champ.type_champ) && options[BLOCK_ID].present? && options[DATA_NAME].present?
    end
  end
end
