# frozen_string_literal: true

module DsAutoRemplissage
  # Accroches dans Démarches Numériques, toutes par Module#prepend : aucun fichier de DN n'est modifié.
  # Chacune vérifie que sa cible existe ; sinon elle n'est pas posée et un avertissement est journalisé.
  module Hooks
    BANNER_HOST = "Procedure::APIEntrepriseTokenExpirationAlertComponent"

    # DN recopie sur le clone les options Flipper de la démarche d'origine. Celle-ci demande une validation
    # du DPO pour chaque démarche : le clone démarre donc sans elle.
    module ProcedureClone
      def clone(...)
        super.tap { |procedure| DsAutoRemplissage::Activation.deactivate!(procedure) if procedure&.persisted? }
      end
    end

    # Alerte que DN place toujours en haut de la page de gestion d'une démarche : le bandeau de la gem
    # s'affiche à la suite, même quand cette alerte n'a rien à dire.
    module Banner
      def render_in(view_context, ...)
        view_context.safe_join([super, view_context.render(DsAutoRemplissage::InactiveBannerComponent.new(procedure: @procedure))])
      end
    end

    class << self
      # Posée même si la gem est coupée : sinon une démarche clonée pendant la coupure garderait l'option,
      # et serait remplie à la remise en marche.
      def install_clone!
        klass = "Procedure".safe_constantize
        return warn_missing("Procedure#clone") unless klass&.method_defined?(:clone) && klass.instance_method(:clone).owner != Kernel

        prepend_once(klass, ProcedureClone)
      end

      def install_banner!
        klass = BANNER_HOST.safe_constantize
        return warn_missing("#{BANNER_HOST}#render_in") unless klass&.method_defined?(:render_in)

        prepend_once(klass, Banner)
      end

      private

      def prepend_once(target, mod)
        target.prepend(mod) unless target.ancestors.include?(mod)
      end

      def warn_missing(what)
        Rails.logger.warn("[ds_auto_remplissage] accroche non posée, #{what} absent de cette version de DN")
      end
    end
  end
end
