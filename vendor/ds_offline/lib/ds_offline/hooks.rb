# frozen_string_literal: true

require "flipper"
require "flipper/adapters/strict"

module DsOffline
  # Accroches dans Démarches Numériques, toutes par Module#prepend : aucun fichier de DN n'est modifié.
  module Hooks
    # Un type de champ masqué reçoit un feature flag Flipper propre à la gem (ds_offline_<type>) :
    # l'éditeur de DN ne le propose plus, sauf aux démarches pour lesquelles un super-admin active ce flag.
    # Le flag est déclaré dans Flipper au premier usage : en développement, DN met Flipper en mode strict,
    # qui refuse de lire un flag inconnu, et même de l'ajouter : with_sync_mode lève ce contrôle le temps
    # de la déclaration.
    module TypeDeChampMasque
      def feature_flag
        :"ds_offline_#{sti_name}".tap do |flag|
          next if ::Flipper.exist?(flag)

          ::Flipper::Adapters::Strict.with_sync_mode { ::Flipper.add(flag) }
        end
      end
    end

    # Tâche planifiée qui n'appelle que des services d'Internet : jamais programmée.
    # Cron::CronJob.schedule_all! retire aussi sa programmation existante de Redis.
    module TacheDesactivee
      def schedulable? = false
    end

    # Webhooks vers le réseau interne. DN refuse toute adresse privée (protection SSRF) ;
    # la gem autorise les plages réglées, jamais la boucle locale ni les adresses link-local.
    module ReseauInterneAutorise
      def private_ip?(ip)
        return false if DsOffline.config.reseau_interne?(ip)

        super
      end
    end

    # Menu « La Suite » : son script vient d'Internet.
    module LaSuiteMasquee
      def render? = false
    end

    class << self
      def install!
        masquer_types_de_champ!
        return unless DsOffline.enabled?

        desactiver_taches!
        prepend_once(::URLValidator.singleton_class, ReseauInterneAutorise) if DsOffline.config.reseaux_webhooks.any?
        prepend_once(::LasuiteGaufreComponent, LaSuiteMasquee) if DsOffline.config.masquer_la_suite
        desactiver_geocodage! if DsOffline.config.desactiver_geocodage
      end

      def masquer_types_de_champ!
        voulus = DsOffline.config.types_de_champ_a_masquer
        ::TypeDeChamp.type_champs.each_key do |type|
          klass = ::TypeDeChamp.find_sti_class(type)
          prepend_once(klass.singleton_class, TypeDeChampMasque) if voulus.include?(type) || voulus.include?(klass.category.to_s)
        end
      end

      def desactiver_taches!
        DsOffline.config.taches_desactivees.each do |name|
          klass = name.safe_constantize
          if klass.nil?
            Rails.logger.warn("[ds_offline] tâche inconnue dans DS_OFFLINE_TACHES_DESACTIVEES : #{name}")
            next
          end

          prepend_once(klass.singleton_class, TacheDesactivee)
        end
      end

      def prepend_once(target, mod)
        target.prepend(mod) unless target.ancestors.include?(mod)
      end

      # Geocoder (BAN) ne sert qu'à centrer une carte et à placer un service : sans Internet, chaque appel
      # attend son délai d'expiration. Le lookup :test répond aussitôt sans résultat, ce que DN gère déjà.
      def desactiver_geocodage!
        require "geocoder/lookups/test"
        ::Geocoder.configure(lookup: :test)
        ::Geocoder::Lookup::Test.set_default_stub([])
      end
    end
  end
end
