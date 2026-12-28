# frozen_string_literal: true

module DsFederation
  module Hooks
    # Fusion de comptes (User#merge) : DS déplace les dossiers sans callback.
    module UserHooks
      def merge(old_user)
        ids = DsFederation::Current.applying? ? [] : DsFederation::Accounts.shared_dossiers(old_user.id).pluck(:id)
        previous = old_user.email
        result = super
        ActiveRecord.after_all_transactions_commit { DsFederation::Accounts.resend_dossiers!(ids, id, previous) }
        result
      end
    end

    # Changement d'adresse et fusion de comptes.
    module Users
      # Changement d'adresse e-mail d'un usager (après confirmation) et fusion de comptes :
      # ses dossiers partagés sont renvoyés tout de suite, avec l'ancienne adresse.
      def install_user_hooks!
        return warn_missing("User") unless defined?(::User)

        once(::User, :email_change) do
          ::User.after_update_commit do
            next if DsFederation::Current.applying? || !saved_change_to_attribute?("email")

            previous = saved_change_to_attribute("email").first
            ids = DsFederation::Accounts.shared_dossiers(id).pluck(:id)
            DsFederation::Accounts.resend_dossiers!(ids, id, previous)
          rescue StandardError => e
            Rails.logger.error("[ds_federation] changement d'adresse du compte #{id} : #{e.class} #{e.message}")
          end
        end
        ::User.prepend(UserHooks) if ::User.method_defined?(:merge) && !(::User < UserHooks)
      end
    end
  end
end
