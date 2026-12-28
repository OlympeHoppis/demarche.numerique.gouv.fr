# frozen_string_literal: true

# Chaque colonne de Démarches Numériques est soit recopiée sur l'autre instance, soit laissée de côté pour une raison écrite
# ici. Une colonne ajoutée par une mise à jour de DN fait échouer ce test : décider alors si elle doit être recopiée.
describe "Couverture des colonnes de Démarches Numériques" do
  local = "identifiant ou lien propre à chaque instance"
  computed = "calculée par chaque instance"
  secret = "secret ou réglage technique de l'instance"
  apart = "recopiée à part, sous une autre forme"
  undecided = "pas recopiée, à examiner"

  ignored = {
    "procedures" => {
      local => %w[id canonical_procedure_id parent_procedure_id replaced_by_procedure_id draft_revision_id published_revision_id
                  admin_default_procedure_presentation_id admin_default_procedure_presentation_active cloned_from_library],
      computed => %w[created_at updated_at published_at closed_at unpublished_at dossiers_count_computed_at estimated_dossiers_count
                     lien_dpo_error lien_notice_error routing_alert],
      secret => %w[api_entreprise_token api_entreprise_token_expiration_notice_sent_at api_entreprise_token_rejected_at api_particulier_token
                   web_hook_url legacy_export_order],
      apart => %w[aasm_state service_id zone_id defaut_groupe_instructeur_id],
      "gérée par le super-administrateur de chaque instance" => %w[hidden_at hidden_at_as_template template whitelisted_at
                                                                   duree_conservation_etendue_par_ds robots_indexable],
      undecided => %w[ask_birthday closing_details closing_reason],
    },
    "dossiers" => {
      local => %w[id revision_id submitted_revision_id parent_dossier_id batch_operation_id dossier_transfer_id prefill_token],
      computed => %w[created_at updated_at search_terms_tsvector all_search_terms_tsvector api_entreprise_job_exceptions groupe_instructeur_updated_at
                     last_avis_updated_at last_avis_piece_jointe_updated_at last_champ_instructeur_updated_at],
      apart => %w[user_id groupe_instructeur_id],
      "échéance suivie par chaque instance (voir Expiration)" => %w[hidden_by_expired_at brouillon_close_to_expiration_notice_sent_at termine_close_to_expiration_notice_sent_at],
      "contexte du dépôt sur l'instance d'arrivée" => %w[prefilled for_procedure_preview france_connect_plus_sub submitted_with_france_connect
                                                         submitted_with_pro_connect deleted_user_email_never_send],
      undecided => %w[accuse_lecture_agreement_at forced_groupe_instructeur],
    },
    "types_de_champ" => {
      local => %w[id procedure_id],
      computed => %w[created_at updated_at],
      apart => %w[stable_id options condition referentiel_id],
    },
    "champs" => {
      local => %w[id dossier_id],
      computed => %w[created_at updated_at rebased_at fetch_external_data_exceptions],
      apart => %w[etablissement_id],
      "modifications en cours ou historique : seul le flux principal est recopié" => %w[stream source_stream checkpoint discarded_at],
      undecided => %w[prefilled_original_value],
    },
    "individuals" => { local => %w[id dossier_id], computed => %w[created_at updated_at], undecided => %w[email_verified_at] },
    "commentaires" => { local => %w[id dossier_id], apart => %w[email instructeur_id expert_id] },
    "avis" => { local => %w[id dossier_id], apart => %w[claimant_id claimant_type experts_procedure_id] },
    "traitements" => { local => %w[id dossier_id revision_id] },
    "invites" => { local => %w[id dossier_id user_id], computed => %w[updated_at] },
  }

  synced = {
    "procedures" => DsFederation::ProcedureSnapshot::SYNCED_ATTRIBUTES,
    "dossiers" => DsFederation::DossierSnapshot::DOSSIER_ATTRIBUTES,
    "types_de_champ" => DsFederation::ProcedureSnapshot::TYPE_DE_CHAMP_ATTRIBUTES,
    "champs" => DsFederation::DossierSnapshot::CHAMP_COLUMNS + DsFederation::DossierSnapshot::CHAMP_JSON_COLUMNS,
    "individuals" => DsFederation::DossierSnapshot::INDIVIDUAL_ATTRIBUTES,
    "commentaires" => DsFederation::DossierSnapshot::COMMENTAIRE_COLUMNS,
    "avis" => DsFederation::DossierSnapshot::AVIS_COLUMNS,
    "traitements" => DsFederation::DossierSnapshot::TRAITEMENT_COLUMNS,
    "invites" => DsFederation::Invites::COLUMNS,
  }

  synced.each do |table, copied|
    it "#{table} : chaque colonne est recopiée ou écartée pour une raison connue" do
      # Le schéma plutôt que la classe : ActiveRecord cache les colonnes déclarées ignorées.
      columns = ActiveRecord::Base.connection.columns(table).map(&:name)
      left_out = ignored.fetch(table).values.flatten

      expect(columns - copied - left_out).to eq([]), "colonnes nouvelles à classer : #{(columns - copied - left_out).join(', ')}"
      expect(left_out - columns).to eq([]), "colonnes disparues de DN : #{(left_out - columns).join(', ')}"
      expect(copied & left_out).to eq([])
    end
  end
end
