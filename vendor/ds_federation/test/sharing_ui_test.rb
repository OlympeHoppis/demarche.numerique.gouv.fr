# frozen_string_literal: true

require_relative "test_helper"

# Page « Partage » (0.12.0) : droit de partage, partage prévu à la publication, informations sur la
# démarche partenaire, carte et badges insérés dans les pages de DS.
class SharingUiTest < FederationTest
  Admin = Struct.new(:id, :email)

  # Client de l'instance B simulé : enregistre les appels et renvoie la réponse donnée.
  class FakeClient
    attr_reader :calls

    def initialize(status: 201, json: { "procedure_id" => 4087, "path" => "aide-asso" })
      @status = status
      @json = json
      @calls = []
    end

    def post(path, payload)
      @calls << [:post, path, payload]
      DsFederation::Client::Response.new(@status, @json.merge("shared_id" => payload[:shared_id]))
    end

    def get(path, _params = {})
      @calls << [:get, path]
      DsFederation::Client::Response.new(@status == 201 ? 200 : @status, @json)
    end
  end

  setup do
    @procedure = create_procedure!
    @procedure.update!(aasm_state: "brouillon")
    @admin = Admin.new(7, "admin@example.org")
  end

  # Client HTTP de toutes les instances remplacé le temps du bloc ; images et envois neutralisés.
  def with_client(client, &)
    original = DsFederation::Instance.instance_method(:client)
    DsFederation::Instance.define_method(:client) { client }
    DsFederation::ProcedureSnapshot.stub(:build, { "libelle" => "Démarche" }) do
      DsFederation::Publisher.stub(:procedure_changed, nil, &)
    end
  ensure
    DsFederation::Instance.define_method(:client, original)
  end

  test "droit de partage : requis par défaut, ouvert à tous avec DS_FEDERATION_SHARING_RIGHT=everyone" do
    assert_not DsFederation::SharingRight.granted?(@admin)
    DsFederation::SharingRight.create!(administrateur_id: @admin.id, granted_by: "super@example.org")
    assert DsFederation::SharingRight.granted?(@admin)
    assert_not DsFederation::SharingRight.granted?(nil)

    DsFederation.config.sharing_right = "everyone"
    assert DsFederation::SharingRight.granted?(Admin.new(99, "autre@example.org"))
  ensure
    DsFederation.config.sharing_right = "required"
  end

  test "brouillon : le partage s'active et se désactive sans rien envoyer" do
    client = FakeClient.new
    with_client(client) do
      DsFederation::Sharing.request!(@procedure, @partner, requested_by: @admin.email)
      assert_equal :planned, DsFederation::SharingStatus.kind(@procedure.id)
      DsFederation::Sharing.cancel_request!(@procedure)
    end
    assert_nil DsFederation::SharingStatus.kind(@procedure.id)
    assert_empty client.calls
  end

  test "démarche publiée : le partage prévu ne peut plus être activé ni désactivé" do
    @procedure.update!(aasm_state: "publiee")
    assert_raises(DsFederation::Sharing::Failure) { DsFederation::Sharing.request!(@procedure, @partner) }
    assert_raises(DsFederation::Sharing::Failure) { DsFederation::Sharing.cancel_request!(@procedure) }
  end

  test "à la publication, le partage prévu crée la réplique et retient son numéro sur B" do
    DsFederation::Sharing.request!(@procedure, @partner)
    @procedure.update!(aasm_state: "publiee")
    client = FakeClient.new
    with_client(client) { DsFederation::Sharing.fulfill_request(@procedure) }

    shared = DsFederation::SharedProcedure.find_by!(procedure_id: @procedure.id)
    assert_equal 4087, shared.remote_procedure_id
    assert_equal "http://b.test/admin/procedures/4087", shared.partner_admin_url
    assert_equal "http://b.test/commencer/aide-asso", shared.partner_public_url
    assert_not DsFederation::ShareRequest.exists?(procedure_id: @procedure.id)
    assert_equal :origin, DsFederation::SharingStatus.kind(@procedure.id)
    assert_equal [:post, "shared_procedures"], client.calls.first.first(2)
  end

  test "un refus de B à la publication est retenu, sans annuler la publication" do
    DsFederation::Sharing.request!(@procedure, @partner)
    @procedure.update!(aasm_state: "publiee")
    with_client(FakeClient.new(status: 422, json: { "detail" => "service inconnu" })) do
      assert_nil DsFederation::Sharing.fulfill_request(@procedure)
    end

    request = DsFederation::ShareRequest.find_by!(procedure_id: @procedure.id)
    assert_match "service inconnu", request.last_error
    assert_equal :failed, DsFederation::SharingStatus.kind(@procedure.id)
    assert_not DsFederation::SharedProcedure.exists?(procedure_id: @procedure.id)
  end

  test "publish_or_reopen! déclenche le partage prévu après la publication" do
    klass = Class.new(Procedure) do
      def self.name = "Procedure"
      def publish_or_reopen!(*) = update!(aasm_state: "publiee")
    end
    klass.prepend(DsFederation::Hooks::ProcedureHooks)
    procedure = klass.find(@procedure.id)
    DsFederation::Sharing.request!(procedure, @partner)

    with_client(FakeClient.new) { procedure.publish_or_reopen!(nil, "aide-asso") }
    assert DsFederation::SharedProcedure.exists?(procedure_id: procedure.id)
  end

  test "numéro sur l'instance partenaire demandé une fois s'il est inconnu" do
    shared = share!(@procedure)
    client = FakeClient.new
    with_client(client) do
      DsFederation::Sharing.refresh_remote_info(shared)
      DsFederation::Sharing.refresh_remote_info(shared)
    end
    assert_equal 4087, shared.reload.remote_procedure_id
    assert_equal 1, client.calls.size
  end

  test "l'API donne le numéro et l'adresse de la démarche à l'instance partenaire seulement" do
    shared = share!(@procedure)
    session = ActionDispatch::Integration::Session.new(Rails.application)
    path = "/api/federation/shared_procedures/#{shared.shared_id}"
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :get, path: path) }
    session.get(path, headers: { "Authorization" => "Bearer #{jwt}" })
    assert_equal 200, session.response.status
    assert_equal @procedure.id, JSON.parse(session.response.body)["procedure_id"]

    other = DsFederation::SharedProcedure.create!(procedure_id: create_procedure!.id, shared_id: "sp_autre",
      partner_instance: DsFederation::Instance.create!(identifier: "instance-c.test", api_url: "http://c.test/api/federation",
                                                      status: "active", public_jwks: @partner.public_jwks))
    path = "/api/federation/shared_procedures/#{other.shared_id}"
    jwt = as_partner { DsFederation::Token.issue(audience: "instance-a.test", method: :get, path: path) }
    session.get(path, headers: { "Authorization" => "Bearer #{jwt}" })
    assert_equal 404, session.response.status
  end

  test "badges : « Partage prévu » pour les administrateurs seulement" do
    assert_equal "Partagée", DsFederation::SharingStatus.badge(:origin).label
    assert_equal "Partagée (réplique)", DsFederation::SharingStatus.badge(:replica, audience: :instructeur).label
    assert_equal "Partage prévu", DsFederation::SharingStatus.badge(:planned).label
    assert_nil DsFederation::SharingStatus.badge(:planned, audience: :instructeur)
    assert_nil DsFederation::SharingStatus.badge(nil)
    assert_includes DsFederation::SharingStatus.badge_html(:origin), %(class="fr-badge fr-badge--sm fr-badge--no-icon fr-badge--info ds-federation-badge")
  end

  test "liste des démarches de l'administrateur : badge après le titre des démarches partagées" do
    other = create_procedure!(libelle: "Autre")
    share!(@procedure)
    html = <<~HTML
      <div class="card"><h3 class="card-title">
      <a href="/admin/procedures/#{@procedure.id}">Partagée ici</a>
      </h3></div>
      <div class="card"><h3 class="card-title">
      <a href="/admin/procedures/#{other.id}">Autre</a>
      </h3></div>
    HTML
    result = DsFederation::AdminViews.decorate_list(html)
    assert_includes result, %(Partagée ici</a> <span class="fr-badge)
    assert_includes result, %(Autre</a>\n</h3>)
    assert_equal 1, result.scan("ds-federation-badge").size
  end

  test "gestion de la démarche : section « Partage » insérée avant « Autres paramètres »" do
    html = %(<h3 class="fr-h6">Paramètres prioritaires</h3><div>…</div>\n  <h3 class="fr-h6">Autres paramètres</h3><div>…</div>)
    result = DsFederation::AdminViews.inject_tile(html, "<p>carte</p>")
    assert_operator result.index(">Partage</h3>"), :<, result.index("Autres paramètres")
    assert_includes result, "<p>carte</p>"
    assert_equal "<p>sans repère</p>", DsFederation::AdminViews.inject_tile("<p>sans repère</p>", "<p>carte</p>")
  end
end
