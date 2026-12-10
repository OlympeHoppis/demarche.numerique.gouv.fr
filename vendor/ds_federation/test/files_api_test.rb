# frozen_string_literal: true

require "test_helper"

# API des fichiers (/api/file) : métadonnées puis contenu, règles d'échange.
class FilesApiTest < FederationTest
  PDF = "%PDF-1.4\n#{'A' * 300_000}\n%%EOF".b

  setup do
    @procedure = create_procedure!
    @shared = share!(@procedure)
    @dossier = create_dossier!(procedure: @procedure)
    @blob = attach!(PDF, "piece.pdf", "application/pdf")
    @session = ActionDispatch::Integration::Session.new(Rails.application)
  end

  def attach!(content, filename, content_type)
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: filename, content_type: content_type, identify: false)
    ActiveStorage::Attachment.create!(name: "justificatif_motivation", record: @dossier, blob: blob)
    blob
  end

  def signed_get(path)
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :get, path: path) }
    @session.get(path, headers: { "Authorization" => "Bearer #{jwt}" })
    @session.response
  end

  def token(blob = @blob) = CGI.escape(DsFederation::BlobToken.generate(blob))

  test "métadonnées : description et empreintes du fichier" do
    response = signed_get("/api/file/#{token}/metadata")
    assert_equal 200, response.status
    meta = JSON.parse(response.body)
    assert_equal "piece.pdf", meta["filename"]
    assert_equal "application/pdf", meta["content_type"]
    assert_equal PDF.bytesize, meta["byte_size"]
    assert_equal Digest::SHA256.hexdigest(PDF), meta["sha256"]
    assert_equal @blob.checksum, meta["checksum_md5"]
  end

  test "contenu : corps brut envoyé en flux, avec son empreinte" do
    response = signed_get("/api/file/#{token}/content")
    assert_equal 200, response.status
    assert_equal "application/pdf", response.media_type
    assert_equal PDF, response.body.b
    assert_equal PDF.bytesize.to_s, response.headers["Content-Length"]
    assert_equal Digest::SHA256.hexdigest(PDF), response.headers["X-Content-SHA256"]
    assert_nil response.headers["ETag"], "le corps n'a pas été mis en mémoire pour calculer un ETag"
  end

  test "type non autorisé : 415 avec un message explicite" do
    docx = attach!("PK\x03\x04 contenu", "lettre.docx", "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
    response = signed_get("/api/file/#{token(docx)}/metadata")
    assert_equal 415, response.status
    assert_equal "file_type_not_allowed", JSON.parse(response.body)["error"]
    assert_match(/non autorisé/, JSON.parse(response.body)["detail"])
  end

  test "fichier de plus de 8 Mo : 413" do
    big = attach!("%PDF-" + ("x" * (8 * 1024 * 1024)), "gros.pdf", "application/pdf")
    response = signed_get("/api/file/#{token(big)}/content")
    assert_equal 413, response.status
    assert_equal "file_too_large", JSON.parse(response.body)["error"]
  end

  test "contenu différent du type annoncé : 422" do
    fake = attach!("MZ exécutable", "faux.pdf", "application/pdf")
    response = signed_get("/api/file/#{token(fake)}/content")
    assert_equal 422, response.status
    assert_equal "file_content_mismatch", JSON.parse(response.body)["error"]
  end

  test "fichier hors démarche partagée, jeton invalide : 404 ; sans jeton signé : 401" do
    other = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(PDF), filename: "x.pdf", content_type: "application/pdf")
    assert_equal 404, signed_get("/api/file/#{token(other)}/metadata").status
    assert_equal 404, signed_get("/api/file/n-importe-quoi/metadata").status
    @session.get("/api/file/#{token}/content")
    assert_equal 401, @session.response.status
  end

  test "l'ancien point d'accès /api/federation/blobs n'existe plus" do
    assert_equal 404, signed_get("/api/federation/blobs/#{token}").status
  end

  test "aucun fichier ne peut être poussé : envoi d'événements en multipart refusé" do
    path = "/api/federation/shared_procedures/#{@shared.shared_id}/events"
    body = "--x\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.pdf\"\r\n\r\n%PDF-\r\n--x--\r\n"
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :post, path: path, body: body) }
    @session.post(path, params: body, headers: { "Authorization" => "Bearer #{jwt}", "Content-Type" => "multipart/form-data; boundary=x" })
    assert_equal 415, @session.response.status
  end

  test "lot d'événements mal formé : 400" do
    path = "/api/federation/shared_procedures/#{@shared.shared_id}/events"
    body = JSON.generate(events: ["texte"])
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :post, path: path, body: body) }
    @session.post(path, params: body, headers: { "Authorization" => "Bearer #{jwt}", "Content-Type" => "application/json" })
    assert_equal 400, @session.response.status
  end
end
