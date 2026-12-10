# frozen_string_literal: true

module DsFederation
  # Modifications simultanées d'un même dossier sur les deux instances : la version de l'instance
  # d'origine de la démarche l'emporte (règle décidée le 2026-12-10).
  #
  # Chaque image de dossier envoyée porte un identifiant d'état (state_id) et l'identifiant de l'état
  # sur lequel elle a été faite (base_state_id). Chaque instance retient, par dossier, le dernier état
  # connu des deux côtés (shared_records.version_vector["state"]).
  #
  # - La réplique applique toujours les images de l'origine (dans l'ordre des séquences).
  # - L'origine n'applique une image de la réplique que si elle a été faite sur son état courant.
  #   Sinon l'origine a changé entre-temps : son image est déjà en route vers la réplique, qui s'alignera.
  #   Seuls les nouveaux messages et avis de l'image écartée sont gardés.
  # Images sans state_id (instance en 0.6.0 ou avant) : appliquées comme avant.
  module Conflicts
    module_function

    # Champs ajoutés à l'image envoyée ; l'état retenu devient celui envoyé.
    def sent!(record, digest)
      vector = record.version_vector.to_h
      state = Ulid.generate
      record.update_columns(version_vector: vector.merge("sent_digest" => digest, "state" => state), updated_at: Time.current)
      { "state_id" => state, "base_state_id" => vector["state"] }
    end

    # Vrai si l'image reçue doit être écartée (seule l'instance d'origine écarte).
    def stale?(shared_procedure, record, snapshot)
      return false unless shared_procedure.origin_here? && snapshot.key?("state_id")

      current = record.version_vector.to_h["state"]
      !current.nil? && snapshot["base_state_id"] != current
    end

    # Image appliquée : son état devient l'état connu des deux côtés, et la prochaine
    # modification locale sera envoyée (empreinte oubliée).
    def applied!(record, snapshot)
      vector = record.version_vector.to_h.except("sent_digest")
      vector["state"] = snapshot["state_id"] if snapshot["state_id"]
      record.update_columns(version_vector: vector, updated_at: Time.current)
    end

    def count!(record)
      vector = record.version_vector.to_h
      record.update_columns(version_vector: vector.merge("conflicts" => vector["conflicts"].to_i + 1, "last_conflict_at" => Time.current.utc.iso8601))
    end
  end
end
