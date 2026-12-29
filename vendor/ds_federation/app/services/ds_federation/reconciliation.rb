# frozen_string_literal: true

module DsFederation
  # Comparaison nocturne des dossiers d'une démarche partagée entre les deux instances (0.18.0).
  #
  # 1. Chaque instance cherche les dossiers modifiés ici dont l'envoi n'est jamais parti, et les envoie.
  # 2. Elle envoie ensuite un relevé (« sync.report ») : identifiant partagé et empreinte de chaque dossier, sans aucune
  #    donnée personnelle. Le relevé suit la file habituelle : il est lu après tout ce qui a été envoyé avant lui.
  # 3. L'instance qui le lit demande (« sync.request ») l'image des dossiers qu'elle n'a pas. Pour un dossier différent,
  #    seule la réplique la demande : l'image de l'origine l'emporte, comme pour toute modification simultanée.
  #
  # Un écart qui reste après ce renvoi n'est pas redemandé sans fin : il est compté et signalé (voir Supervision).
  module Reconciliation
    PROTOCOL = Gem::Version.new("1.7")
    BATCH = 200
    # Un dossier envoyé depuis peu a pu ne pas être encore appliqué par l'autre instance quand elle a fait son relevé.
    IN_FLIGHT = 1.hour

    class Unsupported < Error; end

    module_function

    def run!(shared)
      entries = catch_up!(shared)
      return entries.size if entries.empty?

      check_partner!(shared.partner_instance)
      entries.each_slice(BATCH) { |slice| record!(shared, "sync.report", { dossiers: slice }) }
      entries.size
    rescue Unsupported, Client::Failure => e
      Rails.logger.warn("[ds_federation] #{shared.shared_id} : comparaison non envoyée : #{e.message}")
      nil
    end

    # Demande à l'instance partenaire une image fraîche de dossiers, ou de la démarche.
    def request!(shared, dossiers: [], procedure: false)
      check_partner!(shared.partner_instance)
      ask!(shared, dossiers:, procedure:)
    end

    # Événements inconnus d'une version plus ancienne : elle les refuserait.
    def check_partner!(partner)
      version = Client.fetch_identity(partner.api_url)["protocol_version"].to_s
      return if Gem::Version.correct?(version) && Gem::Version.new(version) >= PROTOCOL

      raise Unsupported, "#{partner.identifier} est en protocole #{version.presence || 'inconnu'} : mettez sa gem à jour (#{PROTOCOL} au moins)"
    rescue JSON::ParserError
      raise Unsupported, "#{partner.identifier} : réponse illisible"
    end

    # Envoie les changements jamais partis et renvoie le relevé de cette instance.
    def catch_up!(shared)
      dossiers_of(shared).find_each.filter_map do |dossier|
        record = record_of(dossier)
        current = record && Fingerprint.compute(dossier, record.shared_id, shared)
        known = record&.version_vector.to_h["fingerprint"]
        if record && known.nil?
          # Dossier synchronisé avant la 0.18.0 : point de départ.
          merge!(record, "fingerprint" => current)
        elsif known != current || record.nil?
          Rails.logger.warn("[ds_federation] dossier #{dossier.id} : changement jamais envoyé, envoyé maintenant")
          Publisher.dossier_changed(dossier, "updated")
          record = record_of(dossier) or next
          current = Fingerprint.compute(dossier.reload, record.shared_id, shared)
        end
        # Version peut-être plus ancienne que celle de la réplique, qui la prendrait pour la bonne.
        next if Restoration.recovering?(record)

        { shared_id: record.shared_id, fingerprint: current }
      rescue StandardError => e
        Publisher.report(e, "dossier #{dossier.id} : comparaison impossible")
        nil
      end
    end

    # Relevé reçu de l'instance partenaire (appelé pendant l'application d'un événement).
    def compare!(shared, body)
      reported_at = Time.zone.parse(body["occurred_at"].to_s) || Time.current
      wanted = Array(body.dig("payload", "dossiers")).filter_map do |entry|
        shared_id = entry["shared_id"].to_s
        next unless shared_id.start_with?("sd_")

        shared_id if ask_for?(shared, shared_id, entry["fingerprint"].to_s, reported_at)
      end
      ask!(shared, dossiers: wanted) if wanted.any?
    end

    # Demande reçue de l'instance partenaire : images envoyées une fois la demande enregistrée comme traitée.
    def answer!(shared, payload)
      ids = SharedRecord.where(shared_procedure_id: shared.id, record_type: "Dossier", shared_id: Array(payload["dossiers"]).map(&:to_s).first(BATCH))
        .reject { Restoration.recovering?(_1) }.map(&:record_id)
      ActiveRecord.after_all_transactions_commit do
        Current.set(applying: false) do
          Publisher.procedure_changed(shared.procedure, "procedure.updated", dedupe: false) if payload["procedure"] && shared.origin_here?
          ::Dossier.where(id: ids).find_each { Publisher.dossier_changed(_1, "resync", force: true) }
        end
      end
    end

    def ask_for?(shared, shared_id, remote, reported_at)
      record = SharedRecord.lookup(shared, shared_id, "Dossier")
      return !waiting?(shared, shared_id) if record.nil?

      dossier = record.record
      return false if dossier.nil? # supprimé ici

      local = Fingerprint.compute(dossier, shared_id, shared)
      if local == remote
        Restoration.recovered!(record)
        return clear_gap!(record)
      end
      return false if waiting?(shared, shared_id) || in_flight?(shared, shared_id, reported_at)

      known = record.version_vector.to_h["fingerprint"]
      if known && known != local
        # Modifié ici et pas encore envoyé : l'envoi suit les règles habituelles.
        ActiveRecord.after_all_transactions_commit { Current.set(applying: false) { Publisher.dossier_changed(dossier, "updated") } }
        return false
      end
      recovering = Restoration.recovering?(record)
      ask = note_gap!(record, Digest::SHA256.hexdigest([local, remote].sort.join))
      Restoration.recovered!(record) if recovering && !ask # l'image de la réplique n'a pas suffi : règle habituelle
      ask && (recovering || !shared.origin_here?)
    end

    # Écart déjà visible autrement : une image du dossier attend ou a été refusée ici.
    def waiting?(shared, shared_id)
      shared.inbox_events.where(status: %w[received rejected]).where("event_type LIKE 'dossier.%'")
        .exists?(["body #>> '{payload,snapshot,shared_id}' = ?", shared_id])
    end

    def in_flight?(shared, shared_id, reported_at)
      sent = shared.outbox_events.where("body #>> '{subject,shared_id}' = ?", shared_id)
      sent.where(status: %w[pending failed]).or(sent.where(created_at: (reported_at - IN_FLIGHT)..)).exists?
    end

    # Renvoie vrai si l'écart est nouveau (à redemander), faux s'il a déjà résisté à un renvoi.
    def note_gap!(record, pair)
      gap = record.version_vector.to_h["gap"].to_h
      merge!(record, "gap" => { "pair" => pair, "count" => gap["count"].to_i + 1, "since" => gap["since"] || Time.current.utc.iso8601 })
      gap["pair"] != pair
    end

    def clear_gap!(record)
      vector = record.version_vector.to_h
      record.update_columns(version_vector: vector.except("gap")) if vector.key?("gap")
      false
    end

    def ask!(shared, dossiers: [], procedure: false)
      record!(shared, "sync.request", { dossiers: dossiers.presence, procedure: procedure || nil }.compact)
    end

    def record!(shared, type, payload)
      OutboxEvent.record!(shared_procedure: shared, event_type: type, subject: { kind: "procedure", shared_id: shared.shared_id }, payload:)
    end

    def merge!(record, changes)
      record.with_lock { record.update_columns(version_vector: record.version_vector.to_h.merge(changes)) }
    end

    def record_of(dossier)
      SharedRecord.find_by(record_type: "Dossier", record_id: dossier.id)
    end

    def dossiers_of(shared)
      ::Dossier.where(revision_id: ::ProcedureRevision.where(procedure_id: shared.procedure_id).select(:id)).where.not(state: "brouillon")
    end
  end
end
