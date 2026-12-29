# frozen_string_literal: true

module DsFederation
  # Fin de conservation d'un dossier partagé (0.19.0). Chaque instance supprime sa copie, à la même date.
  # Une seule écrit à l'usager et au bénéficiaire : celle où le dossier a été déposé, où la personne a l'habitude de se
  # connecter. Dossiers synchronisés avant la 0.19.0, dont le lieu de dépôt n'est pas connu : l'instance d'origine.
  # Les instructeurs, gérés par chaque instance, restent prévenus par la leur.
  module Expiration
    GROUPINGS = [:group_by_user_email, :group_by_tiers_email].freeze

    module Mails
      GROUPINGS.each do |method|
        define_method(method) do |dossiers, **options|
          super(DsFederation::Expiration.mailed_here(dossiers), **options)
        end
        private method
      end
    end

    module_function

    def install!
      service = "Expired::DossiersDeletionService".safe_constantize or return
      missing = GROUPINGS.reject { service.private_method_defined?(_1) || service.method_defined?(_1) }
      if missing.any?
        Rails.logger.warn("[ds_federation] point d'accroche absent : #{service}##{missing.join(', ')}. Les deux instances préviennent de l'expiration.")
        return
      end
      service.prepend(Mails) unless service < Mails
    end

    # Retire les dossiers dont l'autre instance prévient l'usager. Les brouillons, jamais partagés, restent.
    def mailed_here(dossiers)
      records = SharedRecord.where(record_type: "Dossier").joins(:shared_procedure)
      elsewhere = records.where("ds_federation_shared_records.version_vector ->> 'deposited' = 'there'")
        .or(records.where("NOT jsonb_exists(ds_federation_shared_records.version_vector, 'deposited')")
                                    .where.not(ds_federation_shared_procedures: { origin_instance_id: nil }))
      dossiers.where.not(id: elsewhere.select(:record_id))
    end

    # Après une image : prolongation reçue, ou dossier repris en instruction. L'avertissement déjà donné ici, et la
    # suppression qui a pu le suivre, ne valent plus. before : état et prolongation d'avant l'image.
    def restart!(dossier, before)
      return if before.nil?

      extended = dossier.conservation_extension.to_i > before[:extension].to_i
      reopened = Conflicts::DECISIONS.include?(before[:state]) &&
        (dossier.state.to_s != before[:state] || dossier.processed_at.to_i != before[:processed_at].to_i)
      return unless extended || reopened

      changes = { termine_close_to_expiration_notice_sent_at: nil }
      if dossier.hidden_by_expired_at
        changes[:hidden_by_expired_at] = nil
        changes[:hidden_by_reason] = nil
      end
      dossier.update_columns(changes)
      return unless Notifications.available?

      Notifications.clear!(dossier, :dossier_expirant)
      Notifications.clear!(dossier, :dossier_suppression) if changes.key?(:hidden_by_expired_at)
    end

    def state_of(dossier)
      { state: dossier.state.to_s, processed_at: dossier.processed_at, extension: dossier.conservation_extension } if dossier.has_attribute?(:conservation_extension)
    end
  end
end
