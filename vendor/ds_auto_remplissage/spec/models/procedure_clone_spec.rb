# frozen_string_literal: true

describe "Clonage d'une démarche activée", type: :model do
  let(:procedure) { create(:procedure, public_type_de_champs: [{ type: :text }]) }
  let(:clone) { procedure.clone(admin: procedure.administrateurs.first) }

  before do
    Flipper.enable(:auto_remplissage, procedure)
    Flipper.enable(:dossier_pdf_vide, procedure)
  end

  it "retire l'option du clone seul, et garde les autres options Flipper" do
    expect(DsAutoRemplissage::Activation.active?(clone)).to be(false)
    expect(DsAutoRemplissage::Activation.active?(procedure)).to be(true)
    expect(clone.feature_enabled?(:dossier_pdf_vide)).to be(true)
  end
end
