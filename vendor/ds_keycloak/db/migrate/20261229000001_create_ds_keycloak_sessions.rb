# frozen_string_literal: true

# Session Keycloak (`sid`) à l'origine de chaque session DN (0.3.0) : quand Keycloak ferme la sienne, celle de DN l'est aussi.
class CreateDsKeycloakSessions < ActiveRecord::Migration[7.1]
  def change
    create_table :ds_keycloak_sessions do |t|
      t.uuid :user_session_id, null: false # pas de clé étrangère : la gem ne touche pas au schéma hôte
      t.bigint :user_id, null: false
      t.string :sub, null: false
      t.string :sid
      t.timestamps
    end
    add_index :ds_keycloak_sessions, :user_session_id, unique: true
    add_index :ds_keycloak_sessions, :user_id
    add_index :ds_keycloak_sessions, :sub
    add_index :ds_keycloak_sessions, :sid
  end
end
