# frozen_string_literal: true

describe DsAutoRemplissage::Activation do
  let(:procedure) { procedures.individual }

  before { described_class.declare! }

  it "est désactivée par défaut, puis activée pour la seule démarche choisie" do
    expect(described_class.active?(procedure)).to be(false)

    Flipper.enable(:auto_remplissage, procedure)

    expect(described_class.active?(procedure)).to be(true)
    expect(described_class.active?(procedures.brouillon)).to be(false)
  end

  it "ignore une activation globale dans Flipper" do
    Flipper.enable(:auto_remplissage)

    expect(described_class.active?(procedure)).to be(false)
  end

  context "en mode strict (développement)" do
    let(:strict) { Flipper.new(Flipper::Adapters::Strict.new(Flipper.adapter, :raise)) }

    before do
      Flipper.remove(:auto_remplissage)
      allow(Flipper).to receive(:instance).and_return(strict)
    end

    it "répond non, sans erreur, si l'option n'est pas déclarée" do
      expect(described_class.active?(procedure)).to be(false)
    end

    it "déclare l'option" do
      expect { described_class.declare! }.to change { Flipper.exist?(:auto_remplissage) }.from(false).to(true)
    end
  end
end
