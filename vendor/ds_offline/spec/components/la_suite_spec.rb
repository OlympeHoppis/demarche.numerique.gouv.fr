# frozen_string_literal: true

describe LasuiteGaufreComponent, type: :component do
  it "ne charge pas le script du menu La Suite" do
    allow(vc_test_controller.helpers).to receive(:instructeur_signed_in?).and_return(true)

    expect(render_inline(described_class.new).to_html).to be_blank
  end

  it "n'affiche pas le bouton du menu dans l'en-tête" do
    html = ApplicationController.render(partial: "layouts/lasuite_gaufre_button", locals: { button_id: "lasuite-gaufre-desktop" })

    expect(html).not_to include("<button")
  end
end
