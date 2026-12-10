# frozen_string_literal: true

# Faux Démarches Numériques : seulement les tables et méthodes dont la gem se sert pour les dossiers.
# Ce n'est pas le vrai modèle de données : les essais dans DS restent nécessaires (voir README, « Essais »).
module FakeDs
  module_function

  def create_schema!(connection)
    connection.create_table :users, force: true do |t|
      t.string :email, null: false
      t.string :encrypted_password
      t.datetime :confirmed_at
      t.timestamps
    end
    connection.create_table :procedures, force: true do |t|
      t.string :libelle
      t.string :aasm_state, default: "publiee"
      t.bigint :defaut_groupe_instructeur_id
      t.bigint :published_revision_id
      t.bigint :draft_revision_id
      t.timestamps
    end
    connection.create_table :procedure_revisions, force: true do |t|
      t.bigint :procedure_id
      t.timestamps
    end
    connection.create_table :groupe_instructeurs, force: true do |t|
      t.bigint :procedure_id
      t.string :label
      t.boolean :closed, default: false
      t.timestamps
    end
    connection.create_table :contact_informations, force: true do |t|
      t.bigint :groupe_instructeur_id, null: false
      t.string :nom, null: false
      t.string :email
      t.string :contact_link
      t.string :telephone
      t.text :horaires
      t.text :adresse
      t.timestamps
    end
    connection.create_table :dossiers, force: true do |t|
      t.bigint :revision_id
      t.bigint :user_id
      t.bigint :groupe_instructeur_id
      t.string :state, default: "brouillon"
      t.datetime :depose_at
      t.text :motivation
      t.boolean :archived, default: false, null: false
      t.datetime :expired_at
      t.timestamps
    end
    connection.create_table :champs, force: true do |t|
      t.bigint :dossier_id
      t.string :type
      t.bigint :stable_id
      t.string :row_id
      t.boolean :private, default: false, null: false
      t.text :value
      t.jsonb :value_json
      t.jsonb :data
      t.string :stream, default: "main"
      t.timestamps
    end
    connection.create_table :commentaires, force: true do |t|
      t.bigint :dossier_id
      t.text :body
      t.string :email
      t.bigint :instructeur_id
      t.bigint :expert_id
      t.datetime :discarded_at
      t.timestamps
    end
  end
end

class User < ActiveRecord::Base
  attr_accessor :password
end

class ProcedureRevision < ActiveRecord::Base
  belongs_to :procedure
end

class GroupeInstructeur < ActiveRecord::Base
  belongs_to :procedure
end

class ContactInformation < ActiveRecord::Base
  belongs_to :groupe_instructeur
end

class Procedure < ActiveRecord::Base
  has_many :groupe_instructeurs
  has_many :revisions, class_name: "ProcedureRevision"
  belongs_to :published_revision, class_name: "ProcedureRevision", optional: true
  belongs_to :draft_revision, class_name: "ProcedureRevision", optional: true
  belongs_to :defaut_groupe_instructeur, class_name: "GroupeInstructeur", optional: true
end

class Dossier < ActiveRecord::Base
  belongs_to :revision, class_name: "ProcedureRevision"
  belongs_to :user, optional: true
  belongs_to :groupe_instructeur, optional: true
  has_many :commentaires

  def brouillon? = state == "brouillon"

  # Équivalent de DossierWebhookEventsConcern#emit_webhook_event.
  def emit_webhook_event(event_type) = event_type
end

class Champ < ActiveRecord::Base
  self.inheritance_column = :_sti_disabled
end

class Commentaire < ActiveRecord::Base
  belongs_to :dossier
end
