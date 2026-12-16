# frozen_string_literal: true

# Parcours de l'administrateur de l'instance A : droit de partage donné dans le manager, carte et page
# « Partage », partage prévu sur un brouillon puis effectif à la publication.
describe "Partage d'une démarche (instance d'origine)" do
  let(:administrateur) { administrateurs.default }
  # Brouillon publiable (zone, service, instructeur, champ), comme dans les tests de publication de DN.
  let(:procedure) do
    create(:procedure, :with_path, :with_type_de_champ, :with_service, :with_zone,
           libelle: "Aide aux associations", instructeurs: [administrateur.user.instructeur], administrateur:)
  end

  before { pair_partner! }

  context "sans droit de partage" do
    before { login_as administrateur.user, scope: :user }

    scenario "l'administrateur voit la carte et la page « Partage », sans pouvoir activer le partage" do
      visit admin_procedure_path(procedure)
      expect(page).to have_css("h3", text: "Partage")
      expect(page).to have_text("Partage avec une autre instance")
      expect(page).to have_text("Désactivé")

      click_on "Partage avec une autre instance"
      expect(page).to have_css("h1", text: "Partage de la démarche")
      expect(page).to have_text("Vous n'avez pas le droit d'activer le partage")
      expect(page).to have_field("ds-federation-share", disabled: true)
      expect(page).not_to have_button("Enregistrer")
    end
  end

  scenario "un super-admin donne puis retire le droit de partage depuis le manager" do
    super_admin = create(:super_admin)
    login_as super_admin, scope: :super_admin

    visit manager_administrateur_path(administrateur)
    expect(page).to have_text("Non autorisé")
    click_on "Autoriser le partage de démarches"

    expect(page).to have_text("#{administrateur.email} peut maintenant activer le partage de ses démarches.")
    expect(page).to have_text("Autorisé")
    expect(DsFederation::SharingRight.find_by(administrateur_id: administrateur.id).granted_by).to eq(super_admin.email)

    click_on "Retirer le droit de partage"
    expect(page).to have_text("Droit de partage retiré à #{administrateur.email}")
    expect(DsFederation::SharingRight.exists?(administrateur_id: administrateur.id)).to be(false)
  end

  context "avec le droit de partage" do
    before do
      DsFederation::SharingRight.create!(administrateur_id: administrateur.id, granted_by: "super-admin@exemple.fr")
      login_as administrateur.user, scope: :user
    end

    scenario "sur un brouillon, le partage s'active puis se désactive, sans rien envoyer à l'instance partenaire" do
      visit ds_federation_procedure_share_path(procedure)
      check "Partager cette démarche avec instance-b.test"
      click_on "Enregistrer"

      expect(page).to have_text("Partage activé : la démarche sera recopiée sur instance-b.test à sa publication.")
      expect(page).to have_field("ds-federation-share", checked: true)
      expect(page).to have_text("Partage activé par #{administrateur.email}")

      visit admin_procedure_path(procedure)
      expect(page).to have_text("Effectif à la publication")

      visit admin_procedures_path(statut: "brouillons")
      expect(page).to have_text("Partage prévu")

      visit ds_federation_procedure_share_path(procedure)
      uncheck "Partager cette démarche avec instance-b.test"
      click_on "Enregistrer"
      expect(page).to have_text("Partage désactivé : la démarche reste sur cette instance.")
      expect(DsFederation::ShareRequest.exists?(procedure_id: procedure.id)).to be(false)
      expect(a_request(:any, /instance-b\.test/)).not_to have_been_made
    end

    scenario "à la publication, la réplique est créée sur l'instance partenaire et la page « Partage » l'affiche" do
      fake_partner
      DsFederation::Sharing.request!(procedure, DsFederation::Instance.find_by!(identifier: "instance-b.test"), requested_by: administrateur.email)

      visit admin_procedure_path(procedure)
      find("#publish-procedure-link").click
      fill_in "procedure[lien_site_web]", with: "https://www.exemple.fr"
      within("form[action='#{admin_procedure_publish_path(procedure)}']") { click_on "Publier" }
      expect(page).to have_text("Votre démarche est désormais publiée !")

      # La réplique a été demandée à B avec l'image de la démarche.
      expect(fake_partner.replicas.size).to eq(1)
      expect(fake_partner.replicas.first["snapshot"].to_json).to include("Aide aux associations")

      visit ds_federation_procedure_share_path(procedure)
      expect(page).to have_text("Démarche partagée avec instance-b.test")
      expect(page).to have_text("№ 4087")
      expect(page).to have_link("http://instance-b.test/admin/procedures/4087")
      expect(page).to have_link("http://instance-b.test/commencer/demarche-partagee")
      expect(page).to have_text("Instance d'origine Cette instance")

      visit admin_procedure_path(procedure)
      expect(page).to have_text("Avec instance-b.test")
    end

    scenario "un refus de l'instance partenaire ne bloque pas la publication et se réessaie depuis la page « Partage »" do
      fake_partner.refuse_replica_with = "service inconnu"
      DsFederation::Sharing.request!(procedure, DsFederation::Instance.find_by!(identifier: "instance-b.test"))

      visit admin_procedure_publication_path(procedure)
      fill_in "procedure[lien_site_web]", with: "https://www.exemple.fr"
      within("form[action='#{admin_procedure_publish_path(procedure)}']") { click_on "Publier" }
      expect(page).to have_text("Votre démarche est désormais publiée !")
      expect(procedure.reload).to be_publiee

      visit ds_federation_procedure_share_path(procedure)
      expect(page).to have_text("Le partage prévu a échoué à la publication")
      expect(page).to have_text("service inconnu")

      fake_partner.refuse_replica_with = nil
      click_on "Réessayer le partage"
      expect(page).to have_text("La démarche est maintenant partagée avec instance-b.test.")
      expect(page).to have_text("Démarche partagée avec instance-b.test")
    end
  end
end
