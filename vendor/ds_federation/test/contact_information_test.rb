# frozen_string_literal: true

require "test_helper"

class ContactInformationTest < FederationTest
  test "le lien de contact, qui peut remplacer l'e-mail, est recopié" do
    procedure = Procedure.create!
    source = GroupeInstructeur.create!(procedure:, label: "source")
    ContactInformation.create!(groupe_instructeur: source, nom: "Accueil", contact_link: "https://example.org/contact",
                               telephone: "0102030405", horaires: "9h-17h", adresse: "1 rue de la Paix")

    data = DsFederation::ProcedureExtras.contact_information(source)
    assert_nil data["email"]
    assert_equal "https://example.org/contact", data["contact_link"]

    cible = GroupeInstructeur.create!(procedure:, label: "cible")
    DsFederation::ProcedureExtras.sync_contact_information!(cible, JSON.parse(data.to_json))
    copie = ContactInformation.find_by!(groupe_instructeur_id: cible.id)
    assert_equal "https://example.org/contact", copie.contact_link
    assert_equal "Accueil", copie.nom
  end

  test "une image sans lien de contact (instance plus ancienne) reste applicable" do
    groupe = GroupeInstructeur.create!(procedure: Procedure.create!, label: "g")
    data = { "nom" => "Accueil", "email" => "accueil@example.org", "telephone" => "0102030405", "horaires" => "9h", "adresse" => "ici" }
    DsFederation::ProcedureExtras.sync_contact_information!(groupe, data)
    assert_equal "accueil@example.org", ContactInformation.find_by!(groupe_instructeur_id: groupe.id).email
  end
end
