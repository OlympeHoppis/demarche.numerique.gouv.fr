# frozen_string_literal: true

# Alerte de synchronisation : numéros de démarche et nombres seulement, aucun motif d'erreur (il peut citer une personne).
# L'adresse du manager n'y figure pas non plus : elle ne doit jamais être exposée dans un courriel.
# Hors du module DsFederation : la mise en page des courriels de DN utilise les routes de l'application.
class DsFederationAlertMailer < ApplicationMailer
  def self.critical_email?(_action_name) = false

  def problems(recipient)
    @rows = DsFederation::Supervision.rows.reject(&:ok?)
    mail(to: recipient, subject: "Démarches partagées : #{@rows.size} démarche(s) à vérifier")
  end
end
