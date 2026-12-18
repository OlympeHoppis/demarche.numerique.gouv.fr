# frozen_string_literal: true

require "digest"
require "securerandom"

module DsFederation
  # Jeton d'authentification entre instances.
  # Chaque requête porte un JWT ES256 de courte durée, signé par l'instance émettrice,
  # qui contient l'empreinte SHA-256 du corps de la requête (claim "bdh") :
  # le corps ne peut pas être modifié en route.
  module Token
    class Invalid < Error; end

    # En-tête qui porte le jeton de l'instance. « Authorization » est réservé au jeton de la passerelle WSO2,
    # que la passerelle consomme ; sans passerelle, le jeton de l'instance y est aussi accepté (protocole 1.3).
    HEADER = "X-DS-Federation-Token"

    # Chemins signés (claim « htu ») : chemin de la requête ramené aux préfixes par défaut, pour qu'une passerelle
    # ou un préfixe différent (DS_FEDERATION_MOUNT_PATH, DS_FEDERATION_FILE_MOUNT_PATH) ne change pas la signature.
    API_PREFIX = "/api/federation"
    FILES_PREFIX = "/api/files"

    module_function

    def issue(audience:, method:, path:, body: "")
      now = Time.now.to_i
      payload = {
        iss: DsFederation.config.instance_id,
        aud: audience,
        iat: now,
        exp: now + DsFederation.config.token_ttl,
        jti: SecureRandom.uuid,
        htm: method.to_s.upcase,
        htu: path,
        bdh: body_digest(body),
      }
      jwk = Keys.jwk
      JWT.encode(payload, jwk.signing_key, Keys::ALGORITHM, kid: jwk.kid)
    end

    # Renvoie l'instance émettrice si le jeton est valide, lève Invalid sinon.
    def verify!(token:, method:, path:, body:)
      raise Invalid, "jeton absent" if token.blank?

      unverified, = JWT.decode(token, nil, false)
      instance = DsFederation::Instance.active.find_by(identifier: unverified["iss"])
      raise Invalid, "instance inconnue ou non approuvée" if instance.nil?

      jwks = JWT::JWK::Set.new(instance.public_jwks.deep_stringify_keys)
      payload, = JWT.decode(token, nil, true,
        algorithms: [Keys::ALGORITHM],
        jwks: jwks,
        aud: DsFederation.config.instance_id, verify_aud: true,
        iss: instance.identifier, verify_iss: true,
        leeway: DsFederation.config.clock_skew,
        required_claims: %w[exp iat jti bdh htm htu])

      raise Invalid, "méthode HTTP différente" if payload["htm"] != method.to_s.upcase
      raise Invalid, "chemin différent" if payload["htu"] != path
      raise Invalid, "empreinte du corps différente" unless ActiveSupport::SecurityUtils.secure_compare(payload["bdh"], body_digest(body))
      if payload["exp"].to_i - payload["iat"].to_i > DsFederation.config.token_ttl
        raise Invalid, "durée de validité trop longue"
      end
      raise Invalid, "jeton déjà utilisé" unless first_use?(instance, payload["jti"])

      instance
    rescue JWT::DecodeError => e
      raise Invalid, e.message
    end

    # Anti-rejeu : un jeton n'est accepté qu'une fois pendant sa durée de validité.
    # S'appuie sur le cache de l'application (Redis en production) ; sans cache partagé,
    # la protection est seulement locale au processus. Une panne du cache ne bloque pas les échanges.
    def first_use?(instance, jti)
      ttl = DsFederation.config.token_ttl + 2 * DsFederation.config.clock_skew
      Rails.cache.write("ds_federation:jti:#{instance.id}:#{jti}", 1, expires_in: ttl, unless_exist: true) != false
    rescue StandardError => e
      Rails.logger.warn("[ds_federation] anti-rejeu indisponible : #{e.class} #{e.message}")
      true
    end

    # Chemin signé d'une requête reçue : préfixe de montage local remplacé par le préfixe par défaut.
    def canonical_path(path)
      config = DsFederation.config
      { config.file_mount_path => FILES_PREFIX, config.mount_path.chomp("/") => API_PREFIX }.each do |mount, prefix|
        return prefix + path.delete_prefix(mount) if path == mount || path.start_with?("#{mount}/")
      end
      path
    end

    def body_digest(body)
      Digest::SHA256.hexdigest(body.to_s)
    end
  end
end
