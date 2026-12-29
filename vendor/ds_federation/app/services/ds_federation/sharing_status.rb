# frozen_string_literal: true

module DsFederation
  # État de partage d'une démarche, pour la carte « Partage », la page « Partage » et les badges des listes.
  #   :origin  démarche partagée depuis cette instance
  #   :replica réplique d'une démarche d'une autre instance
  #   :planned partage activé, effectué à la publication
  #   :failed  partage prévu qui a échoué à la publication
  #   nil      démarche non partagée
  module SharingStatus
    Badge = Struct.new(:label, :css, :title, keyword_init: true)

    module_function

    def kind(procedure_id)
      kinds([procedure_id])[procedure_id]
    end

    # { procedure_id => kind } en deux requêtes, pour une liste de démarches.
    def kinds(procedure_ids)
      ids = Array(procedure_ids).compact.uniq
      return {} if ids.empty?

      result = {}
      ShareRequest.where(procedure_id: ids).pluck(:procedure_id, :last_error).each do |id, error|
        result[id] = error.present? ? :failed : :planned
      end
      SharedProcedure.where(procedure_id: ids).pluck(:procedure_id, :origin_instance_id).each do |id, origin|
        result[id] = origin.nil? ? :origin : :replica
      end
      result
    end

    # Toutes les démarches partagées ou à partager de l'instance (tables courtes), mémorisées pour la requête.
    def cached_kind(procedure_id)
      Current.sharing_kinds ||= kinds_for_all
      Current.sharing_kinds[procedure_id]
    end

    def kinds_for_all
      result = {}
      ShareRequest.pluck(:procedure_id, :last_error).each { |id, error| result[id] = error.present? ? :failed : :planned }
      SharedProcedure.pluck(:procedure_id, :origin_instance_id).each { |id, origin| result[id] = origin.nil? ? :origin : :replica if id }
      result
    end

    # Badge des listes. Les instructeurs ne voient que les démarches réellement partagées.
    def badge(kind, audience: :administrateur)
      return if kind.nil?

      # Un partage prévu qui a échoué reste « prévu » dans les listes ; la carte et la page « Partage » disent l'échec.
      shared = kind.in?([:origin, :replica])
      return if !shared && audience != :administrateur

      key = shared ? kind : :planned
      Badge.new(label: I18n.t("ds_federation.badges.#{key}.label"), css: shared ? "fr-badge--info" : "",
                title: I18n.t("ds_federation.badges.#{key}.title"))
    end

    def badge_html(kind, audience: :administrateur, extra_class: nil)
      badge = badge(kind, audience:)
      return "".html_safe unless badge

      classes = ["fr-badge", "fr-badge--sm", "fr-badge--no-icon", badge.css, "ds-federation-badge", extra_class].compact_blank
      ActionController::Base.helpers.tag.span(badge.label, class: classes, title: badge.title)
    end
  end
end
