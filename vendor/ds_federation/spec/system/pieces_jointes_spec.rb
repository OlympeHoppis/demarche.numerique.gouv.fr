# frozen_string_literal: true

# Pièces jointes d'une démarche partagée : contrôle des dépôts dans l'interface de DN (JPEG, PNG, PDF ou texte,
# 8 Mo au plus) et API des fichiers (/api/file), par laquelle chaque instance va chercher les fichiers de l'autre.
describe "Pièces jointes d'une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }
  let(:pdf_path) { Rails.root.join("spec/fixtures/files/RIB.pdf") }

  before do
    pair_partner!
    fake_partner
  end

  def send_message(procedure, dossier, body, attachment)
    visit messagerie_instructeur_dossier_path(procedure, dossier)
    fill_in "commentaire_body", with: body
    find('input[type="file"][name^="commentaire[piece_jointe]"]').attach_file(attachment)
    click_on "Envoyer le message"
  end

  context "démarche partagée depuis A" do
    let!(:dossier) do
      DsFederation::Sharing.share!(procedure, partner)
      create(:dossier, :en_construction, :with_individual, procedure:)
    end

    before { login_as instructeur.user, scope: :user }

    scenario "un PDF joint à un message est annoncé à B, qui le télécharge par l'API des fichiers (requête signée seulement)" do
      send_message(procedure, dossier, "Voici le RIB demandé.", pdf_path)
      expect(page).to have_text("Message envoyé")

      deliver_to_partner(procedure)
      message = fake_partner.last_dossier_snapshot["commentaires"].find { it["body"] == "Voici le RIB demandé." }
      file = message["attachments"].sole
      expect(file).to include("filename" => "RIB.pdf", "content_type" => "application/pdf")

      token = CGI.escape(file["signed_id"])
      status, metadata = partner_request(:get, "/api/file/#{token}/metadata")
      expect(status).to eq(200)
      expect(metadata).to include("filename" => "RIB.pdf", "byte_size" => File.size(pdf_path),
                                  "sha256" => Digest::SHA256.file(pdf_path).hexdigest)

      status, content = partner_request(:get, "/api/file/#{token}/content", raw: true)
      expect(status).to eq(200)
      expect(content.b).to eq(File.binread(pdf_path))

      status, = partner_request(:get, "/api/file/#{token}/content", raw: true, signed: false)
      expect(status).to eq(401)
    end

    scenario "un fichier Word joint à un message est refusé avec un message, et rien ne part vers B" do
      docx = Rails.root.join("tmp/lettre-#{SecureRandom.hex(4)}.docx")
      File.binwrite(docx, "PK\x03\x04#{'x' * 200}")
      send_message(procedure, dossier, "Voici la lettre.", docx)

      expect(page).to have_text("n’est pas accepté pour cette démarche : formats autorisés JPEG, PNG, PDF ou texte")
      expect(dossier.commentaires.where(body: "Voici la lettre.")).to be_empty
      deliver_to_partner(procedure)
      expect(fake_partner.event_types.grep(/\Adossier\./)).to be_empty
    ensure
      FileUtils.rm_f(docx) if docx
    end
  end

  scenario "démarche partagée depuis B : A va chercher chez B le PDF d'un message, et écarte un fichier Word" do
    replica, shared = create_replica_from_partner!(procedure)
    template = create(:dossier, :en_construction, :with_individual, procedure:)
    pdf = fake_partner.serve_file(name: "piece_jointe", filename: "statuts.pdf", content: File.binread(pdf_path), content_type: "application/pdf")
    word = fake_partner.serve_file(name: "piece_jointe", filename: "budget.docx", content: "PK\x03\x04#{'x' * 200}",
                                   content_type: "application/vnd.openxmlformats-officedocument.wordprocessingml.document")
    snapshot = partner_dossier_snapshot(template, commentaires: [
      { body: "Statuts de l'association", attachments: [pdf] },
      { body: "Budget prévisionnel", attachments: [word] },
    ])

    expect(send_from_partner(shared, ["dossier.application_submitted", { snapshot: }])).to eq(["accepted"])
    expect(shared.inbox_events.pluck(:status)).to eq(["applied"])
    expect(a_request(:get, %r{instance-b\.test/api/file/#{pdf['signed_id']}/content})).to have_been_made.once

    copy = Dossier.joins(:revision).find_by!(procedure_revisions: { procedure_id: replica.id })
    login_as instructeur.user, scope: :user
    visit messagerie_instructeur_dossier_path(replica, copy)
    expect(page).to have_text("Statuts de l'association")
    expect(page).to have_text("statuts.pdf")
    expect(page).to have_text("Budget prévisionnel")
    expect(page).not_to have_text("budget.docx")

    login_as administrateur.user, scope: :user
    visit ds_federation_procedure_share_path(replica)
    expect(page).to have_text("Fichiers non recopiés")
    expect(page).to have_text("budget.docx")
  end
end
