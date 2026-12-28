# frozen_string_literal: true

module DsFederation
  class DossierImporter
    # Avis d'experts.
    module Reviews
      private

      # Avis d'experts : ajout ou mise à jour par identifiant partagé, sans e-mail.
      # L'expert est rattaché à la démarche ici s'il ne l'était pas (compte créé au besoin, sans mot de passe utilisable).
      def sync_avis!(dossier, only_new: false)
        return unless @snapshot.key?("avis") && defined?(::Avis)

        columns = ::Avis.column_names
        @snapshot["avis"].each do |data|
          row = data.slice(*(DossierSnapshot::AVIS_COLUMNS & columns))
          record = SharedRecord.lookup(@shared_procedure, data["shared_id"], "Avis")
          if record
            next if only_new

            ::Avis.where(id: record.record_id, dossier_id: dossier.id).update_all(row.except("created_at"))
            avis_id = record.record_id
          else
            row["dossier_id"] = dossier.id
            row["experts_procedure_id"] = experts_procedure_for(data["expert_email"]).id
            row.merge!(avis_claimant(data))
            row["created_at"] ||= Time.current
            row["updated_at"] ||= row["created_at"]
            avis_id = ::Avis.insert_all([row], returning: [:id]).rows.first.first
            SharedRecord.create!(shared_procedure: @shared_procedure, shared_id: data["shared_id"], record_type: "Avis", record_id: avis_id)
          end
          Files.replace!(origin: @origin, record_type: "Avis", record_id: avis_id, files: data["files"], names: DossierSnapshot::AVIS_FILES)
        end
      end

      def experts_procedure_for(email)
        expert = Accounts.find_or_create_expert!(email)
        ::ExpertsProcedure.find_or_create_by!(expert_id: expert.id, procedure_id: @shared_procedure.procedure_id)
      end

      def avis_claimant(data)
        email = data["claimant_email"].to_s.strip.downcase
        claimant =
          if data["claimant_type"] == "Expert"
            Accounts.find_expert(email)
          else
            find_or_create_instructeur(email)
          end
        claimant ||= find_or_create_instructeur(email) # repli : l'avis doit avoir un demandeur
        raise Failure, "demandeur de l'avis #{email} introuvable" if claimant.nil?

        { "claimant_id" => claimant.id, "claimant_type" => claimant.class.polymorphic_name }
      end
    end
  end
end
