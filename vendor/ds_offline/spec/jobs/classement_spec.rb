# frozen_string_literal: true

# Chaque tâche planifiée et chaque type de champ de DN est classé : utilisable sans Internet, ou non.
# Quand une version de DN en ajoute, ces tests échouent. Il faut alors regarder ce que fait la nouveauté, puis
# l'ajouter à DsOffline::Configuration (elle appelle Internet) ou aux listes ci-dessous (elle peut rester).
describe "Classement hors ligne des nouveautés de DN" do
  # Travail local : base de données, stockage de fichiers, courriels par le relais interne.
  taches_locales = %w[
    AdministrateurActivateBeforeExpirationJob AutoArchiveProcedureJob DiscardedBrouillonDossiersDeletionJob
    DiscardedEnConstructionDossiersDeletionJob DiscardedProceduresDeletionJob DiscardedTermineDossiersDeletionJob
    DossierOperationLogMoveToColdStorageJob ExpiredDossiersBrouillonDeletionJob ExpiredDossiersTermineDeletionJob
    ExpiredUsersDeletionJob FixMissingAntivirusAnalysisJob InstructeurEmailNotificationJob
    NeverTouchedDossiersBrouillonDeletionJob NotifyDraftNotSubmittedJob ProcedureProcessSVASVRJob
    PurgeManagerAdministrateurSessionsJob PurgeOldEmailEventJob PurgeOrphanReferentielsJob PurgeSoftDeletedBlobsJob
    PurgeStaleArchivesJob PurgeStaleBatchOperationJob PurgeStaleExportsJob PurgeStaleTransfersJob PurgeUnattachedBlobsJob
    PurgeUnusedAdminJob PurgeWebhookEventsJob SendAPIEntrepriseTokenExpirationNoticeJob SendAPITokenExpirationNoticeJob
    StalledDeclarativeProceduresJob TrustedDeviceTokenRenewalJob UpdateStatsJob WebhooksDeliverySweeperJob WeeklyOverviewJob
  ]
  # Tâches qui peuvent appeler un service extérieur, mais que DN sait déjà couper ou qui visent aussi le réseau interne.
  taches_reglees = {
    "OidcConfigRefreshJob" => "ne fait rien si FranceConnect et ProConnect sont coupés",
    "OperationsSignatureJob" => "ne signe rien avec CERTIGNA_ENABLED=disabled",
    "ProcedureExternalURLCheckJob" => "vérifie aussi les liens vers des pages internes",
  }

  it "toutes les tâches planifiées sont classées" do
    Rails.root.glob("app/jobs/cron/**/*_job.rb").each { require it }
    taches = Cron::CronJob.descendants.filter { it.schedule_expression.present? }
      .filter { Object.const_source_location(it.name).first.start_with?(Rails.root.join("app").to_s) }
    restantes = taches.reject { it.singleton_class.include?(DsOffline::Hooks::TacheDesactivee) } # retirées par la gem
      .reject { it.include?(DatagouvCronSchedulableConcern) } # programmées seulement avec OPENDATA_ENABLED=enabled
      .map { it.name.delete_prefix("Cron::") }

    expect(restantes).to match_array(taches_locales + taches_reglees.keys)
  end

  it "tous les types de champ sont classés" do
    utilisables = %w[
      header_section repetition dossier_link explication civilite email phone address communes departements regions pays iban
      text textarea decimal_number integer_number formatted date datetime piece_justificative checkbox yes_no
      drop_down_list multiple_drop_down_list linked_drop_down_list referentiel pre_rempli
    ]
    restants = TypeDeChamp.type_champs.keys.reject { TypeDeChamp.find_sti_class(it).singleton_class.include?(DsOffline::Hooks::TypeDeChampMasque) }

    expect(restants).to match_array(utilisables)
  end

  it "chaque tâche désactivée existe encore dans DN" do
    expect(DsOffline::Configuration::TACHES_DESACTIVEES.reject(&:safe_constantize)).to eq([])
  end
end
