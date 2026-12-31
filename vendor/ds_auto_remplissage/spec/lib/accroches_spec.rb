# frozen_string_literal: true

# Méthodes de DN que la gem complète. Une montée de version de DN qui en renomme une n'écrit qu'un avertissement au
# démarrage : ce test est là pour le dire.
describe "Points d'accroche de ds_auto_remplissage dans Démarches Numériques" do
  hooks = DsAutoRemplissage::Hooks
  text_methods = [:libelle_configurable?, :description_configurable?, :revision_diff_options]
  {
    "Procedure" => [hooks::ProcedureClone, [:clone]],
    "Procedure::APIEntrepriseTokenExpirationAlertComponent" => [hooks::Banner, [:render_in]],
    "Procedure::Card::SVASVRComponent" => [hooks::SettingsTile, [:render_in]],
    "TypesDeChampEditor::TypeDeChampSelectorComponent" => [hooks::TypeSelector, [:render_in]],
    "Administrateurs::TypesDeChampController" => [hooks::TypesDeChampController, [:update, :type_de_champ_update_params]],
    "TypesDeChamp::TextTypeDeChamp" => [hooks::TextOptions, text_methods],
    "TypesDeChamp::TextareaTypeDeChamp" => [hooks::TextOptions, text_methods],
    "Procedure::RevisionChangesComponent" => [hooks::RevisionChanges, [:render_in]],
    "Users::DossiersController" => [hooks::BrouillonPage, [:brouillon]],
    "Users::CommencerController" => [hooks::CommencerPage, [:commencer]],
    "Dossiers::ErrorsFullMessagesComponent" => [hooks::FormHeader, [:render_in]],
    "Dossiers::ChampPrefilledBadgeComponent" => [hooks::PrefilledBadge, [:render_in]],
  }.each do |class_name, (hook, methods)|
    it "#{class_name} : #{methods.join(', ')}" do
      expect_hooked(class_name.constantize, hook, methods)
    end
  end

  ["TypesDeChamp::TextTypeDeChamp", "TypesDeChamp::TextareaTypeDeChamp"].each do |class_name|
    it "#{class_name}.option_keys" do
      expect_hooked(class_name.constantize.singleton_class, hooks::TextOptionKeys, [:option_keys])
    end
  end

  def expect_hooked(target, hook, methods)
    expect(target.ancestors).to include(hook)
    below = target.ancestors.drop(target.ancestors.index(hook) + 1) - DsAutoRemplissage::Hooks.constants.map { DsAutoRemplissage::Hooks.const_get(it) }

    missing = methods.reject { |name| below.any? { it.method_defined?(name, false) || it.private_method_defined?(name, false) } }
    expect(missing).to eq([])
  end
end
