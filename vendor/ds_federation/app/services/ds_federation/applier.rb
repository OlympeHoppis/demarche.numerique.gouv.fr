# frozen_string_literal: true

module DsFederation
  # Applique un événement reçu aux objets locaux.
  module Applier
    class Rejected < Error; end

    PROCEDURE_EVENTS = %w[procedure.updated procedure.published procedure.revision_published].freeze

    module_function

    def apply!(inbox_event)
      body = inbox_event.body
      type = inbox_event.event_type

      case type
      when *PROCEDURE_EVENTS
        procedure = inbox_event.shared_procedure.procedure or raise Rejected, "démarche locale introuvable"
        ProcedureImporter.update!(procedure, body.dig("payload", "snapshot") || raise(Rejected, "image de démarche absente"),
                                  origin: inbox_event.origin_instance)
      when *ProcedureStatus::EVENTS
        procedure = inbox_event.shared_procedure.procedure or raise Rejected, "démarche locale introuvable"
        ProcedureStatus.apply!(procedure, type, body["payload"])
      when /\Adossier\./
        snapshot = body.dig("payload", "snapshot") || raise(Rejected, "image de dossier absente")
        DossierImporter.apply!(shared_procedure: inbox_event.shared_procedure, origin: inbox_event.origin_instance, snapshot: snapshot)
      when "sync.report" then Reconciliation.compare!(inbox_event.shared_procedure, body)
      when "sync.request" then Reconciliation.answer!(inbox_event.shared_procedure, body["payload"].to_h)
      when "sync.skipped"
        # événement écarté à la main sur l'autre instance : seul son numéro compte
      when /\Atest\./
        # événements de test du socle : rien à appliquer
      else
        raise Rejected, "type d'événement non pris en charge par la version #{VERSION} : #{type}"
      end
    end
  end
end
