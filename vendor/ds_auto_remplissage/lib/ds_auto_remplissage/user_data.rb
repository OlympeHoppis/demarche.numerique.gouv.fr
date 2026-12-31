# frozen_string_literal: true

require "digest"

module DsAutoRemplissage
  # Cas prévus, sans panne : usager sans courriel Keycloak, absent de l'annuaire ou sans compte dans le service.
  class NotConcerned < Failure; end
  # Compte à créer, ou conditions d'utilisation à accepter : l'usager peut y remédier.
  class NoAccount < NotConcerned; end

  # Données d'un usager dans le service : courriel, puis UID, puis compte, puis blocs de données.
  # La première étape qui échoue arrête tout (Failure). Aucun message ne contient de donnée personnelle.
  module UserData
    UID_TTL = 4.hours
    ACCOUNT_READY = "ACCEPTED"

    module_function

    # { "identifiant de bloc" => { "nom de la donnée" => "valeur" } }
    def fetch(user, block_ids)
      uid = uid_of(user)
      check_account!(uid)
      block_ids.zip(in_threads(block_ids) { |id| values(Api.data_block(uid, id)) }).to_h
    end

    # Gardé quelques heures sur le serveur, par compte et par courriel : jamais dans le navigateur.
    def uid_of(user)
      mail = mail_of(user)
      raise NotConcerned, "pas de courriel Keycloak vérifié" if mail.blank?

      key = "ds_auto_remplissage:uid:#{user.id}:#{Digest::SHA256.hexdigest(mail)}"
      Rails.cache.read(key) || Annuaire.uid(mail).tap do |uid|
        raise NotConcerned, "courriel absent de l'annuaire" if uid.nil?

        Rails.cache.write(key, uid, expires_in: UID_TTL)
      end
    end

    # Seul un courriel vérifié par Keycloak désigne la bonne personne : un autre donnerait accès aux données d'autrui.
    def mail_of(user)
      return user.email unless DsAutoRemplissage.config.keycloak_required
      return unless defined?(::DsKeycloak) && ::DsKeycloak.enabled? && ::DsKeycloak.config.require_verified_email

      user.email if ::DsKeycloak::Identity.table_exists? && ::DsKeycloak::Identity.exists?(user_id: user.id)
    end

    def check_account!(uid)
      account = in_threads([uid]) { Api.account(it) }.first
      status = account["touaStatus"] if account.is_a?(Hash)
      raise NoAccount, "conditions d'utilisation du service non acceptées" unless status == ACCOUNT_READY
    rescue Failure => e
      raise e unless e.status == 404

      raise NoAccount, "pas de compte dans le service"
    end

    # Plusieurs valeurs pour une donnée : la première, par « order » croissant.
    def values(block)
      raise Failure, "bloc de données : format inattendu" unless block.is_a?(Hash) && block["dataList"].is_a?(Array)

      block["dataList"].grep(Hash).filter { |data| data["type"] == Catalogue::DATA_TYPE }.to_h do |data|
        first = Array(data["values"]).grep(Hash).min_by { |value| value["order"]&.to_i || Float::INFINITY }
        [data["name"].to_s, first && first["value"].to_s]
      end
    end

    # Appels simultanés, dans le même budget de temps. L'adresse de ces appels contient l'UID : dans un fil à part,
    # Sentry ne la rattache pas aux traces de la requête.
    def in_threads(items)
      deadline = Http.deadline
      threads = items.map do |item|
        Thread.new do
          Thread.current.report_on_exception = false
          Http.until(deadline) { yield item }
        end
      end
      threads.map(&:value)
    end
  end
end
