# frozen_string_literal: true

module DsFederation
  # Seul endroit qui connaît les classes internes de Démarches Numériques.
  # Chaque accroche vérifie que la classe et la méthode existent : si une montée
  # de version les renomme, la gem le signale dans les logs au lieu de planter.
  module Hooks
    # Méthodes de Procedure dont la gem suit l'exécution.
    PROCEDURE_METHODS = %i[publish_or_reopen! publish_revision!].freeze

    module ProcedureHooks
      def publish_or_reopen!(*args, **kwargs, &block)
        planned = !DsFederation::Current.applying? && DsFederation::ShareRequest.exists?(procedure_id: id)
        result = super
        DsFederation::Publisher.procedure_changed(self, "procedure.published")
        # Partage prévu avant la publication : la réplique est créée une fois la publication enregistrée.
        if planned
          procedure = self
          ActiveRecord.after_all_transactions_commit { DsFederation::Sharing.fulfill_request(procedure) }
        end
        result
      end

      def publish_revision!(*args, **kwargs, &block)
        result = super
        DsFederation::Publisher.procedure_changed(self, "procedure.revision_published")
        result
      end
    end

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

    # Objets rattachés à une démarche : leur modification envoie l'image de la démarche (depuis l'origine).
    PROCEDURE_CHILDREN = %w[
      Label AttestationTemplate EmailTemplate
      Mails::InitiatedMail Mails::ReceivedMail Mails::ClosedMail Mails::RefusedMail
      Mails::WithoutContinuationMail Mails::ReInstructedMail
    ].freeze

    # Fusion de comptes (User#merge) : DS déplace les dossiers sans callback.
    module UserHooks
      def merge(old_user)
        ids = DsFederation::Current.applying? ? [] : DsFederation::Accounts.shared_dossiers(old_user.id).pluck(:id)
        previous = old_user.email
        result = super
        ActiveRecord.after_all_transactions_commit { DsFederation::Accounts.resend_dossiers!(ids, id, previous) }
        result
      end
    end

    class << self
      def install!
        install_procedure_hooks!
        install_dossier_hooks!
        install_commentaire_hooks!
        install_dossier_detail_hooks!
        install_procedure_detail_hooks!
        install_procedure_extras_hooks!
        install_attachment_hooks!
        install_user_hooks!
        install_service_hooks!
      end

      private

      def install_procedure_hooks!
        return warn_missing("Procedure") unless defined?(::Procedure)

        missing = PROCEDURE_METHODS.reject { ::Procedure.method_defined?(_1) }
        return warn_missing("Procedure##{missing.join(', Procedure#')}") if missing.any?

        ::Procedure.prepend(ProcedureHooks) unless ::Procedure < ProcedureHooks

        # to_prepare est rejoué à chaque rechargement du code en développement :
        # le callback n'est ajouté qu'une fois par classe chargée.
        once(::Procedure, :callbacks) do
          ::Procedure.after_update_commit do
            # Autre service affecté (0.16.0) : l'image porte le service, recopié sur B par son nom.
            if (saved_changes.keys & DsFederation::ProcedureSnapshot::SYNCED_ATTRIBUTES).any? || saved_change_to_attribute?("service_id")
              DsFederation::Publisher.procedure_changed(self, "procedure.updated")
            end
            # Clôture, dépublication et réouverture : propagées dans les deux sens.
            change = @ds_federation_state_change
            @ds_federation_state_change = nil
            if change
              event = DsFederation::ProcedureStatus.event_for(*change.map(&:to_s))
              DsFederation::Publisher.procedure_status_changed(self, event) if event
            end
          end
          # La transition AASM enregistre plusieurs fois dans la même transaction (closed_at…) :
          # le changement d'état est retenu ici, car saved_changes ne garde que le dernier.
          ::Procedure.after_update do
            if saved_change_to_attribute?("aasm_state")
              from = (@ds_federation_state_change || saved_change_to_attribute("aasm_state")).first
              @ds_federation_state_change = [from, aasm_state]
            end
          end
          ::Procedure.after_rollback { @ds_federation_state_change = nil }
        end
      end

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
          ::Commentaire.after_commit(on: %i[create update]) do
            next if DsFederation::Current.applying?
            next unless previously_new_record? || (saved_changes.keys & %w[body discarded_at]).any?

            DsFederation::Publisher.dossier_changed(dossier, "message_posted") if dossier
          end
        end
      end

      # Ajoute des callbacks une seule fois par classe chargée (to_prepare est rejoué en développement).
      def once(klass, key)
        flag = :"@ds_federation_#{key}"
        return if klass.instance_variable_get(flag)

        yield
        klass.instance_variable_set(flag, true)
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

      def install_procedure_detail_hooks!
        PROCEDURE_CHILDREN.each do |class_name|
          klass = class_name.safe_constantize
          next unless klass # pas d'accès à la base ici : le démarrage doit marcher même base vide

          once(klass, :procedure_child) do
            klass.after_commit do
              next if DsFederation::Current.applying? || !respond_to?(:procedure_id)

              DsFederation::Hooks.procedure_extras_changed(::Procedure.find_by(id: procedure_id))
            end
          end
        end
      end

      # Lot 5 : zones, étiquettes de catégorie, coordonnées des groupes, message après dépôt,
      # référentiels. L'image n'est envoyée que si elle diffère de la dernière envoyée.
      def install_procedure_extras_hooks!
        # Associations « has_and_belongs_to_many » : leurs modifications n'enregistrent pas la démarche.
        %w[zones procedure_tags].each do |assoc|
          %w[after_add after_remove].each do |kind|
            next unless ::Procedure.reflect_on_association(assoc.to_sym)

            # Rails lit les rappels d'association dans l'attribut de classe « after_add_for_<assoc> »,
            # qu'il ne crée que si l'association déclare déjà des rappels : on le crée au besoin.
            accessor = "#{kind}_for_#{assoc}"
            once(::Procedure, :"#{accessor}") do
              unless ::Procedure.respond_to?(accessor)
                ::Procedure.class_attribute(accessor, instance_accessor: false, instance_predicate: false, default: [])
              end
              callback = ->(_method, owner, _record) { DsFederation::Hooks.procedure_extras_changed(owner) }
              ::Procedure.public_send("#{accessor}=", Array(::Procedure.public_send(accessor)) + [callback])
            end
          end
        end

        {
          # Groupes d'instructeurs (création, libellé, fermeture, règle de routage) : envoyés tout de suite.
          "GroupeInstructeur" => ->(r) { [r.procedure_id] },
          "ContactInformation" => ->(r) { ::GroupeInstructeur.where(id: r.groupe_instructeur_id).pluck(:procedure_id) },
          "DossierSubmittedMessage" => ->(r) { ::ProcedureRevision.where(dossier_submitted_message_id: r.id).distinct.pluck(:procedure_id) },
          "Referentiel" => ->(r) { DsFederation::DsModels.procedure_ids_of_referentiel(r.id) },
        }.each do |class_name, procedure_ids|
          klass = class_name.safe_constantize
          next unless klass

          once(klass, :procedure_extra) do
            klass.after_commit do
              next if DsFederation::Current.applying?

              ids = procedure_ids.call(self)
              ::Procedure.where(id: ids).find_each { DsFederation::Hooks.procedure_extras_changed(_1) }
            end
          end
        end

        if defined?(::ProcedureRevision)
          once(::ProcedureRevision, :procedure_extra) do
            ::ProcedureRevision.after_update_commit do
              if saved_change_to_attribute?("dossier_submitted_message_id") && !DsFederation::Current.applying?
                DsFederation::Hooks.procedure_extras_changed(procedure)
              end
            end
          end
        end
      end

      # Fichiers ajoutés ou retirés après coup : justificatif, attestation, pièces d'un avis,
      # pièce jointe d'une annotation privée, logo / notice / délibération, images d'attestation.
      def install_attachment_hooks!
        once(ActiveStorage::Attachment, :federation) do
          ActiveStorage::Attachment.after_commit(on: %i[create destroy]) do
            DsFederation::Hooks.attachment_changed(record_type, record_id, name) unless DsFederation::Current.applying?
          end
        end

        # Image réécrite sur place par DN (photo redressée, filigrane), puis traitement terminé.
        once(ActiveStorage::Blob, :federation) do
          ActiveStorage::Blob.after_update_commit do
            DsFederation::Hooks.blob_changed(self) if saved_change_to_checksum? || saved_change_to_metadata?
          end
        end
      end

      # Changement d'adresse e-mail d'un usager (après confirmation) et fusion de comptes :
      # ses dossiers partagés sont renvoyés tout de suite, avec l'ancienne adresse.
      def install_user_hooks!
        return warn_missing("User") unless defined?(::User)

        once(::User, :email_change) do
          ::User.after_update_commit do
            next if DsFederation::Current.applying? || !saved_change_to_attribute?("email")

            previous = saved_change_to_attribute("email").first
            ids = DsFederation::Accounts.shared_dossiers(id).pluck(:id)
            DsFederation::Accounts.resend_dossiers!(ids, id, previous)
          rescue StandardError => e
            Rails.logger.error("[ds_federation] changement d'adresse du compte #{id} : #{e.class} #{e.message}")
          end
        end
        ::User.prepend(UserHooks) if ::User.method_defined?(:merge) && !(::User < UserHooks)
      end

      # Service modifié sur l'instance d'origine (0.16.0) : les démarches partagées qui l'utilisent sont renvoyées.
      # Sur une réplique, Publisher.procedure_changed n'envoie rien (et ReplicaGuard refuse déjà la modification).
      def install_service_hooks!
        return warn_missing("Service") unless defined?(::Service)

        once(::Service, :federation) do
          ::Service.after_update_commit do
            next if DsFederation::Current.applying?
            next unless (saved_changes.keys & DsFederation::ProcedureSnapshot::SERVICE_ATTRIBUTES).any?

            ::Procedure.where(service_id: id, id: DsFederation::SharedProcedure.active.select(:procedure_id)).find_each do |procedure|
              DsFederation::Publisher.procedure_changed(procedure, "procedure.updated")
            end
          rescue StandardError => e
            Rails.logger.error("[ds_federation] service #{id} non propagé : #{e.class} #{e.message}")
          end
        end
      end

      public

      # Regroupe les changements d'une même transaction en un seul envoi, après validation.
      def procedure_extras_changed(procedure)
        return if procedure.nil? || DsFederation::Current.applying?
        return if procedure.instance_variable_get(:@ds_federation_extras_pending)

        procedure.instance_variable_set(:@ds_federation_extras_pending, true)
        ActiveRecord.after_all_transactions_commit do
          procedure.instance_variable_set(:@ds_federation_extras_pending, false)
          DsFederation::Publisher.procedure_changed(procedure, "procedure.updated", dedupe: true)
        end
      end

      def attachment_changed(record_type, record_id, name)
        case record_type
        when "Procedure"
          procedure = ::Procedure.find_by(id: record_id)
          Publisher.procedure_changed(procedure, "procedure.updated") if procedure && ProcedureSnapshot::PROCEDURE_FILES.include?(name)
        when "TypeDeChamp"
          procedure = ::Procedure.find_by(id: DsModels.procedure_id_of_type_de_champ(record_id))
          Publisher.procedure_changed(procedure, "procedure.updated") if procedure && ProcedureSnapshot::TYPE_DE_CHAMP_FILES.include?(name)
        when "AttestationTemplate"
          procedure = ::AttestationTemplate.find_by(id: record_id)&.procedure
          Publisher.procedure_changed(procedure, "procedure.updated") if procedure
        when "Dossier"
          dossier = ::Dossier.find_by(id: record_id)
          Publisher.dossier_changed(dossier, "files_updated") if dossier && name == "justificatif_motivation"
        when "Avis", "Attestation"
          dossier_id = record_type.safe_constantize&.where(id: record_id)&.pick(:dossier_id)
          dossier = dossier_id && ::Dossier.find_by(id: dossier_id)
          Publisher.dossier_changed(dossier, "files_updated") if dossier
        when DsModels.champ_record_type
          champ = DsModels.champ_class.find_by(id: record_id)
          if champ && DsModels.private_main_champ?(champ)
            dossier = ::Dossier.find_by(id: champ.dossier_id)
            Publisher.dossier_changed(dossier, "annotations_updated") if dossier
          end
        end
      rescue StandardError => e
        Rails.logger.error("[ds_federation] pièce jointe #{record_type}##{record_id} : #{e.class} #{e.message}")
      end

      def champ_files_changed(champ_id)
        champ = DsModels.champ_class.find_by(id: champ_id)
        return if champ.nil? || (champ.has_attribute?(:stream) && champ[:stream] != "main")

        Publisher.dossier_changed(::Dossier.find_by(id: champ.dossier_id), "files_updated")
      rescue StandardError => e
        Rails.logger.error("[ds_federation] fichiers du champ #{champ_id} : #{e.class} #{e.message}")
      end

      # Contenu changé : les objets qui portent le fichier sont renvoyés. Traitement terminé : les envois qui
      # l'attendaient repartent (voir AnnouncedFiles).
      def blob_changed(blob)
        return if Files.received?(blob)

        shared = SharedProcedure.active.where(procedure_id: Files.procedure_ids_of(blob)).to_a
        return if shared.empty?

        blob.attachments.each { blob_owner_changed(_1.record_type, _1.record_id, _1.name) } if blob.saved_change_to_checksum?
        shared.each { DeliverJob.perform_later(_1.id) if _1.outbox_events.pending.exists? } if blob.metadata.to_h["processed"]
      rescue StandardError => e
        Rails.logger.error("[ds_federation] fichier #{blob.id} : #{e.class} #{e.message}")
      end

      private

      def blob_owner_changed(record_type, record_id, name)
        case record_type
        when "Commentaire"
          Publisher.dossier_changed(::Dossier.find_by(id: ::Commentaire.where(id: record_id).pick(:dossier_id)), "files_updated")
        when DsModels.champ_record_type then champ_files_changed(record_id)
        else attachment_changed(record_type, record_id, name)
        end
      end

      def warn_missing(what)
        Rails.logger.warn("[ds_federation] point d'accroche absent : #{what}. La synchronisation des démarches est désactivée.")
        nil
      end
    end
  end
end
