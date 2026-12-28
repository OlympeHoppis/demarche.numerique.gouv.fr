# frozen_string_literal: true

# Images qui n'ont pas pu être construites, à refaire (0.18.0). Aucune table de Démarches Numériques n'est modifiée.
class CreateDsFederationFailedPublications < ActiveRecord::Migration[7.1]
  def change
    create_table :ds_federation_failed_publications do |t|
      t.references :shared_procedure, null: false, foreign_key: { to_table: :ds_federation_shared_procedures }
      t.string :record_type, null: false # Dossier, Procedure ou ProcedureStatus
      t.bigint :record_id, null: false # pas de clé étrangère : la gem ne touche pas au schéma hôte
      t.string :event_type, null: false
      t.string :user_previous_email # changement d'adresse à annoncer avec le dossier
      t.integer :attempts, null: false, default: 1
      t.text :last_error
      t.timestamps
    end
    add_index :ds_federation_failed_publications, [:record_type, :record_id], unique: true, name: "index_ds_federation_failed_publications_on_record"

    index = -> { add_index :ds_federation_inbox_events, [:status, :shared_procedure_id], name: "index_ds_federation_inbox_on_status" }
    # Démarches Numériques contrôle ses migrations avec Strong Migrations ; cette table est courte.
    respond_to?(:safety_assured) ? safety_assured(&index) : index.call
  end
end
