# frozen_string_literal: true

module DsFederation
  # Comptes rapprochés par e-mail entre les instances. Un compte absent ici est créé
  # sans mot de passe utilisable (compte miroir) : la personne s'y connecte en le réinitialisant.
  module Accounts
    class Failure < Error; end

    module_function

    def unusable_password
      "#{SecureRandom.base58(40)}aA1!"
    end

    def normalize(email)
      email.to_s.strip.downcase
    end

    # Compte renommé quand l'usager a changé d'adresse (ou fusionné ses comptes) sur l'instance partenaire :
    # seulement si le compte local porte l'ancienne adresse, que la nouvelle est libre ici et que le compte
    # n'a aucun rôle d'agent (instructeur, expert, administrateur, gestionnaire). Sinon, le dossier est
    # transféré vers un compte à la nouvelle adresse, comme avant. Désactivable : DS_FEDERATION_RENAME_ACCOUNTS=false.
    def follow_email_change!(user, previous_email, new_email)
      return false unless DsFederation.config.rename_accounts
      previous_email = normalize(previous_email)
      new_email = normalize(new_email)
      return false if previous_email.blank? || new_email.blank? || previous_email == new_email
      return false unless normalize(user.email) == previous_email
      return false if ::User.where.not(id: user.id).exists?(email: new_email)
      return false if agent?(user)

      columns = { email: new_email }
      columns[:unconfirmed_email] = nil if user.has_attribute?(:unconfirmed_email)
      user.update_columns(columns)
      Rails.logger.info("[ds_federation] compte usager #{user.id} renommé suite au changement d'adresse sur l'instance partenaire")
      true
    end

    def agent?(user)
      %i[instructeur expert administrateur gestionnaire].any? { user.respond_to?(_1) && user.public_send(_1).present? }
    end

    # Dossiers partagés (déposés) d'un usager.
    def shared_dossiers(user_ids)
      procedure_ids = SharedProcedure.active.pluck(:procedure_id)
      return ::Dossier.none if procedure_ids.empty?

      ::Dossier.where(user_id: user_ids, revision_id: ::ProcedureRevision.where(procedure_id: procedure_ids).select(:id))
               .where.not(state: "brouillon")
    end

    # Renvoie tout de suite les dossiers partagés concernés, avec l'ancienne adresse.
    def resend_dossiers!(dossier_ids, user_id, previous_email)
      return if dossier_ids.empty?

      Current.set(previous_user_emails: { user_id => previous_email }) do
        ::Dossier.where(id: dossier_ids).find_each { Publisher.dossier_changed(_1, "user_email_changed") }
      end
    end

    def find_or_create_user!(email)
      email = normalize(email)
      raise Failure, "adresse e-mail absente" if email.blank?

      ::User.find_by(email: email) ||
        ::User.create_with(password: unusable_password, confirmed_at: Time.current).find_or_create_by!(email: email)
    end

    # Instructeur retrouvé par e-mail, créé au besoin. nil si DS ne sait pas le créer.
    def find_or_create_instructeur(email)
      email = normalize(email)
      return nil if email.blank? || !defined?(::Instructeur)

      user = ::User.find_by(email: email)
      return user.instructeur if user&.try(:instructeur)
      return nil unless ::User.respond_to?(:create_or_promote_to_instructeur)

      ::User.create_or_promote_to_instructeur(email, unusable_password)&.try(:instructeur)
    end

    # Expert existant (sans création).
    def find_expert(email)
      return nil unless defined?(::Expert)

      ::User.find_by(email: normalize(email))&.try(:expert)
    end

    def find_or_create_expert!(email)
      email = normalize(email)
      raise Failure, "avis sans expert" if email.blank?

      expert = find_expert(email)
      expert ||= ::User.create_or_promote_to_expert(email, unusable_password)&.try(:expert) || find_expert(email)
      raise Failure, "expert #{email} non créé" if expert.nil?

      expert
    end

    def find_or_create_administrateur!(email)
      email = normalize(email)
      user = ::User.find_by(email: email)
      user = ::User.create_or_promote_to_administrateur(email, unusable_password) if user.nil? || user.administrateur.nil?
      raise Failure, "administrateur #{email} : #{user.errors.full_messages.to_sentence}" if user.administrateur.nil?

      user.administrateur
    end
  end
end
