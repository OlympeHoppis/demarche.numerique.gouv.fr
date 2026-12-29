# frozen_string_literal: true

# Méthodes de DN que la gem remplace ou complète, et adresses de DN qu'elle détourne. Une montée de version de DN qui en
# renomme une ne provoque aucune erreur au démarrage : ce test est là pour le dire.
describe "Points d'accroche de ds_keycloak dans Démarches Numériques" do
  hooks = DsKeycloak::Hooks
  {
    "ProConnectLoginComponent" => [hooks::ProConnectLoginComponentHook, [:render_in]],
    "ProConnectAdministrateurAnnouncementComponent" => [hooks::ProConnectAnnouncementHook, [:render?]],
    "Users::SessionsController" => [hooks::SessionsControllerHook, [:destroy, :respond_to_on_destroy]],
    "Users::ConfirmationsController" => [hooks::ConfirmationsControllerHook, [:sign_in_after_confirmation?]],
    "Dossier" => [hooks::DossierIdentityHook, [:prefill_individual_from, :assign_for_tiers]],
  }.each do |class_name, (hook, methods)|
    it "#{class_name} : #{methods.join(', ')}" do
      klass = class_name.constantize
      expect(klass.ancestors).to include(hook)
      below = klass.ancestors.drop(klass.ancestors.index(hook) + 1)

      missing = methods.reject { |name| below.any? { it.method_defined?(name, false) || it.private_method_defined?(name, false) } }
      expect(missing).to eq([])
    end
  end

  it "les gabarits remplacés existent toujours dans DN" do
    root = DsKeycloak::Engine.root.join("app/view_overrides")
    names = root.glob("**/*").filter(&:file?).map { it.relative_path_from(root).to_s.sub(/\.html\.(erb|haml)\z/, "") }

    expect(names).not_to be_empty
    expect(names.reject { |name| Rails.root.join("app/views").glob("#{name}.html.*").any? }).to eq([])
  end

  it "les adresses de DN détournées vers Keycloak existent toujours" do
    paths = Rails.application.routes.routes.reject { it.defaults[:controller].to_s.start_with?("ds_keycloak") || it.defaults.empty? }
      .map { it.path.spec.to_s.delete_suffix("(.:format)") }

    expect(paths).to include(
      "/pro_connect", "/pro_connect/login", "/pro_connect/callback", "/france_connect", "/france_connect/callback",
      "/users/sign_in", "/users/sign_up", "/users/password", "/users/activate", "/gestionnaires/activate",
      "/procedures/:procedure_id/avis/:id/sign_up", "/update_email", "/accept_merge"
    )
  end
end
