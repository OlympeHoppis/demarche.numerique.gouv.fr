# frozen_string_literal: true

module DsFederation
  # Réplique d'une démarche partagée : les mutations de l'API GraphQL de DS qui modifient la démarche
  # y sont refusées, comme les pages d'administration (ReplicaGuard). La démarche se modifie sur
  # l'instance d'origine. Les mutations des dossiers restent permises (elles sont synchronisées).
  #
  # La mutation renvoie une erreur dans son champ « errors », comme DS pour un refus de droits.
  # Exceptions : DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED, noms de mutations séparés par des virgules
  # (par ex. « webhookCreer,webhookModifier »).
  module GraphqlGuard
    # Mutation DS (classe) => nom GraphQL. Gestion des instructeurs des groupes : permise (propre à chaque instance).
    # demarcheCloner reste permise : elle crée une démarche distincte, non partagée.
    MUTATIONS = {
      "Mutations::DemarchePublier" => "demarchePublier",
      "Mutations::DemarcheModifierParametres" => "demarcheModifierParametres",
      "Mutations::DemarcheAjouterAdministrateur" => "demarcheAjouterAdministrateur",
      "Mutations::DemarcheSupprimerAdministrateur" => "demarcheSupprimerAdministrateur",
      "Mutations::GroupeInstructeurCreer" => "groupeInstructeurCreer",
      "Mutations::GroupeInstructeurModifier" => "groupeInstructeurModifier",
      "Mutations::WebhookCreer" => "webhookCreer",
      "Mutations::WebhookModifier" => "webhookModifier",
      "Mutations::WebhookActiver" => "webhookActiver",
      "Mutations::WebhookDesactiver" => "webhookDesactiver",
      "Mutations::WebhookRenouvelerSecret" => "webhookRenouvelerSecret",
      "Mutations::WebhookSupprimer" => "webhookSupprimer",
    }.freeze

    module Resolve
      def resolve(**args)
        procedure_id = DsFederation::GraphqlGuard.replica_procedure_id(args)
        return super unless procedure_id

        name = DsFederation::GraphqlGuard::MUTATIONS[self.class.name]
        Rails.logger.info("[ds_federation] mutation #{name} refusée sur la réplique #{procedure_id}")
        { errors: [I18n.t("ds_federation.replica_read_only", default: DsFederation::GraphqlGuard::MESSAGE)] }
      end
    end

    MESSAGE = "Cette démarche est une réplique : elle se modifie uniquement sur son instance d'origine."

    module_function

    def install!
      allowed = DsFederation.config.replica_graphql_allowed
      MUTATIONS.filter_map do |class_name, name|
        next if allowed.include?(name)

        klass = class_name.safe_constantize
        unless klass&.method_defined?(:resolve)
          Rails.logger.warn("[ds_federation] mutation #{class_name} absente de cette version de DS")
          next
        end

        klass.prepend(Resolve) unless klass < Resolve
        name
      end
    end

    # Démarche visée par les arguments de la mutation, si c'est une réplique.
    def replica_procedure_id(args)
      procedure_id = procedure_id_from(args)
      return nil unless procedure_id
      return nil unless SharedProcedure.where(procedure_id:).where.not(origin_instance_id: nil).exists?

      procedure_id
    end

    def procedure_id_from(args)
      if (demarche = args[:demarche])
        number = demarche.respond_to?(:number) ? demarche.number.presence : nil
        number ||= demarche.respond_to?(:id) && demarche.id.present? ? typed_id(demarche.id) : nil
        return number&.to_i
      end

      record = args[:groupe_instructeur] || args[:webhook]
      record.procedure_id if record.respond_to?(:procedure_id)
    end

    # Identifiant GraphQL (« Procedure-12 » en base64) ou numéro.
    def typed_id(id)
      return ::ApplicationRecord.id_from_typed_id(id) if defined?(::ApplicationRecord) && ::ApplicationRecord.respond_to?(:id_from_typed_id)

      id.to_s[/\d+\z/] || Base64.decode64(id.to_s)[/\d+\z/]
    rescue StandardError
      nil
    end
  end
end
