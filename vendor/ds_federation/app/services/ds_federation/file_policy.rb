# frozen_string_literal: true

module DsFederation
  # Règles des fichiers échangés entre instances (décidées le 2026-12-10) :
  # JPEG, PNG, PDF et texte seulement, 8 Mo au plus, contenu conforme au type annoncé.
  # Appliquées des deux côtés : l'instance qui sert le fichier refuse de le servir,
  # l'instance qui le récupère refuse de le télécharger ou de le garder.
  module FilePolicy
    MAX_BYTES = 8 * 1024 * 1024

    # Type => [extensions acceptées, nom lisible]
    TYPES = {
      "image/jpeg" => [%w[.jpg .jpeg], "JPEG"],
      "image/png" => [%w[.png], "PNG"],
      "application/pdf" => [%w[.pdf], "PDF"],
      "text/plain" => [%w[.txt .text .log .md], "texte"],
      "text/csv" => [%w[.csv], "texte (CSV)"],
    }.freeze

    # Erreur de règle : le fichier n'est pas recopié, et l'erreur est expliquée.
    class Refused < Error
      # details : valeurs des messages traduits (ds_federation_<code> dans config/locales).
      attr_reader :code, :details

      def initialize(code, message, **details)
        super(message)
        @code = code
        @details = details
      end
    end

    module_function

    def normalize_type(content_type)
      content_type.to_s.split(";").first.to_s.strip.downcase
    end

    # Contrôle de la description d'un fichier (avant tout téléchargement). Lève Refused.
    def check_description!(filename:, content_type:, byte_size:)
      type = normalize_type(content_type)
      name = filename.to_s
      unless TYPES.key?(type)
        raise Refused.new("file_type_not_allowed", "#{name} : type #{type.presence || 'inconnu'} non autorisé " \
                                                   "(acceptés : JPEG, PNG, PDF, texte)", filename: name)
      end
      extension = File.extname(name).downcase
      unless TYPES[type][0].include?(extension)
        raise Refused.new("file_extension_mismatch", "#{name} : l'extension #{extension.presence || '(aucune)'} " \
                                                     "ne correspond pas au type #{TYPES[type][1]}",
                           filename: name, extension: extension.presence || "-", type:)
      end
      if byte_size.to_i > MAX_BYTES
        raise Refused.new("file_too_large", "#{name} : #{human(byte_size)}, au-delà de la limite de #{human(MAX_BYTES)}",
                           filename: name, size: byte_size.to_i, max: MAX_BYTES)
      end
      raise Refused.new("file_empty", "#{name} : fichier vide", filename: name) unless byte_size.to_i.positive?

      type
    end

    # Le contenu correspond-il au type annoncé ? `head` = premiers octets (au moins 8), `io` pour le texte.
    def check_content!(filename:, content_type:, head:, io: nil)
      type = normalize_type(content_type)
      ok =
        case type
        when "image/jpeg" then head.b.start_with?("\xFF\xD8\xFF".b)
        when "image/png" then head.b.start_with?("\x89PNG\r\n\x1A\n".b)
        when "application/pdf" then head.b.start_with?("%PDF-".b)
        when "text/plain", "text/csv" then text?(io || StringIO.new(head))
        else false
        end
      return if ok

      raise Refused.new("file_content_mismatch", "#{filename} : le contenu ne correspond pas au type annoncé (#{TYPES.dig(type, 1) || type})",
                        filename: filename.to_s, type:)
    end

    # Texte : pas d'octet nul ni de caractère de contrôle autre que tabulation, retours et saut de page.
    def text?(io)
      io.rewind
      while (chunk = io.read(64 * 1024))
        return false if chunk.b.match?(/[\x00-\x08\x0B\x0E-\x1F\x7F]/n)
      end
      true
    ensure
      io.rewind
    end

    def human(bytes)
      format("%.1f Mo", bytes.to_f / (1024 * 1024)).sub(".", ",")
    end
  end
end
