# frozen_string_literal: true

require_relative "test_helper"

# Adresse e-mail gérée par Keycloak : pas de changement depuis le profil DN.
class ProfileEmailGuardTest < FederationTest
  setup { @session = ActionDispatch::Integration::Session.new(Rails.application) }

  def request(method, path, **options)
    @session.process(method, path, **options)
    @session.response
  end

  test "changement d'adresse et acceptation de fusion refusés, retour au profil" do
    response = request(:patch, "/update_email", params: { user: { email: "nouvelle@example.org" } })
    assert_equal 303, response.status
    assert_equal "/profil", response.headers["location"]
    assert_equal 303, request(:post, "/accept_merge").status
    assert_equal 403, request(:patch, "/update_email", as: :json).status
  end

  test "le reste du profil n'est pas concerné" do
    assert_equal 404, request(:get, "/profil").status
    assert_equal 404, request(:patch, "/profil/mot-de-passe").status
  end
end
