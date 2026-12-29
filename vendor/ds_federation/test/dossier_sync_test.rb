# frozen_string_literal: true

require "test_helper"

class DossierSyncTest < FederationTest
  setup do
    @procedure = create_procedure!(libelle: "Origine")
    @shared = share!(@procedure)
    @dossier = create_dossier!(procedure: @procedure)
    clear_enqueued_jobs
  end

  def last_snapshot
    @shared.outbox_events.order(:sequence).last.body.dig("payload", "snapshot")
  end

  # Image reçue « de B » pour une réplique : identifiants partagés renouvelés (B ne connaît pas ceux de A).
  def foreign_copy(snapshot)
    JSON.parse(JSON.generate(snapshot).gsub(/(s[dm])_[0-9a-f-]{36}/) { "#{$1}_#{SecureRandom.uuid}" })
  end

  def replica!
    replica_procedure = create_procedure!(libelle: "Réplique")
    [replica_procedure, share!(replica_procedure, origin: @partner)]
  end

  test "l'image d'un dossier part une fois ; une image identique n'est pas renvoyée" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    DsFederation::Publisher.dossier_changed(@dossier, "attestation_updated")
    assert_equal 1, @shared.outbox_events.count
    assert_equal "Premier message", last_snapshot["commentaires"].first["body"]
    assert_equal [1], @shared.outbox_events.pluck(:sequence)

    DsFederation::Publisher.dossier_changed(@dossier, "resync", force: true)
    assert_equal [1, 2], @shared.outbox_events.order(:sequence).pluck(:sequence)

    @dossier.update!(motivation: "Accepté")
    DsFederation::Publisher.dossier_changed(@dossier, "application_approved")
    assert_equal 3, @shared.outbox_events.count
  end

  test "un message posté envoie l'image du dossier (accroche après validation)" do
    Commentaire.create!(dossier: @dossier, body: "Deuxième", email: "instructeur@example.org")
    assert_equal %w[Premier\ message Deuxième], last_snapshot["commentaires"].map { _1["body"] }
  end

  test "recopie d'un dossier reçu, puis nouvelle réception sans doublon" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    snapshot = foreign_copy(last_snapshot)
    replica_procedure, replica = replica!

    2.times { DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: snapshot) }

    copy = Dossier.joins(:revision).find_by(procedure_revisions: { procedure_id: replica_procedure.id })
    assert_equal "en_construction", copy.state
    assert_equal ["bonjour"], ChampData.where(dossier_id: copy.id).pluck(:value)
    assert_equal ["Premier message"], Commentaire.where(dossier_id: copy.id).pluck(:body)
    assert_equal 0, replica.outbox_events.count, "aucun renvoi pendant l'application"
  end

  test "un identifiant de dossier d'une autre démarche est refusé" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    snapshot = last_snapshot.deep_dup # mêmes identifiants que le dossier de la démarche d'origine
    snapshot["attributes"]["state"] = "refuse"
    _, replica = replica!

    assert_raises(DsFederation::Error) do
      DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: snapshot)
    end
    assert_equal "en_construction", @dossier.reload.state
  end

  test "un message désigné par l'identifiant d'un message d'une autre démarche est refusé" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    original_message_id = last_snapshot["commentaires"].first["shared_id"]
    snapshot = foreign_copy(last_snapshot)
    snapshot["commentaires"].first["shared_id"] = original_message_id
    snapshot["commentaires"].first["body"] = "texte modifié"
    _, replica = replica!

    assert_raises(DsFederation::Error) do
      DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: snapshot)
    end
    assert_equal "Premier message", Commentaire.where(dossier_id: @dossier.id).first.body
  end

  test "type de champ arbitraire refusé" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    snapshot = foreign_copy(last_snapshot)
    snapshot["champs"].first["type"] = "User"
    _, replica = replica!
    assert_raises(DsFederation::Error) do
      DsFederation::DossierImporter.apply!(shared_procedure: replica, origin: @partner, snapshot: snapshot)
    end
  end

  test "après réception, la modification locale suivante est bien envoyée" do
    DsFederation::Publisher.dossier_changed(@dossier, "application_submitted")
    record = DsFederation::SharedRecord.find_by(record_type: "Dossier", record_id: @dossier.id)
    assert record.version_vector["sent_digest"].present?

    # Le partenaire renvoie une image faite sur l'état reçu : appliquée, l'empreinte est oubliée.
    reply = last_snapshot.merge("state_id" => "B1", "base_state_id" => last_snapshot["state_id"])
    DsFederation::DossierImporter.apply!(shared_procedure: @shared, origin: @partner, snapshot: reply)
    assert_nil record.reload.version_vector["sent_digest"]
    assert_equal "B1", record.version_vector["state"]
    DsFederation::Publisher.dossier_changed(@dossier, "application_updated")
    assert_equal 2, @shared.outbox_events.count
  end
end
