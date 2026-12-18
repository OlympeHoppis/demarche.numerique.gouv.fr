# frozen_string_literal: true

require_relative "lib/ds_offline/version"

Gem::Specification.new do |spec|
  spec.name        = "ds_offline"
  spec.version     = DsOffline::VERSION
  spec.authors     = ["Démarches partagées"]
  spec.summary     = "Démarches Numériques sur un réseau sans accès à Internet"
  spec.description = "Rails engine qui neutralise, sans modifier le code de Démarches Numériques, les fonctionnalités " \
                     "qui dépendent d'Internet : types de champ, tâches planifiées, menu La Suite, géocodage, " \
                     "et qui autorise les webhooks vers le réseau interne."
  spec.license     = "AGPL-3.0-or-later"
  spec.required_ruby_version = ">= 3.4"

  spec.files = Dir["{app,config,lib}/**/*", "README.md", "CHANGELOG.md", "env.hors-ligne.example"]

  spec.add_dependency "rails", ">= 7.1"
end
