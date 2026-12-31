# frozen_string_literal: true

describe Administrateurs::TypesDeChampController, type: :controller do
  render_views

  let(:procedure) do
    create(:procedure,
           public_type_de_champs: [
             { type: :text, libelle: "Premier", description: "Texte de l'administrateur" },
             { type: :textarea, libelle: "Second" },
             { type: :date, libelle: "Date" },
           ])
  end

  before do
    stub_catalogue
    sign_in(procedure.administrateurs.first.user)
    Flipper.enable(:auto_remplissage, procedure)
  end

  def champ(index) = procedure.draft_revision.reload.public_root_type_de_champs[index]

  def save(index, **attributes)
    DsAutoRemplissage::Catalogue.refresh!
    patch :update, params: { procedure_id: procedure.id, stable_id: champ(index).stable_id, type_de_champ: attributes }, format: :turbo_stream
  end

  def choose(index, value)
    save(index, auto_remplissage_enabled: "1")
    save(index, auto_remplissage_enabled: "1", auto_remplissage_source: value)
  end

  it "reprend le libellé de la donnée choisie, verrouille le titre, puis vide tout à la désactivation" do
    save(0, auto_remplissage_enabled: "1", libelle: "Premier")
    expect(champ(0)).to have_attributes(libelle: "Premier", libelle_configurable?: false)
    expect(response.body).to include("Sélectionner une donnée", "Prénom", "Adresse postale")
    expect(response.body).not_to include("Date de naissance")

    save(0, auto_remplissage_enabled: "1", auto_remplissage_source: source("1", "prenom"))
    expect(champ(0)).to have_attributes(libelle: "Prénom", description: "", auto_remplissage_block_id: "1", auto_remplissage_name: "prenom")
    expect(response.body).to include("Complété automatiquement par le service serviceAdministratif")

    save(0, auto_remplissage_enabled: "1", libelle: "Autre titre")
    expect(champ(0).libelle).to eq("Prénom")

    save(0, auto_remplissage_enabled: "0")
    expect(champ(0)).to have_attributes(libelle: "", auto_remplissage_enabled?: false, auto_remplissage_name: nil, libelle_configurable?: true)
  end

  it "garde le titre et la description si aucune donnée n'a été choisie" do
    save(0, auto_remplissage_enabled: "1")
    save(0, auto_remplissage_enabled: "0")

    expect(champ(0)).to have_attributes(libelle: "Premier", description: "Texte de l'administrateur")
  end

  it "refuse une donnée déjà utilisée et met à jour les listes des autres champs" do
    choose(0, source("1", "prenom"))
    choose(1, source("1", "prenom"))
    expect(champ(1).auto_remplissage_name).to be_nil

    save(1, auto_remplissage_enabled: "1", auto_remplissage_source: source("1", "nom"))
    expect(champ(1).libelle).to eq("Nom de naissance")
    expect(assigns(:morphed).map { it.type_de_champ.stable_id }).to include(champ(0).stable_id)
    expect(response.body).to include("Prénom (déjà utilisée)")
  end

  it "signale une panne, conserve le choix, et redemande la liste avec « Réessayer »" do
    choose(0, source("1", "prenom"))

    stub_catalogue(status: 503)
    save(0, mandatory: "1", auto_remplissage_enabled: "1")
    expect(response.body).to include("la liste des données est indisponible", "Réessayer")
    expect(champ(0)).to have_attributes(libelle: "Prénom", auto_remplissage_name: "prenom")

    stub_catalogue
    save(0, auto_remplissage_enabled: "1", auto_remplissage_retry: "1")
    expect(response.body).not_to include("Réessayer")
  end

  it "ne propose l'option ni sur une date, ni sur une démarche non activée" do
    save(2, libelle: "Date de début")
    expect(response.body).not_to include("Auto-remplissage par")

    Flipper.disable(:auto_remplissage, procedure)
    save(0, libelle: "Premier", auto_remplissage_enabled: "1")
    expect(response.body).not_to include("Auto-remplissage par")
    expect(champ(0).auto_remplissage_enabled?).to be(false)
  end

  it "permet seulement de retirer l'option quand la démarche a été désactivée" do
    choose(0, source("1", "prenom"))
    Flipper.disable(:auto_remplissage, procedure)

    save(0, auto_remplissage_enabled: "1", auto_remplissage_source: source("1", "nom"))
    expect(champ(0).auto_remplissage_name).to eq("prenom")
    expect(response.body).to include("mais pas changer la donnée")

    save(0, auto_remplissage_enabled: "0")
    expect(champ(0).auto_remplissage_enabled?).to be(false)
  end
end
