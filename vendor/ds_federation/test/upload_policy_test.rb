# frozen_string_literal: true

require_relative "test_helper"

# Fichiers déposés dans l'interface pour une démarche partagée : mêmes règles que l'API des fichiers.
class UploadPolicyTest < FederationTest
  PDF = "%PDF-1.4\n1 0 obj\n<<>>\nendobj\n%%EOF\n"
  PNG = "\x89PNG\r\n\x1A\n#{'0' * 32}".b

  setup do
    @procedure = create_procedure!
    @dossier = create_dossier!(procedure: @procedure)
    @champ = Champs::PieceJustificativeChamp.create!(dossier: @dossier, type: "Champs::PieceJustificativeChamp", stable_id: 2)
  end

  # Envoi direct de DS : le fichier est déjà dans le stockage, le formulaire envoie son identifiant signé.
  def direct_upload(content, filename, content_type)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename:, content_type:, identify: false).signed_id
  end

  def attach_to_champ(champ, attachable)
    champ.piece_justificative_file = champ.piece_justificative_file.blobs + [attachable]
    champ.save
  end

  test "démarche partagée : un format hors règle est refusé, avec un message clair" do
    share!(@procedure)

    assert_not attach_to_champ(@champ, direct_upload("PK\x03\x04archive", "dossier.zip", "application/zip"))
    assert @champ.errors.of_kind?(:piece_justificative_file, :ds_federation_file_type_not_allowed)
    I18n.with_locale(:fr) do
      assert_includes @champ.errors.full_messages.join, "« dossier.zip » n’est pas accepté pour cette démarche"
    end
    assert_equal 0, @champ.reload.piece_justificative_file.count
  end

  test "démarche partagée : un PDF conforme est accepté" do
    share!(@procedure)

    assert attach_to_champ(@champ, direct_upload(PDF, "justificatif.pdf", "application/pdf")), @champ.errors.full_messages.inspect
    assert_equal 1, @champ.reload.piece_justificative_file.count
  end

  test "démarche partagée : contenu, extension et taille sont contrôlés" do
    share!(@procedure)

    assert_not attach_to_champ(@champ, direct_upload("pas un pdf", "faux.pdf", "application/pdf"))
    assert @champ.errors.of_kind?(:piece_justificative_file, :ds_federation_file_content_mismatch)

    @champ.reload
    assert_not attach_to_champ(@champ, direct_upload(PNG, "photo.pdf", "image/png"))
    assert @champ.errors.of_kind?(:piece_justificative_file, :ds_federation_file_extension_mismatch)

    @champ.reload
    big = "%PDF-".b + ("0" * 9 * 1024 * 1024)
    assert_not attach_to_champ(@champ, direct_upload(big, "gros.pdf", "application/pdf"))
    assert @champ.errors.of_kind?(:piece_justificative_file, :ds_federation_file_too_large)
    assert_match(/9 (Mo|MB).*8 (Mo|MB)/, @champ.errors.full_messages.join)
  end

  test "le message est traduit en anglais" do
    share!(@procedure)

    I18n.with_locale(:en) do
      assert_not attach_to_champ(@champ, direct_upload("PK\x03\x04", "dossier.zip", "application/zip"))
      assert_includes @champ.errors.full_messages.join, "is not accepted for this procedure"
    end
  end

  test "démarche non partagée : rien ne change" do
    assert attach_to_champ(@champ, direct_upload("PK\x03\x04archive", "dossier.zip", "application/zip"))
  end

  test "les fichiers déjà présents et les copies de fichiers existants ne sont pas contrôlés" do
    attach_to_champ(@champ, direct_upload("PK\x03\x04archive", "ancien.zip", "application/zip"))
    share!(@procedure)

    # Nouveau dépôt conforme à côté d'un ancien fichier hors règle : accepté.
    assert attach_to_champ(@champ.reload, direct_upload(PDF, "nouveau.pdf", "application/pdf")), @champ.errors.full_messages.inspect
    # Copie d'un fichier existant (clonage) : accepté.
    other = Champs::PieceJustificativeChamp.create!(dossier: @dossier, type: "Champs::PieceJustificativeChamp", stable_id: 3)
    assert attach_to_champ(other, @champ.piece_justificative_file.blobs.first)
  end

  test "la réplication n'est pas soumise au contrôle (déjà fait par l'API des fichiers)" do
    share!(@procedure)

    DsFederation::Current.set(applying: true) do
      assert attach_to_champ(@champ, direct_upload("PK\x03\x04", "dossier.zip", "application/zip"))
    end
  end

  test "messagerie : un fichier téléversé hors règle est refusé" do
    share!(@procedure)

    commentaire = Commentaire.new(dossier: @dossier, body: "voici", email: "usager@example.org")
    commentaire.piece_jointe = [{ io: StringIO.new("texte\x00binaire"), filename: "note.txt", content_type: "text/plain" }]
    assert_not commentaire.save
    assert commentaire.errors.of_kind?(:piece_jointe, :ds_federation_file_content_mismatch)

    commentaire.piece_jointe = [{ io: StringIO.new("bonjour\n"), filename: "note.txt", content_type: "text/plain" }]
    assert commentaire.save, commentaire.errors.full_messages.inspect
  end

  test "messagerie : le fichier refusé est retiré, il ne repart pas avec l'envoi suivant" do
    share!(@procedure)

    commentaire = Commentaire.new(dossier: @dossier, body: "voici", email: "usager@example.org")
    commentaire.piece_jointe = [direct_upload(PDF, "bon.pdf", "application/pdf"), direct_upload("PK\x03\x04", "lourd.zip", "application/zip")]
    assert_not commentaire.save
    assert commentaire.errors.of_kind?(:piece_jointe, :ds_federation_file_type_not_allowed)
    assert_equal ["bon.pdf"], commentaire.piece_jointe.map { _1.filename.to_s }, "seul le fichier accepté reste dans le formulaire"

    # Nouvel envoi avec un autre fichier : l'ancien (refusé) ne revient pas.
    commentaire.piece_jointe = commentaire.piece_jointe.blobs + [direct_upload(PNG, "photo.png", "image/png")]
    commentaire.errors.clear
    assert commentaire.save, commentaire.errors.full_messages.inspect
    assert_equal %w[bon.pdf photo.png], commentaire.reload.piece_jointe.map { _1.filename.to_s }.sort
  end

  test "justificatif de décision : contrôlé lors de l'enregistrement du dossier" do
    share!(@procedure)

    @dossier.justificatif_motivation = direct_upload("PK\x03\x04", "decision.zip", "application/zip")
    error = assert_raises(ActiveRecord::RecordInvalid) { @dossier.save! }
    assert_match(/decision\.zip/, error.message)

    # Contrôle des annotations privées par DS (fenêtre de décision) : le refus du justificatif n'y apparaît pas.
    @dossier.justificatif_motivation = direct_upload("PK\x03\x04", "decision.zip", "application/zip")
    assert @dossier.validate(:champs_private_completeness)
    assert_not @dossier.valid?

    @dossier.reload.justificatif_motivation = direct_upload(PDF, "decision.pdf", "application/pdf")
    assert @dossier.save
  end

  test "indications de l'interface restreintes aux formats et à la taille autorisés" do
    @champ.piece_justificative_file.attach(io: StringIO.new(PDF), filename: "a.pdf", content_type: "application/pdf")
    hints = -> { Attachment::Validation.new(attached_file: @champ.reload.piece_justificative_file) }

    assert_includes hints.call.accept_attribute, "application/zip"

    share!(@procedure)
    accept = hints.call.accept_attribute
    assert_includes accept, "application/pdf"
    assert_includes accept, "image/png"
    assert_not_includes accept, "application/zip"
    assert_not_includes hints.call.allowed_extensions, "zip"
    assert_equal DsFederation::FilePolicy::MAX_BYTES, hints.call.max_file_size
  end
end
