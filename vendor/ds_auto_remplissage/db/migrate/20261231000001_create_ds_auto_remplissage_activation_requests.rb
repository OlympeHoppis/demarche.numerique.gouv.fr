# frozen_string_literal: true

# Demandes d'activation de l'auto-remplissage (0.5.0). Aucune table de Démarches Numériques n'est modifiée.
class CreateDsAutoRemplissageActivationRequests < ActiveRecord::Migration[7.1]
  def change
    create_table :ds_auto_remplissage_activation_requests do |t|
      t.bigint :procedure_id, null: false # pas de clé étrangère : la gem ne touche pas au schéma hôte
      t.string :requester_email, null: false
      t.string :dpo_email, null: false
      t.datetime :activated_at
      t.timestamps
    end
    add_index :ds_auto_remplissage_activation_requests, :procedure_id
  end
end
