# frozen_string_literal: true

module DsFederation
  class DossierImporter
    # Usager propriétaire du dossier.
    module Owner
      private

      # Les comptes ne changent jamais à cause d'un changement d'adresse fait sur l'autre instance (l'identité est
      # gérée par le fournisseur de connexion de chaque instance, par ex. Keycloak) : le dossier reste à son
      # propriétaire, et la nouvelle adresse est retenue comme alias de ce compte pour ce dossier.
      # Un vrai transfert (autre personne, sans ancienne adresse) change toujours le propriétaire.
      def owner_for(dossier, record)
        owner = dossier.user
        return aliased_owner || find_or_create_user if owner.nil?

        email = Accounts.normalize(@snapshot["user_email"])
        return owner if Accounts.normalize(owner.email) == email

        aliases = Array(record.version_vector.to_h["user_email_aliases"])
        previous = Accounts.normalize(@snapshot["user_previous_email"])
        if previous.present? && (Accounts.normalize(owner.email) == previous || aliases.include?(previous))
          record.update_columns(version_vector: record.version_vector.to_h.merge("user_email_aliases" => (aliases + [email]).uniq))
          return owner
        end
        return owner if aliases.include?(email)

        aliased_owner || find_or_create_user
      end

      # Compte local déjà associé à cette adresse par un changement d'adresse reçu (autre dossier du même usager).
      def aliased_owner
        email = Accounts.normalize(@snapshot["user_email"])
        return nil if email.blank?

        record = SharedRecord.where(record_type: "Dossier")
          .where("version_vector -> 'user_email_aliases' @> ?::jsonb", [email].to_json)
          .order(:id).last
        record && ::Dossier.find_by(id: record.record_id)&.user
      end

      def find_or_create_user
        raise Failure, "dossier sans usager" if @snapshot["user_email"].blank?

        @user ||= Accounts.find_or_create_user!(@snapshot["user_email"])
      end
    end
  end
end
