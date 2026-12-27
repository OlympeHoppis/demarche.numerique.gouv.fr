# frozen_string_literal: true

require "active_support/current_attributes"

module DsAutoRemplissage
  # Données que l'administrateur peut choisir, groupées par bloc : seules celles de type TEXT.
  # L'éditeur affiche une liste par champ et se rafraîchit à chaque saisie : la réponse est gardée le temps de la
  # requête, puis quelques minutes dans le cache. Une panne est gardée moins longtemps, pour ne pas attendre le
  # délai maximal à chaque saisie.
  module Catalogue
    TTL = 5.minutes
    FAILURE_TTL = 30.seconds
    DATA_TYPE = "TEXT"

    Item = Data.define(:block_id, :name, :label) do
      # Valeur du menu déroulant : les deux identifiants viennent du service, sans séparateur garanti.
      def value = Catalogue.value_for(block_id, name)
    end

    class Memo < ActiveSupport::CurrentAttributes
      attribute :entry
    end

    module_function

    def value_for(block_id, name) = [block_id.to_s, name.to_s].to_json

    def available? = !entry["blocks"].nil?

    # { "Etat civil" => [Item, …] }
    def groups
      (entry["blocks"] || []).to_h do |block|
        [block["label"], block["data"].map { |data| Item.new(block_id: block["id"], name: data["name"], label: data["label"]) }]
      end
    end

    def find(value) = groups.values.flatten.find { |item| item.value == value }

    # Bouton « Réessayer ».
    def refresh!
      Memo.reset
      Rails.cache.delete(cache_key)
    end

    def entry
      Memo.entry ||= Rails.cache.read(cache_key) || load_entry
    end

    def load_entry
      blocks = parse(Api.data_blocks)
      { "blocks" => blocks }.tap { |entry| Rails.cache.write(cache_key, entry, expires_in: TTL) }
    rescue Failure => e
      Rails.logger.warn("[ds_auto_remplissage] liste des données indisponible : #{e.message}")
      Sentry.capture_message("Auto-remplissage : liste des données indisponible", extra: { error: e.message, status: e.status }) if defined?(Sentry)
      { "blocks" => nil }.tap { |entry| Rails.cache.write(cache_key, entry, expires_in: FAILURE_TTL) }
    end

    def parse(json)
      raise Failure, "liste des données : format inattendu" unless json.is_a?(Array) && json.all?(Hash)

      json.filter_map do |block|
        data = Array(block["dataList"]).grep(Hash).filter { |item| item["type"] == DATA_TYPE && item["name"].present? }
        next if block["blockId"].blank? || data.empty?

        {
          "id" => block["blockId"].to_s,
          "label" => block["displayName"].presence || block["blockId"].to_s,
          "data" => data.map { |item| { "name" => item["name"].to_s, "label" => item["label"].presence || item["name"].to_s } },
        }
      end
    end

    def cache_key = "ds_auto_remplissage:catalogue:#{DsAutoRemplissage.config.api_url}"
  end
end
