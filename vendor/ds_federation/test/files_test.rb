# frozen_string_literal: true

require "test_helper"

# Récupération d'un fichier chez l'instance d'origine : contrôles avant, pendant et après.
class FilesTest < FederationTest
  PDF = "%PDF-1.7\ncontenu\n%%EOF".b

  # Client simulé : contenu, en-têtes et erreur réglables.
  class FakeFileClient
    attr_reader :calls

    def initialize(content:, headers: {}, error: nil)
      @content = content
      @headers = headers
      @error = error
      @calls = []
    end

    def file_content(token, max_bytes:)
      @calls << [:content, token]
      raise @error if @error
      raise DsFederation::Client::Failure.new("trop gros", status: 413) if @content.bytesize > max_bytes

      file = Tempfile.new("t", binmode: true)
      file.write(@content)
      file.rewind
      [file, { "content_type" => "application/pdf", "sha256" => Digest::SHA256.hexdigest(@content) }.merge(@headers)]
    end
  end

  def entry(content = PDF, **overrides)
    {
      "name" => "pdf", "signed_id" => "jeton", "filename" => "a.pdf", "content_type" => "application/pdf",
      "byte_size" => content.bytesize, "checksum" => Digest::MD5.base64digest(content),
    }.merge(overrides.transform_keys(&:to_s))
  end

  def with_client(client, &block)
    @partner.stub(:client, client, &block)
  end

  def attach(file)
    DsFederation::Current.set(file_notes: []) do
      result = DsFederation::Files.attach_one!(@partner, "Dossier", 1, file, {})
      [result, DsFederation::Current.file_notes]
    end
  end

  test "un seul appel (contenu), fichier vérifié et marqué comme reçu de l'instance d'origine" do
    client = FakeFileClient.new(content: PDF)
    with_client(client) do
      blob = DsFederation::Files.download!(@partner, entry)
      assert_equal PDF, blob.download
      assert_equal "instance-b.test", blob.reload.metadata[DsFederation::Files::ORIGIN_METADATA]
      assert_equal Digest::SHA256.hexdigest(PDF), blob.metadata["sha256"]
    end
    assert_equal [:content], client.calls.map(&:first)
  end

  test "type non autorisé ou fichier trop gros : non recopié, sans appel réseau, et noté" do
    client = FakeFileClient.new(content: PDF)
    with_client(client) do
      result, notes = attach(entry(filename: "lettre.docx", content_type: "application/msword"))
      assert_nil result
      assert_match(/non autorisé/, notes.first)
      result, notes = attach(entry(byte_size: 9 * 1024 * 1024))
      assert_nil result
      assert_match(/limite de 8,0 Mo/, notes.first)
    end
    assert_empty client.calls
  end

  test "extension incohérente avec le type : refusé" do
    _, notes = attach(entry(filename: "a.exe"))
    assert_match(/extension/, notes.first)
  end

  test "refus de règle par l'instance d'origine : non recopié, noté" do
    error = DsFederation::Client::Failure.new("refusé", status: 415, body: { "error" => "file_type_not_allowed" })
    with_client(FakeFileClient.new(content: PDF, error: error)) do
      result, notes = attach(entry)
      assert_nil result
      assert_equal 1, notes.size
    end
  end

  test "contenu reçu différent de l'annonce : erreur d'intégrité explicite" do
    with_client(FakeFileClient.new(content: PDF)) do
      error = assert_raises(DsFederation::Files::IntegrityError) { DsFederation::Files.download!(@partner, entry(byte_size: PDF.bytesize + 1)) }
      assert_match(/octets reçus au lieu de #{PDF.bytesize + 1}/, error.message)
      assert error.transient?, "nouvel essai automatique"
    end
    with_client(FakeFileClient.new(content: PDF, headers: { "content_type" => "image/png" })) do
      error = assert_raises(DsFederation::Files::IntegrityError) { DsFederation::Files.download!(@partner, entry) }
      assert_match(%r{type image/png reçu au lieu de application/pdf}, error.message)
    end
    with_client(FakeFileClient.new(content: PDF, headers: { "sha256" => nil })) do
      error = assert_raises(DsFederation::Files::IntegrityError) { DsFederation::Files.download!(@partner, entry) }
      assert_match(/SHA-256 absente/, error.message)
    end
  end

  test "contenu altéré : empreinte SHA-256 différente" do
    client = FakeFileClient.new(content: PDF)
    def client.file_content(*)
      file = Tempfile.new("t", binmode: true)
      file.write("%PDF-1.7\nCONTENU\n%%EOF")
      file.rewind
      [file, { "sha256" => Digest::SHA256.hexdigest(PDF) }]
    end
    with_client(client) do
      error = assert_raises(DsFederation::Files::IntegrityError) { DsFederation::Files.download!(@partner, entry) }
      assert_match(/SHA-256/, error.message)
    end
  end

  test "contenu qui n'est pas du type annoncé : refusé" do
    fake = "MZ pas un pdf".b
    with_client(FakeFileClient.new(content: fake)) do
      result, notes = attach(entry(fake))
      assert_nil result
      assert_match(/ne correspond pas au type/, notes.first)
    end
  end

  test "texte : accepté s'il ne contient pas de caractères de contrôle" do
    assert DsFederation::FilePolicy.text?(StringIO.new("Bonjour,\r\n\tligne é\n"))
    assert_not DsFederation::FilePolicy.text?(StringIO.new("bin\x00aire"))
  end

  test "un fichier local de même empreinte n'est réutilisé que s'il vient de la même instance" do
    local = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(PDF), filename: "local.pdf")
    assert_nil DsFederation::Files.reuse_blob(@partner, entry)

    with_client(FakeFileClient.new(content: PDF)) do
      received = DsFederation::Files.download!(@partner, entry)
      assert_equal received, DsFederation::Files.reuse_blob(@partner, entry)
      assert_not_equal local, received
    end
  end
end
