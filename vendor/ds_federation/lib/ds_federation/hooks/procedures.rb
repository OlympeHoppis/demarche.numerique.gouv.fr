# frozen_string_literal: true

module DsFederation
  module Hooks
    # Méthodes de Procedure dont la gem suit l'exécution.
    PROCEDURE_METHODS = [:publish_or_reopen!, :publish_revision!].freeze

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

    # Objets rattachés à une démarche : leur modification envoie l'image de la démarche (depuis l'origine).
    PROCEDURE_CHILDREN = %w[
      Label AttestationTemplate EmailTemplate
      Mails::InitiatedMail Mails::ReceivedMail Mails::ClosedMail Mails::RefusedMail
      Mails::WithoutContinuationMail Mails::ReInstructedMail
    ].freeze

    # Paramétrage de la démarche, de ses groupes, de ses référentiels et de son service.
    module Procedures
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
              callback = -> (_method, owner, _record) { DsFederation::Hooks.procedure_extras_changed(owner) }
              ::Procedure.public_send("#{accessor}=", Array(::Procedure.public_send(accessor)) + [callback])
            end
          end
        end

        {
          # Groupes d'instructeurs (création, libellé, fermeture, règle de routage) : envoyés tout de suite.
          "GroupeInstructeur" => -> (r) { [r.procedure_id] },
          "ContactInformation" => -> (r) { ::GroupeInstructeur.where(id: r.groupe_instructeur_id).pluck(:procedure_id) },
          "DossierSubmittedMessage" => -> (r) { ::ProcedureRevision.where(dossier_submitted_message_id: r.id).distinct.pluck(:procedure_id) },
          "Referentiel" => -> (r) { DsFederation::DsModels.procedure_ids_of_referentiel(r.id) },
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
    end
  end
end
