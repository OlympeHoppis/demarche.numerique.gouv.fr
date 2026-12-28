# frozen_string_literal: true

# Tâche planifiée de Démarches Numériques (programmée par bin/rails jobs:schedule) : relance ce qui attend, puis alerte.
class Cron::DsFederationHourlyJob < Cron::CronJob
  self.schedule_expression = "every hour at minute 17"

  def self.schedulable? = DsFederation.enabled? && super

  def perform
    DsFederation::Maintenance.deliver_pending!
    DsFederation::Alerts.check!
  end
end
