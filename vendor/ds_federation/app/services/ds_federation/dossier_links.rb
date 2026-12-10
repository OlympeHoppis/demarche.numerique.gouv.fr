# frozen_string_literal: true

module DsFederation
  # Champ « lien vers un dossier » : les numéros de démarche (restriction posée par
  # l'administrateur) et le numéro de dossier saisi sont propres à chaque instance.
  # On les échange sous forme d'identifiants partagés, puis on les retraduit à l'arrivée.
  # Une démarche ou un dossier non partagé n'a pas d'équivalent sur l'autre instance : il est ignoré.
  module DossierLinks
    TYPE_DE_CHAMP = "dossier_link"
    PROCEDURE_IDS = "dossier_link_procedure_ids"
    CHAMP_CLASS = "Champs::DossierLinkChamp"

    module_function

    def dossier_link?(tdc_attributes)
      tdc_attributes["type_champ"].to_s == TYPE_DE_CHAMP
    end

    # options locales -> options d'échange (numéros de démarche -> sp_…)
    def export_options(options)
      return options unless options.is_a?(Hash) && options.key?(PROCEDURE_IDS)

      ids = Array.wrap(options[PROCEDURE_IDS]).map(&:to_i)
      shared = SharedProcedure.where(procedure_id: ids).pluck(:procedure_id, :shared_id).to_h
      options.merge(PROCEDURE_IDS => ids.filter_map { shared[_1] })
    end

    # options d'échange -> options locales (sp_… -> numéros de démarche locaux)
    def import_options(options)
      return options unless options.is_a?(Hash) && options.key?(PROCEDURE_IDS)

      shared_ids = Array.wrap(options[PROCEDURE_IDS]).map(&:to_s)
      local = SharedProcedure.where(shared_id: shared_ids).where.not(procedure_id: nil).pluck(:shared_id, :procedure_id).to_h
      options.merge(PROCEDURE_IDS => shared_ids.filter_map { local[_1] })
    end

    # Valeur d'un champ lien : numéro de dossier local -> sd_…
    def export_value(value)
      return nil if value.blank?

      SharedRecord.find_by(record_type: "Dossier", record_id: value.to_i)&.shared_id
    end

    # sd_… -> numéro de dossier local
    def import_value(shared_id)
      return nil if shared_id.blank?

      SharedRecord.find_by(shared_id:, record_type: "Dossier")&.record_id&.to_s
    end
  end
end
