# frozen_string_literal: true

require "ds_federation/hooks/procedures"
require "ds_federation/hooks/dossiers"
require "ds_federation/hooks/attachments"
require "ds_federation/hooks/users"

module DsFederation
  # Seul endroit qui connaît les classes internes de Démarches Numériques.
  # Chaque accroche vérifie que la classe et la méthode existent : si une montée
  # de version les renomme, la gem le signale dans les logs au lieu de planter.
  module Hooks
    extend Procedures
    extend Dossiers
    extend Attachments
    extend Users

    class << self
      def install!
        install_procedure_hooks!
        install_dossier_hooks!
        install_commentaire_hooks!
        install_dossier_detail_hooks!
        install_procedure_detail_hooks!
        install_procedure_extras_hooks!
        install_attachment_hooks!
        install_user_hooks!
        install_service_hooks!
      end

      # Ajoute des callbacks une seule fois par classe chargée (to_prepare est rejoué en développement).
      def once(klass, key)
        flag = :"@ds_federation_#{key}"
        return if klass.instance_variable_get(flag)

        yield
        klass.instance_variable_set(flag, true)
      end

      def warn_missing(what)
        Rails.logger.warn("[ds_federation] point d'accroche absent : #{what}. La synchronisation des démarches est désactivée.")
        nil
      end
    end
  end
end
