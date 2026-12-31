# frozen_string_literal: true

require_relative "lib/ds_auto_remplissage/version"

Gem::Specification.new do |spec|
  spec.name        = "ds_auto_remplissage"
  spec.version     = DsAutoRemplissage::VERSION
  spec.authors     = ["Démarches partagées"]
  spec.summary     = "Auto-remplissage des champs de Démarches Numériques"
  spec.description = "Rails engine qui remplit, sans modifier le code de Démarches Numériques, des champs du formulaire " \
                     "avec les données de l'usager. Cette version contient l'activation par démarche (Flipper), " \
                     "son retrait au clonage et le bandeau des administrateurs."
  spec.license     = "AGPL-3.0-or-later"
  spec.required_ruby_version = ">= 3.2"

  spec.files = Dir["{app,config,db,lib}/**/*", "README.md", "CHANGELOG.md", "env.example"]

  spec.add_dependency "flipper", ">= 1.4"
  spec.add_dependency "rails", ">= 7.1"
end
