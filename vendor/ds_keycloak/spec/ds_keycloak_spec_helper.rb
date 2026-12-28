# frozen_string_literal: true

# Table de la gem : absente du schéma de DN (db/schema.rb), créée ici dans la base de test si besoin.
# Une migration déjà passée (table déjà là) est annulée en bloc par sa transaction.
ActiveRecord::Migration.suppress_messages do
  Dir[File.expand_path("../db/migrate/*.rb", __dir__)].sort.each do |file|
    require file
    migration = File.basename(file, ".rb").sub(/\A\d+_/, "").camelize.constantize.new
    ActiveRecord::Base.transaction { migration.migrate(:up) }
  rescue ActiveRecord::StatementInvalid => e
    raise unless e.cause in PG::DuplicateTable | PG::DuplicateColumn
  end
end
ActiveRecord::Base.descendants.each(&:reset_column_information)

# Royaume Keycloak simulé par WebMock : découverte, clés, jetons et userinfo.
module DsKeycloakSpecHelpers
  ISSUER = "https://sso.test/realms/dn"
  OIDC = "#{ISSUER}/protocol/openid-connect"
  SIGNING_KEY = OpenSSL::PKey::RSA.generate(2048)

  def stub_keycloak(email: "agent@exemple.fr", email_verified: true, sub: "kc-sub-1", amr: nil, acr: "1", groups: nil, sid: nil)
    stub_request(:get, "#{ISSUER}/.well-known/openid-configuration").to_return_json(body: {
      issuer: ISSUER,
      authorization_endpoint: "#{OIDC}/auth",
      token_endpoint: "#{OIDC}/token",
      userinfo_endpoint: "#{OIDC}/userinfo",
      end_session_endpoint: "#{OIDC}/logout",
      jwks_uri: "#{OIDC}/certs",
      response_types_supported: ["code"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256"],
    })
    stub_request(:get, "#{OIDC}/certs").to_return_json(body: JSON::JWK::Set.new(signing_jwk.normalize.merge(kid: signing_jwk[:kid])))

    @keycloak_token_requests = []
    stub_request(:post, "#{OIDC}/token").to_return do |request|
      @keycloak_token_requests << request
      claims = { iss: ISSUER, aud: "demarches", sub:, nonce: @keycloak_nonce, acr:, amr:, groups:, sid:, exp: 5.minutes.from_now.to_i, iat: Time.current.to_i }.compact
      body = { access_token: "kc-access", token_type: "Bearer", expires_in: 300, id_token: JSON::JWT.new(claims).sign(signing_jwk, :RS256).to_s }
      { status: 200, body: body.to_json, headers: { "Content-Type" => "application/json" } }
    end
    stub_request(:get, "#{OIDC}/userinfo").with(headers: { "Authorization" => "Bearer kc-access" })
      .to_return_json(body: { sub:, email:, email_verified:, given_name: "Camille", family_name: "Agent" })
  end

  def signing_jwk = @signing_jwk ||= JSON::JWK.new(SIGNING_KEY).tap { it[:kid] = "kc-key-1" }

  # Suit la redirection vers Keycloak et revient sur /keycloak/callback comme le ferait le navigateur.
  def keycloak_round_trip(start_path = "/keycloak/login", state: nil)
    get start_path
    # Pages de DN qui mémorisent la démarche avant de renvoyer vers l'ancienne adresse FranceConnect.
    get response.location while response.redirect? && response.location.start_with?("http://www.example.com/")
    expect(response).to redirect_to(a_string_starting_with("#{OIDC}/auth?"))
    query = Rack::Utils.parse_query(URI(response.location).query)
    @keycloak_nonce = query.fetch("nonce")
    get "/keycloak/callback", params: { code: "kc-code", state: state || query.fetch("state") }
    query
  end
end

RSpec.configure do |config|
  config.include DsKeycloakSpecHelpers
  config.before { Rails.cache.delete("ds_keycloak:discovery:#{DsKeycloakSpecHelpers::ISSUER}") }
end
