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

  test "autre instance : changement d'adresse, le dossier reste au même compte, qui n'est pas renommé" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    replica_procedure, replica = replica!
    sd = "sd_#{SecureRandom.uuid}"
    apply = -> (email, previous = nil) { DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: received(last_snapshot, sd, email, previous)) }
    apply.call("ancienne@example.org")
    owner = copy_owner(replica_procedure)

    apply.call("nouvelle@example.org", "ancienne@example.org")
    assert_equal owner.id, copy_owner(replica_procedure).id
    assert_equal "ancienne@example.org", owner.reload.email, "le compte n'est jamais renommé"
    assert_not User.exists?(email: "nouvelle@example.org")

    # Images suivantes (sans ancienne adresse) : toujours le même compte.
    apply.call("nouvelle@example.org")
    assert_equal owner.id, copy_owner(replica_procedure).id
    assert_equal 0, replica.outbox_events.count, "aucun renvoi pendant l'application"

    # Autre dossier du même usager, reçu ensuite avec la nouvelle adresse : même compte.
    other = received(last_snapshot, "sd_#{SecureRandom.uuid}", "nouvelle@example.org")
    copy = DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: other)
    assert_equal owner.id, copy.user_id
  end

  test "autre instance : vrai transfert (sans ancienne adresse), le dossier change de compte" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    replica_procedure, replica = replica!
    sd = "sd_#{SecureRandom.uuid}"
    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: received(last_snapshot, sd, "ancienne@example.org"))
    owner = copy_owner(replica_procedure)

    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: received(last_snapshot, sd, "autre@example.org"))
    assert_equal "autre@example.org", copy_owner(replica_procedure).email
    assert_equal "ancienne@example.org", owner.reload.email
  end

  test "fusion de comptes : les dossiers déplacés partent avec l'ancienne adresse" do
    target = User.create!(email: "principal@example.org")
    target.merge(@user)

    assert_equal "principal@example.org", last_snapshot["user_email"]
    assert_equal "usager@example.org", last_snapshot["user_previous_email"]
  end
end
