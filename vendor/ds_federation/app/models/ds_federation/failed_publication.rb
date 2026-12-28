# frozen_string_literal: true

module DsFederation
  # Dossier ou démarche dont l'image n'a pas pu être construite : gardé jusqu'à ce que l'envoi réussisse
  # (nouvel essai peu après, puis à chaque passage de la tâche horaire).
  class FailedPublication < ApplicationRecord
    RETRY_DELAY = 1.minute

    belongs_to :shared_procedure

    # Appelé depuis un « rescue » : ne lève jamais d'erreur.
    def self.note!(shared_procedure, record_type, record_id, event_type, error, user_previous_email: nil)
      transaction(requires_new: true) do
        failure = find_or_initialize_by(record_type:, record_id:)
        failure.attempts += 1 if failure.persisted?
        failure.update!(shared_procedure:, event_type:, last_error: "#{error.class}: #{error.message}".first(2000),
                        user_previous_email: user_previous_email || failure.user_previous_email)
        # Un seul nouvel essai rapproché ; la tâche horaire prend la suite.
        ActiveRecord.after_all_transactions_commit { RepublishJob.set(wait: RETRY_DELAY).perform_later(failure.id) } if failure.attempts == 1
      end
    rescue StandardError => e
      Rails.logger.error("[ds_federation] #{record_type} #{record_id} : envoi à refaire non noté : #{e.class} #{e.message}")
    end

    # Renvoie vrai si l'image est partie (ou n'a plus lieu d'être).
    def retry!
      Publisher.publish_again!(self)
      destroy!
      true
    rescue StandardError => e
      update_columns(attempts: attempts + 1, last_error: "#{e.class}: #{e.message}".first(2000), updated_at: Time.current)
      Rails.logger.error("[ds_federation] #{record_type} #{record_id} : nouvel échec de l'envoi : #{e.class} #{e.message}")
      false
    end
  end
end
