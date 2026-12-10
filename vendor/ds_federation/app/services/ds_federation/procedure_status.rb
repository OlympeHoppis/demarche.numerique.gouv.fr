# frozen_string_literal: true

module DsFederation
  # État de publication d'une démarche partagée : clôture, dépublication et réouverture
  # faites sur l'une des instances sont reproduites sur l'autre, par les transitions de
  # Démarches Numériques (close!, unpublish!, publish_or_reopen!). Les e-mails de clôture
  # aux usagers restent à l'initiative de l'administrateur, sur une seule instance.
  module ProcedureStatus
    CLOSED_STATES = %w[close depubliee].freeze
    EVENTS = %w[procedure.closed procedure.unpublished procedure.reopened].freeze

    module_function

    def event_for(from, to)
      case to
      when "close" then "procedure.closed"
      when "depubliee" then "procedure.unpublished"
      when "publiee" then ("procedure.reopened" if CLOSED_STATES.include?(from))
      end
    end

    def payload(procedure)
      replaced_by = procedure.try(:replaced_by_procedure_id) && SharedProcedure.find_by(procedure_id: procedure.replaced_by_procedure_id)
      {
        aasm_state: procedure.aasm_state.to_s,
        closing_reason: procedure.try(:closing_reason),
        closing_details: procedure.try(:closing_details),
        replaced_by_shared_id: replaced_by&.shared_id,
      }
    end

    def apply!(procedure, event_type, payload)
      payload = payload.to_h.stringify_keys
      case event_type
      when "procedure.closed" then close!(procedure, payload)
      when "procedure.unpublished" then procedure.unpublish! if procedure.may_unpublish?
      when "procedure.reopened" then reopen!(procedure)
      end
    end

    def close!(procedure, payload)
      return unless procedure.may_close?

      attributes = {}
      if procedure.has_attribute?(:closing_reason)
        replaced_by = payload["replaced_by_shared_id"].presence && SharedProcedure.find_by(shared_id: payload["replaced_by_shared_id"])&.procedure
        reason = payload["closing_reason"]
        # Démarche de remplacement inconnue ici : motif « autre », avec les précisions reçues.
        reason = "other" if reason == "internal_procedure" && replaced_by.nil?
        attributes[:closing_reason] = reason
        attributes[:closing_details] = payload["closing_details"] if procedure.has_attribute?(:closing_details)
        attributes[:replaced_by_procedure_id] = replaced_by&.id if procedure.has_attribute?(:replaced_by_procedure_id)
      end
      procedure.assign_attributes(attributes.compact_blank.merge(attributes.slice(:replaced_by_procedure_id)))
      procedure.close!
    end

    def reopen!(procedure)
      return unless CLOSED_STATES.include?(procedure.aasm_state.to_s)

      administrateur = procedure.administrateurs.first or raise Applier::Rejected, "démarche sans administrateur"
      procedure.publish_or_reopen!(administrateur, procedure.path)
    end
  end
end
