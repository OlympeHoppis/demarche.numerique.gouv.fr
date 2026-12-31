# frozen_string_literal: true

module DsAutoRemplissage
  # API REST du service. Tous les appels partent du serveur, jamais du navigateur.
  module Api
    BASE_PATH = "/api/public/administres"

    module_function

    # Blocs de données proposés aux administrateurs, sans aucune donnée d'usager.
    def data_blocks
      get("/bloc-donnees")
    end

    # Compte d'un usager dans le service.
    def account(uid) = get("/#{ERB::Util.url_encode(uid)}")

    # Un bloc, avec les valeurs de cet usager.
    def data_block(uid, block_id) = get("/#{ERB::Util.url_encode(uid)}/bloc-donnees/#{ERB::Util.url_encode(block_id)}")

    def get(path)
      request(path)
    rescue Failure => e
      raise unless e.status == 401 && Wso2.enabled?

      # Jeton révoqué avant son expiration : un nouveau, une seule fois.
      Wso2.invalidate!
      request(path)
    end

    def request(path)
      uri = URI.parse("#{DsAutoRemplissage.config.api_url}#{BASE_PATH}#{path}")
      request = Net::HTTP::Get.new(uri)
      request["Authorization"] = "Bearer #{Wso2.access_token}" if Wso2.enabled?
      request["src-de-donnee_authorization"] = DsAutoRemplissage.config.api_key if DsAutoRemplissage.config.api_key
      Http.json(uri, request)
    rescue URI::InvalidURIError
      raise Failure, "AUTO_REMPLISSAGE_API_URL ou AUTO_REMPLISSAGE_WSO2_TOKEN_URL illisible"
    end
  end
end
