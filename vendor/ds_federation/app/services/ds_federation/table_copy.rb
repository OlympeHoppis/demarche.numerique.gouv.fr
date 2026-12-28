# frozen_string_literal: true

module DsFederation
  # Copie brute de lignes rattachées à une démarche (modèles d'e-mails, modèles d'attestation) :
  # valeurs telles qu'en base, sans les sérialiseurs ni les callbacks de l'application.
  # Seules les colonnes présentes des deux côtés sont copiées.
  module TableCopy
    IGNORED_COLUMNS = %w[id procedure_id created_at updated_at].freeze

    module_function

    def connection = ActiveRecord::Base.connection

    def table?(table) = DsModels.table?(table)

    def rows(table, procedure_id)
      return [] unless table?(table)

      sql = ActiveRecord::Base.sanitize_sql(["SELECT * FROM #{connection.quote_table_name(table)} WHERE procedure_id = ? ORDER BY id", procedure_id])
      connection.select_all(sql).to_a
    end

    # Ligne exportable : sans identifiants ; l'identifiant d'origine reste dans "_id" pour les pièces jointes.
    def export(row)
      row.except(*IGNORED_COLUMNS).merge("_id" => row["id"])
    end

    # Remplace toutes les lignes de la démarche par celles reçues. Renvoie [[ligne reçue, nouvel id], …].
    def replace!(table, procedure_id, incoming)
      return [] unless table?(table)

      columns = connection.columns(table).map(&:name)
      connection.execute(ActiveRecord::Base.sanitize_sql(["DELETE FROM #{connection.quote_table_name(table)} WHERE procedure_id = ?", procedure_id]))
      Array(incoming).map do |data|
        values = data.slice(*(columns - IGNORED_COLUMNS))
        values["procedure_id"] = procedure_id
        values["created_at"] = values["updated_at"] = Time.current if columns.include?("created_at")
        names = values.keys
        sql = ActiveRecord::Base.sanitize_sql([
          "INSERT INTO #{connection.quote_table_name(table)} (#{names.map { connection.quote_column_name(_1) }.join(', ')}) " \
          "VALUES (#{(['?'] * names.size).join(', ')}) RETURNING id",
          *values.values.map { _1.is_a?(Hash) || _1.is_a?(Array) ? _1.to_json : _1 },
        ])
        [data, connection.select_value(sql)]
      end
    end
  end
end
