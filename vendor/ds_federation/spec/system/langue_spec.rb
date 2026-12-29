# frozen_string_literal: true

# Textes montrés à l'administrateur : dans la langue qu'il a choisie dans DN, français ou anglais.
describe "Langue des écrans de partage" do
  let(:administrateur) { administrateurs.default }
  let(:partner) { DsFederation::Instance.find_by!(identifier: DsFederationSpecHelpers::PARTNER_ID) }

  before do
    pair_partner!
    fake_partner
    login_as administrateur.user, scope: :user
  end

  def keys(locale)
    flatten = -> (node, path) { node.is_a?(Hash) ? node.flat_map { |key, value| flatten.(value, [*path, key]) } : [path.join(".")] }
    flatten.(YAML.load_file(DsFederation::Engine.root.join("config/locales/ds_federation.#{locale}.yml")).fetch(locale), [])
  end

  it "chaque texte existe en français et en anglais" do
    expect(keys("en")).to match_array(keys("fr"))
  end

  scenario "en anglais : page de partage, carte, badge de la liste et activation" do
    DsFederation::SharingRight.create!(administrateur_id: administrateur.id, granted_by: "super-admin@exemple.fr")
    brouillon = create(:procedure, :with_service, :with_zone, administrateur:)

    visit "/admin/procedures/#{brouillon.id}/partage?locale=en"
    expect(page).to have_css("h1", text: "Sharing the procedure")
    check "ds-federation-share"
    click_on "Save"
    expect(page).to have_text("Sharing is on: the procedure will be copied to #{partner.identifier} when it is published.")
    expect(page).to have_text("Sharing turned on by #{administrateur.email} on #{I18n.l(Date.current, format: :short, locale: :en)}.")

    visit admin_procedure_path(brouillon)
    expect(page).to have_text("Sharing with another instance")
    expect(page).to have_text("Takes effect at publication")

    visit admin_procedures_path(statut: "brouillons")
    expect(page).to have_css(".ds-federation-badge", text: "Sharing planned")
  end

  scenario "en anglais : page d'une démarche partagée, avec ses erreurs et ses conflits" do
    procedure = create(:procedure, :published, :with_service, :with_zone, :for_individual, administrateur:)
    shared = DsFederation::Sharing.share!(procedure, partner)
    dossier = create(:dossier, :en_construction, :with_individual, procedure:)
    DsFederation::SharedRecord.create!(shared_procedure: shared, record_type: "Dossier", record_id: dossier.id, shared_id: "sd_langue",
      version_vector: { "conflicts" => 1, "last_conflict_at" => Time.current.iso8601, "conflict_log" => [{ "parts" => ["champs"] }] })
    shared.outbox_events.update_all(status: "failed", last_error: "HTTP 500")

    visit "/admin/procedures/#{procedure.id}/partage?locale=en"

    expect(page).to have_text("Procedure shared with #{partner.identifier}")
    expect(page).to have_text("Simultaneous changes")
    expect(page).to have_css("td", text: "form")
    expect(page).to have_text("Synchronisation errors")
    expect(page.html).not_to match(/translation missing/i)
  end

  scenario "en anglais : refus de modifier une réplique" do
    procedure, = create_replica_from_partner!(create(:procedure, :published, :with_service, :with_zone, administrateur:))

    page.driver.browser.header("Accept-Language", "en-GB,fr;q=0.5")
    administrateur.user.update_column(:locale, nil)
    page.driver.submit :patch, admin_procedure_path(procedure), {}

    expect(page).to have_text("This procedure is a replica: it can only be changed on its origin instance.")
  end
end
