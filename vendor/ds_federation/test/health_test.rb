# frozen_string_literal: true

require "test_helper"

# GET /api/federation/health, appelé par la passerelle WSO2 (0.15.0).
class HealthTest < FederationTest
  def get_health
    session = ActionDispatch::Integration::Session.new(Rails.application)
    session.get("/api/federation/health")
    session.response
  end

  test "sans authentification : {\"status\":\"ok\"} avec Content-Length" do
    response = get_health
    assert_equal 200, response.status
    assert_equal({ "status" => "ok" }, JSON.parse(response.body))
    assert_equal response.body.bytesize.to_s, response.headers["Content-Length"]
    assert_equal "application/json", response.media_type
  end

  test "base injoignable ou clé absente : {\"status\":\"ko\"} en 503, sans détail" do
    DsFederation::Instance.connection.stub(:select_value, -> (*) { raise ActiveRecord::ConnectionNotEstablished, "base" }) do
      response = get_health
      assert_equal 503, response.status
      assert_equal '{"status":"ko"}', response.body
      assert_equal "15", response.headers["Content-Length"]
    end
    DsFederation::Keys.stub(:jwk, -> { raise DsFederation::Error, "clé" }) do
      assert_equal 503, get_health.status
    end
  end
end
