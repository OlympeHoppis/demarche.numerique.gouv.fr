# frozen_string_literal: true

module DsFederation
  # Pastilles des instructeurs (DossierNotification) pour ce qui arrive de l'autre instance : dossier déposé ou modifié,
  # message, annotation, avis, correction demandée… Mêmes règles et préférences que pour une action faite ici, sans
  # courriel immédiat : l'autre instance s'en est chargée. Le récapitulatif périodique de DN les compte.
  #
  # Seul ce que l'image change est notifié (état avant / après) : une image renvoyée ne réveille rien.
  module Notifications
    State = Struct.new(:created, :groupe_id, :state, :form_at, :private_at, :message_id, :answered, :waiting_avis, :correction, :response, :hidden,
                       keyword_init: true)

    module_function

    def available? = defined?(::DossierNotification) && ::DossierNotification.respond_to?(:create_notification)

    def state_of(dossier, created: false)
      return unless available?

      State.new(
        created:,
        groupe_id: dossier.groupe_instructeur_id,
        state: dossier.state.to_s,
        form_at: [dossier.last_champ_updated_at, dossier.identity_updated_at].compact.max,
        private_at: dossier.last_champ_private_updated_at,
        message_id: ::Commentaire.where(dossier_id: dossier.id).maximum(:id).to_i,
        answered: ::Avis.where(dossier_id: dossier.id).with_answer.pluck(:id).to_set,
        waiting_avis: ::Avis.where(dossier_id: dossier.id).without_answer.pluck(:id).to_set,
        correction: ::DossierCorrection.where(dossier_id: dossier.id).pending.exists?,
        response: ::DossierPendingResponse.where(dossier_id: dossier.id).pending.exists?,
        hidden: dossier.hidden_by_administration_at.present? && dossier.hidden_by_user_at.present?
      )
    end

    # before : état relevé avant l'application de l'image. Une erreur ici ne fait pas refuser le dossier.
    def refresh!(dossier, before)
      return if before.nil?

      ::Dossier.transaction(requires_new: true) do
        dossier = ::Dossier.find(dossier.id)
        after = state_of(dossier)
        move_groupe!(dossier, before.groupe_id, after.groupe_id) if !before.created && before.groupe_id != after.groupe_id
        file!(dossier, before, after)
        messages!(dossier, before)
        avis!(dossier, before, after)
        waiting!(dossier, :attente_correction, before.correction, after.correction)
        waiting!(dossier, :attente_reponse, before.response, after.response)
        ::DossierNotification.create_notifications_for_non_customisable_type(dossier, :dossier_suppression) if after.hidden && !before.hidden
        clear!(dossier, :dossier_suppression) if before.hidden && !after.hidden
      end
    rescue StandardError => e
      Publisher.report(e, "dossier #{dossier.id} : notifications non créées")
    end

    def file!(dossier, before, after)
      if before.created
        automatic = dossier.procedure.declarative? || dossier.procedure.sva_svr_enabled?
        notify!(dossier, :dossier_depose) if after.state == "en_construction" && !automatic
      elsif newer?(after.form_at, before.form_at) && dossier.depose_at && after.form_at > dossier.depose_at
        notify!(dossier, :dossier_modifie)
      end
      clear!(dossier, :dossier_depose) if after.state != "en_construction" && before.state == "en_construction"
      notify!(dossier, :annotation_instructeur) if newer?(after.private_at, before.private_at)
    end

    # Comme dans DN, l'auteur d'un message n'en est pas prévenu, et les messages automatiques ne préviennent personne.
    def messages!(dossier, before)
      messages = ::Commentaire.where(dossier_id: dossier.id, discarded_at: nil).where("id > ?", before.message_id)
      messages.reject { ::Commentaire::SYSTEM_EMAILS.include?(_1.read_attribute(:email)) }
              .uniq(&:instructeur_id)
              .each { ::DossierNotification.create_notification(dossier, :message, except_instructeur: _1.instructeur) }
    end

    def avis!(dossier, before, after)
      notify!(dossier, :avis_externe) if (after.answered - before.answered).any?
      notify!(dossier, :attente_avis) if (after.waiting_avis - before.waiting_avis).any?
      clear!(dossier, :attente_avis) if after.waiting_avis.empty? && before.waiting_avis.any?
    end

    def waiting!(dossier, type, before, after)
      notify!(dossier, type) if after && !before
      clear!(dossier, type) if before && !after
    end

    def move_groupe!(dossier, from, to)
      old_ids, new_ids = [from, to].map { |id| ::GroupeInstructeur.find_by(id:)&.instructeur_ids.to_a }
      ::DossierNotification.destroy_notifications_instructeurs_of_old_dossier(old_ids - new_ids, dossier) if (old_ids - new_ids).any?
      ::DossierNotification.refresh_notifications_new_instructeurs_for_dossier(new_ids - old_ids, dossier) if (new_ids - old_ids).any?
    end

    def newer?(after, before) = after.present? && (before.nil? || after > before)

    def notify!(dossier, type) = ::DossierNotification.create_notification(dossier, type)

    def clear!(dossier, type) = ::DossierNotification.destroy_notifications_by_dossier_and_type(dossier, type)
  end
end
