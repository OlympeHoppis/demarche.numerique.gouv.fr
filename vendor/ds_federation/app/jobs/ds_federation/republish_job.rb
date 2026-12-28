# frozen_string_literal: true

module DsFederation
  # Refait un envoi dont l'image n'avait pas pu être construite (voir FailedPublication).
  class RepublishJob < ::ActiveJob::Base
    queue_as { DsFederation.config.queue_name }

    def perform(failed_publication_id)
      FailedPublication.find_by(id: failed_publication_id)&.retry!
    end
  end
end
