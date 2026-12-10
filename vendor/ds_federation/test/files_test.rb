# frozen_string_literal: true

require "test_helper"

class FilesTest < FederationTest
  class FakeDownloadClient
    def initialize(content) = @content = content

    def download(_path, max_bytes: nil)
      raise DsFederation::Client::Failure.new("trop gros", status: 413) if max_bytes && @content.bytesize > max_bytes

      file = Tempfile.new("t", binmode: true)
      file.write(@content)
      file.rewind
      file
    end
  end

  def file_entry(content, checksum: Digest::MD5.base64digest(content))
    { "name" => "pdf", "signed_id" => "jeton", "filename" => "a.pdf", "content_type" => "application/pdf",
      "byte_size" => content.bytesize, "checksum" => checksum }
  end

  def with_client(content, &block)
    @partner.stub(:client, FakeDownloadClient.new(content), &block)
  end

  test "téléchargement vérifié par empreinte, marqué comme reçu de l'instance d'origine" do
    with_client("contenu") do
      blob = DsFederation::Files.download!(@partner, file_entry("contenu"))
      assert_equal "contenu", blob.download
      assert_equal "instance-b.test", blob.reload.metadata[DsFederation::Files::ORIGIN_METADATA]
    end
  end

  test "empreinte différente : refusé" do
    with_client("autre contenu") do
      assert_raises(DsFederation::Files::Failure) do
        DsFederation::Files.download!(@partner, file_entry("autre contenu", checksum: Digest::MD5.base64digest("x")))
      end
    end
  end

  test "un fichier local de même empreinte n'est réutilisé que s'il vient de la même instance" do
    local = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("secret"), filename: "local.pdf")
    assert_nil DsFederation::Files.reuse_blob(@partner, file_entry("secret"))

    with_client("secret") do
      received = DsFederation::Files.download!(@partner, file_entry("secret"))
      assert_equal received, DsFederation::Files.reuse_blob(@partner, file_entry("secret"))
      assert_not_equal local, received
    end
  end
end
