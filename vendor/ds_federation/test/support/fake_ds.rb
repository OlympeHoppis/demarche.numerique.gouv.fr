# frozen_string_literal: true

# Faux Démarches Numériques : seulement les tables et méthodes dont la gem se sert pour les dossiers.
# Ce n'est pas le vrai modèle de données : les essais dans DS restent nécessaires (voir README, « Essais »).
module FakeDs
  module_function

  # Pièces jointes : déclarables seulement une fois ActiveStorage chargé (après initialize!).
  def declare_attachments!
    ::Dossier.has_one_attached :justificatif_motivation
    ::Commentaire.has_many_attached :piece_jointe
    ::Champs::PieceJustificativeChamp.has_many_attached :piece_justificative_file
  end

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

  # Équivalent réduit de User#merge : DS déplace les dossiers sans callback puis supprime l'ancien compte.
  def merge(old_user)
    transaction do
      Dossier.where(user_id: old_user.id).update_all(user_id: id)
      old_user.destroy
    end
  end
end

class ProcedureRevision < ActiveRecord::Base
  belongs_to :procedure
end

class GroupeInstructeur < ActiveRecord::Base
  belongs_to :procedure

  def instructeurs = []
end

# Mutations de l'API GraphQL de DS (réduites à resolve ; les arguments « loads: » arrivent chargés).
module Mutations
  FindDemarcheInput = Struct.new(:number, :id, keyword_init: true)

  class DemarcheModifierParametres
    def resolve(demarche:, title: nil)
      procedure = Procedure.find(demarche.number)
      procedure.update!(libelle: title)
      { demarche: procedure }
    end
  end

  class GroupeInstructeurModifier
    def resolve(groupe_instructeur:, label: nil)
      groupe_instructeur.update!(label:)
      { groupe_instructeur: }
    end
  end

  class GroupeInstructeurAjouterInstructeurs
    def resolve(groupe_instructeur:, instructeurs: [])
      { groupe_instructeur: }
    end
  end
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

  def procedure = revision.procedure

  def brouillon? = state == "brouillon"

  # Équivalent de DossierWebhookEventsConcern#emit_webhook_event.
  def emit_webhook_event(event_type) = event_type
end

class ChampData < ActiveRecord::Base
  self.table_name = "champs"
  self.inheritance_column = :_sti_disabled
end

class Commentaire < ActiveRecord::Base
  belongs_to :dossier
end

# Champ pièce justificative (DS : STI sur champs, ici classe à part sur la même table).
module Champs
  class PieceJustificativeChamp < ActiveRecord::Base
    self.table_name = "champs"
    self.inheritance_column = :_sti_disabled
    belongs_to :dossier

    def allowed_content_types = %w[image/jpeg image/png application/pdf application/zip]
  end
end

# Équivalent réduit de Attachment::Validation (indications des champs de dépôt de fichier).
module Attachment
  class Validation
    def self.extensions_for(content_types)
      content_types.flat_map { |ct| Array(Rack::Mime::MIME_TYPES.filter { |_ext, type| type == ct }.keys.map { _1.delete_prefix(".") }) }.uniq
    end

    attr_reader :attached_file

    def initialize(attached_file:)
      @attached_file = attached_file
    end

    def record = attached_file.record
    def champ = (record if record.is_a?(Champs::PieceJustificativeChamp))
    def max_file_size = 200 * 1024 * 1024
    def accept_attribute = content_types_with_extensions(champ ? champ.allowed_content_types : %w[image/jpeg application/zip])
    def allowed_extensions = self.class.extensions_for(champ ? champ.allowed_content_types : %w[image/jpeg application/zip])

    private

    def has_content_type_validator? = true
    def content_type_validator_list = %w[image/jpeg application/zip]
    def content_types_with_extensions(types) = (types + self.class.extensions_for(types).map { ".#{_1}" }).join(", ")
  end
end

# Classes de base de DN dont héritent les tâches planifiées et le courriel d'alerte de la gem (jouées dans les tests système).
module Cron
  class CronJob < ActiveJob::Base
    class_attribute :schedule_expression

    def self.schedulable? = true
  end
end

class ApplicationMailer
end
