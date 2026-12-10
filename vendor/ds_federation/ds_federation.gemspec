# frozen_string_literal: true

require_relative "lib/ds_federation/version"

Gem::Specification.new do |spec|
  spec.name        = "ds_federation"
  spec.version     = DsFederation::VERSION
  spec.authors     = ["Démarches partagées"]
  spec.summary     = "Démarches partagées entre instances de Démarches Numériques"
  spec.description = "Rails engine qui synchronise des démarches entre deux instances de Démarches Numériques via une API REST, sans modifier le code de l'application."
  spec.license     = "AGPL-3.0-or-later"
  spec.required_ruby_version = ">= 3.2"

  spec.files = Dir["{app,config,db,lib}/**/*", "README.md"]

  spec.add_dependency "rails", ">= 7.1"
  spec.add_dependency "jwt", ">= 2.7", "< 4"
end
