# frozen_string_literal: true

# Prénom et nom donnés par Keycloak (given_name, family_name), relus à chaque connexion :
# ils préremplissent l'identité demandée au démarrage d'un dossier.
class AddNamesToDsKeycloakIdentities < ActiveRecord::Migration[7.1]
  def change
    add_column :ds_keycloak_identities, :given_name, :string
    add_column :ds_keycloak_identities, :family_name, :string
  end
end
