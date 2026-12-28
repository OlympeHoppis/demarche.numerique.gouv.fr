# frozen_string_literal: true

module DsFederation
  module Hooks
    # Événements métier de Dossier (DossierWebhookEventsConcern#emit_webhook_event)
    # qui déclenchent l'envoi d'une image du dossier à l'instance partenaire.
    DOSSIER_EVENTS = %w[
      application_submitted application_updated application_review_started
      application_returned_to_submitted application_approved application_rejected
      application_dismissed application_review_reopened application_changes_requested
      application_review_group_changed
    ].freeze

    module DossierHooks
      def emit_webhook_event(event_type, *args, **kwargs, &block)
        result = super
        if DOSSIER_EVENTS.include?(event_type.to_s) && !DsFederation::Current.applying?
          dossier = self
          # Après validation de la transaction : l'image reflète l'état enregistré.
          ActiveRecord.after_all_transactions_commit { DsFederation::Publisher.dossier_changed(dossier, event_type.to_s) }
        end
        result
      end

      # Après la décision, DN efface les titres d'identité et les pièces à suppression automatique, sans callback :
      # l'autre instance reçoit le dossier sans ces fichiers et les efface aussi.
      def clean_champs_after_instruction!
        result = super
        DsFederation::Publisher.dossier_changed(::Dossier.find_by(id:), "files_updated")
        result
      end
    end

    # Colonnes de Dossier dont le changement (sans événement webhook) déclenche un envoi :
    # archivage, corbeille, transfert à un autre usager, conservation prolongée.
    DOSSIER_WATCHED_COLUMNS = %w[archived hidden_by_administration_at hidden_by_user_at hidden_by_reason user_id conservation_extension].freeze

    # Objets rattachés à un dossier : leur création, modification ou suppression envoie l'image du dossier.
    DOSSIER_CHILDREN = {
      "Avis" => "avis_updated",
      "DossierLabel" => "labels_updated",
      "DossierCorrection" => "correction_updated",
      "DossierPendingResponse" => "correction_updated",
      "Attestation" => "attestation_updated",
      "Invite" => "invites_updated",
    }.freeze

    # Dossiers, messagerie et objets rattachés.
    module Dossiers
      def install_dossier_hooks!
        return warn_missing("Dossier") unless defined?(::Dossier)
        return warn_missing("Dossier#emit_webhook_event") unless ::Dossier.method_defined?(:emit_webhook_event)

        warn_missing("Dossier#clean_champs_after_instruction!") unless ::Dossier.method_defined?(:clean_champs_after_instruction!)
        ::Dossier.prepend(DossierHooks) unless ::Dossier < DossierHooks
      end

      # Messagerie : un message posté ou supprimé ici envoie l'image du dossier (avec ses messages).
      def install_commentaire_hooks!
        return warn_missing("Commentaire") unless defined?(::Commentaire)

        once(::Commentaire, :callbacks) do
          ::Commentaire.after_commit(on: [:create, :update]) do
            next if DsFederation::Current.applying?
            next unless previously_new_record? || (saved_changes.keys & %w[body discarded_at]).any?

            DsFederation::Publisher.dossier_changed(dossier, "message_posted") if dossier
          end
        end
      end

      def install_dossier_detail_hooks!
        once(::Dossier, :watched_columns) do
          ::Dossier.after_update do
            @ds_federation_watched_change ||= (saved_changes.keys & DsFederation::Hooks::DOSSIER_WATCHED_COLUMNS).any?
          end
          ::Dossier.after_commit(on: :update) do
            changed = @ds_federation_watched_change
            @ds_federation_watched_change = nil
            DsFederation::Publisher.dossier_changed(self, "updated") if changed && !DsFederation::Current.applying?
          end
          ::Dossier.after_rollback { @ds_federation_watched_change = nil }
        end

        DOSSIER_CHILDREN.each do |class_name, event|
          klass = class_name.safe_constantize
          next warn_missing(class_name) unless klass

          once(klass, :dossier_child) do
            klass.after_commit do
              next if DsFederation::Current.applying?

              dossier = ::Dossier.find_by(id: dossier_id)
              DsFederation::Publisher.dossier_changed(dossier, event) if dossier
            end
          end
        end

        # Annotations privées : enregistrées champ par champ, sans événement webhook.
        klass = DsModels.champ_class
        once(klass, :private_annotations) do
          klass.after_commit do
            next if DsFederation::Current.applying? || !DsFederation::DsModels.private_main_champ?(self)

            dossier = ::Dossier.find_by(id: dossier_id)
            DsFederation::Publisher.dossier_changed(dossier, "annotations_updated") if dossier
          end
        end
      end
    end
  end
end
