# frozen_string_literal: true

module DsKeycloak
  # Lien entre une session Keycloak (`sid`) et la session DN qu'elle a ouverte (UserSession), pour la déconnexion
  # demandée par Keycloak. Les autres sessions de la personne ne sont pas touchées.
  class Session < ::ApplicationRecord
    self.table_name = "ds_keycloak_sessions"

    # Session DN ouverte par Keycloak. Les liens de la même personne vers des sessions finies sont supprimés au passage.
    def self.remember!(user_session, auth)
      return if user_session.nil? || !table_exists?

      user_id = user_session.sessionable_id
      where(user_id:).where.not(user_session_id: ::UserSession.usable.select(:id)).delete_all
      create!(user_session_id: user_session.id, user_id:, sub: auth.sub, sid: auth.sid)
    end

    # Session fermée dans Keycloak : une seule si le jeton donne son `sid`, sinon toutes celles de la personne (`sub`).
    # Renvoie le nombre de sessions DN fermées.
    def self.close!(sub:, sid:)
      return 0 unless table_exists?

      sessions = sid.present? ? where(sid:) : where(sub:)
      sessions = sessions.where(sub:) if sub.present?
      ids = sessions.pluck(:user_session_id)
      return 0 if ids.empty?

      ::UserSession.where(id: ids).revoke_all!(:sign_out).tap { sessions.delete_all }
    end
  end
end
