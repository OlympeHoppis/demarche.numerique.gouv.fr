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

    def deactivate!(procedure)
      ::Flipper.disable(FLAG, procedure) if active?(procedure)
    end
  end
end
