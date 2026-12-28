# frozen_string_literal: true

module DsFederation
  # Courriel aux super-admins quand la synchronisation demande une intervention : dès qu'un problème apparaît,
  # puis un rappel par jour tant qu'il en reste.
  module Alerts
    CACHE_KEY = "ds_federation:alerts"
    REMINDER = 24.hours

    module_function

    def check!
      rows = Supervision.rows.reject(&:ok?)
      return Rails.cache.delete(CACHE_KEY) if rows.empty?

      keys = rows.flat_map { |row| row.problems.keys.map { "#{row.shared.id}:#{_1}" } }
      last = Rails.cache.read(CACHE_KEY) || { keys: [], at: nil }
      due = last[:at].nil? || last[:at] <= REMINDER.ago
      return if (keys - last[:keys]).empty? && !due

      recipients.each { ::DsFederationAlertMailer.problems(_1).deliver_later }
      Rails.cache.write(CACHE_KEY, { keys:, at: Time.current }, expires_in: 7.days)
    end

    def recipients
      emails = DsFederation.config.alert_emails
      return [] if emails == "none"
      return emails.split(",").map(&:strip).compact_blank if emails.present?

      defined?(::SuperAdmin) ? ::SuperAdmin.pluck(:email) : []
    end
  end
end
