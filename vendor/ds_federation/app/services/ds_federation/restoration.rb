# frozen_string_literal: true

module DsFederation
  # Cette instance a été restaurée depuis une sauvegarde, et pas l'autre (0.20.1).
  #
  # Elle reprend alors des numéros d'envoi déjà utilisés avant la panne. L'autre instance le voit (Receiver) et répond 409
  # avec le numéro qui suit le dernier reçu : les envois en attente sont renumérotés à partir de là.
  #
  # Reste le contenu. L'autre instance a gardé ce que celle-ci a perdu :
  # - réplique restaurée : la comparaison nocturne suffit, la version de l'origine l'emporte ;
  # - origine restaurée : sa version, plus ancienne, écraserait celle de la réplique. Ses dossiers sont donc marqués « à
  #   reprendre » (version_vector["recover"]) : elle ne les annonce plus, et accepte ou redemande l'image de la réplique.
  #   La marque tombe quand les deux versions sont égales, ou quand le dossier est modifié ici : l'origine l'emporte alors.
  module Restoration
    # Au-delà, la marque n'a plus d'effet : dossier que la réplique n'a plus, par exemple.
    WINDOW = 7.days
    # Envois fabriqués par la comparaison à partir des données restaurées : ils feraient reculer la réplique.
    COMPARISON_EVENTS = %w[sync.report dossier.resync].freeze

    module_function

    # Donne aux envois à partir du numéro `from` les numéros qui commencent à `expected`.
    def renumber!(shared, from:, expected:)
      shared.with_lock do
        offset = expected - from
        # Du plus grand au plus petit : le numéro visé vient toujours d'être libéré.
        shared.outbox_events.where(sequence: from..).order(sequence: :desc).each do |event|
          sequence = event.sequence + offset
          event.update_columns(sequence:, body: event.body.merge("sequence" => sequence))
        end
        shared.update_columns(last_sequence: shared.last_sequence + offset)
        recover_from_replica!(shared) if shared.origin_here?
      end
      Publisher.report(Error.new("numéros d'envoi déjà utilisés"),
                       "#{shared.shared_id} : cette instance semble avoir été restaurée depuis une sauvegarde, " \
                       "envois renumérotés à partir de #{expected}")
    end

    def recover_from_replica!(shared)
      pending = shared.outbox_events.where(status: "pending").select(:id, :event_type, "body #>> '{subject,shared_id}' AS subject_id").to_a
      comparison, changes = pending.partition { COMPARISON_EVENTS.include?(_1.event_type) }
      changed = changes.map(&:subject_id).uniq
      skip!(comparison.reject { changed.include?(_1.subject_id) && _1.event_type == "dossier.resync" })

      SharedRecord.where(shared_procedure_id: shared.id, record_type: "Dossier").where.not(shared_id: changed)
        .update_all([
          "version_vector = (COALESCE(version_vector, '{}'::jsonb) - 'gap') || jsonb_build_object('recover', ?::text)", Time.current.utc.iso8601,
        ])

      # Le paramétrage de la démarche est géré ici : la réplique revient à celui de la sauvegarde.
      Publisher.procedure_changed(shared.procedure, "procedure.updated", dedupe: false)
    end

    # Le numéro est gardé, le contenu ne part pas.
    def skip!(events)
      OutboxEvent.where(id: events.map(&:id)).update_all(
        "event_type = 'sync.skipped', body = body || '{\"type\": \"sync.skipped\", \"payload\": {}}'::jsonb"
      )
    end

    def recovering?(record)
      since = record&.version_vector.to_h["recover"]
      since.present? && since >= WINDOW.ago.utc.iso8601
    end

    def recovered!(record)
      vector = record.version_vector.to_h
      record.update_columns(version_vector: vector.except("recover")) if vector.key?("recover")
    end

    # Dossiers encore à reprendre (voir Supervision).
    def records
      SharedRecord.where(record_type: "Dossier").where("version_vector ->> 'recover' >= ?", WINDOW.ago.utc.iso8601)
    end
  end
end
