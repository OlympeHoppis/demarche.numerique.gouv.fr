# frozen_string_literal: true

module DsFederation
  # Verrou PostgreSQL non bloquant, propre à une démarche partagée : un seul job à la fois
  # envoie (ou applique) ses événements, ce qui préserve l'ordre des séquences.
  module AdvisoryLock
    module_function

    # Exécute le bloc si le verrou est libre. Renvoie true si le bloc a été exécuté.
    def try_with(namespace, id)
      connection = ActiveRecord::Base.connection
      locked = connection.select_value("SELECT pg_try_advisory_lock(#{namespace.to_i}, #{id.to_i})")
      return false unless locked

      begin
        yield
      ensure
        connection.select_value("SELECT pg_advisory_unlock(#{namespace.to_i}, #{id.to_i})")
      end
      true
    end
  end
end
