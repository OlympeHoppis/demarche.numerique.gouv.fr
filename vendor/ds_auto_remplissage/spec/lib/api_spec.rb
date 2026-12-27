# frozen_string_literal: true

describe DsAutoRemplissage::Api do
  let(:config) { DsAutoRemplissage.config }
  let(:token_url) { "https://wso2.exemple.test/token" }

  before { allow(config).to receive_messages(wso2_token_url: token_url, wso2_basic_token: "YWJj", api_key: "cle") }

  it "s'authentifie avec un jeton WSO2 et l'en-tête du service, et redemande une fois un jeton refusé" do
    token = stub_request(:post, token_url)
      .with(headers: { "Authorization" => "Basic YWJj" }, body: { grant_type: "client_credentials" })
      .to_return(body: { access_token: "perime", expires_in: 2061 }.to_json)
      .then.to_return(body: { access_token: "neuf", expires_in: 2061 }.to_json)
    url = DsAutoRemplissageSpecHelpers::CATALOGUE_URL
    refused = stub_request(:get, url).with(headers: { "Authorization" => "Bearer perime" }).to_return(status: 401)
    accepted = stub_request(:get, url)
      .with(headers: { "Authorization" => "Bearer neuf", "src-de-donnee_authorization" => "cle" }).to_return(body: "[]")

    expect(described_class.data_blocks).to eq([])
    expect(token).to have_been_requested.twice
    expect(refused).to have_been_requested.once
    expect(accepted).to have_been_requested.once
  end
end
