# frozen_string_literal: true

module DsFederation
  # Valeurs JSON lues telles qu'en base (sans les sérialiseurs de l'application) et forme stable pour comparer.
  module JsonbValue
    module_function

    # Colonne JSON d'un enregistrement, telle qu'en base.
    def raw(record, column)
      return nil unless record.has_attribute?(column)

      parse(record.attributes_before_type_cast[column])
    end

    def parse(value)
      value.is_a?(String) ? JSON.parse(value) : value
    end

    # Comme parse, mais ne touche qu'aux chaînes qui ressemblent à un objet ou un tableau JSON.
    def parse_lenient(value)
      value.is_a?(String) && value.match?(/\A\s*[\[{]/) ? JSON.parse(value) : value
    rescue JSON::ParserError
      value
    end

    # Forme JSON stable : clés triées, dates en texte.
    def normalize(value, except: [])
      case value
      when Hash then value.to_h { |k, v| [k.to_s, normalize(v, except:)] }.except(*except).sort.to_h
      when Array then value.map { normalize(_1, except:) }
      else value.as_json
      end
    end

    # Empreinte d'une image, sans les jetons de téléchargement (ils changent à chaque image).
    # to_json (encodage de Rails, comme pour l'enregistrement en jsonb) : une image fraîche et une image
    # relue depuis l'outbox donnent la même empreinte (dates au même format).
    def digest(snapshot)
      Digest::SHA256.hexdigest(JSON.generate(normalize(JSON.parse(snapshot.to_json), except: ["signed_id"])))
    end
  end
end
