# frozen_string_literal: true

module DsKeycloak
  # Lien entre un compte Keycloak (`sub`, immuable) et un compte DN.
  # Le compte DN est retrouvé par ce lien, puis son adresse est alignée sur celle de Keycloak :
  # dossiers, rôles et historique restent sur le même compte quand l'adresse change.
  class Identity < ::ApplicationRecord
    self.table_name = "ds_keycloak_identities"

    # L'adresse donnée par Keycloak appartient déjà à un autre compte DN : ni connexion, ni fusion.
    EmailTaken = Class.new(StandardError)

    belongs_to :user, class_name: "::User"

    validates :sub, presence: true, uniqueness: true
    validates :user_id, uniqueness: true

    # Compte DN de la personne authentifiée par Keycloak : retrouvé par son `sub`, sinon par son adresse
    # (comptes d'avant 0.2.0, puis rattachés), sinon créé.
    def self.user_for!(auth)
      return find_or_create_user_by_email(auth.email) unless table_exists?

      transaction do
        identity = lock.find_by(sub: auth.sub)
        # Compte DN supprimé depuis (pas de clé étrangère vers users) : le lien est refait.
        if identity && identity.user.nil?
          identity.destroy!
          identity = nil
        end

        user = if identity
          identity.user.tap { sync_email!(it, auth.email) }
        else
          link!(auth)
        end

        where(sub: auth.sub).update_all(given_name: auth.given_name, family_name: auth.family_name, updated_at: Time.current)
        user
      end
    end

    # Prénom et nom Keycloak de l'usager (nil sans connexion Keycloak depuis 0.2.0).
    def self.names_for(user)
      return if user.nil? || !table_exists?

      find_by(user_id: user.id)&.then { [it.given_name, it.family_name] if it.given_name.present? && it.family_name.present? }
    end

    def self.link!(auth)
      user = find_or_create_user_by_email(auth.email)
      # Le compte de cette adresse suit déjà un autre compte Keycloak (dont l'adresse a changé depuis).
      raise EmailTaken if exists?(user_id: user.id)

      transaction(requires_new: true) { create!(user:, sub: auth.sub) }
      user
    rescue ActiveRecord::RecordNotUnique
      # Deux premières connexions simultanées du même compte Keycloak : la seconde reprend le lien créé.
      raise EmailTaken unless exists?(user_id: user.id, sub: auth.sub)

      user
    end

    def self.sync_email!(user, email)
      return if user.email == email
      raise EmailTaken if ::User.where.not(id: user.id).exists?(email:)

      user.skip_reconfirmation!
      user.update!(email:, unconfirmed_email: nil, email_verified_at: Time.current)
      Rails.logger.info("[ds_keycloak] adresse du compte #{user.id} mise à jour depuis Keycloak")
    rescue ActiveRecord::RecordNotUnique
      raise EmailTaken
    end

    # Même rapprochement que ProConnect : par adresse e-mail, compte créé confirmé s'il n'existe pas.
    def self.find_or_create_user_by_email(email)
      user = ::User.find_by(email:)

      if user.nil?
        user = ::User.create!(
          email:,
          password: Devise.friendly_token[0, 20],
          confirmed_at: Time.current,
          email_verified_at: Time.current
        )
        user.after_confirmation
      elsif user.email_verified_at.nil?
        user.update!(email_verified_at: Time.current)
      end

      user
    end
  end
end
