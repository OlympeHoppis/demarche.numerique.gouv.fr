# frozen_string_literal: true

require_relative "test_helper"

# Réplique : mutations GraphQL de démarche refusées ; groupes de l'origine envoyés tout de suite.
class GraphqlGuardTest < FederationTest
  def demarche(procedure) = Mutations::FindDemarcheInput.new(number: procedure.id.to_s)

  test "réplique : les mutations de démarche sont refusées avec un message" do
    procedure = create_procedure!(libelle: "Avant")
    share!(procedure, origin: @partner)

    result = Mutations::DemarcheModifierParametres.new.resolve(demarche: demarche(procedure), title: "Après")
    assert_match(/réplique/, I18n.with_locale(:fr) { Mutations::DemarcheModifierParametres.new.resolve(demarche: demarche(procedure), title: "Après") }[:errors].first)
    assert result[:errors]
    assert_equal "Avant", procedure.reload.libelle

    groupe = procedure.defaut_groupe_instructeur
    result = Mutations::GroupeInstructeurModifier.new.resolve(groupe_instructeur: groupe, label: "autre")
    assert result[:errors]
    assert_equal "défaut", groupe.reload.label
  end

  test "origine et démarche non partagée : mutations inchangées" do
    origin = create_procedure!(libelle: "Avant")
    share!(origin)
    local = create_procedure!(libelle: "Avant")

    [origin, local].each do |procedure|
      result = Mutations::DemarcheModifierParametres.new.resolve(demarche: demarche(procedure), title: "Après")
      assert_nil result[:errors]
      assert_equal "Après", procedure.reload.libelle
    end
  end

  test "réplique : la gestion des instructeurs des groupes reste permise" do
    procedure = create_procedure!
    share!(procedure, origin: @partner)

    result = Mutations::GroupeInstructeurAjouterInstructeurs.new.resolve(groupe_instructeur: procedure.defaut_groupe_instructeur)
    assert_nil result[:errors]
  end

  test "exceptions réglables par DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED" do
    assert_includes DsFederation::GraphqlGuard.install!, "groupeInstructeurModifier"
    DsFederation.config.replica_graphql_allowed = ["groupeInstructeurModifier"]
    assert_not_includes DsFederation::GraphqlGuard.install!, "groupeInstructeurModifier"
  ensure
    DsFederation.config.replica_graphql_allowed = []
  end

  test "origine : un groupe créé ou modifié envoie l'image de la démarche" do
    procedure = create_procedure!
    share!(procedure)
    calls = []
    DsFederation::Publisher.stub(:procedure_changed, ->(p, type, **) { calls << [p.id, type] }) do
      groupe = GroupeInstructeur.create!(procedure:, label: "Nord")
      groupe.update!(label: "Nord-Est")
    end
    assert_equal [[procedure.id, "procedure.updated"]] * 2, calls
  end

  test "réplique : un groupe renommé sur l'origine est renommé, pas dupliqué" do
    procedure = create_procedure!
    share!(procedure, origin: @partner)
    snapshot = ->(label) { { "format_version" => DsFederation::ProcedureSnapshot::FORMAT_VERSION,
                             "groupe_instructeurs" => [{ "shared_id" => "sg_1", "label" => label, "closed" => false }] } }

    DsFederation::ProcedureImporter.new(snapshot.call("Nord")).send(:sync_groupes!, procedure, nil)
    DsFederation::ProcedureImporter.new(snapshot.call("Nord-Est")).send(:sync_groupes!, procedure, nil)

    assert_equal ["Nord-Est", "défaut"], procedure.groupe_instructeurs.reload.pluck(:label).sort
  end
end
