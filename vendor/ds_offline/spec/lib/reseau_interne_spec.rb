# frozen_string_literal: true

describe "Webhooks vers le réseau interne" do
  it "autorise les plages privées" do
    expect(PublicAddressResolver.private_address?("10.1.2.3")).to be(false)
    expect(PublicAddressResolver.private_address?("192.168.4.5")).to be(false)
    expect(PublicAddressResolver.private_address?("fd12::1")).to be(false)
  end

  it "refuse toujours la boucle locale et les adresses link-local" do
    expect(PublicAddressResolver.private_address?("127.0.0.1")).to be(true)
    expect(PublicAddressResolver.private_address?("169.254.169.254")).to be(true)
    expect(PublicAddressResolver.private_address?("::1")).to be(true)
  end

  it "accepte l'URL d'un webhook qui vise une adresse interne" do
    webhook = Webhook.new(url: "https://10.1.2.3/hook")
    webhook.validate

    expect(webhook.errors).not_to be_of_kind(:url, :private_ip_url)
  end

  it "ne garde que les plages réglées" do
    config = DsOffline::Configuration.new("DS_OFFLINE_RESEAUX_WEBHOOKS" => "10.20.0.0/16, 127.0.0.0/8")

    expect(config.reseau_interne?("10.20.1.1")).to be(true)
    expect(config.reseau_interne?("10.21.1.1")).to be(false)
    expect(config.reseau_interne?("127.0.0.1")).to be(false)
  end
end
