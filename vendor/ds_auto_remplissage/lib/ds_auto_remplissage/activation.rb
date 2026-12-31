# frozen_string_literal: true

require "flipper"
require "flipper/adapters/strict"

module DsAutoRemplissage
  # Activation de l'auto-remplissage démarche par démarche, avec Flipper.
  # Le super-admin ajoute l'acteur « Procedure;<numéro> » à l'option auto_remplissage dans /manager/features.
  module Activation
    FLAG = :auto_remplissage

    module_function

    # L'option doit exister pour apparaître dans l'écran Features. La base peut manquer au démarrage
    # (création de la base, compilation des assets) : l'option est alors déclarée au démarrage suivant.
    # En développement, DN met Flipper en mode strict, qui refuse même d'ajouter une option inconnue :
    # with_sync_mode lève ce contrôle le temps de la déclaration.
    def declare!
      ::Flipper::Adapters::Strict.with_sync_mode { ::Flipper.add(FLAG) unless ::Flipper.exist?(FLAG) }
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.warn("[ds_auto_remplissage] option Flipper #{FLAG} non déclarée : #{e.class}")
    end

    # Seuls les acteurs comptent. Une activation globale (« Fully Enable ») est ignorée : elle ouvrirait
    # l'option à des démarches dont le DPO n'a pas validé la finalité.
    def active?(procedure)
      # Le mode strict refuse aussi de lire une option non déclarée.
      return false unless ::Flipper.exist?(FLAG)

      ::Flipper[FLAG].actors_value.include?(procedure.flipper_id)
    end

    # Date d'activation sur les demandes en attente. Flipper annonce chaque changement, y compris depuis /manager/features.
    def track!
      ActiveSupport::Notifications.subscribe("feature_operation.flipper") do |*, payload|
        next unless payload[:feature_name].to_s == FLAG.to_s && payload[:operation] == :enable

        procedure_id = payload[:thing].try(:value).to_s[/\AProcedure;(\d+)\z/, 1]
        DsAutoRemplissage::ActivationRequest.activated!(procedure_id) if procedure_id
      end
    end

    def deactivate!(procedure)
      ::Flipper.disable(FLAG, procedure) if active?(procedure)
    end
  end
end
