# frozen_string_literal: true

module DsFederation
  # Affichage du partage dans les pages de Démarches Numériques, sans modifier ses vues :
  # - carte « Partage » dans la gestion d'une démarche (/admin/procedures/:id), dans une section à part ;
  # - badge « Partagée » dans la liste des démarches de l'administrateur ;
  # - badge « Partagée » à côté de l'état de la démarche côté instructeur et expert (helper procedure_badge) ;
  # - droit de partage d'un administrateur dans le manager (champ ajouté au tableau de bord Administrate) ;
  # - lien « Démarches partagées » (supervision) dans le menu du manager.
  # Chaque accroche vérifie que sa cible existe : si une montée de version de DN la renomme,
  # l'élément n'apparaît pas et un avertissement est journalisé.
  module AdminViews
    # Les vues HAML de DN écrivent leurs attributs entre apostrophes (class='fr-h6'), les vues ERB entre guillemets.
    # Titre de section dans la langue de la page : traduction de DN (« Autres paramètres », « Other settings »).
    SHOW_MARKER_KEY = "administrateurs.procedures.show.other_settings"
    LIST_TITLE = %r{(<h3 class=["']card-title["']>\s*<a [^>]*href=["'][^"']*/admin/procedures/(\d+)["'][^>]*>.*?</a>)}m
    MANAGER_NAV_MARKER = %r{<a class=["']navigation__link["'][^>]*>\s*Sidekiq\s*</a>}
    LIST_MARKER = /class=["']card-title["']/

    module ProceduresControllerHooks
      private

      def ds_federation_decorate_html
        return unless response.status == 200 && response.media_type == "text/html"

        body = response.body
        decorated =
          if action_name == "show" && @procedure
            DsFederation::AdminViews.inject_tile(body, ds_federation_tile_html)
          else
            DsFederation::AdminViews.decorate_list(body)
          end
        response.body = decorated unless decorated.equal?(body)
      rescue StandardError => e
        Rails.logger.error("[ds_federation] affichage du partage : #{e.class} #{e.message}")
      end

      def ds_federation_tile_html
        shared = DsFederation::SharedProcedure.find_by(procedure_id: @procedure.id)
        return nil if shared.nil? && !DsFederation::Instance.active.exists?

        view_context.render(partial: "ds_federation_admin/shares/tile",
          locals: { procedure: @procedure, shared:, kind: DsFederation::SharingStatus.kind(@procedure.id) })
      end
    end

    module ManagerControllerHooks
      private

      def ds_federation_decorate_navigation
        return unless response.media_type == "text/html"

        link = %(<a class="navigation__link" href="#{main_app.ds_federation_supervision_path}">Démarches partagées</a>\n  )
        body = response.body
        match = DsFederation::AdminViews::MANAGER_NAV_MARKER.match(body) or return
        response.body = body.dup.insert(match.begin(0), link)
      rescue StandardError => e
        Rails.logger.error("[ds_federation] menu du manager : #{e.class} #{e.message}")
      end
    end

    module ProcedureHelperHooks
      # Badge d'état de la démarche (instructeurs, experts) : « Partagée » ajouté à côté.
      def procedure_badge(procedure, alignment_class = "")
        base = super
        kind = DsFederation::SharingStatus.cached_kind(procedure.id)
        badge = DsFederation::SharingStatus.badge_html(kind, audience: :instructeur, extra_class: alignment_class.presence)
        return base if badge.blank?

        safe_join([base, badge].compact, " ")
      rescue StandardError => e
        Rails.logger.error("[ds_federation] badge de partage : #{e.class} #{e.message}")
        base
      end
    end

    module DashboardHooks
      def attribute_types
        super.merge(ds_federation_sharing_right: ::DsFederationSharingRightField)
      end

      def show_page_attributes
        attributes = super
        if attributes.is_a?(Hash)
          key = attributes.keys.first
          attributes.merge(key => Array(attributes[key]) + [:ds_federation_sharing_right])
        else
          Array(attributes) + [:ds_federation_sharing_right]
        end
      end
    end

    module AdministrateurMethods
      def ds_federation_sharing_right
        DsFederation::SharingRight.find_by(administrateur_id: id)
      end
    end

    class << self
      def install!
        routes_loaded! if @routes_loaded
        install_procedure_helper!
        install_manager!
      end

      # Le contrôleur de la gestion des démarches ne se charge qu'une fois les routes chargées : Devise y définit
      # current_user, dont ApplicationController a besoin. Le charger avant (to_prepare au démarrage) empêche DN de démarrer.
      def routes_loaded!
        @routes_loaded = true
        install_procedures_controller!
        install_manager_controller!
      end

      # Section « Partage » insérée avant « Autres paramètres ».
      def inject_tile(html, tile)
        return html if tile.blank?

        heading = ERB::Util.html_escape(I18n.t(SHOW_MARKER_KEY, default: "Autres paramètres"))
        match = %r{<h3 class=["']fr-h6["']>\s*#{Regexp.escape(heading)}\s*</h3>}.match(html)
        unless match
          Rails.logger.warn("[ds_federation] gestion de la démarche : section « Autres paramètres » introuvable, carte « Partage » non affichée")
          return html
        end

        section = %(<h3 class="fr-h6">#{ERB::Util.html_escape(I18n.t("ds_federation.section_title"))}</h3>\n<div class="fr-grid-row fr-grid-row--gutters fr-mb-5w">#{tile}</div>\n)
        html.dup.insert(match.begin(0), section)
      end

      # Badge après le titre de chaque démarche de la liste de l'administrateur.
      def decorate_list(html)
        return html unless LIST_MARKER.match?(html)

        ids = html.scan(LIST_TITLE).map { _2.to_i }
        kinds = SharingStatus.kinds(ids)
        return html if kinds.empty?

        html.gsub(LIST_TITLE) do
          title = Regexp.last_match(1)
          badge = SharingStatus.badge_html(kinds[Regexp.last_match(2).to_i], audience: :administrateur, extra_class: "fr-ml-1w")
          badge.present? ? "#{title} #{badge}" : title
        end
      end

      private

      def install_procedures_controller!
        klass = "Administrateurs::ProceduresController".safe_constantize
        return warn_missing("Administrateurs::ProceduresController") unless klass

        klass.prepend(ProceduresControllerHooks) unless klass < ProceduresControllerHooks
        Hooks.send(:once, klass, :sharing_views) { klass.after_action :ds_federation_decorate_html, only: [:index, :show] }
      end

      def install_manager_controller!
        klass = DsFederation.config.manager_parent_controller.safe_constantize
        return warn_missing(DsFederation.config.manager_parent_controller) unless klass

        klass.include(ManagerControllerHooks) unless klass < ManagerControllerHooks
        Hooks.send(:once, klass, :manager_navigation) { klass.after_action :ds_federation_decorate_navigation }
      end

      def install_procedure_helper!
        helper = "ProcedureHelper".safe_constantize
        return warn_missing("ProcedureHelper#procedure_badge") unless helper&.method_defined?(:procedure_badge)

        helper.prepend(ProcedureHelperHooks) unless helper < ProcedureHelperHooks
      end

      def install_manager!
        dashboard = "AdministrateurDashboard".safe_constantize
        return warn_missing("AdministrateurDashboard") unless dashboard && defined?(::Administrateur)

        dashboard.prepend(DashboardHooks) unless dashboard < DashboardHooks
        ::Administrateur.include(AdministrateurMethods) unless ::Administrateur < AdministrateurMethods
      end

      def warn_missing(what)
        Rails.logger.warn("[ds_federation] point d'accroche absent : #{what}. Cet élément de l'interface de partage n'est pas affiché.")
        nil
      end
    end
  end
end
