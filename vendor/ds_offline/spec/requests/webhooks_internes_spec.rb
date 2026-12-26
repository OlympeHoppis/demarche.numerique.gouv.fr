# frozen_string_literal: true

# Webhook vers un serveur du réseau interne, de sa création par l'API à la livraison d'un événement de dossier.
describe "Webhook vers le réseau interne", type: :request do
  include ActiveJob::TestHelper

  let(:administrateur) { administrateurs.default }
  let(:procedure) { create(:procedure, :published, :for_individual, administrateur:) }
  let(:token) do
    api_token, secret = APIToken.generate(administrateur)
    api_token.update!(write_access: true)
    secret
  end

  before do
    Flipper.enable(:webhooks_api, procedure)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("ALLOWED_API_DOMAINS_FROM_FRONTEND", "").and_return("http://10.1.2.3,http://127.0.0.1")
  end

  def create_webhook(url)
    query = <<~GQL
      mutation { webhookCreer(input: { demarche: { number: #{procedure.id} }, url: "#{url}", eventTypes: [application_submitted] }) {
        webhook { url } errors { message } } }
    GQL
    post "/api/v2/graphql", params: { query: }.to_json,
                            headers: { "Authorization" => "Bearer token=#{token}", "Content-Type" => "application/json" }
    response.parsed_body.dig("data", "webhookCreer")
  end

  it "se crée par l'API et reçoit le dépôt d'un dossier" do
    delivery = stub_request(:post, "http://10.1.2.3/hook").to_return(status: 200)

    expect(create_webhook("http://10.1.2.3/hook")).to eq("webhook" => { "url" => "http://10.1.2.3/hook" }, "errors" => nil)

    dossier = create(:dossier, :brouillon, :with_individual, procedure: procedure.reload)
    dossier.passer_en_construction!
    travel_to(1.hour.from_now) { Webhooks::DeliveryJob.perform_now(procedure.webhooks.sole.id) }

    expect(delivery.with { JSON.parse(it.body)["events"].map { |event| event["application_number"] } == [dossier.id] }).to have_been_requested
  end

  it "ne se crée pas vers le serveur lui-même, même si le domaine est autorisé" do
    result = create_webhook("http://127.0.0.1/hook")

    expect(result["webhook"]).to be_nil
    expect(result["errors"].map { it["message"] }.join).to include("ne doit pas pointer vers une adresse locale ou privée")
    expect(procedure.webhooks).to be_empty
  end
end
