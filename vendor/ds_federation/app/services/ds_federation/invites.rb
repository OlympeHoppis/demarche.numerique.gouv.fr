# frozen_string_literal: true

module DsFederation
  # Personnes invitées par l'usager sur son dossier (0.19.0), recopiées sans courriel : l'instance où l'invitation est
  # faite s'en charge. Comme les messages, chacune a un identifiant partagé ; contrairement à eux, elle peut être retirée.
  module Invites
    COLUMNS = %w[email message email_sender created_at].freeze

    module_function

    def snapshot(dossier, shared_procedure)
      return unless defined?(::Invite) && shared_procedure

      all = ::Invite.unscoped.where(dossier_id: dossier.id).order(:created_at, :id).to_a
      shared_ids = SharedRecord.ids_for!("Invite", all.map(&:id), "si", shared_procedure)
      all.map { |invite| invite.attributes.slice(*COLUMNS).as_json.merge("shared_id" => shared_ids[invite.id]) }
    end

    # only_new : image écartée par l'origine. Seules les invitations inconnues d'ici sont prises, et une invitation déjà
    # retirée ici ne revient pas. Renvoie vrai si une invitation a été ajoutée.
    def sync!(shared_procedure, dossier, rows, only_new: false)
      return false unless defined?(::Invite) && rows

      added = rows.count { |data| import!(shared_procedure, dossier, data, only_new:) }
      remove_missing!(shared_procedure, dossier, rows) unless only_new
      added.positive?
    end

    def import!(shared_procedure, dossier, data, only_new:)
      email = Accounts.normalize(data["email"])
      return false if email.blank?

      record = SharedRecord.lookup(shared_procedure, data["shared_id"], "Invite")
      return false if record && (only_new || ::Invite.unscoped.exists?(id: record.record_id, dossier_id: dossier.id))

      invite = ::Invite.unscoped.find_by(dossier_id: dossier.id, email:)
      if invite
        # Même personne invitée des deux côtés : la réplique prend l'identifiant de l'origine.
        rename!(shared_procedure, invite, data["shared_id"], record) unless shared_procedure.origin_here?
        return false
      end

      id = ::Invite.insert_all([
        {
          dossier_id: dossier.id, email:, message: data["message"], email_sender: data["email_sender"],
                user_id: ::User.find_by(email:)&.id, created_at: data["created_at"] || Time.current, updated_at: Time.current,
        },
      ], returning: [:id]).rows.first.first
      record ? record.update_columns(record_id: id) : SharedRecord.create!(shared_procedure:, shared_id: data["shared_id"], record_type: "Invite", record_id: id)
      true
    end

    def rename!(shared_procedure, invite, shared_id, record)
      record&.destroy!
      own = SharedRecord.find_or_initialize_by(record_type: "Invite", record_id: invite.id)
      own.update!(shared_procedure:, shared_id:)
    end

    # Une invitation que l'autre instance n'a jamais connue (faite avant la 0.19.0) n'est pas retirée.
    def remove_missing!(shared_procedure, dossier, rows)
      kept_ids = rows.map { _1["shared_id"].to_s }
      kept_emails = rows.map { Accounts.normalize(_1["email"]) }
      invites = ::Invite.unscoped.where(dossier_id: dossier.id).where.not(email: kept_emails)
      known = SharedRecord.where(shared_procedure:, record_type: "Invite", record_id: invites.select(:id)).where.not(shared_id: kept_ids).pluck(:record_id)
      ::Invite.unscoped.where(id: known).destroy_all
    end
  end
end
