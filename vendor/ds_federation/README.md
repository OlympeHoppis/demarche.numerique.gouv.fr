# ds_federation

Gem Rails (engine) qui ajoute à Démarches Numériques les **démarches partagées** entre deux instances,
sans modifier le code de l'application. Spécification : voir le document « Démarches partagées entre instances ».

**Version 0.18.0** (voir [CHANGELOG.md](CHANGELOG.md)) (0.4.2 : champ « lien vers un dossier » traduit d’une instance à l’autre. 0.4.3–0.4.4 : types de champ masqués dans l’éditeur via `DS_FEDERATION_HIDDEN_TYPE_CHAMPS`, par défaut `france_connect,rna,rnf,annuaire_education,epci` ; valeur vide = tout afficher).

Description de l'API : [docs/openapi.yaml](docs/openapi.yaml) (OpenAPI 3.1, à ouvrir dans https://editor.swagger.io).
Une description par rôle, versionnée par la version du protocole et tirée de celle-ci par `rake openapi:instances` :
[instance A, origine](docs/openapi-instance-a-1.7.yaml) et [instance B, réplique](docs/openapi-instance-b-1.7.yaml)
(protocole 1.7, gem 0.19.0 et suivantes). Les versions précédentes restent dans `docs/` (1.6 : gem 0.18.0, 1.5 : gem 0.15.1 à 0.17.0, 1.4 : gem 0.14.0, 1.3 : gem 0.13.0, 1.2 : gem 0.12.x).

- Lot 1 (socle) : appairage des instances, authentification signée, API REST inter-instances, outbox et inbox d'événements.
- Lot 2 (démarche) : page « Partage » d'une démarche, création de la réplique sur l'instance partenaire,
  propagation des publications et des modifications de la démarche.

- Lot 3a (dossiers) : un dossier déposé sur l'une des instances apparaît sur l'autre, avec son demandeur,
  ses champs, ses annotations privées, ses pièces jointes et ses zones de carte. Ses changements d'état
  (passage en instruction, acceptation, refus, classement sans suite, retour en construction) et sa
  motivation sont recopiés dans les deux sens.

- 0.3.1 : messagerie (messages et leurs pièces jointes, suppressions) et historique des décisions
  (traitements) recopiés dans les deux sens ; date d'expiration recalculée sur la copie.

- 0.3.3 : clôture, dépublication et réouverture d'une démarche reproduites sur l'autre instance, quel que
  soit le côté. Motif et précisions recopiés ; les e-mails de clôture aux usagers restent à envoyer depuis une seule instance.

- 0.4.0 (lot 4) :
  - avis d'experts (demande, réponse, pièces jointes, rappel, révocation) dans les deux sens ; l'expert est
    rattaché à la démarche sur l'instance qui reçoit (compte créé au besoin, sans mot de passe utilisable) ;
  - annotations privées envoyées dès leur enregistrement, même sans autre action sur le dossier ;
  - étiquettes du dossier (rapprochées par leur nom), archivage, corbeille, transfert à un autre usager,
    demandes de correction et attentes de réponse ;
  - justificatif de décision et attestation PDF (celle de l'instance qui a décidé, sans régénération) ;
  - démarche : étiquettes, modèles d'e-mails, modèles d'attestation (avec logo et signature), logo, notice
    et délibération, envoyés par l'instance d'origine.
- Lot 5 (paramètres de la démarche) : date de clôture automatique, notification des usagers à la clôture,
  affichage du délai d'instruction, modification des dossiers par les instructeurs, zones (rapprochées
  par acronyme), étiquettes de catégorie, message affiché après le dépôt, référentiels externes des champs
  (lignes comprises ; valeurs des listes déroulantes retraduites), coordonnées des groupes d'instructeurs.

- 0.6.0 (revue de code) : contrôles renforcés sur ce que l'instance partenaire envoie, anti-rejeu des jetons,
  nouveaux essais automatiques en cas de panne passagère, pièces jointes transférées en flux, images de dossier
  construites en quelques requêtes et non renvoyées si elles n'ont pas changé, tâches d'exploitation
  (`deliver_pending`, `purge`), banc d'essai automatisé. Protocole inchangé : une 0.6.0 dialogue avec une 0.5.0.

