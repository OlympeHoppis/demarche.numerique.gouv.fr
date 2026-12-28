# frozen_string_literal: true

module DsFederation
  # Correspondance entre un identifiant partagé et un objet local (dossier, message, avis…).
  # version_vector["sent_digest"] : empreinte de la dernière image de dossier envoyée (évite les renvois identiques).
  class SharedRecord < ApplicationRecord
    belongs_to :shared_procedure
    belongs_to :record, polymorphic: true

    validates :shared_id, presence: true, uniqueness: true

    # Identifiant partagé d'un objet local, créé au premier envoi ("<préfixe>_<uuid>").
    def self.for!(record, prefix, shared_procedure)
      find_or_create_by!(record_type: record.class.polymorphic_name, record_id: record.id) do |r|
        r.shared_procedure = shared_procedure
        r.shared_id = "#{prefix}_#{SecureRandom.uuid}"
        yield r if block_given?
      end
    end

    # Identifiants partagés de plusieurs objets d'un même type, créés au besoin : { record_id => shared_id }.
    def self.ids_for!(record_type, record_ids, prefix, shared_procedure)
      return {} if record_ids.empty?

      known = where(record_type: record_type, record_id: record_ids).pluck(:record_id, :shared_id).to_h
      (record_ids - known.keys).each do |id|
        known[id] = create!(shared_procedure: shared_procedure, record_type: record_type, record_id: id,
                            shared_id: "#{prefix}_#{SecureRandom.uuid}").shared_id
      end
      known
    end

    # Correspondance reçue d'une instance partenaire : limitée à la démarche partagée et au type attendu,
    # pour qu'un identifiant ne puisse pas désigner un objet d'une autre démarche.
    def self.lookup(shared_procedure, shared_id, record_type)
      return nil if shared_id.blank?

      record = find_by(shared_id: shared_id.to_s)
      return nil if record.nil?
      if record.shared_procedure_id != shared_procedure.id || record.record_type != record_type
        raise Error, "identifiant partagé #{shared_id} rattaché à un autre objet que #{record_type} de cette démarche"
      end

      record
    end
  end
end
