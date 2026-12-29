# frozen_string_literal: true

module DsFederation
  # Enregistre les événements reçus dans l'inbox, dans l'ordre, sans doublon.
  # Les événements sont stockés (statut "received"), puis appliqués par ApplyJob.
  class Receiver
    Result = Struct.new(:statuses, :expected_sequence) do
      def gap? = !expected_sequence.nil?

      def to_h
        { results: statuses, expected_sequence: expected_sequence }.compact
      end
    end

    def initialize(shared_procedure:, origin:)
      @shared_procedure = shared_procedure
      @origin = origin
    end

    def receive(events)
      statuses = []
      expected = nil

      InboxEvent.transaction do
        # Verrou pour sérialiser deux livraisons concurrentes de la même instance.
        @shared_procedure.lock!
        last = @shared_procedure.last_received_sequence(@origin)
        known = InboxEvent.where(origin_instance: @origin, event_id: events.map { _1["event_id"].to_s }).pluck(:event_id).to_set

        events.sort_by { |e| e["sequence"].to_i }.each do |event|
          event_id = event["event_id"].to_s
          sequence = event["sequence"].to_i

          if (error = invalid(event))
            statuses << { event_id: event_id, status: "rejected", reason: error }
            next
          end

          # Numéro déjà utilisé par un autre événement : l'émetteur a été restauré depuis une sauvegarde. Rien n'est
          # accepté, il renumérote ses envois à partir du numéro attendu (voir Restoration).
          if !known.include?(event_id) && sequence <= last && reused?(event, sequence, last)
            expected = last + 1
            break
          end

          # Déjà reçu (y compris un événement ancien purgé depuis : les séquences sont continues).
          if known.include?(event_id) || sequence <= last
            statuses << { event_id: event_id, status: "duplicate" }
            next
          end

          if sequence != last + 1
            expected = last + 1
            break
          end

          InboxEvent.create!(origin_instance: @origin, shared_procedure: @shared_procedure,
            event_id: event_id, sequence: sequence, event_type: event["type"], body: event)
          last = sequence
          statuses << { event_id: event_id, status: "accepted" }
        end
      end

      ApplyJob.perform_later(@shared_procedure.id) if statuses.any? { _1[:status] == "accepted" }
      Result.new(statuses, expected)
    end

    private

    # Événement d'origine purgé : les numéros suivent l'ordre du temps, un numéro ancien ne peut pas porter
    # un événement plus récent que le dernier reçu.
    def reused?(event, sequence, last)
      received = @shared_procedure.inbox_events.where(origin_instance: @origin)
      return true if received.exists?(sequence:) # sous un autre event_id

      occurred_at = Time.zone.parse(event["occurred_at"].to_s)
      latest = Time.zone.parse(received.find_by(sequence: last)&.body.to_h["occurred_at"].to_s)
      occurred_at.present? && latest.present? && occurred_at > latest
    end

    def invalid(event)
      return "événement mal formé" unless event.is_a?(Hash)
      return "event_id manquant" if event["event_id"].blank?
      return "type manquant" if event["type"].blank?
      return "sequence invalide" unless event["sequence"].to_i.positive?
      return "origin_instance différente de l'émetteur" if event["origin_instance"] != @origin.identifier
      return "shared_procedure_id différent" if event["shared_procedure_id"] != @shared_procedure.shared_id
      if event["protocol_version"].to_s.split(".").first != PROTOCOL_VERSION.split(".").first
        return "version de protocole incompatible"
      end
      nil
    end
  end
end
