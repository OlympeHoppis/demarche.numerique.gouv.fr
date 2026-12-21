# frozen_string_literal: true

describe TypesDeChampEditor::TypeDeChampSelectorComponent, type: :component do
  let(:procedure) { create(:procedure, public_type_de_champs: [{ type: :text }]) }
  let(:type_de_champ) { procedure.draft_revision.type_de_champs.first }
  let(:form) { ActionView::Helpers::FormBuilder.new(:type_de_champ, type_de_champ, vc_test_controller.view_context, {}) }
  let(:values) { JSON.parse(page.find('react-component')['props'])['sections'].flat_map { it['items'] }.map { it['value'] } }

  it "ne propose plus les types de champ qui dépendent d'Internet" do
    render_inline(described_class.new(type_de_champ:, form:))

    expect(values).to include('text', 'address', 'communes')
    expect(values).not_to include('carte', 'siret', 'rna', 'rnf', 'annuaire_education', 'quotient_familial')
  end

  it "les propose de nouveau à une démarche dont un super-admin active le flag de la gem" do
    Flipper.enable(:ds_offline_carte, procedure)
    render_inline(described_class.new(type_de_champ:, form:))

    expect(values).to include('carte')
    expect(values).not_to include('siret')
  end
end

describe "Flags des types de champ masqués" do
  it "sont déclarés dans Flipper, que DN met en mode strict en développement" do
    strict = Flipper.new(Flipper::Adapters::Strict.new(Flipper.adapter))
    allow(Flipper).to receive(:enabled?) { |*args| strict.enabled?(*args) }

    flag = TypesDeChamp::CarteTypeDeChamp.feature_flag

    expect(Flipper.exist?(flag)).to be(true)
    expect { Flipper.enabled?(flag, create(:procedure)) }.not_to raise_error
  end
end
