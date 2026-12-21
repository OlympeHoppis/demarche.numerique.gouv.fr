# frozen_string_literal: true

require_relative "lib/ds_keycloak/version"

Gem::Specification.new do |spec|
  spec.name        = "ds_keycloak"
  spec.version     = DsKeycloak::VERSION
  spec.authors     = ["Démarches partagées"]
  spec.summary     = "Connexion Keycloak à la place de FranceConnect et ProConnect dans Démarches Numériques"
  spec.description = "Rails engine qui remplace les boutons et parcours FranceConnect et ProConnect de Démarches Numériques " \
                     "par une connexion OpenID Connect à un serveur Keycloak, sans modifier le code de l'application."
  spec.license     = "AGPL-3.0-or-later"
  spec.required_ruby_version = ">= 3.4"

  spec.files = Dir["{app,config,db,lib}/**/*", "README.md", "CHANGELOG.md"]

  spec.add_dependency "openid_connect", ">= 2.0"
  spec.add_dependency "rails", ">= 7.1"
end
