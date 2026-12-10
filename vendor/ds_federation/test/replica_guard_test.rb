# frozen_string_literal: true

require "test_helper"

# Réplique : l'administration de la démarche est en consultation seule.
class ReplicaGuardTest < FederationTest
  setup do
    @replica = create_procedure!(libelle: "Réplique")
    share!(@replica, origin: @partner)
    @own = create_procedure!(libelle: "Locale")
    share!(@own)
    @session = ActionDispatch::Integration::Session.new(Rails.application)
  end

  def request(method, path, **options)
    @session.process(method, path, **options)
    @session.response
  end

  test "modification d'une réplique refusée, avec retour à la page précédente" do
    response = request(:patch, "/admin/procedures/#{@replica.id}", headers: { "Referer" => "/admin/procedures/#{@replica.id}/edit" })
    assert_equal 303, response.status
    assert_equal "/admin/procedures/#{@replica.id}/edit", response.headers["location"]

    %w[/types_de_champ /publish /archive /groupe_instructeurs /attestation_template_v2 /clone].each do |rest|
      assert_includes [303, 403], request(:post, "/admin/procedures/#{@replica.id}#{rest}").status, rest
    end
    assert_equal 403, request(:delete, "/admin/procedures/#{@replica.id}/types_de_champ/12", as: :json).status
  end

  test "consultation, instructeurs des groupes et experts restent possibles sur la réplique" do
    assert_equal 404, request(:get, "/admin/procedures/#{@replica.id}/edit").status
    assert_equal 404, request(:post, "/admin/procedures/#{@replica.id}/groupe_instructeurs/3/add_instructeurs").status
    assert_equal 404, request(:post, "/admin/procedures/#{@replica.id}/experts").status
  end

  test "la démarche d'origine et les démarches non partagées ne sont pas concernées" do
    assert_equal 404, request(:patch, "/admin/procedures/#{@own.id}").status
    assert_equal 404, request(:patch, "/admin/procedures/999999").status
  end
end
