# frozen_string_literal: true

module DsFederation
  # Modifications simultanées d'un même dossier sur les deux instances : la version de l'instance
  # d'origine de la démarche l'emporte (règle décidée le 2026-12-10).
  #
  # Chaque image de dossier envoyée porte un identifiant d'état (state_id) et l'identifiant de l'état
  # sur lequel elle a été faite (base_state_id). Chaque instance retient, par dossier, le dernier état
  # connu des deux côtés (shared_records.version_vector["state"]).
  #
  # - La réplique applique toujours les images de l'origine (dans l'ordre des séquences).
  # - L'origine n'applique une image de la réplique que si elle a été faite sur son état courant.
  #   Sinon l'origine a changé entre-temps : son image est déjà en route vers la réplique, qui s'alignera.
  #   Seuls les nouveaux messages, avis et invités de l'image écartée sont gardés.
  # Images sans state_id (instance en 0.6.0 ou avant) : appliquées comme avant.
  #
  # Exception (décidée le 2026-12-28) : une décision rendue sur la réplique est gardée quand l'origine n'a changé
  # entre-temps que des éléments secondaires : étiquettes, annotations privées, archivage. L'usager a pu en être prévenu.
  # - L'origine retient les états dont sa version ne diffère que par ces éléments (version_vector["compatible"]) et les
  #   joint à ses images (compatible_state_ids). Une décision faite sur l'un d'eux est appliquée, en gardant les
  #   éléments secondaires de l'origine, puis le résultat est renvoyé à la réplique.
  # - La réplique qui reçoit entre-temps l'image de l'origine n'en prend, elle aussi, que les éléments secondaires :
  #   sa décision et son attestation restent en place jusqu'à ce que l'origine les ait reçues.
  module Conflicts
    SECONDARY_ATTRIBUTES = %w[archived archived_at archived_by last_champ_private_updated_at].freeze
    # Éléments de l'image hors comparaison : secondaires, calculés localement ou propres à l'envoi.
    NOT_COMPARED = %w[labels user_previous_email state_id base_state_id compatible_state_ids].freeze
    DECISIONS = %w[accepte refuse sans_suite].freeze
    MAX_COMPATIBLE = 50
    MAX_LOG = 5

    module_function

    # Champs ajoutés à l'image envoyée ; l'état retenu devient celui envoyé.
    def sent!(record, digest, snapshot)
      vector = record.version_vector.to_h
      previous = vector["state"]
      state = Ulid.generate
      changes = { "sent_digest" => digest, "state" => state, "fingerprint" => Fingerprint.of(snapshot) }

      if record.shared_procedure.origin_here?
        core = core_digest(snapshot)
        compatible = previous && vector["core"] == core ? (Array(vector["compatible"]) + [previous]).uniq.last(MAX_COMPATIBLE) : []
        changes["core"] = core
        changes["compatible"] = compatible
      elsif !vector.key?("local_base")
        # Dernier état commun, avant les modifications faites ici et pas encore reprises par l'origine.
        changes["local_base"] = previous
      end

      record.update_columns(version_vector: vector.except("recover").merge(changes), updated_at: Time.current)
      { "state_id" => state, "base_state_id" => previous, "compatible_state_ids" => compatible.presence }.compact.reverse_merge("base_state_id" => nil)
    end

    # Vrai si l'image reçue doit être écartée (seule l'instance d'origine écarte).
    def stale?(shared_procedure, record, snapshot)
      return false unless shared_procedure.origin_here? && snapshot.key?("state_id")
      return false if Restoration.recovering?(record)

      current = record.version_vector.to_h["state"]
      !current.nil? && snapshot["base_state_id"] != current
    end

    # Origine : image périmée, mais qui porte une décision que seuls des changements secondaires ont croisée.
    def keep_partner_decision?(record, dossier, snapshot)
      decision?(snapshot, dossier) && compatible?(record, snapshot)
    end

    # Réplique : l'image de l'origine, faite avant qu'elle connaisse la décision prise ici, ne change que du secondaire.
    def keep_local_decision?(shared_procedure, record, dossier, snapshot)
      return false if shared_procedure.origin_here?

      base = record.version_vector.to_h["local_base"]
      base.present? && Array(snapshot["compatible_state_ids"]).include?(base) &&
        DECISIONS.include?(dossier.state.to_s) && snapshot.dig("attributes", "state") != dossier.state.to_s
    end

    # Image appliquée : son état devient l'état connu des deux côtés, et la prochaine
    # modification locale sera envoyée (empreinte oubliée).
    def applied!(record, snapshot, dossier)
      vector = record.version_vector.to_h.except("sent_digest", "local_base", "compatible", "core")
      vector["state"] = snapshot["state_id"] if snapshot["state_id"]
      local = DossierSnapshot.build(dossier.reload, record.shared_id, shared_procedure: record.shared_procedure)
      vector["fingerprint"] = Fingerprint.of(local)
      vector["core"] = core_digest(local) if record.shared_procedure.origin_here?
      record.update_columns(version_vector: vector, updated_at: Time.current)
    end

    # Image écartée : comptée, avec les parties du dossier qui différaient de la version gardée (jamais leur contenu), pour
    # la page « Partage ». Si elle était compatible, une décision prise ensuite sur elle l'est aussi.
    def discarded!(record, snapshot, dossier)
      vector = record.version_vector.to_h
      at = Time.current.utc.iso8601
      log = Array(vector["conflict_log"]) + [{ "at" => at, "parts" => differing_parts(record, snapshot, dossier) }]
      changes = { "conflicts" => vector["conflicts"].to_i + 1, "last_conflict_at" => at, "conflict_log" => log.last(MAX_LOG) }
      if compatible?(record, snapshot)
        changes["compatible"] = (Array(vector["compatible"]) + [snapshot["state_id"]]).uniq.last(MAX_COMPATIBLE)
      end
      record.update_columns(version_vector: vector.merge(changes))
    end

    # Image sautée parce qu'une image plus récente du même dossier est déjà arrivée : celle-ci s'appuie sur son état.
    def superseded!(shared_procedure, snapshot)
      record = SharedRecord.lookup(shared_procedure, snapshot["shared_id"], "Dossier")
      return if record.nil? || snapshot["state_id"].nil?
      return discarded!(record, snapshot, record.record) if stale?(shared_procedure, record, snapshot)

      vector = record.version_vector.to_h.except("compatible", "core")
      record.update_columns(version_vector: vector.merge("state" => snapshot["state_id"]))
    end

    # Clés de Fingerprint.content, le formulaire et les annotations privées étant distingués.
    def differing_parts(record, snapshot, dossier)
      return [] if dossier.nil?

      mine = DossierSnapshot.build(dossier.reload, record.shared_id, shared_procedure: record.shared_procedure)
      kept, discarded = [mine, snapshot].map do |data|
        data = JSON.parse(data.to_json)
        annotations, form = Array(data["champs"]).partition { private_champ?(_1) }
        Fingerprint.content(data).to_h.stringify_keys.merge("champs" => Fingerprint.champs(form), "annotations" => Fingerprint.champs(annotations))
      end
      (kept.keys | discarded.keys).reject { kept[_1] == discarded[_1] }
    end

    # Dossiers d'une démarche dont une modification a été écartée, du plus récent au plus ancien.
    def recent(shared_procedure, limit)
      SharedRecord.where(shared_procedure:, record_type: "Dossier").where("version_vector ->> 'last_conflict_at' IS NOT NULL")
        .order(Arel.sql("version_vector ->> 'last_conflict_at' DESC")).limit(limit)
    end

    def decision?(snapshot, dossier)
      state = snapshot.dig("attributes", "state")
      DECISIONS.include?(state) && state != dossier.state.to_s
    end

    def compatible?(record, snapshot)
      snapshot["base_state_id"].present? && Array(record.version_vector.to_h["compatible"]).include?(snapshot["base_state_id"])
    end

    # Empreinte de l'image sans ses éléments secondaires.
    def core_digest(snapshot)
      data = JSON.parse(snapshot.to_json).except(*NOT_COMPARED)
      data["attributes"] = data["attributes"].to_h.except(*SECONDARY_ATTRIBUTES, "expired_at")
      data["champs"] = Array(data["champs"]).reject { private_champ?(_1) }
      JsonbValue.digest(data)
    end

    # Valeur brute de la colonne : booléen, ou « t » / « f » lu tel qu'en base.
    def private_champ?(data)
      ActiveModel::Type::Boolean.new.cast(data["private"]) == true
    end
  end
end
