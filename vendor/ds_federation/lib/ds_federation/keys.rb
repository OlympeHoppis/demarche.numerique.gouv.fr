# frozen_string_literal: true

require "openssl"

module DsFederation
  # Clés de signature de l'instance (ECDSA P-256, algorithme JWT ES256).
  module Keys
    ALGORITHM = "ES256"

    module_function

    def generate_pem
      OpenSSL::PKey::EC.generate("prime256v1").to_pem
    end

    def private_key
      @private_key = nil if @private_key_pem != DsFederation.config.private_key_pem
      @private_key_pem = DsFederation.config.private_key_pem
      @private_key ||= begin
        raise Error, "DS_FEDERATION_PRIVATE_KEY n'est pas définie" if @private_key_pem.blank?
        OpenSSL::PKey::EC.new(@private_key_pem)
      end
    end

    def jwk(key = private_key)
      JWT::JWK.new(key, { use: "sig", alg: ALGORITHM }, kid_generator: ::JWT::JWK::Thumbprint)
    end

    # JWKS publique, publiée par GET /instance.
    def public_jwks(key = private_key)
      { keys: [jwk(key).export] }
    end

    # Empreintes (RFC 7638) des clés d'une JWKS, recalculées à partir des clés et non lues dans leur « kid ».
    def fingerprints(jwks = public_jwks)
      JWT::JWK::Set.new(jwks.deep_stringify_keys).map { JWT::JWK::Thumbprint.new(_1).generate }
    end
  end
end
