# frozen_string_literal: true

module DsAutoRemplissage
  # Option « Auto-remplissage » d'un champ dans l'éditeur : où elle s'affiche, et ce que l'administrateur peut en faire.
  module ChampOption
    ENABLED = "auto_remplissage_enabled"
    KEYS = [ENABLED, ConfiguredChamps::BLOCK_ID, ConfiguredChamps::DATA_NAME].map(&:to_sym).freeze
    CLEARED = { ENABLED => false, ConfiguredChamps::BLOCK_ID => nil, ConfiguredChamps::DATA_NAME => nil }.freeze

    module_function

    # Texte court et Texte long du formulaire usager, hors blocs répétables.
    def supported?(type_de_champ)
      ConfiguredChamps::TYPES.include?(type_de_champ.type_champ) && type_de_champ.public? && !type_de_champ.in_repetition?
    end

    # Démarche désactivée par un super-admin : l'option reste visible là où elle sert, pour pouvoir la retirer.
    def visible?(type_de_champ, procedure)
      supported?(type_de_champ) && (type_de_champ.auto_remplissage_enabled? || Activation.active?(procedure))
    end

    # Sans URL d'API (instance B), aucun appel : l'option se voit mais ne se règle pas.
    def configurable?(procedure)
      DsAutoRemplissage.fills? && Activation.active?(procedure)
    end

    def value_of(type_de_champ)
      Catalogue.value_for(*type_de_champ.options.values_at(ConfiguredChamps::BLOCK_ID, ConfiguredChamps::DATA_NAME)) if ConfiguredChamps.configured?(type_de_champ)
    end

    # Une donnée ne sert qu'à un champ de la démarche.
    def values_used_by_others(type_de_champ)
      choices(type_de_champ.revision).except(type_de_champ.stable_id).values
    end

    # { stable_id => valeur choisie }
    def choices(revision)
      revision.type_de_champs.filter { |tdc| ConfiguredChamps.configured?(tdc) }.to_h { |tdc| [tdc.stable_id, value_of(tdc)] }
    end
  end
end
