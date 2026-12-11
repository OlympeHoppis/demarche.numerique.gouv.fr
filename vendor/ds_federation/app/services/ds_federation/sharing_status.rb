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
      case kind
      when :origin
        Badge.new(label: "Partagée", css: "fr-badge--info", title: "Démarche partagée avec une autre instance : les dossiers sont synchronisés")
      when :replica
        Badge.new(label: "Partagée (réplique)", css: "fr-badge--info", title: "Réplique d'une démarche d'une autre instance : les dossiers sont synchronisés")
      when :planned, :failed
        return nil unless audience == :administrateur

        Badge.new(label: "Partage prévu", css: "", title: "Le partage sera effectif à la publication de la démarche")
      end
    end

    def badge_html(kind, audience: :administrateur, extra_class: nil)
      badge = badge(kind, audience:)
      return "".html_safe unless badge

      ERB::Util.html_escape(badge.label).then do |label|
        classes = ["fr-badge", "fr-badge--sm", "fr-badge--no-icon", badge.css, "ds-federation-badge", extra_class].compact.reject(&:empty?).join(" ")
        %(<span class="#{classes}" title="#{ERB::Util.html_escape(badge.title)}">#{label}</span>).html_safe
      end
    end
  end
end
