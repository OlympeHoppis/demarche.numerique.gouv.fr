# frozen_string_literal: true

namespace :ds_federation do
  namespace :keys do
    desc "Génère la clé de signature de cette instance (à placer dans DS_FEDERATION_PRIVATE_KEY)"
    task :generate do
      require "ds_federation"
      pem = DsFederation::Keys.generate_pem
      key = OpenSSL::PKey::EC.new(pem)
      puts "# Ajoutez cette ligne à votre fichier .env (ne la partagez jamais) :"
      puts "DS_FEDERATION_PRIVATE_KEY=\"#{pem.strip.gsub("\n", '\\n')}\""
      puts
      puts "# Clé publique correspondante (publiée automatiquement par GET /instance) :"
      puts JSON.pretty_generate(DsFederation::Keys.public_jwks(key))
    end
  end

  desc "Affiche la configuration et les instances appairées"
  task status: :environment do
    c = DsFederation.config
    puts "Activée          : #{c.enabled}"
    puts "Identifiant      : #{c.instance_id.presence || '(non défini)'}"
    puts "URL de l'API     : #{c.api_url.presence || '(non définie)'}"
    puts "Clé de signature : #{c.private_key_pem.present? ? "présente, empreinte #{DsFederation::Keys.fingerprints.join(', ')}" : 'ABSENTE'}"
    puts "API des fichiers : #{c.public_files_url.presence || '(non définie)'}"
    puts "Passerelle WSO2 de l'instance partenaire : " \
         "#{c.wso2_token_url.present? ? "#{c.wso2_token_url} (basic #{c.wso2_basic.present? ? 'présent' : 'ABSENT'})" : 'aucune'}"
    puts
    DsFederation::Instance.order(:identifier).each do |i|
      puts "- #{i.identifier} (#{i.status}) #{i.api_url} vue le #{i.last_seen_at || 'jamais'}, fichiers : #{i.files_base_url}"
      puts "  empreinte de sa clé : #{i.key_fingerprints.join(', ')}"
      puts "  ATTENTION : liaison non chiffrée (http), à réserver aux essais" unless i.https?
    end
    puts "Aucune instance appairée." if DsFederation::Instance.none?
    puts
    puts "Événements à envoyer : #{DsFederation::OutboxEvent.where(status: 'pending').count}, " \
         "en échec : #{DsFederation::OutboxEvent.where(status: 'failed').count}"
    puts "Événements reçus à appliquer : #{DsFederation::InboxEvent.where(status: 'received').count}, " \
         "refusés : #{DsFederation::InboxEvent.where(status: 'rejected').count}"
    puts "Images impossibles à construire : #{DsFederation::FailedPublication.count}, " \
         "dossiers différents après un renvoi : #{DsFederation::Supervision.gaps.count}"
  end

  desc "Relance l'envoi et l'application des événements en attente de toutes les démarches (lancé aussi par la tâche horaire de la gem)"
  task deliver_pending: :environment do
    result = DsFederation::Maintenance.deliver_pending!
    puts "#{result[:deliver]} démarche(s) à envoyer, #{result[:apply]} à appliquer : jobs lancés. #{result[:republished]} image(s) refaite(s)."
  end

  desc "Supprime les événements envoyés et appliqués depuis plus de N jours (90 par défaut)"
  task :purge, [:days] => :environment do |_, args|
    days = (args[:days].presence || 90).to_i
    abort "Nombre de jours invalide" unless days.positive?

    result = DsFederation::Maintenance.purge!(days.days.ago)
    puts "#{result[:outbox]} événement(s) envoyé(s) et #{result[:inbox]} reçu(s) supprimé(s)."
  end

  namespace :instances do
    desc "Enregistre une instance partenaire à partir de l'URL de son API (statut : en attente)"
    task :add, [:api_url] => :environment do |_, args|
      abort "Usage : bin/rails 'ds_federation:instances:add[https://autre-instance/api/federation]'" if args[:api_url].blank?
      instance = DsFederation::Instance.register!(args[:api_url])
      puts "Instance #{instance.identifier} enregistrée (#{instance.status})."
      puts "Empreinte de sa clé : #{instance.key_fingerprints.join(', ')}"
      next puts "Clé et adresses inchangées : rien à approuver." if instance.active?

      puts "Comparez cette empreinte avec celle qu'affiche `bin/rails ds_federation:status` sur cette instance."
      puts "Si elles sont identiques : bin/rails 'ds_federation:instances:approve[#{instance.identifier}]'"
    end

    desc "Approuve une instance partenaire"
    task :approve, [:identifier] => :environment do |_, args|
      instance = DsFederation::Instance.find_by!(identifier: args[:identifier])
      instance.approve!
      puts "Instance #{instance.identifier} approuvée."
    end

    desc "Révoque une instance partenaire"
    task :revoke, [:identifier] => :environment do |_, args|
      DsFederation::Instance.find_by!(identifier: args[:identifier]).revoke!
      puts "Instance #{args[:identifier]} révoquée."
    end

    desc "Teste l'authentification avec une instance partenaire (les deux côtés doivent avoir approuvé)"
    task :ping, [:identifier] => :environment do |_, args|
      instance = DsFederation::Instance.find_by!(identifier: args[:identifier])
      response = instance.client.post("ping", {})
      puts "HTTP #{response.status} #{response.json.to_json}"
      exit(1) unless response.status == 200
    end
  end

  desc "Compare maintenant les dossiers d'une démarche partagée avec ceux de l'instance partenaire (fait chaque nuit)"
  task :reconcile, [:shared_id] => :environment do |_, args|
    shared = DsFederation::SharedProcedure.find_by!(shared_id: args[:shared_id])
    DsFederation::Reconciliation.check_partner!(shared.partner_instance)
    puts "#{DsFederation::Reconciliation.run!(shared)} dossier(s) comparé(s) : l'instance partenaire demandera les images qui lui manquent."
  end

  desc "Relance l'application des événements refusés d'une démarche partagée (après correction)"
  task :retry, [:shared_id] => :environment do |_, args|
    shared = DsFederation::SharedProcedure.find_by!(shared_id: args[:shared_id])
    result = DsFederation::Supervision.retry!(shared)
    DsFederation::ApplyJob.perform_now(shared.id)
    DsFederation::DeliverJob.perform_now(shared.id) if result[:sent].positive?
    puts "#{result[:received]} événement(s) reçu(s) et #{result[:sent]} envoi(s) relancé(s)."
    shared.inbox_events.where(status: "rejected").find_each { |e| puts "Toujours refusé : n° #{e.sequence} #{e.rejection_reason}" }
  end

  desc "Renvoie à leur instance partenaire toutes les démarches partagées depuis cette instance (après une mise à jour de la gem)"
  task resync_procedures: :environment do
    shared = DsFederation::SharedProcedure.active.where(origin_instance_id: nil).where.not(procedure_id: nil)
    shared.find_each { |s| DsFederation::Publisher.procedure_changed(s.procedure, "procedure.updated", dedupe: false) }
    puts "#{shared.count} démarche(s) renvoyée(s)."
  end

  desc "Renvoie à l'instance partenaire l'image de tous les dossiers déposés de la démarche partagée"
  task :resync_dossiers, [:shared_id] => :environment do |_, args|
    shared = DsFederation::SharedProcedure.find_by!(shared_id: args[:shared_id])
    procedure = shared.procedure or abort "démarche locale introuvable"
    dossiers = ::Dossier.joins(:revision).where(procedure_revisions: { procedure_id: procedure.id }).where.not(state: "brouillon")
    dossiers.find_each { DsFederation::Publisher.dossier_changed(_1, "resync", force: true) }
    DsFederation::DeliverJob.perform_now(shared.id)
    puts "#{dossiers.count} dossier(s) renvoyé(s)."
  end
end
