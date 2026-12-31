# frozen_string_literal: true

# Hors du module DsAutoRemplissage : la mise en page des courriels de DN utilise les routes de l'application.
class DsAutoRemplissageMailer < ApplicationMailer
  # DN abandonne le message quand le serveur est occupé. Ici, la tâche doit échouer pour être relancée.
  rescue_from(Net::SMTPServerBusy) { |error| raise error }

  def self.critical_email?(_action_name) = false

  def activation_request(activation_request)
    @activation_request = activation_request
    @procedure = activation_request.procedure
    @service = DsAutoRemplissage.config.service_name
    # Sans les super-admins, que DN ajoute aux administrateurs quand ils ouvrent une démarche depuis le manager.
    @administrateur_emails = @procedure.administrateurs.where(administrateurs_procedures: { manager: [false, nil] }).map(&:email).sort

    document = activation_request.document
    attachments[document.filename.sanitized] = { mime_type: document.content_type, content: document.download }
    mail(to: CONTACT_EMAIL, reply_to: activation_request.requester_email, subject: "Démarche nº #{@procedure.id} : demande d’activation de l’auto-remplissage")
  end
end
