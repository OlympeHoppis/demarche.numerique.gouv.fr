# frozen_string_literal: true

module DsFederation
  # Active le partage d'une démarche locale avec une instance partenaire.
  #
  # Démarche pas encore publiée : le partage est seulement prévu (ShareRequest) et se désactive tant
  # que la démarche n'est pas publiée ; la réplique est créée juste après la publication.
  # Démarche publiée sans dossier déposé : partage immédiat. Un partage en place ne s'arrête pas.
  module Sharing
    class Failure < Error; end

    module_function

    def share!(procedure, partner)
      raise Failure, I18n.t("ds_federation.sharing.already_shared") if SharedProcedure.exists?(procedure_id: procedure.id)
      raise Failure, I18n.t("ds_federation.sharing.not_approved", partner: partner.identifier) unless partner.active?
      if procedure.respond_to?(:dossiers) && procedure.dossiers.where.not(state: "brouillon").exists?
        raise Failure, I18n.t("ds_federation.sharing.has_applications")
      end

      shared = SharedProcedure.new(procedure_id: procedure.id, partner_instance: partner)
      shared.validate!

      response = partner.client.post("shared_procedures", {
        shared_id: shared.shared_id,
        snapshot: ProcedureSnapshot.build(procedure),
      })
      # L'identifiant rendu prouve que la réponse vient bien de l'instance partenaire (et non d'une page de la passerelle).
      unless [200, 201].include?(response.status) && response.json["shared_id"] == shared.shared_id
        detail = response.json["detail"] || response.json["error"] || "HTTP #{response.status}"
        raise Failure, I18n.t("ds_federation.sharing.refused", partner: partner.identifier, detail:)
      end

      shared.remote_procedure_id = response.json["procedure_id"] if shared.has_attribute?(:remote_procedure_id)
      shared.remote_procedure_path = response.json["path"] if shared.has_attribute?(:remote_procedure_path)
      shared.save!
      ShareRequest.where(procedure_id: procedure.id).delete_all
      # Fichiers de la démarche (logo, notice, modèles d'attestation…) : envoyés maintenant que le partage
      # est enregistré, l'instance partenaire pouvant les télécharger.
      Publisher.procedure_changed(procedure, "procedure.updated")
      shared
    end

    # Bouton on/off d'une démarche pas encore publiée.
    def request!(procedure, partner, requested_by: nil)
      raise Failure, I18n.t("ds_federation.sharing.already_shared") if SharedProcedure.exists?(procedure_id: procedure.id)
      raise Failure, I18n.t("ds_federation.sharing.already_published") unless never_published?(procedure)
      raise Failure, I18n.t("ds_federation.sharing.not_approved", partner: partner.identifier) unless partner.active?

      request = ShareRequest.find_or_initialize_by(procedure_id: procedure.id)
      request.update!(partner_instance: partner, requested_by: requested_by, last_error: nil)
      request
    end

    def cancel_request!(procedure)
      raise Failure, I18n.t("ds_federation.sharing.cannot_cancel") unless never_published?(procedure)

      ShareRequest.where(procedure_id: procedure.id).delete_all
    end

    # Après la publication (hors transaction) : crée la réplique prévue. Un échec ne remet pas en cause
    # la publication ; il est affiché sur la page « Partage », qui permet de réessayer.
    def fulfill_request(procedure)
      request = ShareRequest.find_by(procedure_id: procedure.id)
      return unless request
      return request.destroy if SharedProcedure.exists?(procedure_id: procedure.id)

      share!(procedure, request.partner_instance)
    rescue StandardError => e
      Rails.logger.error("[ds_federation] partage prévu de la démarche #{procedure.id} : #{e.class} #{e.message}")
      request&.update_column(:last_error, e.message.to_s.truncate(500)) if request&.persisted?
      nil
    end

    # Numéro et adresse de la démarche sur l'instance partenaire, demandés une fois si inconnus
    # (partages faits avant la 0.12.0, ou réplique sur B qui ne connaît pas le numéro sur A).
    def refresh_remote_info(shared)
      return shared if shared.remote_procedure_id.present?

      response = shared.partner_instance.client.get("shared_procedures/#{shared.shared_id}")
      if response.status == 200 && response.json["procedure_id"].present?
        shared.update_columns(remote_procedure_id: response.json["procedure_id"], remote_procedure_path: response.json["path"])
      end
      shared
    rescue StandardError => e
      Rails.logger.warn("[ds_federation] informations de partage #{shared.shared_id} : #{e.class} #{e.message}")
      shared
    end

    # Brouillon jamais publié : le partage peut encore y être activé ou désactivé.
    def never_published?(procedure)
      return procedure.brouillon? if procedure.respond_to?(:brouillon?)

      procedure.aasm_state.to_s == "brouillon"
    end
  end
end
