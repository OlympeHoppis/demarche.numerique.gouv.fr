# frozen_string_literal: true

# Uniquement de nouvelles tables : aucune table de Démarches Numériques n'est modifiée.
class CreateDsFederationTables < ActiveRecord::Migration[7.1]
  def change
    create_table :ds_federation_instances do |t|
      t.string :identifier, null: false # ex. "ds.ministere-a.gouv.fr"
      t.string :api_url, null: false    # ex. "https://ds.ministere-a.gouv.fr/api/federation"
      t.jsonb :public_jwks, null: false, default: {}
      t.string :status, null: false, default: "pending" # pending, active, revoked
      t.datetime :approved_at
      t.datetime :last_seen_at
      t.timestamps
    end
    add_index :ds_federation_instances, :identifier, unique: true

    create_table :ds_federation_shared_procedures do |t|
      t.string :shared_id, null: false
      t.bigint :procedure_id # Procedure locale (pas de clé étrangère : la gem ne touche pas au schéma hôte)
      t.references :origin_instance, foreign_key: { to_table: :ds_federation_instances } # nil = cette instance
      t.references :partner_instance, null: false, foreign_key: { to_table: :ds_federation_instances }
      t.string :status, null: false, default: "active"
      t.bigint :last_sequence, null: false, default: 0 # dernier numéro émis localement
      t.timestamps
    end
    add_index :ds_federation_shared_procedures, :shared_id, unique: true
    add_index :ds_federation_shared_procedures, :procedure_id, unique: true

    create_table :ds_federation_shared_records do |t|
      t.references :shared_procedure, null: false, foreign_key: { to_table: :ds_federation_shared_procedures }
      t.string :shared_id, null: false
      t.string :record_type, null: false
      t.bigint :record_id, null: false
      t.jsonb :version_vector, null: false, default: {}
      t.boolean :remote, null: false, default: false # compte miroir d'un agent distant
      t.timestamps
    end
    add_index :ds_federation_shared_records, :shared_id, unique: true
    add_index :ds_federation_shared_records, [:record_type, :record_id], unique: true

    create_table :ds_federation_outbox_events do |t|
      t.references :shared_procedure, null: false, foreign_key: { to_table: :ds_federation_shared_procedures }
      t.string :event_id, null: false
      t.bigint :sequence, null: false
      t.string :event_type, null: false
      t.jsonb :body, null: false
      t.string :status, null: false, default: "pending" # pending, delivered, failed
      t.integer :attempts, null: false, default: 0
      t.text :last_error
      t.datetime :delivered_at
      t.timestamps
    end
    add_index :ds_federation_outbox_events, :event_id, unique: true
    add_index :ds_federation_outbox_events, [:shared_procedure_id, :sequence], unique: true, name: "index_ds_federation_outbox_on_procedure_and_sequence"
    add_index :ds_federation_outbox_events, [:status, :shared_procedure_id], name: "index_ds_federation_outbox_on_status"

    create_table :ds_federation_inbox_events do |t|
      t.references :origin_instance, null: false, foreign_key: { to_table: :ds_federation_instances }
      t.references :shared_procedure, null: false, foreign_key: { to_table: :ds_federation_shared_procedures }
      t.string :event_id, null: false
      t.bigint :sequence, null: false
      t.string :event_type, null: false
      t.jsonb :body, null: false
      t.string :status, null: false, default: "received" # received, applied, rejected
      t.text :rejection_reason
      t.datetime :applied_at
      t.timestamps
    end
    add_index :ds_federation_inbox_events, [:origin_instance_id, :event_id], unique: true, name: "index_ds_federation_inbox_on_origin_and_event"
    add_index :ds_federation_inbox_events, [:shared_procedure_id, :origin_instance_id, :sequence], unique: true, name: "index_ds_federation_inbox_on_procedure_origin_sequence"
  end
end
