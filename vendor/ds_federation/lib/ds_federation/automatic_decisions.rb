# frozen_string_literal: true

module DsFederation
  # Décisions automatiques de Démarches Numériques (SVA/SVR, démarche déclarative, passage en instruction à la clôture) :
  # prises par l'instance d'origine seulement (décidé le 2026-12-28). Sinon chaque instance déciderait de son côté,
  # avec deux courriels à l'usager.
  #
  # Sur la réplique, les gardes des transitions automatiques répondent non : ni le dépôt ni les tâches planifiées de DN
  # n'y changent l'état d'un dossier. La date de décision SVA/SVR y est toujours calculée, pour l'affichage.
  # Sur l'origine, un dossier reçu de la réplique est confié aux tâches de DN dès son arrivée.
  # Si l'origine est arrêtée, ces décisions attendent son retour.
  module AutomaticDecisions
    GUARDS = [:can_accepter_automatiquement?, :can_refuser_automatiquement?, :can_passer_automatiquement_en_instruction?].freeze

    module DossierGuards
      GUARDS.each do |guard|
        define_method(guard) do |*args, **options|
          return false if DsFederation::AutomaticDecisions.on_replica?(self)

          super(*args, **options)
        end
      end
    end

    module_function

    def install!
      return unless defined?(::Dossier)

      missing = GUARDS.reject { ::Dossier.method_defined?(_1) }
      if missing.any?
        Rails.logger.warn("[ds_federation] point d'accroche absent : Dossier##{missing.join(', Dossier#')}. " \
                          "Les décisions automatiques ne sont pas réservées à l'instance d'origine.")
        return
      end
      ::Dossier.prepend(DossierGuards) unless ::Dossier < DossierGuards
    end

    def on_replica?(dossier)
      procedure_id = dossier.revision&.procedure_id
      procedure_id.present? && SharedProcedure.active.where(procedure_id:).where.not(origin_instance_id: nil).exists?
    end

    # Dossier déposé ou corrigé sur la réplique et reçu ici : mêmes tâches que les rattrapages planifiés de DN,
    # sans attendre leur prochain passage.
    def process_later(dossier)
      return unless ::Dossier < DossierGuards && dossier.state.to_s == "en_construction"

      procedure = dossier.procedure
      ::ProcessStalledDeclarativeDossierJob.perform_later(dossier) if procedure.declarative? && dossier.declarative_triggered_at.nil?
      ::ProcedureSVASVRProcessDossierJob.perform_later(dossier) if procedure.sva_svr_enabled? && dossier.sva_svr_decision_triggered_at.nil?
      ::AutoArchiveProcedureDossiersJob.perform_later(procedure) if dossier.procedure_auto_archived?
    end
  end
end
