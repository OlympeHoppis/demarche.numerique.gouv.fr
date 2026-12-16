# frozen_string_literal: true

# Avis d'experts sur une démarche partagée, dans les deux sens : l'expert répond dans l'interface de DN
# sur l'instance A, et l'instance B reçoit la demande et la réponse (pièce jointe comprise).
describe "Avis d'experts sur une démarche partagée" do
  let(:administrateur) { administrateurs.default }
  let(:instructeur) { administrateur.user.instructeur }
  let(:procedure) do
    create(:procedure, :published, :with_service, :with_zone, :for_individual, libelle: "Aide aux associations",
           public_type_de_champs: [{ type: :text, libelle: "Nom de l'association" }],
           instructeurs: [instructeur], administrateur:)
  end
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
  end

  def answer_avis(avis, answer, attachment: nil)
    visit expert_all_avis_path
    expect(page).to have_text("1 avis à donner")
    visit instruction_expert_avis_path(avis.procedure, avis)
    expect(page).to have_field("avis_answer")
    fill_in "avis_answer", with: answer
    find('.attachment-field input[name="avis[piece_justificative_file]"]').attach_file(attachment) if attachment
    click_on "Envoyer votre avis"
    expect(page).to have_text("Votre réponse est enregistrée")
  end

  scenario "démarche partagée depuis A : B reçoit la demande d'avis, puis la réponse de l'expert et sa pièce jointe" do
    DsFederation::Sharing.share!(procedure, partner)
    dossier = create(:dossier, :en_construction, :with_individual, procedure:)
    expert = create(:expert)
    experts_procedure = create(:experts_procedure, expert:, procedure:)
    avis = create(:avis, dossier:, claimant: instructeur, experts_procedure:, introduction: "Votre avis sur le budget ?")

    deliver_to_partner(procedure)
    avis_sent = fake_partner.last_dossier_snapshot["avis"].sole
    expect(avis_sent).to include("introduction" => "Votre avis sur le budget ?", "expert_email" => expert.email,
                                 "claimant_email" => instructeur.email, "answer" => nil)

    login_as expert.user, scope: :user
    answer_avis(avis, "Budget cohérent, avis favorable.", attachment: Rails.root.join("spec/fixtures/files/RIB.pdf"))

    deliver_to_partner(procedure)
    avis_sent_again = fake_partner.last_dossier_snapshot["avis"].sole
    expect(avis_sent_again["shared_id"]).to eq(avis_sent["shared_id"])
    expect(avis_sent_again["answer"]).to eq("Budget cohérent, avis favorable.")
    expect(avis_sent_again["files"].map { it.values_at("name", "filename") }).to eq([["piece_justificative_file", "RIB.pdf"]])
  end

  scenario "démarche partagée depuis B : l'expert invité sur B trouve la demande sur A, y répond, et B reçoit la réponse" do
    replica, shared = create_replica_from_partner!(procedure)
    template = create(:dossier, :en_construction, :with_individual, procedure:)
    snapshot = partner_dossier_snapshot(template, avis: [
      {
        introduction: "Merci de vérifier les statuts de l'association.", expert_email: "expert-b@exemple.fr",
        claimant_email: "instructeur-b@exemple.fr",
      },
    ])
    expect(send_from_partner(shared, ["dossier.avis_updated", { snapshot: }])).to eq(["accepted"])
    expect(shared.inbox_events.pluck(:status)).to eq(["applied"])

    expert_user = User.find_by!(email: "expert-b@exemple.fr")
    expect(expert_user.expert).to be_present
    login_as expert_user, scope: :user
    answer_avis(Avis.joins(:dossier).find_by!(dossiers: { revision_id: replica.revisions.select(:id) }), "Statuts conformes.")

    deliver_to_partner(replica)
    avis_sent = fake_partner.last_dossier_snapshot["avis"].sole
    expect(avis_sent["shared_id"]).to eq(snapshot["avis"].sole["shared_id"])
    expect(avis_sent["answer"]).to eq("Statuts conformes.")
    expect(avis_sent["expert_email"]).to eq("expert-b@exemple.fr")
  end
end
