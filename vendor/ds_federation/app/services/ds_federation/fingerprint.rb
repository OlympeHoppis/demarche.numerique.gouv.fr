# frozen_string_literal: true

module DsFederation
  # Empreinte d'un dossier comparable d'une instance à l'autre : seulement ce qui doit être identique des deux côtés.
  # Laissés de côté : ce que chaque instance calcule ou nomme à sa façon (expiration, dates techniques, compte de
  # l'usager, identifiants locaux) et les fichiers que les règles d'échange écartent.
  module Fingerprint
    FLAGS = %w[archived hidden_by_administration_at hidden_by_user_at].freeze

    module_function

    def compute(dossier, shared_id, shared_procedure)
      of(DossierSnapshot.build(dossier, shared_id, shared_procedure:))
    end

    # snapshot : image de dossier (DossierSnapshot), fraîche ou relue en base.
    def of(snapshot)
      Digest::SHA256.hexdigest(JSON.generate(content(snapshot)))
    end

    def content(snapshot)
      data = JSON.parse(snapshot.to_json)
      attributes = data["attributes"].to_h
      # Éléments ajoutés à l'image après la 0.18.0 : absents de l'empreinte quand ils sont vides, pour que les dossiers
      # qui n'en ont pas gardent la leur.
      invites = Array(data["invites"]).map { _1["email"].to_s }.sort.presence
      extension = attributes["conservation_extension"].presence
      extension = nil if extension == "PT0S"
      JsonbValue.normalize({
        state: attributes["state"],
        motivation: attributes["motivation"].presence,
        flags: FLAGS.map { attributes[_1].present? },
        groupe: data["groupe_instructeur_label"],
        individual: data["individual"].to_h.slice("nom", "prenom").compact_blank,
        champs: champs(data["champs"]),
        traitements: Array(data["traitements"]).map { _1.slice("state", "motivation").compact_blank }.sort_by(&:to_s),
        commentaires: by_id(data["commentaires"]) { |c| [c["body"].to_s, c["discarded_at"].present?, files(c["attachments"])] },
        avis: by_id(data["avis"]) { |a| [a["answer"].presence, a["question_answer"], a["revoked_at"].present?, files(a["files"])] },
        labels: Array(data["labels"]).sort,
        justificatif: files(data["justificatif"]),
        attestation: files(data["attestation"].to_h["files"]),
        **{ invites:, extension: }.compact,
      })
    end

    # Un champ vide compte comme un champ absent.
    def champs(rows)
      Array(rows).filter_map do |champ|
        # Lien vers un dossier non partagé : il n'est pas recopié, donc pas comparé.
        value = champ.key?("dossier_link_shared_id") ? champ["dossier_link_shared_id"] : (champ["referentiel_items"] || champ["value"].presence)
        attached = files(champ["attachments"])
        next if value.nil? && attached.empty?

        [champ["stable_id"].to_s, champ["row_id"].to_s, value, attached]
      end.sort_by { _1.first(2) }
    end

    def by_id(rows)
      Array(rows).map { [_1["shared_id"].to_s, *yield(_1)] }.sort_by(&:first)
    end

    def files(rows)
      Array(rows).filter_map do |file|
        FilePolicy.check_description!(filename: file["filename"], content_type: file["content_type"], byte_size: file["byte_size"])
        file["checksum"]
      rescue FilePolicy::Refused
        nil
      end.sort
    end
  end
end
