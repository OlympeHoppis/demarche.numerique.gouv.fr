# frozen_string_literal: true

require "test_helper"

class TokenTest < FederationTest
  def issue(path: "/api/federation/ping", body: "{}")
    as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :post, path: path, body: body) }
  end

  test "un jeton signé par le partenaire approuvé est accepté" do
    token = issue
    assert_equal @partner, DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/ping", body: "{}")
  end

  test "corps modifié, chemin ou méthode différents : refusé" do
    token = issue
    assert_raises(DsFederation::Token::Invalid) { DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/ping", body: "{\"x\":1}") }
    token = issue
    assert_raises(DsFederation::Token::Invalid) { DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/autre", body: "{}") }
    token = issue
    assert_raises(DsFederation::Token::Invalid) { DsFederation::Token.verify!(token: token, method: "GET", path: "/api/federation/ping", body: "{}") }
  end

  test "un jeton rejoué est refusé" do
    token = issue
    DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/ping", body: "{}")
    error = assert_raises(DsFederation::Token::Invalid) { DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/ping", body: "{}") }
    assert_match(/déjà utilisé/, error.message)
  end

  test "instance révoquée : refusé" do
    token = issue
    @partner.revoke!
    assert_raises(DsFederation::Token::Invalid) { DsFederation::Token.verify!(token: token, method: "POST", path: "/api/federation/ping", body: "{}") }
  end

  test "appairage en http refusé en production sauf autorisation explicite" do
    Rails.env.stub(:production?, true) do
      assert_raises(DsFederation::Error) { DsFederation::Instance.check_scheme!("http://b.test/api/federation") }
      DsFederation::Instance.check_scheme!("https://b.test/api/federation")
      DsFederation.config.allow_http = true
      DsFederation::Instance.check_scheme!("http://b.test/api/federation")
    ensure
      DsFederation.config.allow_http = false
    end
  end
end
