# frozen_string_literal: true

module DsAutoRemplissage
  # Complète les paramètres que l'éditeur de DN enregistre sur un champ. Le navigateur n'envoie que l'interrupteur et
  # la donnée choisie : le titre et les identifiants enregistrés viennent de la liste obtenue par le serveur.
  class EditorParams
    # Message à afficher si la donnée demandée n'a pas pu être retenue.
    attr_reader :error

    def initialize(type_de_champ:, procedure:, permitted:, submitted:)
      @type_de_champ = type_de_champ
      @procedure = procedure
      @permitted = permitted
      @submitted = submitted
    end

    def to_params
      return @permitted unless @type_de_champ.public? && !@type_de_champ.in_repetition? && supported_target?
      # Le champ redevient un texte : un ancien réglage, resté dans ses options, ne doit pas se réactiver.
      return @permitted.merge(ChampOption::CLEARED) unless ChampOption.supported?(@type_de_champ)

      if !@type_de_champ.auto_remplissage_enabled?
        enable? ? @permitted.merge(ChampOption::ENABLED => true) : @permitted
      elsif disable?
        disabled_params
      else
        # Titre verrouillé : un onglet resté ouvert ne peut pas le remplacer.
        @permitted.except(:libelle, :description).merge(choice_params)
      end
    end

    private

    def supported_target?
      ConfiguredChamps::TYPES.include?(@permitted[:type_champ].presence || @type_de_champ.type_champ)
    end

    def enable?
      switch == true && ChampOption.configurable?(@procedure)
    end

    def disable?
      switch == false
    end

    # nil quand l'interrupteur n'est pas envoyé (formulaire affiché avant l'activation de la démarche).
    def switch
      ActiveModel::Type::Boolean.new.cast(@submitted[:auto_remplissage_enabled])
    end

    # Le titre et la description étaient ceux de la donnée : ils se vident. Sans donnée choisie, ce sont encore ceux
    # de l'administrateur : ils restent.
    def disabled_params
      texts = ConfiguredChamps.configured?(@type_de_champ) ? { "libelle" => "", "description" => "" } : {}
      @permitted.except(:libelle, :description).merge(ChampOption::CLEARED.merge(texts))
    end

    def choice_params
      value = @submitted[:auto_remplissage_source].presence
      return {} if value.nil? || value == ChampOption.value_of(@type_de_champ) || !ChampOption.configurable?(@procedure)

      return refuse(:already_used) if ChampOption.values_used_by_others(@type_de_champ).include?(value)

      item = Catalogue.find(value)
      return refuse(:unavailable) if item.nil?

      { ConfiguredChamps::BLOCK_ID => item.block_id, ConfiguredChamps::DATA_NAME => item.name, "libelle" => item.label, "description" => "" }
    end

    def refuse(reason)
      @error = I18n.t("ds_auto_remplissage.editor.#{reason}")
      {}
    end
  end
end
