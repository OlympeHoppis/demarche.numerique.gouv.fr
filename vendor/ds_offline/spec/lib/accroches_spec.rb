# frozen_string_literal: true

# Méthodes de DN remplacées par la gem. Une montée de version de DN qui en renomme une ne provoque aucune erreur
# au démarrage : ce test est là pour le dire.
describe "Points d'accroche de ds_offline dans Démarches Numériques" do
  hooks = DsOffline::Hooks
  {
    "TypesDeChamp::CarteTypeDeChamp.feature_flag" => [-> { TypesDeChamp::CarteTypeDeChamp.singleton_class }, hooks::TypeDeChampMasque, :feature_flag],
    "Cron::CronJob.schedulable?" => [-> { Cron::PurgeOldBrevoMailsJob.singleton_class }, hooks::TacheDesactivee, :schedulable?],
    "URLValidator.private_ip?" => [-> { URLValidator.singleton_class }, hooks::ReseauInterneAutorise, :private_ip?],
    "LasuiteGaufreComponent#render?" => [-> { LasuiteGaufreComponent }, hooks::LaSuiteMasquee, :render?],
  }.each do |name, (target, hook, method)|
    it name do
      ancestors = target.call.ancestors
      expect(ancestors).to include(hook)
      below = ancestors.drop(ancestors.index(hook) + 1)
      expect(below.any? { it.method_defined?(method, false) || it.private_method_defined?(method, false) }).to be(true)
    end
  end

  it "les gabarits remplacés existent toujours dans DN" do
    root = DsOffline::Engine.root.join("app/view_overrides")
    names = root.glob("**/*").filter(&:file?).map { it.relative_path_from(root).to_s.sub(/\.html\.(erb|haml)\z/, "") }

    expect(names).not_to be_empty
    expect(names.reject { |name| Rails.root.join("app/views").glob("#{name}.html.*").any? }).to eq([])
  end
end
