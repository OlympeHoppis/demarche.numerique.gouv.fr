# frozen_string_literal: true

# Parcours joués dans Chromium, JavaScript de DN compris, là où l'écran en dépend : enregistrement automatique,
# messagerie, fenêtre « Rendre une décision », étiquettes. Les autres fichiers couvrent les règles, sans navigateur.
describe "Démarche partagée dans un navigateur", js: true do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:usager) { users.usager }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, :with_labels, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
    DsFederation::Sharing.share!(procedure, partner)
  end

  def sent_dossier
    deliver_to_partner(procedure)
    fake_partner.last_dossier_snapshot
  end

  scenario "l'usager remplit son brouillon, enregistré tout seul, et le dépose" do
    dossier = create(:dossier, :brouillon, :with_individual, procedure:, user: usager)
    login_as usager, scope: :user

    visit brouillon_dossier_path(dossier)
    fill_in "Nom de l'association", with: "Les amis du quartier"
    wait_for_autosave
    expect(sent_dossier).to be_nil
    click_on "Déposer le dossier"
    expect(page).to have_current_path(merci_dossier_path(dossier))

    sent = sent_dossier
    expect(sent.dig("attributes", "state")).to eq("en_construction")
    expect(sent["champs"].map { it["value"] }).to include("Les amis du quartier")
  end

  context "côté instructeur" do
    let!(:dossier) { create(:dossier, :en_instruction, :with_individual, procedure:, user: usager) }

    before { login_as instructeur.user, scope: :user }

    scenario "la décision prise dans la fenêtre « Rendre une décision » part vers B" do
      visit instructeur_dossier_path(procedure, dossier)
      click_on "Rendre une décision"
      within(".instruction-button") { find_link("Refuser").click }
      fill_in "motivation_refuse", with: "Budget incomplet."
      find("button", text: "Valider la décision").click
      expect(page).to have_text("Le dossier a bien été traité")

      sent = sent_dossier
      expect(sent.dig("attributes", "state")).to eq("refuse")
      expect(sent["traitements"].last).to include("motivation" => "Budget incomplet.")
    end

    scenario "un PDF envoyé seul dans la messagerie part vers B, un fichier Word est refusé" do
      visit messagerie_instructeur_dossier_path(procedure, dossier)
      click_on "Nouveau message"
      expect(page).to have_button("Envoyer le message", disabled: true)
      attach_file("Pièce jointe", Rails.root.join("spec/fixtures/files/RIB.pdf"))
      click_on "Envoyer le message"
      expect(page).to have_text("Message envoyé")

      message = sent_dossier["commentaires"].last
      expect(message["body"]).to be_blank
      expect(message["attachments"].map { it["filename"] }).to eq(["RIB.pdf"])

      Tempfile.create(["lettre", ".docx"]) do |docx|
        docx.binmode
        docx.write("PK\x03\x04#{'x' * 200}")
        docx.flush
        visit messagerie_instructeur_dossier_path(procedure, dossier)
        click_on "Nouveau message"
        attach_file("Pièce jointe", docx.path)
        click_on "Envoyer le message"
        expect(page).to have_text("n’est pas accepté pour cette démarche")
      end
      expect(dossier.commentaires.joins(:piece_jointe_attachments).count).to eq(1)
    end

    scenario "l'étiquette cochée part vers B" do
      visit instructeur_dossier_path(procedure, dossier)
      click_on "Ajouter un label"
      check "À relancer", allow_label_click: true
      wait_until { dossier.reload.labels.map(&:name) == ["À relancer"] }

      expect(sent_dossier["labels"]).to eq(["À relancer"])
    end
  end
end
