# frozen_string_literal: true

describe "Géocodage hors ligne" do
  it "répond sans résultat et sans appel réseau" do
    expect(Geocoder.search("20 avenue de Ségur, Paris")).to eq([])
    expect(WebMock).not_to have_requested(:any, /.*/)
  end
end
