# frozen_string_literal: true

require "test_helper"

# Modifications simultanées d'un même dossier : la version de l'instance d'origine l'emporte.
class ConflictsTest < FederationTest
  setup do
    @procedure = create_procedure!
    @shared = share!(@procedure) # démarche d'origine : cette instance (A)
    @dossier = create_dossier!(procedure: @procedure)
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    @sent = last_snapshot
  end

  def last_snapshot
    @shared.outbox_events.order(:sequence).last.body.dig("payload", "snapshot")
  end

  def receive(snapshot)
    DsFederation::DossierImporter.apply!(shared_procedure: @shared, origin: @partner, snapshot: snapshot)
  end

  # Image « de B » : même dossier, autre état et un nouveau message.
  def from_partner(base:, state: "en_instruction", message: "Message de B")
    snapshot = @sent.deep_dup
    snapshot["attributes"]["state"] = state
    snapshot["commentaires"] << snapshot["commentaires"].first.merge("shared_id" => "sm_#{SecureRandom.uuid}", "body" => message)
    snapshot.merge("state_id" => "B-#{SecureRandom.hex(4)}", "base_state_id" => base)
  end

  test "image de la réplique faite sur l'état courant de l'origine : appliquée" do
    receive(from_partner(base: @sent["state_id"]))
    assert_equal "en_instruction", @dossier.reload.state
  end

  test "modification concurrente de la réplique : écartée, mais ses nouveaux messages sont gardés" do
    based_on_first = from_partner(base: @sent["state_id"], state: "refuse")
    # A modifie le dossier avant d'avoir reçu l'image de B.
    @dossier.update!(state: "accepte")
    DsFederation::Publisher.dossier_changed(@dossier, "application_approved")

    receive(based_on_first)
    assert_equal "accepte", @dossier.reload.state, "la version de l'origine l'emporte"
    assert_includes Commentaire.where(dossier_id: @dossier.id).pluck(:body), "Message de B"
    assert_equal 1, DsFederation::SharedRecord.find_by(record_type: "Dossier", record_id: @dossier.id).version_vector["conflicts"]
  end

  test "une suite d'images de la réplique faites sur un état écarté est écartée aussi" do
    first = from_partner(base: @sent["state_id"], state: "refuse")
    second = from_partner(base: first["state_id"], state: "sans_suite")
    @dossier.update!(state: "accepte")
    DsFederation::Publisher.dossier_changed(@dossier, "application_approved")

    receive(first)
    receive(second)
    assert_equal "accepte", @dossier.reload.state
  end

  test "sur la réplique, les images de l'origine sont toujours appliquées" do
    replica_procedure = create_procedure!(libelle: "Réplique")
    replica = share!(replica_procedure, origin: @partner)
    snapshot = JSON.parse(JSON.generate(@sent).gsub(/(s[dm])_[0-9a-f-]{36}/) { "#{$1}_#{SecureRandom.uuid}" })
    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: snapshot)
    copy = Dossier.joins(:revision).find_by(procedure_revisions: { procedure_id: replica_procedure.id })

    # La réplique modifie le dossier (son image part vers l'origine)…
    copy.update!(state: "refuse")
    DsFederation::Publisher.dossier_changed(copy, "application_rejected")
    # …pendant que l'origine accepte : l'image de l'origine, faite sur l'ancien état, est appliquée quand même.
    later = snapshot.deep_dup
    later["attributes"]["state"] = "accepte"
    later["state_id"] = "A2"
    later["base_state_id"] = snapshot["state_id"]
    DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: later)
    assert_equal "accepte", copy.reload.state
  end

  test "image d'une instance en 0.6.0 (sans identifiant d'état) : appliquée comme avant" do
    receive(from_partner(base: nil).except("state_id", "base_state_id"))
    assert_equal "en_instruction", @dossier.reload.state
  end
end
