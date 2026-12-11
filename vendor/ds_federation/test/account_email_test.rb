# frozen_string_literal: true

require_relative "test_helper"

# Changement d'adresse e-mail d'un usager et fusion de comptes.
class AccountEmailTest < FederationTest
  setup do
    @procedure = create_procedure!
    @shared = share!(@procedure)
    @dossier = create_dossier!(procedure: @procedure)
    @user = @dossier.user
    clear_enqueued_jobs
  end

  def last_snapshot
    @shared.outbox_events.order(:sequence).last.body.dig("payload", "snapshot")
  end

  def replica!
    replica_procedure = create_procedure!(libelle: "Réplique")
    [replica_procedure, share!(replica_procedure, origin: @partner)]
  end

  # Image « reçue de B » (identifiants partagés renouvelés), avec l'usager voulu.
  def received(snapshot, sd, user_email, previous = nil)
    copy = JSON.parse(JSON.generate(snapshot).gsub(/(s[dm])_[0-9a-f-]{36}/) { "#{$1}_#{SecureRandom.uuid}" })
    copy.merge("shared_id" => sd, "user_email" => user_email, "user_previous_email" => previous).compact
  end

  def copy_owner(replica_procedure)
    Dossier.joins(:revision).find_by(procedure_revisions: { procedure_id: replica_procedure.id }).user.reload
  end

  test "adresse changée : les dossiers partagés partent tout de suite avec l'ancienne adresse" do
    @user.update!(email: "nouvelle@example.org")

    assert_equal "nouvelle@example.org", last_snapshot["user_email"]
    assert_equal "usager@example.org", last_snapshot["user_previous_email"]
    assert_equal "dossier.user_email_changed", @shared.outbox_events.order(:sequence).last.event_type
  end

  test "brouillons et démarches non partagées : rien n'est envoyé" do
    create_dossier!(procedure: create_procedure!) # démarche non partagée
    @dossier.update_columns(state: "brouillon")
    assert_no_difference(-> { DsFederation::OutboxEvent.count }) { @user.update!(email: "nouvelle@example.org") }
  end

  test "autre instance : le compte est renommé si la nouvelle adresse y est libre" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    replica_procedure, replica = replica!
    sd = "sd_#{SecureRandom.uuid}"
    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: received(last_snapshot, sd, "ancienne@example.org"))
    owner = copy_owner(replica_procedure)

    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner,
                                         snapshot: received(last_snapshot, sd, "nouvelle@example.org", "ancienne@example.org"))

    assert_equal owner.id, copy_owner(replica_procedure).id
    assert_equal "nouvelle@example.org", owner.reload.email
    assert_equal 0, replica.outbox_events.count, "aucun renvoi pendant l'application"
  end

  test "autre instance : nouvelle adresse déjà prise, ancienne adresse absente ou compte d'agent : transfert sans renommage" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    replica_procedure, replica = replica!
    sd = "sd_#{SecureRandom.uuid}"
    apply = ->(email, previous = nil) { DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: received(last_snapshot, sd, email, previous)) }
    apply.call("ancienne@example.org")
    owner = copy_owner(replica_procedure)

    # Transfert à une autre personne (pas d'ancienne adresse) : nouveau compte, l'ancien garde son adresse.
    apply.call("autre@example.org")
    assert_equal "autre@example.org", copy_owner(replica_procedure).email
    assert_equal "ancienne@example.org", owner.reload.email

    # Nouvelle adresse déjà utilisée ici : le dossier va au compte existant.
    existing = User.create!(email: "prise@example.org")
    apply.call("prise@example.org", "autre@example.org")
    assert_equal existing.id, copy_owner(replica_procedure).id

    # Compte d'agent : jamais renommé.
    DsFederation::Accounts.stub(:agent?, true) do
      apply.call("agent@example.org", "prise@example.org")
    end
    assert_equal "prise@example.org", existing.reload.email
  end

  test "fusion de comptes : les dossiers déplacés partent avec l'ancienne adresse" do
    target = User.create!(email: "principal@example.org")
    target.merge(@user)

    assert_equal "principal@example.org", last_snapshot["user_email"]
    assert_equal "usager@example.org", last_snapshot["user_previous_email"]
  end

  test "DS_FEDERATION_RENAME_ACCOUNTS=false : pas de renommage" do
    DsFederation.config.rename_accounts = false
    user = User.create!(email: "a@example.org")
    assert_not DsFederation::Accounts.follow_email_change!(user, "a@example.org", "b@example.org")
  ensure
    DsFederation.config.rename_accounts = true
  end
end
