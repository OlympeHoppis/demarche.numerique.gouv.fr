# frozen_string_literal: true

# Page « Partage » (0.12.0) : droit de partage des administrateurs, partage prévu à la publication,
# numéro et adresse de la démarche sur l'instance partenaire. Aucune table de Démarches Numériques n'est modifiée.
class CreateDsFederationSharingSettings < ActiveRecord::Migration[7.1]
  def change
    # Administrateurs autorisés à activer le partage (donné par un super-admin dans le manager).
    create_table :ds_federation_sharing_rights do |t|
      t.bigint :administrateur_id, null: false # pas de clé étrangère : la gem ne touche pas au schéma hôte
      t.string :granted_by # adresse du super-admin
      t.timestamps
    end
    add_index :ds_federation_sharing_rights, :administrateur_id, unique: true

    # Partage activé sur une démarche pas encore publiée : effectué à sa publication.
    create_table :ds_federation_share_requests do |t|
      t.bigint :procedure_id, null: false
      t.references :partner_instance, null: false, foreign_key: { to_table: :ds_federation_instances }
      t.string :requested_by # adresse de l'administrateur
      t.text :last_error # échec du partage à la publication
      t.timestamps
    end
    add_index :ds_federation_share_requests, :procedure_id, unique: true

    # Démarche correspondante sur l'instance partenaire (renseignée au partage, ou demandée ensuite).
    add_column :ds_federation_shared_procedures, :remote_procedure_id, :bigint
    add_column :ds_federation_shared_procedures, :remote_procedure_path, :string
  end
end
