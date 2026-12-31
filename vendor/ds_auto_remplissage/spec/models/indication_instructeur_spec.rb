# frozen_string_literal: true

describe "Indication de l'instructeur", type: :component do
  let(:procedure) { create(:procedure, public_type_de_champs: [{ type: :text }]) }
  let(:champ) { create(:dossier, :with_populated_champs, procedure:).champ_data.first }

  def fill(**attributes) = champ.update!(prefilled: true, prefilled_original_value: { "value" => "Jean" }, value: "Jean", data: { "auto_remplissage" => "done" }, **attributes)
  def badge(profile) = render_inline(Dossiers::ChampPrefilledBadgeComponent.new(champ:, profile:)).to_html

  it "nomme le service pour les seuls champs remplis par la gem" do
    fill
    expect(badge("instructeur")).to include("Donnée de serviceAdministratif, non modifiée")
    expect(badge("usager")).to be_empty

    fill(value: "Paul")
    expect(badge("instructeur")).to include("Donnée de serviceAdministratif modifiée par l’usager")

    fill(data: nil)
    expect(badge("instructeur")).to include("Donnée vérifiée du référentiel")
  end
end
