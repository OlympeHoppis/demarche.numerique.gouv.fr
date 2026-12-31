# frozen_string_literal: true

# Tuile « Auto-remplissage » et demande d'activation, jouées avec de vraies requêtes.
describe "Demande d'activation de l'auto-remplissage", type: :request do
  let(:procedure) { create(:procedure, administrateurs: [admin, other_admin], lien_dpo:) }
  let(:lien_dpo) { "dpo@ministere.gouv.fr" }
  let(:admin) { create(:administrateur) }
  let(:other_admin) { create(:administrateur) }
  let(:page_path) { "/admin/procedures/#{procedure.id}/auto-remplissage" }
  let(:document) { upload("arrêté.pdf", "%PDF-1.4 arrêté") }
  let(:requests) { DsAutoRemplissage::ActivationRequest.where(procedure:) }
  let(:mails) { ActionMailer::Base.deliveries }

  before do
    mails.clear
    login_as(admin.user, scope: :user)
  end

  def upload(name, content)
    file = Tempfile.new.tap { it.binmode && it.write(content) && it.rewind }
    Rack::Test::UploadedFile.new(file, "application/pdf", true, original_filename: name)
  end

  def send_request(dpo_email: "dpo@ministere.gouv.fr", document: self.document, **extra)
    perform_enqueued_jobs(only: PriorizedMailDeliveryJob) { post page_path, params: { activation_request: { dpo_email:, document: }, **extra } }
  end

  def html = Capybara.string(response.body)
  def dpo_field = html.find_field("activation_request[dpo_email]")

  describe "tuile" do
    def tile = html.find("#auto-remplissage")

    it "suit l'état de la démarche et mène à la demande" do
      get "/admin/procedures/#{procedure.id}"
      expect(tile).to have_text("Désactivé")
      expect(html).to have_css("#auto-remplissage[href='#{page_path}']")

      send_request
      get "/admin/procedures/#{procedure.id}"
      expect(tile).to have_text("Demande envoyée le #{I18n.l(Date.current)}")

      # Dans les tests, Flipper n'annonce pas ses changements : même magasin, avec les annonces de l'application.
      Flipper.new(Flipper.adapter, instrumenter: ActiveSupport::Notifications).enable(:auto_remplissage, procedure)
      get "/admin/procedures/#{procedure.id}"
      expect(tile).to have_text("Activé")
      expect(requests.sole.activated_at).to be_present

      Flipper.disable(:auto_remplissage, procedure)
      get "/admin/procedures/#{procedure.id}"
      expect(tile).to have_text("Désactivé")
    end

    it "n'existe pas sans URL d'API (instance B)" do
      allow(DsAutoRemplissage.config).to receive(:api_url).and_return(nil)
      get "/admin/procedures/#{procedure.id}"
      expect(html).to have_no_css("#auto-remplissage")
    end

    it "n'existe pas avant la migration de la gem" do
      allow(DsAutoRemplissage::ActivationRequest).to receive(:table_exists?).and_return(false)
      get "/admin/procedures/#{procedure.id}"
      expect(response).to have_http_status(:ok)
      expect(html).to have_no_css("#auto-remplissage")
      get page_path
      expect(response).to redirect_to("/admin/procedures/#{procedure.id}")
    end
  end

  describe "formulaire" do
    it "reprend le courriel du DPO" do
      get page_path
      expect(dpo_field.value).to eq("dpo@ministere.gouv.fr")
      expect(dpo_field[:required]).to be_truthy
    end

    context "quand le contact du DPO est un lien" do
      let(:lien_dpo) { "https://www.service-public.fr/dpo" }

      it "demande le courriel" do
        get page_path
        expect(dpo_field.value).to be_blank
      end
    end

    it "disparaît une fois la démarche activée" do
      Flipper.enable(:auto_remplissage, procedure)
      get page_path
      expect(response.body).to include("L’auto-remplissage est activé pour cette démarche.")
      expect(html).to have_no_css("#activation-request")

      send_request
      expect(response).to redirect_to(page_path)
      expect(mails).to be_empty
    end

    it "est fermé à l'administrateur d'une autre démarche" do
      login_as(create(:administrateur).user, scope: :user)
      send_request
      expect(response).to have_http_status(:not_found)
      expect(mails).to be_empty
    end
  end

  describe "envoi" do
    it "écrit à CONTACT_EMAIL avec toutes les informations et le document" do
      super_admin = create(:administrateur)
      AdministrateursProcedure.create!(procedure:, administrateur: super_admin, manager: true)
      send_request

      expect(response).to redirect_to("/admin/procedures/#{procedure.id}")
      expect(flash.notice).to eq("Votre demande d’activation de l’auto-remplissage a été envoyée.")
      mail = mails.sole
      expect(mail).to have_attributes(to: [CONTACT_EMAIL], reply_to: [admin.email])
      expect(mail.subject).to include(procedure.id.to_s)
      body = mail.html_part.decoded
      expect(body).to include("Numéro de la démarche : #{procedure.id}", "Administrateur demandeur : #{admin.email}", "DPO : dpo@ministere.gouv.fr", other_admin.email)
      expect(body).not_to include(super_admin.email)
      expect(requests.sole).to have_attributes(requester_email: admin.email, dpo_email: "dpo@ministere.gouv.fr", activated_at: nil)
      expect(mail.attachments.sole).to have_attributes(filename: "arrêté.pdf", mime_type: "application/pdf", decoded: "%PDF-1.4 arrêté".b)
    end

    it "demande les deux informations" do
      send_request(dpo_email: "", document: nil)
      expect(response).to have_http_status(:unprocessable_content)
      expect(html).to have_css(".fr-error-text", count: 2)

      post page_path
      expect(response).to have_http_status(:unprocessable_content)
      expect(mails).to be_empty
    end

    it "refuse un courriel invalide, et un document vide, trop lourd ou d'un autre format" do
      [
        [{ dpo_email: "https://dpo.fr" }, "adresse électronique valide"],
        [{ document: upload("a.pdf", "") }, "est vide"],
        [{ document: upload("a.pdf", "%PDF-1.4#{'0' * 5.megabytes}") }, "inférieure ou égale à 5 Mo"],
        [{ document: upload("a.pdf", "MZ\x90\x00".b) }, "type accepté"],
      ].each do |params, message|
        send_request(**params)
        expect(html).to have_css(".fr-error-text", text: message, count: 1)
      end
      expect(mails).to be_empty
    end

    it "refuse un document infecté" do
      allow(ClamavService).to receive(:safe_file?).and_return(false)
      send_request
      expect(html).to have_css(".fr-error-text", text: "virus")
      expect(mails).to be_empty
    end

    it "le dit quand l'antivirus ne répond pas, et garde la saisie" do
      allow(ClamavService).to receive(:safe_file?).and_raise("ClamAV injoignable")
      send_request(dpo_email: "autre@ministere.gouv.fr")
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Votre demande n’a pas pu être envoyée.")
      expect(dpo_field.value).to eq("autre@ministere.gouv.fr")
      expect(requests).to be_empty
    end

    it "laisse la tâche échouer quand le serveur de courriel est occupé, pour qu'elle soit relancée" do
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::SMTPServerBusy.new("451 try later"))
      post page_path, params: { activation_request: { dpo_email: "dpo@ministere.gouv.fr", document: } }
      expect { DsAutoRemplissageMailer.activation_request(requests.sole).deliver_now }.to raise_error(Net::SMTPServerBusy)
    end

    it "cache le formulaire tant qu'une demande attend, sauf pour en envoyer une nouvelle" do
      send_request
      get page_path
      expect(html).to have_no_css("#activation-request")
      expect(html).to have_text("Demandeur : #{admin.email}").and have_text("Document : arrêté.pdf")

      send_request
      expect(mails.size).to eq(1)

      get page_path
      get html.find_link("Envoyer une nouvelle demande")[:href]
      expect(html).to have_css("#activation-request input[name=nouvelle]", visible: :all)
      send_request(nouvelle: 1)
      expect(mails.size).to eq(2)
    end

    it "ignore un identifiant de fichier à la place du document" do
      send_request(document: "eyJfcmFpbHMiOnt9fQ")
      expect(response).to have_http_status(:unprocessable_content)
      expect(requests).to be_empty
    end
  end
end
