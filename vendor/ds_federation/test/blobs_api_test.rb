# frozen_string_literal: true

require "test_helper"

class BlobsApiTest < FederationTest
  setup do
    @procedure = create_procedure!
    @shared = share!(@procedure)
    @dossier = create_dossier!(procedure: @procedure)
    @blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("A" * 300_000), filename: "piece.pdf", content_type: "application/pdf")
    ActiveStorage::Attachment.create!(name: "justificatif_motivation", record: @dossier, blob: @blob)
    @session = ActionDispatch::Integration::Session.new(Rails.application)
  end

  def get_blob(token_value)
    path = "/api/federation/blobs/#{token_value}"
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :get, path: path) }
    @session.get(path, headers: { "Authorization" => "Bearer #{jwt}" })
    @session.response
  end

  test "fichier d'un dossier partagé : envoyé en flux" do
    response = get_blob(DsFederation::BlobToken.generate(@blob))
    assert_equal 200, response.status
    assert_equal 300_000, response.body.bytesize
    assert_equal "300000", response.headers["Content-Length"]
    assert_nil response.headers["ETag"], "le corps n'a pas été mis en mémoire pour calculer un ETag"
  end

  test "fichier hors démarche partagée : 404" do
    other = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("privé"), filename: "x.pdf")
    assert_equal 404, get_blob(DsFederation::BlobToken.generate(other)).status
  end

  test "jeton invalide : 404" do
    assert_equal 404, get_blob("n'importe-quoi").status
  end

  test "requête sans jeton signé : 401" do
    @session.get("/api/federation/blobs/#{DsFederation::BlobToken.generate(@blob)}")
    assert_equal 401, @session.response.status
  end

  test "lot d'événements mal formé : 400" do
    path = "/api/federation/shared_procedures/#{@shared.shared_id}/events"
    body = JSON.generate(events: ["texte"])
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :post, path: path, body: body) }
    @session.post(path, params: body, headers: { "Authorization" => "Bearer #{jwt}", "Content-Type" => "application/json" })
    assert_equal 400, @session.response.status
  end
end
