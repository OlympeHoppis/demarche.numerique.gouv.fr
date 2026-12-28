# frozen_string_literal: true

module DsFederation
  # Image complète d'une démarche, envoyée à l'instance partenaire.
  # Une image entière plutôt qu'un différentiel : l'appliquer deux fois donne le même résultat.
  module ProcedureSnapshot
    FORMAT_VERSION = 1

    # Attributs recopiés tels quels. Ceux qui n'existent pas dans la version
    # installée de Démarches Numériques sont ignorés.
    SYNCED_ATTRIBUTES = %w[
      libelle description description_target_audience description_pj organisation
      lien_site_web lien_notice lien_dpo cadre_juridique juridique_required
      for_individual euro_flag opendata no_gender
      duree_conservation_dossiers_dans_ds max_duree_conservation_dossiers_dans_ds
      allow_expert_review allow_expert_messaging experts_require_administrateur_invitation
      instructeurs_self_management_enabled routing_enabled declarative_with_state
      estimated_duration_visible piece_justificative_multiple accuse_lecture
      for_tiers_enabled hide_instructeurs_email monavis_embed
      auto_archive_on closing_notification_brouillon closing_notification_en_cours
      estimated_processing_duration_visible instructeurs_can_edit_dossiers
      sva_svr chorus rdv_enabled combined_declarative_email self_management_restricted_to_email_domain
      pro_connect_restriction pro_connect_for_moral_procedure france_connect_plus_required
    ].freeze

    # nature (0.17.0) : titre d'identité, RIB… Elle commande le filigrane, la suppression automatique et les formats.
    TYPE_DE_CHAMP_ATTRIBUTES = %w[type_champ libelle description mandatory private nature].freeze

    # Modèles d'e-mails (anciennes tables par type, et table unique des versions récentes).
    MAIL_TABLES = %w[initiated_mails received_mails closed_mails refused_mails without_continuation_mails re_instructed_mails email_templates].freeze
    PROCEDURE_FILES = %w[logo notice deliberation].freeze
    TYPE_DE_CHAMP_FILES = %w[piece_justificative_template notice_explicative].freeze
    ATTESTATION_FILES = %w[logo signature].freeze

    SERVICE_ATTRIBUTES = %w[nom organisme type_organisme email telephone horaires adresse siret].freeze

    module_function

    def build(procedure)
      revision = procedure.published_revision || procedure.draft_revision
      shared = SharedProcedure.find_by(procedure_id: procedure.id)
      {
        format_version: FORMAT_VERSION,
        aasm_state: procedure.aasm_state.to_s,
        path: procedure.path,
        attributes: synced_attributes(procedure),
        administrateurs: procedure.administrateurs.map { _1.user.email },
        service: procedure.service&.attributes&.slice(*SERVICE_ATTRIBUTES),
        groupe_instructeurs: procedure.groupe_instructeurs.map do |groupe|
          {
            # Identifiant partagé : un groupe renommé est retrouvé sur l'autre instance (sinon : par libellé).
            shared_id: shared&.origin_here? ? SharedRecord.for!(groupe, "sg", shared).shared_id : nil,
            label: groupe.label,
            closed: groupe.closed,
            defaut: groupe.id == procedure.defaut_groupe_instructeur_id,
            routing_rule: raw_json(groupe, "routing_rule"),
            contact_information: ProcedureExtras.contact_information(groupe),
          }
        end,
        form: form(revision),
        labels: labels(procedure),
        mail_templates: MAIL_TABLES.to_h { [_1, TableCopy.rows(_1, procedure.id).map { |r| TableCopy.export(r) }] }
                                   .select { |table, _| TableCopy.table?(table) },
        attestation_templates: TableCopy.rows("attestation_templates", procedure.id).map do |row|
          TableCopy.export(row).merge("_files" => Files.describe("AttestationTemplate", row["id"], names: ATTESTATION_FILES))
        end,
        files: Files.describe(procedure.class.polymorphic_name, procedure.id, names: PROCEDURE_FILES),
        extras: ProcedureExtras.build(procedure, revision),
      }
    end

    def labels(procedure)
      return [] unless defined?(::Label) && procedure.respond_to?(:labels)

      ::Label.where(procedure_id: procedure.id).order(:position, :id).map { _1.attributes.slice("name", "color", "position") }
    end

    def synced_attributes(procedure)
      procedure.attributes.slice(*(SYNCED_ATTRIBUTES & procedure.class.column_names))
    end

    # Les champs dans l'ordre du document, avec le stable_id de leur bloc répétable éventuel.
    # Les stable_id sont conservés à l'identique : conditions et règles de routage y font référence.
    def form(revision)
      {
        ineligibilite_enabled: revision.try(:ineligibilite_enabled),
        ineligibilite_message: revision.try(:ineligibilite_message),
        ineligibilite_rules: raw_json(revision, "ineligibilite_rules"),
        types_de_champ: revision.type_de_champs.map do |tdc|
          tdc.attributes.slice(*TYPE_DE_CHAMP_ATTRIBUTES).merge(
            "stable_id" => tdc.stable_id,
            "parent_stable_id" => tdc.enclosing_repetition&.stable_id,
            "options" => export_options(tdc),
            "condition" => raw_json(tdc, "condition"),
            "files" => Files.describe("TypeDeChamp", tdc.id, names: TYPE_DE_CHAMP_FILES)
          )
        end,
      }
    end

    # Les numéros de démarche d'un champ « lien vers un dossier » sont propres à l'instance.
    def export_options(tdc)
      options = raw_json(tdc, "options")
      DossierLinks.dossier_link?(tdc.attributes) ? DossierLinks.export_options(options) : options
    end

    # Valeur JSON telle qu'en base, sans passer par les sérialiseurs de l'application.
    def raw_json(record, column)
      JsonbValue.raw(record, column)
    end
  end
end
