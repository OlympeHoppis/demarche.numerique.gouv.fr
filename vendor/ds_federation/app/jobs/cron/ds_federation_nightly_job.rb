# frozen_string_literal: true

# Tâche planifiée de Démarches Numériques (programmée par bin/rails jobs:schedule) : compare les deux instances
# et supprime les anciens journaux d'échange, qui contiennent des dossiers complets.
class Cron::DsFederationNightlyJob < Cron::CronJob
  self.schedule_expression = "every day at 3:40"

  def self.schedulable? = DsFederation.enabled? && super

  def perform
    DsFederation::SharedProcedure.active.ids.each { DsFederation::ReconcileJob.perform_later(it) }
    days = DsFederation.config.purge_days
    DsFederation::Maintenance.purge!(days.days.ago) if days.positive?
  end
end
