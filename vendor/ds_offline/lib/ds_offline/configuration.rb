# frozen_string_literal: true

require "ipaddr"

module DsOffline
  # Réglages lus dans l'environnement au démarrage. Chaque liste peut être vidée (variable présente mais vide)
  # pour couper la fonctionnalité correspondante.
  class Configuration
    # Types de champ qui ne fonctionnent pas sans Internet (API publiques ou fond de carte).
    TYPES_DE_CHAMP_MASQUES = %w[
      carte siret rna rnf annuaire_education
      quotient_familial etudiant_boursier aah aeeh engagement_juridique
    ].freeze

    # Types ou catégories de champ retirés sur toute instance qui installe la gem, même reliée à Internet
    # (réglage venu de ds_federation, où il s'appelait DS_FEDERATION_HIDDEN_TYPE_CHAMPS).
    TYPES_DE_CHAMP_RETIRES = %w[france_connect rna rnf annuaire_education epci].freeze

    # Tâches planifiées qui n'appellent que des services d'Internet.
    TACHES_DESACTIVEES = %w[
      Cron::APIEntrepriseHealthCheckJob
      Cron::RetryParkedAPIEntrepriseFetchesJob
      Cron::RetryDegradedExternalDataJob
      Cron::FallbackFetchCadastreRealGeometryJob
      Cron::CrispDeleteInactivePeopleJob
      Cron::PurgeOldBrevoMailsJob
    ].freeze

    # Plages privées (RFC 1918 et adresses IPv6 locales uniques) que les webhooks peuvent viser.
    RESEAUX_WEBHOOKS = %w[10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 fc00::/7].freeze

    # Jamais autorisées, quel que soit le réglage : elles ne servent qu'à viser le serveur lui-même
    # (boucle locale, métadonnées du cloud).
    RESEAUX_INTERDITS = %w[127.0.0.0/8 ::1/128 169.254.0.0/16 fe80::/10 0.0.0.0/8].map { IPAddr.new(it) }.freeze

    attr_accessor :enabled, :types_de_champ_masques, :types_de_champ_retires, :taches_desactivees, :reseaux_webhooks,
                  :masquer_la_suite, :desactiver_geocodage

    def initialize(env = ENV)
      @enabled = env["DS_OFFLINE_ENABLED"].to_s.strip.downcase.in?(%w[true 1 enabled oui])
      @types_de_champ_masques = liste(env, "DS_OFFLINE_TYPES_DE_CHAMP_MASQUES", TYPES_DE_CHAMP_MASQUES)
      # L'ancien nom du réglage est encore lu.
      retires = env.key?("DS_OFFLINE_TYPES_DE_CHAMP_RETIRES") ? "DS_OFFLINE_TYPES_DE_CHAMP_RETIRES" : "DS_FEDERATION_HIDDEN_TYPE_CHAMPS"
      @types_de_champ_retires = liste(env, retires, TYPES_DE_CHAMP_RETIRES)
      @taches_desactivees = liste(env, "DS_OFFLINE_TACHES_DESACTIVEES", TACHES_DESACTIVEES)
      @reseaux_webhooks = liste(env, "DS_OFFLINE_RESEAUX_WEBHOOKS", RESEAUX_WEBHOOKS).filter_map { reseau(it) }
      @masquer_la_suite = booleen(env, "DS_OFFLINE_MASQUER_LA_SUITE", true)
      @desactiver_geocodage = booleen(env, "DS_OFFLINE_DESACTIVER_GEOCODAGE", true)
    end

    # Types et catégories à ne plus proposer dans l'éditeur, selon que l'instance est hors ligne ou non.
    def types_de_champ_a_masquer
      enabled ? types_de_champ_masques | types_de_champ_retires : types_de_champ_retires
    end

    # Adresse d'un serveur du réseau interne qu'un webhook peut viser.
    def reseau_interne?(ip)
      address = IPAddr.new(ip.to_s).native
      return false if dans?(RESEAUX_INTERDITS, address)

      dans?(reseaux_webhooks, address)
    rescue IPAddr::Error
      false
    end

    private

    def dans?(reseaux, address) = reseaux.any? { it.family == address.family && it.include?(address) }

    def liste(env, key, defaut)
      return defaut.dup unless env.key?(key)

      env[key].to_s.split(/[\s,]+/).map(&:strip).reject(&:empty?)
    end

    def booleen(env, key, defaut)
      return defaut if env[key].to_s.strip.empty?

      env[key].strip.downcase.in?(%w[true 1 enabled oui])
    end

    def reseau(value)
      IPAddr.new(value)
    rescue IPAddr::Error
      Rails.logger.warn("[ds_offline] réseau ignoré dans DS_OFFLINE_RESEAUX_WEBHOOKS : #{value}") if defined?(Rails.logger) && Rails.logger
      nil
    end
  end
end
