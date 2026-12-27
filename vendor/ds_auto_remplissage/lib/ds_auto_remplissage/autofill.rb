# frozen_string_literal: true

module DsAutoRemplissage
  # Remplissage d'un brouillon à sa première ouverture par son titulaire, avec le préremplissage natif de DN
  # (prefilled, prefilled_original_value) : DN affiche ensuite le message et le bouton de restitution.
  module Autofill
    # Jeton, annuaire et service compris : passé ce délai, le formulaire s'affiche sans auto-remplissage.
    BUDGET = 3.0
    # Marque rangée dans champs.data : une seule tentative par dossier, sans migration.
    MARK = "auto_remplissage"

    module_function

    # nil si le dossier n'est pas concerné, sinon :done ou :unavailable.
    def run(dossier, user)
      return unless concerned?(dossier, user)

      type_de_champs = empty_type_de_champs(dossier)
      return if type_de_champs.empty? || attempted?(dossier)

      # Avant les appels : une page rechargée pendant l'attente ne les relance pas.
      mark!(dossier, type_de_champs)
      data = fetch(user, type_de_champs)
      return :unavailable if data.nil?

      fill!(dossier, type_de_champs, data)
      :done
    end

    def ready?(procedure)
      DsAutoRemplissage.fills? && Annuaire.enabled? && Activation.active?(procedure)
    end

    # Ni un invité, ni un dossier pour un tiers : les données seraient celles de la mauvaise personne.
    def concerned?(dossier, user)
      dossier.brouillon? && user.owns?(dossier) && !dossier.for_tiers? && ready?(dossier.procedure)
    end

    def configured(revision)
      revision.public_root_type_de_champs.filter { |tdc| ChampOption.supported?(tdc) && ConfiguredChamps.configured?(tdc) }
    end

    # Une saisie, ou une valeur venue d'un lien de préremplissage, n'est jamais remplacée.
    def empty_type_de_champs(dossier)
      answered = dossier.champ_data.filter { |champ| champ.value.present? }.to_set(&:stable_id)
      configured(dossier.revision).reject { |tdc| answered.include?(tdc.stable_id) }
    end

    def attempted?(dossier)
      dossier.champ_data.any? { |champ| champ.read_attribute(:data).then { it.is_a?(Hash) && it.key?(MARK) } }
    end

    def mark!(dossier, type_de_champs)
      dossier.transaction do
        type_de_champs.each do |type_de_champ|
          champ = dossier.champ_for_update(type_de_champ, updated_by: nil)
          champ.update!(data: (champ.data || {}).merge(MARK => true))
        end
      end
    end

    def fetch(user, type_de_champs)
      block_ids = type_de_champs.map { |tdc| tdc.options[ConfiguredChamps::BLOCK_ID] }.uniq
      Http.until(Http.now + BUDGET) { UserData.fetch(user, block_ids) }
    rescue NotConcerned => e
      Rails.logger.info("[ds_auto_remplissage] dossier non rempli : #{e.message}")
      nil
    rescue StandardError => e
      # Quoi qu'il arrive, l'usager accède à son formulaire. Le message d'une erreur imprévue peut citer une donnée.
      error = e.is_a?(Failure) ? e.message : e.class.name
      Rails.logger.warn("[ds_auto_remplissage] données de l'usager indisponibles : #{error}")
      Sentry.capture_message("Auto-remplissage : données de l'usager indisponibles", extra: { error:, status: e.try(:status) })
      nil
    end

    def fill!(dossier, type_de_champs, data)
      type_de_champs.each do |type_de_champ|
        value = data.dig(*type_de_champ.options.values_at(ConfiguredChamps::BLOCK_ID, ConfiguredChamps::DATA_NAME))
        next if value.blank?

        champ = dossier.champ_for_update(type_de_champ, updated_by: nil)
        # Relu sous verrou : l'usager a pu saisir une valeur dans un autre onglet pendant les appels.
        champ.with_lock do
          next if champ.value.present?

          champ.value = value
          champ.update!(prefilled: true, prefilled_original_value: { "value" => champ.value })
        end
      end
    end
  end
end
