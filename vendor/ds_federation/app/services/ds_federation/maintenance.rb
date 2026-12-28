# frozen_string_literal: true

module DsFederation
  # Entretien des journaux d'événements (à lancer périodiquement, par exemple chaque nuit).
  module Maintenance
    module_function

    # Relance l'envoi des événements en attente de toutes les démarches partagées
    # (après une longue panne de l'instance partenaire, quand les nouveaux essais automatiques sont épuisés).
    # Refait aussi les envois dont l'image n'avait pas pu être construite.
    def deliver_pending!
      failures = FailedPublication.find_each.count(&:retry!)
      ids = OutboxEvent.where(status: "pending").distinct.pluck(:shared_procedure_id)
      ids.each { DeliverJob.perform_later(_1, once: true) }
      received = InboxEvent.where(status: "received").distinct.pluck(:shared_procedure_id)
      received.each { ApplyJob.perform_later(_1, once: true) }
      { deliver: ids.size, apply: received.size, republished: failures }
    end

    # Supprime les événements envoyés et appliqués plus anciens que `before`, en gardant :
    # - pour chaque démarche, la dernière image de démarche envoyée (comparaison avant envoi) ;
    # - pour chaque démarche et instance d'origine, le dernier événement reçu (numérotation des séquences).
    def purge!(before)
      conn = ActiveRecord::Base.connection
      outbox = OutboxEvent.table_name
      inbox = InboxEvent.table_name
      snapshot_types = Publisher::PROCEDURE_SNAPSHOT_EVENTS.map { conn.quote(_1) }.join(", ")

      sent = OutboxEvent.where(status: "delivered").where("delivered_at < ?", before)
        .where("id NOT IN (SELECT DISTINCT ON (shared_procedure_id) id FROM #{outbox} " \
               "WHERE event_type IN (#{snapshot_types}) ORDER BY shared_procedure_id, sequence DESC)")
        .delete_all

      received = InboxEvent.where(status: %w[applied ignored]).where("applied_at < ?", before)
        .where("id NOT IN (SELECT DISTINCT ON (shared_procedure_id, origin_instance_id) id FROM #{inbox} " \
               "ORDER BY shared_procedure_id, origin_instance_id, sequence DESC)")
        .delete_all

      { outbox: sent, inbox: received }
    end
  end
end
