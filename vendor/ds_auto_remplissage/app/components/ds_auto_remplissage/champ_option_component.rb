# frozen_string_literal: true

# Interrupteur « Auto-remplissage » et choix de la donnée, dans la carte d'un champ texte de l'éditeur.
class DsAutoRemplissage::ChampOptionComponent < ApplicationComponent
  def initialize(type_de_champ:, form:)
    @type_de_champ = type_de_champ
    @form = form
  end

  def render?
    DsAutoRemplissage::ChampOption.visible?(type_de_champ, procedure)
  end

  private

  attr_reader :type_de_champ, :form

  delegate :procedure, to: :"type_de_champ.revision"

  def service_name = DsAutoRemplissage.config.service_name
  def field_id(name) = dom_id(type_de_champ, "auto_remplissage_#{name}")

  def enabled? = type_de_champ.auto_remplissage_enabled?
  def configurable? = DsAutoRemplissage::ChampOption.configurable?(procedure)
  # Une option déjà posée peut toujours être retirée.
  def switch_disabled? = !enabled? && !configurable?

  def chosen_value = DsAutoRemplissage::ChampOption.value_of(type_de_champ)
  def catalogue_available? = DsAutoRemplissage::Catalogue.available?
  def chosen_data_missing? = chosen_value.present? && DsAutoRemplissage::Catalogue.find(chosen_value).nil?

  def select_options
    used = DsAutoRemplissage::ChampOption.values_used_by_others(type_de_champ)
    groups = DsAutoRemplissage::Catalogue.groups.transform_values do |items|
      items.map { |item| [used.include?(item.value) ? t(".used", label: item.label) : item.label, item.value] }
    end
    choices = grouped_options_for_select(groups, { selected: chosen_value, disabled: used })
    # Donnée disparue du service : elle reste affichée tant que l'administrateur n'en choisit pas une autre.
    chosen_data_missing? ? safe_join([options_for_select([[type_de_champ.libelle, chosen_value]], chosen_value), choices]) : choices
  end
end
