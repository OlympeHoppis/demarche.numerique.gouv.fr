# frozen_string_literal: true

module DsFederation
  module Hooks
    # Fichiers ajoutés, retirés ou réécrits par DN.
    module Attachments
      # Fichiers ajoutés ou retirés après coup : justificatif, attestation, pièces d'un avis,
      # pièce jointe d'une annotation privée, logo / notice / délibération, images d'attestation.
      def install_attachment_hooks!
        once(ActiveStorage::Attachment, :federation) do
          ActiveStorage::Attachment.after_commit(on: [:create, :destroy]) do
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

      def blob_owner_changed(record_type, record_id, name)
        case record_type
        when "Commentaire"
          Publisher.dossier_changed(::Dossier.find_by(id: ::Commentaire.where(id: record_id).pick(:dossier_id)), "files_updated")
        when DsModels.champ_record_type then champ_files_changed(record_id)
        else attachment_changed(record_type, record_id, name)
        end
      end
    end
  end
end
