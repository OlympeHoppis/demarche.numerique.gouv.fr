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

  # DN met Flipper dans ce mode en développement (config.flipper.strict) : un flag inconnu lève une erreur.
  context "quand Flipper est en mode strict" do
    # Flipper réinitialise son instance avant chaque test (flipper/test_help).
    before { Flipper.instance = Flipper.new(Flipper::Adapters::Strict.new(Flipper::Adapters::ActiveRecord.new, :raise)) }

    it "affiche l'éditeur et déclare les flags encore absents" do
      expect(Flipper.exist?(:ds_offline_epci)).to be(false)

      render_inline(described_class.new(type_de_champ:, form:))

      expect(values).to include('text')
      expect(values).not_to include('epci', 'carte')
      expect(Flipper.exist?(:ds_offline_epci)).to be(true)
    end

    it "affiche l'éditeur quand les flags existent déjà" do
      Flipper::Adapters::ActiveRecord::Feature.find_or_create_by!(key: "ds_offline_epci")

      render_inline(described_class.new(type_de_champ:, form:))

      expect(values).not_to include('epci')
    end
  end
end