- 0.7.0 : règles décidées le 2026-12-10.
  - **Réplique en consultation** : sur l'instance qui reçoit la démarche, toute modification de la démarche par un
    administrateur est refusée (paramétrage, formulaire, modèles, groupes, publication, clôture, réouverture, clonage).
    Restent possibles : instructeurs des groupes et réaffectation de dossiers, experts, exports et archives
    (réglable par `DS_FEDERATION_REPLICA_ADMIN_ALLOWED`, `none` = aucune exception).
  - **Conflits** : si un même dossier est modifié en même temps sur les deux instances, la version de l'instance
    d'origine l'emporte. L'image écartée de la réplique ne laisse que ses nouveaux messages et avis.
  - La clôture, la dépublication et la réouverture ne partent plus que de l'instance d'origine.

- 0.8.0 : API des fichiers revue (règles du 2026-12-10).
  - Tous les points d'accès des fichiers sous `/api/file/` (`DS_FEDERATION_FILE_MOUNT_PATH`), en deux appels :
    métadonnées (JSON), puis contenu (corps brut, sans multipart).
  - Aucun fichier n'est poussé : l'instance qui reçoit une image vient chercher ses fichiers. B ne peut rien
    envoyer à A ; A récupère chez B ce que B annonce. Aucun point d'accès n'accepte de fichier en entrée.
  - Seuls les fichiers JPEG, PNG, PDF et texte de 8 Mo au plus sont échangés. Les autres (Word, tableur, ZIP…)
    restent sur l'instance où ils ont été déposés et sont listés sur la page Partage de l'autre instance.
  - Intégrité : taille, MD5, SHA-256 et type réel du contenu vérifiés ; en cas d'écart, nouvel essai puis motif affiché.
  - Protocole 1.1 : les deux instances doivent passer en 0.8.0 ensemble (l'ancien `/api/federation/blobs` est retiré).

- 0.9.0 : mêmes règles pour les fichiers déposés dans l'interface, sur les démarches partagées (A et B).
  - Pièces jointes des dossiers et des annotations privées, messagerie, avis d'experts, justificatif de décision :
    JPEG, PNG, PDF ou texte, 8 Mo au plus, extension et contenu conformes. Sinon, le dépôt est refusé avec un
    message (fr/en) à l'endroit habituel des erreurs de DS.
  - Les indications du champ de dépôt (formats proposés, taille maximale) sont restreintes de la même façon,
    sans modifier les réglages de la démarche.
  - Seuls les nouveaux dépôts sont contrôlés : fichiers déjà présents, copies (clonage) et réplication ne le sont pas.
  - Limites : le fichier est envoyé au stockage avant d'être refusé (DS supprime ensuite les fichiers non rattachés) ;
    les natures imposées par DS (titre d'identité…) gardent leurs propres règles en plus.
  - `DS_FEDERATION_UPLOAD_POLICY=off` désactive ce contrôle.

- 0.10.0 : API GraphQL de DS.
  - Les mutations des dossiers (statut, messages, étiquettes, annotations, archivage…) sont synchronisées comme
    les actions faites dans l'interface : la gem s'accroche aux modèles, pas aux écrans.
  - Sur une réplique, les mutations qui modifient la démarche (publication, paramètres, administrateurs, groupes,
    webhooks) sont refusées. La gestion des instructeurs des groupes reste permise.
  - Sur l'origine, une création ou modification de groupe d'instructeurs part tout de suite ; un groupe renommé
    est renommé sur la réplique.

- 0.11.0 : changement d'adresse e-mail d'un usager.
  - Adresse changée ou comptes fusionnés : ses dossiers partagés partent tout de suite, avec l'ancienne adresse.
  - 0.11.1 : l'autre instance ne modifie aucun compte (identité gérée par le fournisseur de connexion, Keycloak) :
    le dossier reste au même compte local, la nouvelle adresse étant retenue comme alias. Un vrai transfert à une
    autre personne change toujours le propriétaire.
  - 0.11.2 : le changement d'adresse depuis le profil DN est refusé sur chaque instance (adresse gérée par Keycloak).

Volontairement non synchronisés : modifications faites sur la réplique de la démarche, liste des experts et rattachement des instructeurs aux groupes (propres à chaque instance), suivi des dossiers par les instructeurs. Partage d'une démarche ayant déjà des dossiers et arrêt du partage : lot suivant.

## Dossiers (lot 3a)

La gem suit les événements métier des dossiers (`Dossier#emit_webhook_event` : dépôt, modification,
passage en instruction, décisions…). À chacun, l'instance où l'action a eu lieu envoie une image complète
du dossier. L'autre instance la recopie **sans rejouer la transition** : aucun e-mail n'est envoyé et
aucune attestation n'est générée sur la copie, l'instance d'origine de l'action s'en charge.

- Les usagers absents de l'instance réceptrice y sont créés sans mot de passe utilisable.
- Seuls les champs validés (flux `main`) sont recopiés ; une modification en cours non soumise reste locale.
- Les pièces jointes sont récupérées sur l'instance d'origine (`GET /api/files/:jeton`, contenu seul, décrit par l'annonce de
  l'image), vérifiées par leur taille, leurs empreintes et leur type, et réutilisées si elles n'ont pas changé.
- Un événement refusé ne retient que son dossier (0.18.0), et l'image suivante du même dossier le remplace ;
  nouvel essai à la main : `bin/rails 'ds_federation:retry[<shared_id>]'` ou le manager.
- Messagerie : chaque message reçoit un identifiant partagé ; l'instance réceptrice ajoute les messages
  inconnus et met à jour les autres, sans e-mail. Un instructeur inconnu de l'instance réceptrice y est
  créé (compte sans mot de passe utilisable) pour que son message reste attribué à l'administration.
- Image jointe que DN réécrit après son dépôt (photo redressée, filigrane) : l'envoi attend la fin de ce traitement,
  dix minutes au plus.
- Un dossier supprimé sur une instance n'y est pas recréé par les événements suivants de l'autre.
- Décisions automatiques (SVA/SVR, démarche déclarative, passage en instruction à la clôture) : prises par l'instance
  d'origine seulement. Si elle est arrêtée, elles attendent son retour.
- Modifications simultanées : la version de l'instance d'origine l'emporte. Exception : une décision (acceptation, refus,
  classement sans suite) rendue sur la réplique est gardée si l'origine n'a changé entre-temps que des étiquettes, des
  annotations privées ou l'archivage. Un message ou un avis suffit à faire primer l'origine.
- Pour renvoyer toutes les démarches partagées depuis cette instance (après une mise à jour de la gem) :
  `bin/rails ds_federation:resync_procedures`.
- Pour renvoyer tous les dossiers déposés d'une démarche (après une mise à jour de la gem) :
  `bin/rails 'ds_federation:resync_dossiers[<shared_id>]'`.

## Partager une démarche (lot 2, page revue en 0.12.0)

1. Appairer les deux instances (voir plus bas).
2. Dans le manager de A, ouvrir la fiche de l'administrateur et cliquer sur « Autoriser le partage de démarches »
   (champ « Partage de démarches »). Sans ce droit, l'administrateur voit la page « Partage » mais ne peut pas
   activer le partage. `DS_FEDERATION_SHARING_RIGHT=everyone` donne ce droit à tous les administrateurs.
3. Dans la gestion de la démarche (`/admin/procedures/<id>`), section « Partage », ouvrir la carte
   « Partage avec une autre instance ».
4. Démarche en brouillon : activer le bouton « Partager cette démarche avec … » et enregistrer. Le partage est
   effectif à la publication : la réplique est créée sur B juste après. Avant la publication, le partage se
   désactive ; après, il ne s'arrête plus. Un échec à la publication (B injoignable…) ne bloque pas la publication :
   il s'affiche sur la page « Partage », avec un bouton « Réessayer le partage ».
5. Démarche publiée et partagée : la page affiche l'instance B, le numéro de la démarche sur B, les liens vers sa
   gestion et son adresse de dépôt sur B, et l'état de la synchronisation. Une démarche publiée non partagée et sans
   dossier déposé peut encore être partagée tout de suite (« Partager maintenant »).

Retirer le droit de partage à un administrateur n'arrête pas les partages en place.
Les listes de démarches affichent un badge : « Partagée » (ou « Partagée (réplique) » sur B) pour les administrateurs
et les instructeurs, « Partage prévu » pour les administrateurs seulement.

L'instance B crée alors une copie de la démarche : attributs, service, formulaire et annotations privées
(avec les mêmes `stable_id`, donc les mêmes conditions et règles de routage), groupes instructeurs,
état de publication et adresse. Les administrateurs absents de B y sont créés sans mot de passe utilisable :
ils s'y connectent en réinitialisant leur mot de passe.

Ensuite, chaque publication (`publish_or_reopen!`, `publish_revision!`) et chaque modification d'un attribut
synchronisé sur A est envoyée à B, qui l'applique dans l'ordre.

Limites :

- seule l'instance d'origine diffuse le paramétrage ; sur la réplique, l'administration de la démarche est en
  consultation (0.7.0). Non couvert : les modifications faites par l'API GraphQL de DS avec un jeton administrateur ;
- sur la réplique, le service de la démarche (modification, suppression, remplacement par un autre service) et
  les écritures du manager sur la démarche sont aussi refusés (0.16.0). Sur A, un service modifié est renvoyé à B
  pour chaque démarche partagée qui l'utilise. Un service créé sur B puis utilisé par une réplique n'est plus
  modifiable sur B ;
- restent propres à chaque instance : jetons API Particulier et API Entreprise, adresse du webhook, retraits
  d'administrateurs (seuls les ajouts sont recopiés) ;
- les instructeurs ne sont pas recopiés : chaque instance gère les siens (l'administrateur instruit le groupe
  par défaut s'il est vide) ;
- une démarche ayant déjà des dossiers déposés ne peut pas être partagée ;
- si l'adresse de la démarche est déjà prise sur B, la réplique est publiée sous `<adresse>-partagee` ;
- un dossier modifié au même moment sur les deux instances : la version de l'instance d'origine l'emporte (0.7.0) ;
  les nouveaux messages et avis de la réplique sont gardés, ses autres changements sont perdus.

En cas d'erreur, la page « Partage » affiche les événements refusés. Les autres dossiers continuent, sauf
si l'événement refusé est l'image de la démarche : les dossiers arrivés après elle attendent alors l'image suivante.

## Ce que la gem change dans Démarches Numériques

- **Gemfile** : une ligne. C'est la seule modification du code.
- **Base de données** : 7 nouvelles tables préfixées `ds_federation_`. Aucune table existante n'est modifiée.
- **Routes** : l'API est montée automatiquement sous `/api/federation`, uniquement si `DS_FEDERATION_ENABLED=true`.
- **Jobs** : file Sidekiq `default` (déjà écoutée par Démarches Numériques).
- **Pages** (0.12.0) : carte « Partage » insérée dans la gestion d'une démarche (avant « Autres paramètres »),
  badge après le titre dans la liste des démarches de l'administrateur, badge à côté de l'état de la démarche
  (helper `procedure_badge`, côté instructeur et expert), champ « Partage de démarches » sur la fiche administrateur du
  manager (tableau de bord Administrate). Sans modifier les vues de DN : si un repère disparaît après une montée de
  version, l'élément n'est pas affiché et un avertissement est journalisé.
- **Validations** (0.9.0) : contrôle des fichiers déposés ajouté aux pièces jointes des dossiers, de la messagerie,
  des avis et au justificatif de décision, pour les démarches partagées seulement ; indications des champs de dépôt.

Si `DS_FEDERATION_ENABLED` n'est pas à `true`, la gem ne monte aucune route et ne pose aucun point d'accroche.

Variables facultatives (0.6.0) :

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `DS_FEDERATION_SHARING_RIGHT` | `required` | Activation du partage réservée aux administrateurs autorisés dans le manager ; `everyone` = tous les administrateurs de la démarche |
| `DS_FEDERATION_MAX_BATCH_BYTES` | `5242880` (5 Mo) | Taille maximale d'un envoi d'événements |
| `DS_FEDERATION_ALLOW_HTTP` | `false` | Autorise l'appairage en `http://` en production (essais seulement) |
| `DS_FEDERATION_UPLOAD_POLICY` | `shared` | Règles des fichiers appliquées aux dépôts dans l'interface pour les démarches partagées ; `off` = désactivé |
| `DS_FEDERATION_PURGE_DAYS` | `90` | Âge, en jours, des journaux d'échange supprimés chaque nuit ; `0` = jamais |
| `DS_FEDERATION_ALERT_EMAILS` | (vide) | Destinataires des alertes, séparés par des virgules ; vide = tous les super-admins, `none` = aucun courriel |
| `DS_FEDERATION_ALERT_DELAY_HOURS` | `2` | Attente, en heures, au bout de laquelle un envoi ou une réception est signalé |
| `DS_FEDERATION_PROFILE_EMAIL_CHANGE` | `blocked` | Changement d'adresse e-mail depuis le profil DN refusé (adresse gérée par Keycloak) ; `allowed` pour le permettre. Actif même fédération désactivée |
| `DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED` | (vide) | Mutations GraphQL de démarche encore permises sur une réplique (noms séparés par des virgules, par ex. `webhookCreer`) |
| `DS_FEDERATION_REPLICA_ADMIN_ALLOWED` | instructeurs, experts, exports | Écritures permises sur une réplique (expressions régulières sur le chemin après `/admin/procedures/<id>`, séparées par des virgules ; `none` = aucune) |

## Rattrapage après la 0.11.3

Entre la 0.6.0 et la 0.11.2, aucune image ne partait (voir CHANGELOG). Sur l'instance d'origine (A) :

```bash
bin/rails runner 'DsFederation::SharedProcedure.where(origin_instance_id: nil).active.find_each { DsFederation::Publisher.procedure_changed(_1.procedure, "procedure.revision_published", dedupe: false); DsFederation::DeliverJob.perform_now(_1.id) }'
bin/rails "ds_federation:resync_dossiers[sp_...]"   # pour chaque démarche partagée, sur A puis sur B
```

## Suivi des dossiers reçus (0.19.0)

- **Pastilles des instructeurs** : dépôt, modification, message, annotation, avis, correction ou réponse attendue venus de
  l'autre instance, selon les préférences de chacun. Aucun courriel immédiat ; le récapitulatif périodique de DN les compte.
- **Recherche** : index refait par DN dans les 5 minutes qui suivent la réception.
- **Personnes invitées** : recopiées dans les deux sens, sans second courriel. Une invitation faite avant la 0.19.0 est
  envoyée à la prochaine modification du dossier ou par la comparaison nocturne.
- **Conservation** : la prolongation est recopiée ; chaque instance supprime sa copie à la même échéance. L'usager et le
  bénéficiaire sont prévenus par la seule instance où le dossier a été déposé (à défaut, l'instance d'origine). Les
  instructeurs le sont par la leur.
- **Modifications simultanées** : la page « Partage » de l'instance d'origine liste les dossiers concernés et les parties
  qui différaient (formulaire, état, étiquettes…), jamais leur contenu.

## Exploitation (0.6.0)

- **Serveur web** : les envois d'événements contiennent des images de dossiers. Sur chaque instance, autoriser des corps
  d'au moins 5 Mo sur `/api/federation` (nginx : `client_max_body_size 10m;` dans le bloc concerné). Si le serveur répond
  quand même 413, l'émetteur renvoie les événements un par un.
- **Tâches planifiées** (0.18.0) : la gem ajoute deux tâches à celles de DN. Rien à mettre dans une crontab, mais
  `bin/rails jobs:schedule` doit être lancé après la mise à jour, comme pour les tâches de DN.
  - Toutes les heures (`Cron::DsFederationHourlyJob`) : relance ce qui attend, puis alerte.
  - Chaque nuit à 3 h 40 (`Cron::DsFederationNightlyJob`) : compare les deux instances et supprime les journaux
    d'échange de plus de 90 jours (`DS_FEDERATION_PURGE_DAYS`), qui contiennent des dossiers complets.
- **Comparaison nocturne** (0.18.0) : chaque instance envoie d'abord les changements qui ne seraient jamais partis, puis
  un relevé (identifiant partagé et empreinte de chaque dossier). L'autre redemande les dossiers absents ; pour un dossier
  différent, la réplique redemande l'image de l'origine. Un écart qui reste après ce renvoi est signalé. À la demande :
  `bin/rails 'ds_federation:reconcile[<shared_id>]'`.
- **Supervision** (0.18.0) : page « Démarches partagées » du manager (`/manager/demarches_partagees`), pour réessayer,
  comparer, redemander une image ou écarter un événement refusé.
- **Alertes** (0.18.0) : un courriel dès qu'un problème apparaît, puis un par jour tant qu'il en reste, à tous les
  super-admins ou à `DS_FEDERATION_ALERT_EMAILS`. Il ne contient que des numéros de démarche et des nombres.
- Une image impossible à construire est notée et refaite une minute plus tard, puis toutes les heures (0.18.0).
- `bin/rails ds_federation:status` affiche aussi le nombre d'événements en attente, en échec et refusés.
- Panne passagère à la réception (instance d'origine injoignable pendant le téléchargement d'une pièce jointe) :
  l'événement reste en attente et l'application reprend seule, avec des délais croissants (environ une semaine).
  Seul le dossier concerné attend.

## Installation

Placez le dossier `ds_federation` à côté du dossier de Démarches Numériques, puis, dans Démarches Numériques :

```bash
# 1. Ajouter la gem au Gemfile
echo 'gem "ds_federation", path: "../ds_federation"' >> Gemfile
bundle install

# 2. Copier et lancer la migration
bin/rails ds_federation:install:migrations
bin/rails db:migrate

# 3. Générer la clé de signature de l'instance
bin/rails ds_federation:keys:generate
```

Ajoutez ensuite à votre fichier `.env` :

```bash
DS_FEDERATION_ENABLED=true
DS_FEDERATION_INSTANCE_ID=instance-a.local                          # identifiant unique, par ex. le nom de domaine
DS_FEDERATION_API_URL=http://localhost:3000/api/federation          # URL publique de l'API de cette instance
DS_FEDERATION_PRIVATE_KEY="-----BEGIN EC PRIVATE KEY-----\n...\n-----END EC PRIVATE KEY-----"   # ligne donnée par keys:generate
```

### Passerelle WSO2 (0.14.0)

Chaque instance est derrière sa propre passerelle WSO2, avec sa propre adresse et son propre basic. Sur chaque
instance, on règle **la passerelle de l'autre** (celle qu'elle appelle) et **ses propres adresses publiques** :

```bash
# Sur A (B se règle de la même façon, avec les valeurs de A)
DS_FEDERATION_API_URL=https://passerelle-a.example.gouv.fr/federation/1.0   # API de A, vue à travers la passerelle de A
DS_FEDERATION_FILES_URL=https://passerelle-a.example.gouv.fr/files/1.0      # API des fichiers de A, à travers la passerelle de A
DS_FEDERATION_WSO2_TOKEN_URL=https://passerelle-b.example.gouv.fr/token     # point /token de la passerelle de B
DS_FEDERATION_WSO2_BASIC=Y2xpZW50LWE6c2VjcmV0                               # basic remis par B (base64 de client_id:secret)
```

Avant chaque appel vers B, A demande un jeton à la passerelle de B (`POST /token`, en-tête `Authorization: Basic …`,
`grant_type=client_credentials`), le garde en cache jusqu'à 60 s avant son expiration et l'envoie dans
`Authorization: Bearer …`. Le jeton signé de A part dans l'en-tête `X-DS-Federation-Token` : la passerelle de B
doit le transmettre tel quel à l'application, ainsi que le corps de la requête. Les chemins signés ne dépendent pas
du chemin publié sur la passerelle. Sans `DS_FEDERATION_WSO2_TOKEN_URL`, A appelle B directement, comme avant.
Une instance n'a qu'une passerelle partenaire : elle ne parle qu'à une seule instance derrière WSO2.

Redémarrez le serveur, puis vérifiez :

```bash
bin/rails ds_federation:status
curl http://localhost:3000/api/federation/instance
```

## Appairer deux instances

L'appairage est manuel et se fait **des deux côtés**.

```bash
# Sur A
bin/rails 'ds_federation:instances:add[https://instance-b/api/federation]'
bin/rails 'ds_federation:instances:approve[instance-b.local]'

# Sur B
bin/rails 'ds_federation:instances:add[https://instance-a/api/federation]'
bin/rails 'ds_federation:instances:approve[instance-a.local]'

# Test de bout en bout, depuis A
bin/rails 'ds_federation:instances:ping[instance-b.local]'
# => HTTP 200 {"pong":true,"instance_id":"instance-b.local","you_are":"instance-a.local",...}
```

Avant d'approuver, comparez l'empreinte de clé affichée par `instances:add` avec celle que `bin/rails ds_federation:status`
affiche sur l'autre instance. Un partenaire déjà approuvé dont la clé ou l'adresse change repasse en attente : relancez
`instances:add`, comparez, puis `instances:approve`.

## API (préfixe `/api/federation`)

| Méthode et chemin | Authentification | Rôle |
| --- | --- | --- |
| `GET /instance` | aucune | Identifiant, version du protocole, clés publiques (JWKS) |
| `GET /health` | aucune (passerelle WSO2 seulement) | État de santé pour la passerelle : `{"status":"ok"}` (200) ou `{"status":"ko"}` (503), avec `Content-Length` (0.15.0) |
| `POST /ping` | jeton signé | Test d'appairage |
| `POST /shared_procedures` | jeton signé | Création de la réplique d'une démarche (`shared_id`, `snapshot`) |
| `GET /shared_procedures/:shared_id` | jeton signé | Numéro et adresse de la démarche sur cette instance (1.2) |
| `GET /api/files/:jeton` | jeton signé | Contenu brut d'un fichier annoncé dans une image (hors préfixe `/api/federation`, 0.13.0 ; à l'adresse `files_url` annoncée, 0.14.0) |
| `POST /shared_procedures/:shared_id/events` | jeton signé | Réception d'un lot d'événements (100 au plus) |
| `GET /shared_procedures/:shared_id/events?after=N` | jeton signé | Rattrapage : événements émis après la séquence N |

Chaque requête authentifiée porte `Authorization: Bearer <JWT ES256>` signé par l'instance émettrice,
valable 5 minutes, lié à la méthode, au chemin et à l'empreinte SHA-256 du corps (claims `htm`, `htu`, `bdh`).

Réponses de `POST .../events` : pour chaque événement `accepted`, `duplicate` ou `rejected` ;
HTTP 409 avec `expected_sequence` si un trou de séquence est détecté.

## Essais automatisés (0.6.0)

Le dossier `test/` contient un banc d'essai autonome : une application Rails minimale, PostgreSQL et un faux schéma
de Démarches Numériques (seulement les tables utiles aux dossiers). Il vérifie l'authentification, la réception,
l'envoi, l'application, la recopie des dossiers et les contrôles de sécurité. Il ne remplace pas les essais dans le vrai
Démarches Numériques.

```bash
cd vendor/ds_federation
bundle install
DS_FEDERATION_TEST_DATABASE_URL=postgres://postgres@localhost/ds_federation_test bundle exec rake test
```

## Tests fonctionnels dans Démarches Numériques (0.12.1)

Le dossier `spec/system/` contient des tests de bout en bout joués dans le vrai Démarches Numériques, sur le modèle
de ses propres tests système (`spec/system`, RSpec + Capybara) : vraies pages, vrais modèles, vraies routes, base de
test et seeds de DN. Ils ne modifient ni n'exécutent les tests de DN, et DN ne les exécute pas avec les siens.

Le processus de test joue l'instance A (`instance-a.test`, partage activé) ; l'instance B (`instance-b.test`) est simulée :
ce que A envoie à B est intercepté (WebMock) et enregistré, ce que B envoie à A est une vraie requête signée avec la
clé de B, jouée sur l'API de A. Les tables de la gem sont créées dans la base de test de DN si elles manquent.

Parcours couverts (46 scénarios, 10 fichiers) :

- `partage_demarche_spec.rb` : carte et page « Partage », droit de partage dans le manager, brouillon (partage
  activé puis désactivé), publication depuis l'écran de DN avec création de la réplique sur B, refus de B puis
  « Réessayer le partage » ;
- `synchronisation_dossiers_spec.rb` : A → B (passage en instruction, message), B → A (réplique créée par l'API,
  dossier reçu puis instruit sur A), réplique en consultation pour l'administrateur ;
- `avis_experts_spec.rb` : demande d'avis et réponse de l'expert (pièce jointe comprise) dans les deux sens, expert
  invité sur B qui répond sur A ;
- `pieces_jointes_spec.rb` : PDF d'un message téléchargé par B via l'API des fichiers (requête signée seulement),
  fichier Word refusé au dépôt, fichiers de B récupérés par A (Word écarté et signalé sur la page « Partage ») ;
- `etiquettes_et_cloture_spec.rb` : étiquettes dans les deux sens, clôture faite sur A envoyée à B, clôture et
  réouverture venues de B, clôture refusée à l'administrateur de la réplique ;
- `regles_et_gardes_spec.rb` : conflit (l'instance d'origine l'emporte, le message de B est gardé), changement
  d'adresse refusé dans le profil, adresse changée chez le fournisseur de connexion dans les deux sens, API GraphQL
  (refus sur la réplique, modification envoyée depuis l'origine), types de champ masqués dans l'éditeur ;
- `depot_usager_spec.rb` : dépôt par l'usager, sur l'origine et sur la réplique, et réponse dans la messagerie ;
- `decisions_et_suivi_spec.rb` : acceptation, refus, classement sans suite, annotation privée, demande de correction,
  archivage et corbeille ; décision de B affichée à l'usager de A sans second e-mail ;
- `revisions_et_erreurs_spec.rb` : nouvelle version publiée dans les deux sens, événement refusé affiché sur la page
  « Partage » sans arrêter les autres ;
- `exploitation_spec.rb` : pannes isolées par dossier, envois refaits, comparaison nocturne, supervision, alertes et tâches
  planifiées (0.18.0) ;
- `fiabilite_spec.rb` : un scénario par défaut corrigé en 0.17.0 (titres d'identité, images réécrites, 401, décisions
  automatiques, conflit avec une décision, dossier supprimé, contournement du verrou, changement de clé) ;
- `confort_spec.rb` : pastilles, recherche, invités, conservation, courriels d'expiration, page des conflits ;
- `couverture_colonnes_spec.rb` : chaque colonne de DN est recopiée ou écartée pour une raison écrite. Il échoue quand une
  mise à jour de DN ajoute une colonne ;
- `navigateur_spec.rb` : dépôt, décision, pièce jointe d'un message et étiquette joués dans Chromium, JavaScript de DN
  compris (Playwright, comme les tests `js: true` de DN : `bun playwright install chromium` une fois).

Depuis la racine de Démarches Numériques (même préparation que ses tests système : base de test, `bun install`, assets) :

```bash
bundle exec rspec --options vendor/ds_federation/spec/dn.rspec
```

Les mêmes tests avec les trois gems actives ensemble (`ds_offline` et `ds_keycloak` en plus), comme sur l'instance A :

```bash
DS_OFFLINE_ENABLED=true KEYCLOAK_ISSUER=https://sso.test/realms/dn KEYCLOAK_CLIENT_ID=demarches KEYCLOAK_CLIENT_SECRET=secret \
  bundle exec rspec --options vendor/ds_federation/spec/dn.rspec
```

Un seul fichier : `bundle exec rspec --options vendor/ds_federation/spec/dn.rspec vendor/ds_federation/spec/system/partage_demarche_spec.rb`.
Les scénarios passent par le pilote `rack_test` (sans navigateur), comme les tests système de DN qui ne demandent pas
de JavaScript.

## Comportements vérifiés (deux instances Rails 8.1 locales)

- appairage et ping signé ; refus tant que l'autre côté n'a pas approuvé (401) ;
- livraison ordonnée de l'outbox vers l'inbox ;
- renvoi d'un lot déjà reçu : aucun doublon (`duplicate`) ;
- trou de séquence : 409, puis renvoi automatique depuis la séquence attendue ;
- corps modifié après signature : refusé (401) ;
- rattrapage par `GET .../events?after=`.

## Code

| Chemin | Contenu |
| --- | --- |
| `lib/ds_federation/engine.rb` | Engine, montage des routes, points d'accroche (vides au lot 1) |
| `lib/ds_federation/configuration.rb` | Variables d'environnement |
| `lib/ds_federation/keys.rb`, `token.rb` | Clés ES256 et jetons signés |
| `lib/ds_federation/client.rb` | Client HTTP signé vers une instance partenaire |
| `app/models/ds_federation/` | Instance, SharedProcedure, SharedRecord, OutboxEvent, InboxEvent |
| `lib/ds_federation/hooks.rb` | Points d'accroche sur `Procedure` (seul code qui connaît les classes internes) |
| `app/services/ds_federation/procedure_snapshot.rb` | Image complète d'une démarche |
| `app/services/ds_federation/procedure_importer.rb` | Création et mise à jour de la réplique |
| `app/services/ds_federation/sharing.rb`, `publisher.rb`, `applier.rb` | Partage, émission et application des événements |
| `app/services/ds_federation/dossier_snapshot.rb`, `dossier_importer.rb` | Image d'un dossier et sa recopie |
| `app/jobs/ds_federation/apply_job.rb` | Application ordonnée des événements reçus |
| `app/controllers/ds_federation_admin/shares_controller.rb` | Page « Partage » |
| `app/services/ds_federation/receiver.rb` | Réception idempotente et ordonnée |
| `app/jobs/ds_federation/deliver_job.rb` | Envoi par lots, reprise, verrou par démarche |
| `app/controllers/ds_federation/remote/` | API REST |
| `lib/tasks/ds_federation_tasks.rake` | Tâches `keys:generate`, `status`, `instances:*`, `retry`, `resync_dossiers`, `reconcile`, `deliver_pending`, `purge` |
| `app/services/ds_federation/accounts.rb` | Comptes rapprochés par e-mail (usagers, instructeurs, experts, administrateurs) |
| `app/services/ds_federation/jsonb_value.rb` | Lecture des colonnes JSON brutes, forme stable et empreinte des images |
| `app/services/ds_federation/maintenance.rb` | Relance des files et purge des journaux |
| `app/services/ds_federation/reconciliation.rb`, `fingerprint.rb` | Comparaison nocturne et empreinte d'un dossier commune aux deux instances |
| `app/services/ds_federation/supervision.rb`, `alerts.rb` | Problèmes par démarche, actions du manager, courriel d'alerte |
| `app/models/ds_federation/failed_publication.rb` | Images à refaire |
| `app/services/ds_federation/conflicts.rb` | Conflits sur un dossier : la version de l'origine l'emporte |
| `lib/ds_federation/replica_guard.rb` | Réplique en consultation (refus des écritures d'administration) |
| `lib/ds_federation/advisory_lock.rb` | Verrou PostgreSQL par démarche (envoi, application) |
| `test/` | Banc d'essai (Rails + PostgreSQL, faux schéma DS) |
