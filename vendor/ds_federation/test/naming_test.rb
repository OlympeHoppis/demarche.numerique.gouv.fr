# frozen_string_literal: true

require_relative "test_helper"

# Tous les fichiers de la gem se chargent avec les acronymes de DS (JSON, API, URL…).
class NamingTest < ActiveSupport::TestCase
  test "chargement complet de la gem avec les règles de nommage de DS" do
    # (contrôleurs exclus : ils héritent de contrôleurs de DS absents du banc d'essai)
    %w[models services jobs].map { DsFederation::Engine.root.join("app", _1).to_s }.each { Rails.autoloaders.main.eager_load_dir(_1) }
    assert defined?(DsFederation::JsonbValue)
    procedure_snapshot = DsFederation::ProcedureSnapshot
    assert procedure_snapshot.respond_to?(:build)
  end
end
