# frozen_string_literal: true

# Identifiant Keycloak (`sub`) de chaque compte DN (0.2.0) : le compte suit la personne quand son adresse change
# dans Keycloak. Aucune table de Démarches Numériques n'est modifiée.
class CreateDsKeycloakIdentities < ActiveRecord::Migration[7.1]
  def change
    create_table :ds_keycloak_identities do |t|
      t.bigint :user_id, null: false # pas de clé étrangère : la gem ne touche pas au schéma hôte
      t.string :sub, null: false
      t.timestamps
    end
    add_index :ds_keycloak_identities, :sub, unique: true
    add_index :ds_keycloak_identities, :user_id, unique: true
  end
end
