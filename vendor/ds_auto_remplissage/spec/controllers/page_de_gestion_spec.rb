# frozen_string_literal: true

describe Administrateurs::ProceduresController, type: :controller do
  render_views

  let(:procedure) { create(:procedure, :published, public_type_de_champs: [{ type: :text }]) }
  let(:message) { "L’auto-remplissage par serviceAdministratif n’est pas actif pour cette démarche." }

  before do
    sign_in(procedure.administrateurs.first.user)
    procedure.published_revision.public_root_type_de_champs.first.then do |type_de_champ|
      type_de_champ.update_column(:options, type_de_champ.options.merge("auto_remplissage_block_id" => "identite", "auto_remplissage_name" => "prenom"))
    end
  end

  subject { get(:show, params: { id: procedure.id }).body }

  it "affiche le bandeau rouge quand un champ utilise l'option et que la démarche n'est pas activée" do
    expect(subject).to have_css(".fr-alert--error", text: message)
  end

  it "ne l'affiche plus une fois la démarche activée" do
    Flipper.enable(:auto_remplissage, procedure)

    expect(subject).not_to have_text(message)
  end

  it "ne l'affiche jamais sans URL d'API (instance B)" do
    allow(DsAutoRemplissage.config).to receive(:api_url).and_return(nil)

    expect(subject).not_to have_text(message)
  end
end
