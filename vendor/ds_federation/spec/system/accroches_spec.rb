# frozen_string_literal: true

# La gem ne modifie pas DN : elle s'accroche à ses classes et à ses méthodes. Si une version de DN en renomme une,
# l'application démarre quand même et la gem le note dans les journaux. Ce test fait échouer la suite dans ce cas.
describe "Points d'accroche de ds_federation dans Démarches Numériques" do
  it "existent tous dans cette version de DN" do
    warnings = []
    allow(Rails.logger).to receive(:warn) { |message = nil, &block| warnings << (message || block&.call).to_s }

    # Les vérifications sont refaites à chaque pose ; les accroches déjà posées ne le sont pas deux fois.
    [
      DsFederation::Hooks, DsFederation::AutomaticDecisions, DsFederation::Expiration,
      DsFederation::UploadPolicy, DsFederation::GraphqlGuard, DsFederation::AdminViews,
    ].each(&:install!)
    DsFederation::AdminViews.routes_loaded!

    expect(warnings.grep(/\[ds_federation\]/)).to eq([])
  end

  it "seraient signalés s'ils manquaient" do
    allow(Dossier).to receive(:method_defined?).and_call_original
    allow(Dossier).to receive(:method_defined?).with(:emit_webhook_event).and_return(false)
    allow(Rails.logger).to receive(:warn)

    DsFederation::Hooks.install!

    expect(Rails.logger).to have_received(:warn).with(/point d'accroche absent : Dossier#emit_webhook_event/)
  end
end
