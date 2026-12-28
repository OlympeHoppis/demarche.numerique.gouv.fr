# frozen_string_literal: true

module DsFederation
  class DossierImporter
    # Historique des décisions, justificatif, attestation et date d'expiration.
    module Decision
      private

      # Historique des décisions : remplacé par celui de l'instance émettrice, qui contient déjà
      # les décisions reçues de cette instance (les dossiers circulent dans les deux sens).
      def sync_traitements!(dossier)
        return unless defined?(::Traitement) && @snapshot.key?("traitements")

        columns = ::Traitement.column_names
        ::Traitement.where(dossier_id: dossier.id).delete_all
        rows = @snapshot["traitements"].map do |data|
          row = data.slice(*(DossierSnapshot::TRAITEMENT_COLUMNS & columns))
          row["dossier_id"] = dossier.id
          row["revision_id"] = dossier.revision_id if columns.include?("revision_id")
          row
        end
        ::Traitement.insert_all(rows) if rows.any?
      end

      def sync_justificatif!(dossier)
        return unless @snapshot.key?("justificatif")

        Files.replace!(origin: @origin, record_type: dossier.class.polymorphic_name, record_id: dossier.id,
                       files: @snapshot["justificatif"], names: ["justificatif_motivation"])
      end

      # Attestation de décision : le PDF de l'instance qui a décidé (pas de régénération ici).
      def sync_attestation!(dossier)
        return unless @snapshot.key?("attestation") && defined?(::Attestation)

        data = @snapshot["attestation"]
        if data.nil?
          ::Attestation.where(dossier_id: dossier.id).find_each { |a| ActiveStorage::Attachment.where(record_type: "Attestation", record_id: a.id).delete_all }
          ::Attestation.where(dossier_id: dossier.id).delete_all
          return
        end

        attestation = ::Attestation.where(dossier_id: dossier.id).order(:created_at, :id).last
        unless attestation
          id = ::Attestation.insert_all([
            {
              dossier_id: dossier.id, title: data["title"], created_at: data["created_at"] || Time.current,
                                                       updated_at: Time.current,
            },
          ], returning: [:id]).rows.first.first
          attestation = ::Attestation.find(id)
        end
        attestation.update_columns(title: data["title"]) if attestation.has_attribute?(:title) && attestation.title != data["title"]
        Files.replace!(origin: @origin, record_type: "Attestation", record_id: attestation.id, files: data["files"], names: ["pdf"])
      end

      # Date d'expiration calculée localement, comme le fait Démarches Numériques à chaque transition.
      def update_expiration!(dossier)
        return unless ::Dossier.column_names.include?("expired_at") && dossier.respond_to?(:expiration_date)

        dossier.reload
        expired_at = dossier.expiration_date
        dossier.update_column(:expired_at, expired_at)
      rescue StandardError => e
        Rails.logger.warn("[ds_federation] dossier #{dossier.id} : date d'expiration non calculée : #{e.message}")
        fallback = @snapshot.dig("attributes", "expired_at")
        dossier.update_column(:expired_at, fallback) if fallback
      end
    end
  end
end
