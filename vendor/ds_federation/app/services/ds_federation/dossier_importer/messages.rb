# frozen_string_literal: true

module DsFederation
  class DossierImporter
    # Messagerie, demandes de correction et attentes de réponse.
    module Messages
      private

      # Messagerie : ajout des messages inconnus, mise à jour des messages connus (suppression
      # logique par exemple). Insertion directe : aucun e-mail n'est renvoyé par cette instance.
      def sync_commentaires!(dossier, only_new: false)
        return unless defined?(::Commentaire) && @snapshot.key?("commentaires")

        columns = ::Commentaire.column_names
        @snapshot["commentaires"].each do |data|
          row = data.slice(*(DossierSnapshot::COMMENTAIRE_COLUMNS & columns))
          row["body"] = row["body"].to_s if columns.include?("body")
          record = SharedRecord.lookup(@shared_procedure, data["shared_id"], "Commentaire")

          if record
            ::Commentaire.where(id: record.record_id, dossier_id: dossier.id).update_all(row.except("created_at", "seen_by_recipient_at")) unless only_new
            next
          end

          row["dossier_id"] = dossier.id
          row.merge!(commentaire_author(data, columns))
          row["created_at"] ||= Time.current
          row["updated_at"] ||= row["created_at"]
          id = ::Commentaire.insert_all([row], returning: [:id]).rows.first.first
          SharedRecord.create!(shared_procedure: @shared_procedure, shared_id: data["shared_id"], record_type: "Commentaire", record_id: id)
          attach_to!("Commentaire", id, data["attachments"] || [], {})
        end
      end

      # Auteur du message : l'instructeur est rapproché par e-mail et créé s'il n'existe pas ici,
      # sans quoi son message apparaîtrait comme écrit par l'usager.
      def commentaire_author(data, columns)
        email = data["email"].to_s.strip
        attributes = { "email" => email }
        case data["author_kind"]
        when "instructeur"
          instructeur = find_or_create_instructeur(email)
          attributes["instructeur_id"] = instructeur&.id if columns.include?("instructeur_id")
        when "expert"
          expert = Accounts.find_expert(email)
          attributes["expert_id"] = expert&.id if expert && columns.include?("expert_id")
        end
        attributes
      end

      def find_or_create_instructeur(email)
        Accounts.find_or_create_instructeur(email)
      end

      # Demandes de correction / attentes de réponse : retrouvées par le message qui les porte.
      def sync_by_commentaire!(class_name, key, columns, dossier)
        klass = class_name.safe_constantize
        return unless klass && @snapshot.key?(key)

        columns &= klass.column_names
        @snapshot[key].each do |data|
          commentaire_id = SharedRecord.lookup(@shared_procedure, data["commentaire_shared_id"], "Commentaire")&.record_id
          next if commentaire_id.nil?

          values = data.slice(*columns)
          if (existing = klass.find_by(dossier_id: dossier.id, commentaire_id: commentaire_id))
            existing.update_columns(values.except("created_at"))
          else
            klass.insert_all([
              values.merge("dossier_id" => dossier.id, "commentaire_id" => commentaire_id,
                                                         "created_at" => values["created_at"] || Time.current, "updated_at" => Time.current),
            ])
          end
        end
      end
    end
  end
end
