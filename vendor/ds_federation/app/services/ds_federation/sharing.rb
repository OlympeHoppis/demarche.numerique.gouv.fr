# frozen_string_literal: true

module DsFederation
  # Active le partage d'une démarche locale avec une instance partenaire.
  module Sharing
    class Failure < Error; end

    module_function

    def share!(procedure, partner)
      raise Failure, "cette démarche est déjà partagée" if SharedProcedure.exists?(procedure_id: procedure.id)
      raise Failure, "l'instance #{partner.identifier} n'est pas approuvée" unless partner.active?
      if procedure.respond_to?(:dossiers) && procedure.dossiers.where.not(state: "brouillon").exists?
        raise Failure, "des dossiers ont déjà été déposés : le partage d'une démarche en cours n'est pas pris en charge"
      end

      shared = SharedProcedure.new(procedure_id: procedure.id, partner_instance: partner)
      shared.validate!

      response = partner.client.post("shared_procedures", {
        shared_id: shared.shared_id,
        snapshot: ProcedureSnapshot.build(procedure),
      })
      unless [200, 201].include?(response.status)
        detail = response.json["detail"] || response.json["error"] || "HTTP #{response.status}"
        raise Failure, "l'instance #{partner.identifier} a refusé la réplique : #{detail}"
      end

      shared.save!
      # Fichiers de la démarche (logo, notice, modèles d'attestation…) : envoyés maintenant que le partage
      # est enregistré, l'instance partenaire pouvant les télécharger.
      Publisher.procedure_changed(procedure, "procedure.updated")
      shared
    end
  end
end
