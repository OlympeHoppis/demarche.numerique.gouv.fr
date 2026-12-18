# frozen_string_literal: true

describe "Tâches planifiées hors ligne" do
  it "ne programme pas les tâches qui n'appellent qu'Internet" do
    expect(Cron::APIEntrepriseHealthCheckJob).not_to be_schedulable
    expect(Cron::PurgeOldBrevoMailsJob).not_to be_schedulable
    # Les sous-classes héritent du réglage de leur parente.
    expect(Cron::RetryDegradedSiretChampJob).not_to be_schedulable
  end

  it "garde les autres tâches" do
    expect(Cron::PurgeStaleExportsJob).to be_schedulable
  end
end
