# ds_federation

Gem Rails (engine) qui ajoute à Démarches Numériques les **démarches partagées** entre deux instances,
sans modifier le code de l'application. Spécification : voir le document « Démarches partagées entre instances ».

Historique des versions, avec ce que chaque mise à jour demande de faire : [CHANGELOG.md](CHANGELOG.md).

Description de l'API : [docs/openapi.yaml](docs/openapi.yaml) (OpenAPI 3.1, à ouvrir dans https://editor.swagger.io).
Une description par rôle, versionnée par la version du protocole et tirée de celle-ci par `rake openapi:instances` :
[instance A, origine](docs/openapi-instance-a-1.7.yaml) et [instance B, réplique](docs/openapi-instance-b-1.7.yaml)
(protocole 1.7, gem 0.19.0 et suivantes). Les versions précédentes restent dans `docs/` (1.6 : gem 0.18.0, 1.5 : gem 0.15.1 à 0.17.0, 1.4 : gem 0.14.0, 1.3 : gem 0.13.0, 1.2 : gem 0.12.x).

## Ce qui est synchronisé

| Objet | De l'origine (A) vers la réplique (B) | De B vers A |
| --- | --- | --- |
| Démarche | formulaire et ses versions, annotations privées, paramètres, service, zones, groupes d'instructeurs et coordonnées, étiquettes, modèles de courriels et d'attestation, logo, notice, référentiels, publication, clôture, réouverture | rien : la réplique est en consultation |
| Dossier | demandeur, champs, annotations privées, pièces jointes, zones de carte, état, motivation, historique des décisions, justificatif et attestation, étiquettes, archivage, corbeille, transfert, demandes de correction, personnes invitées, prolongation de conservation | la même chose |
| Échanges | messagerie, avis d'experts, avec leurs pièces jointes | la même chose |

Règles :

- **Conflit** : si un même dossier est modifié en même temps des deux côtés, la version de l'origine l'emporte ; les nouveaux
  messages, avis et invités de la réplique sont gardés. Exception : une décision rendue sur la réplique est gardée si
  l'origine n'a changé entre-temps que des étiquettes, des annotations privées ou l'archivage.
- **Réplique en consultation** : les écritures d'administration, du manager et de l'API GraphQL sur la démarche sont refusées.
  Restent possibles les instructeurs des groupes, les experts, les exports et les archives.
- **Décisions automatiques** (SVA/SVR, démarche déclarative) : prises par l'origine seulement.
- **Fichiers** : JPEG, PNG, PDF et texte, 8 Mo au plus. Les autres sont refusés au dépôt sur une démarche partagée. Aucun
  fichier n'est poussé : l'instance qui reçoit une image vient chercher ses fichiers, puis contrôle taille, empreintes et type.
- **Adresse e-mail d'un usager** changée : ses dossiers partagés repartent avec l'ancienne adresse et la nouvelle. L'autre
  instance ne modifie aucun compte.
- **Propres à chaque instance** : liste des experts, instructeurs des groupes, suivi des dossiers, jetons API Entreprise et API
  Particulier, webhooks, retraits d'administrateurs.

Le partage d'une démarche qui a déjà des dossiers et l'arrêt d'un partage ne sont pas pris en charge.

## Dossiers

La gem suit les événements métier des dossiers (`Dossier#emit_webhook_event` : dépôt, modification,
passage en instruction, décisions…). À chacun, l'instance où l'action a eu lieu envoie une image complète
du dossier. L'autre instance la recopie **sans rejouer la transition** : aucun e-mail n'est envoyé et
aucune attestation n'est générée sur la copie, l'instance d'origine de l'action s'en charge.

- Les usagers absents de l'instance réceptrice y sont créés sans mot de passe utilisable.
- Seuls les champs validés (flux `main`) sont recopiés ; une modification en cours non soumise reste locale.
- Les pièces jointes sont récupérées sur l'instance d'origine (`GET /api/files/:jeton`, contenu seul, décrit par l'annonce de
  l'image), vérifiées par leur taille, leurs empreintes et leur type, et réutilisées si elles n'ont pas changé.
- Un événement refusé ne retient que son dossier, et l'image suivante du même dossier le remplace ;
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

## Partager une démarche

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
  consultation. Les mutations de l'API GraphQL qui modifient la démarche y sont refusées aussi ;
- sur la réplique, le service de la démarche (modification, suppression, remplacement par un autre service) et
  les écritures du manager sur la démarche sont aussi refusés. Sur A, un service modifié est renvoyé à B
  pour chaque démarche partagée qui l'utilise. Un service créé sur B puis utilisé par une réplique n'est plus
  modifiable sur B ;
- restent propres à chaque instance : jetons API Particulier et API Entreprise, adresse du webhook, retraits
  d'administrateurs (seuls les ajouts sont recopiés) ;
- les instructeurs ne sont pas recopiés : chaque instance gère les siens (l'administrateur instruit le groupe
  par défaut s'il est vide) ;
- une démarche ayant déjà des dossiers déposés ne peut pas être partagée ;
- si l'adresse de la démarche est déjà prise sur B, la réplique est publiée sous `<adresse>-partagee` ;
- un dossier modifié au même moment sur les deux instances : la version de l'instance d'origine l'emporte ;
  les nouveaux messages et avis de la réplique sont gardés, ses autres changements sont perdus.

En cas d'erreur, la page « Partage » affiche les événements refusés. Les autres dossiers continuent, sauf
si l'événement refusé est l'image de la démarche : les dossiers arrivés après elle attendent alors l'image suivante.

## Ce que la gem change dans Démarches Numériques

Liste complète, pour les quatre gems : [MODIFICATIONS_DN.md](../MODIFICATIONS_DN.md).

- **Gemfile** : une ligne. C'est la seule modification du code.
- **Base de données** : 8 nouvelles tables préfixées `ds_federation_`. Aucune table existante n'est modifiée.
- **Routes** : l'API est montée automatiquement sous `/api/federation`, uniquement si `DS_FEDERATION_ENABLED=true`.
- **Jobs** : file Sidekiq `default` (déjà écoutée par Démarches Numériques).
- **Pages** : carte « Partage » insérée dans la gestion d'une démarche (avant « Autres paramètres »),
  badge après le titre dans la liste des démarches de l'administrateur, badge à côté de l'état de la démarche
  (helper `procedure_badge`, côté instructeur et expert), champ « Partage de démarches » sur la fiche administrateur du
  manager (tableau de bord Administrate). Sans modifier les vues de DN : si un repère disparaît après une montée de
  version, l'élément n'est pas affiché et un avertissement est journalisé.
- **Validations** : contrôle des fichiers déposés ajouté aux pièces jointes des dossiers, de la messagerie,
  des avis et au justificatif de décision, pour les démarches partagées seulement ; indications des champs de dépôt.

Si `DS_FEDERATION_ENABLED` n'est pas à `true`, la gem ne monte aucune route et ne pose aucun point d'accroche.

Variables facultatives :

| Variable | Défaut | Rôle |
| --- | --- | --- |
| `DS_FEDERATION_SHARING_RIGHT` | `required` | Activation du partage réservée aux administrateurs autorisés dans le manager ; `everyone` = tous les administrateurs de la démarche |
| `DS_FEDERATION_MAX_BATCH_BYTES` | `5242880` (5 Mo) | Taille maximale d'un envoi d'événements |
| `DS_FEDERATION_ALLOW_HTTP` | `false` | Autorise l'appairage en `http://` en production (essais seulement) |
| `DS_FEDERATION_UPLOAD_POLICY` | `shared` | Règles des fichiers appliquées aux dépôts dans l'interface pour les démarches partagées ; `off` = désactivé |
| `DS_FEDERATION_PURGE_DAYS` | `90` | Âge, en jours, des journaux d'échange supprimés chaque nuit ; `0` = jamais |
| `DS_FEDERATION_ALERT_EMAILS` | (vide) | Destinataires des alertes, séparés par des virgules ; vide = tous les super-admins, `none` = aucun courriel |
| `DS_FEDERATION_ALERT_DELAY_HOURS` | `2` | Attente, en heures, au bout de laquelle un envoi ou une réception est signalé |
| `DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED` | (vide) | Mutations GraphQL de démarche encore permises sur une réplique (noms séparés par des virgules, par ex. `webhookCreer`) |
| `DS_FEDERATION_REPLICA_ADMIN_ALLOWED` | instructeurs, experts, exports | Écritures permises sur une réplique (expressions régulières sur le chemin après `/admin/procedures/<id>`, séparées par des virgules ; `none` = aucune) |

## Suivi des dossiers reçus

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

## Exploitation

- **Serveur web** : les envois d'événements contiennent des images de dossiers. Sur chaque instance, autoriser des corps
  d'au moins 5 Mo sur `/api/federation` (nginx : `client_max_body_size 10m;` dans le bloc concerné). Si le serveur répond
  quand même 413, l'émetteur renvoie les événements un par un.
- **Tâches planifiées** : la gem ajoute deux tâches à celles de DN. Rien à mettre dans une crontab, mais
  `bin/rails jobs:schedule` doit être lancé après la mise à jour, comme pour les tâches de DN.
  - Toutes les heures (`Cron::DsFederationHourlyJob`) : relance ce qui attend, puis alerte.
  - Chaque nuit à 3 h 40 (`Cron::DsFederationNightlyJob`) : compare les deux instances et supprime les journaux
    d'échange de plus de 90 jours (`DS_FEDERATION_PURGE_DAYS`), qui contiennent des dossiers complets.
- **Comparaison nocturne** : chaque instance envoie d'abord les changements qui ne seraient jamais partis, puis
  un relevé (identifiant partagé et empreinte de chaque dossier). L'autre redemande les dossiers absents ; pour un dossier
  différent, la réplique redemande l'image de l'origine. Un écart qui reste après ce renvoi est signalé. À la demande :
  `bin/rails 'ds_federation:reconcile[<shared_id>]'`.
- **Restauration d'une seule instance** depuis une sauvegarde : l'autre refuse les numéros d'envoi déjà utilisés, et
  l'instance restaurée renumérote ses envois. Ce qui manque revient de l'autre instance, au plus tard en une ou deux
  comparaisons nocturnes. Pour ne pas attendre, avant de rouvrir l'accès aux agents et aux usagers : bouton « Comparer »
  de chaque démarche dans le manager, d'abord sur l'instance restaurée, puis sur l'autre.
  - Un dossier modifié sur l'origine restaurée avant d'avoir été repris suit la règle habituelle : l'origine l'emporte,
    et ce que la réplique avait de plus récent pour ce dossier est perdu.
  - Le paramétrage de la démarche revient à celui de la sauvegarde de l'origine, sur les deux instances.
  - Ne reviennent pas : les brouillons, une démarche partagée après la sauvegarde, et les changements dont le journal
    d'échange a été purgé et que la comparaison ne voit pas (sauvegarde de plus de 90 jours).
- **Supervision** : page « Démarches partagées » du manager (`/manager/demarches_partagees`), pour réessayer,
  comparer, redemander une image ou écarter un événement refusé.
- **Alertes** : un courriel dès qu'un problème apparaît, puis un par jour tant qu'il en reste, à tous les
  super-admins ou à `DS_FEDERATION_ALERT_EMAILS`. Il ne contient que des numéros de démarche et des nombres,
  jamais l'adresse du manager.
- Une image impossible à construire est notée et refaite une minute plus tard, puis toutes les heures.
- `bin/rails ds_federation:status` affiche aussi le nombre d'événements en attente, en échec et refusés.
- Panne passagère à la réception (instance d'origine injoignable pendant le téléchargement d'une pièce jointe) :
  l'événement reste en attente et l'application reprend seule, avec des délais croissants (environ une semaine).
  Seul le dossier concerné attend.
- Panne de la passerelle WSO2 : tout reste en attente et repart seul, au plus tard à la tâche horaire. Cela vaut aussi
  quand elle répond à la place de l'instance partenaire (404 d'une route supprimée, page de maintenance en 200). Seul un
  refus portant un code de la gem (`{"error":"not_found"}`) est définitif.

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

### Passerelle WSO2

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
| `GET /health` | aucune (passerelle WSO2 seulement) | État de santé pour la passerelle : `{"status":"ok"}` (200) ou `{"status":"ko"}` (503), avec `Content-Length` |
| `POST /ping` | jeton signé | Test d'appairage |
| `POST /shared_procedures` | jeton signé | Création de la réplique d'une démarche (`shared_id`, `snapshot`) |
| `GET /shared_procedures/:shared_id` | jeton signé | Numéro et adresse de la démarche sur cette instance (1.2) |
| `GET /api/files/:jeton` | jeton signé | Contenu brut d'un fichier annoncé dans une image (hors préfixe `/api/federation` ; à l'adresse `files_url` annoncée) |
| `POST /shared_procedures/:shared_id/events` | jeton signé | Réception d'un lot d'événements (100 au plus) |
| `GET /shared_procedures/:shared_id/events?after=N` | jeton signé | Rattrapage : événements émis après la séquence N |

Chaque requête authentifiée porte `Authorization: Bearer <JWT ES256>` signé par l'instance émettrice,
valable 5 minutes, lié à la méthode, au chemin et à l'empreinte SHA-256 du corps (claims `htm`, `htu`, `bdh`).

Réponses de `POST .../events` : pour chaque événement `accepted`, `duplicate` ou `rejected` ;
HTTP 409 avec `expected_sequence` si un trou de séquence est détecté.

## Essais automatisés

Le dossier `test/` contient un banc d'essai autonome : une application Rails minimale, PostgreSQL et un faux schéma
de Démarches Numériques (seulement les tables utiles aux dossiers). Il vérifie l'authentification, la réception,
l'envoi, l'application, la recopie des dossiers et les contrôles de sécurité. Il ne remplace pas les essais dans le vrai
Démarches Numériques.

```bash
cd vendor/ds_federation
bundle install
DS_FEDERATION_TEST_DATABASE_URL=postgres://postgres@localhost/ds_federation_test bundle exec rake test
```

## Tests fonctionnels dans Démarches Numériques

Le dossier `spec/system/` contient des tests de bout en bout joués dans le vrai Démarches Numériques, sur le modèle
de ses propres tests système (`spec/system`, RSpec + Capybara) : vraies pages, vrais modèles, vraies routes, base de
test et seeds de DN. Ils ne modifient ni n'exécutent les tests de DN, et DN ne les exécute pas avec les siens.

Le processus de test joue l'instance A (`instance-a.test`, partage activé) ; l'instance B (`instance-b.test`) est simulée :
ce que A envoie à B est intercepté (WebMock) et enregistré, ce que B envoie à A est une vraie requête signée avec la
clé de B, jouée sur l'API de A. Les tables de la gem sont créées dans la base de test de DN si elles manquent.

Parcours couverts :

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
- `regles_et_gardes_spec.rb` : conflit (l'instance d'origine l'emporte, le message de B est gardé), adresse
  changée chez le fournisseur de connexion dans les deux sens, API GraphQL (refus sur la réplique, modification envoyée
  depuis l'origine) ;
- `panne_passerelle_spec.rb` : page de maintenance, route supprimée ou accès refusé par WSO2, puis reprise sans
  intervention (envois, pièces jointes, création du partage) ;
- `langue_spec.rb` : page « Partage », badges et refus en anglais ;
- `accroches_spec.rb` : chaque point d'accroche existe dans la version de DN installée ;
- `depot_usager_spec.rb` : dépôt par l'usager, sur l'origine et sur la réplique, et réponse dans la messagerie ;
- `decisions_et_suivi_spec.rb` : acceptation, refus, classement sans suite, annotation privée, demande de correction,
  archivage et corbeille ; décision de B affichée à l'usager de A sans second e-mail ;
- `revisions_et_erreurs_spec.rb` : nouvelle version publiée dans les deux sens, événement refusé affiché sur la page
  « Partage » sans arrêter les autres ;
- `exploitation_spec.rb` : pannes isolées par dossier, envois refaits, comparaison nocturne, supervision, alertes et tâches
  planifiées ;
- `restauration_spec.rb` : origine restaurée depuis une sauvegarde, dossiers repris de la réplique ;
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

## Intégration continue

`.github/workflows/gems.yml` joue, sur chaque pull request qui touche `vendor/` ou le `Gemfile`, les tests de chaque gem,
les trois principales ensemble, le banc d'essai et RuboCop (`vendor/.rubocop.yml` : règles de DN, moins quelques exceptions expliquées).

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
| `lib/ds_federation/engine.rb` | Engine, montage des routes, points d'accroche |
| `lib/ds_federation/configuration.rb` | Variables d'environnement |
| `lib/ds_federation/keys.rb`, `token.rb` | Clés ES256 et jetons signés |
| `lib/ds_federation/client.rb` | Client HTTP signé vers une instance partenaire |
| `app/models/ds_federation/` | Instance, SharedProcedure, SharedRecord, OutboxEvent, InboxEvent |
| `lib/ds_federation/hooks.rb`, `hooks/` | Points d'accroche sur DN, par sujet : démarches, dossiers, fichiers, comptes |
| `app/services/ds_federation/procedure_snapshot.rb` | Image complète d'une démarche |
| `app/services/ds_federation/procedure_importer.rb` | Création et mise à jour de la réplique |
| `app/services/ds_federation/sharing.rb`, `publisher.rb`, `applier.rb` | Partage, émission et application des événements |
| `app/services/ds_federation/dossier_snapshot.rb`, `dossier_importer.rb`, `dossier_importer/` | Image d'un dossier et sa recopie, par sujet : demandeur, formulaire, messages, avis, décision |
| `app/jobs/ds_federation/apply_job.rb` | Application ordonnée des événements reçus |
| `app/controllers/ds_federation_admin/shares_controller.rb` | Page « Partage » |
| `app/services/ds_federation/receiver.rb` | Réception idempotente et ordonnée |
| `app/jobs/ds_federation/deliver_job.rb` | Envoi par lots, reprise, verrou par démarche |
| `app/controllers/ds_federation/remote/` | API REST |
| `lib/tasks/ds_federation_tasks.rake` | Tâches `keys:generate`, `status`, `instances:*`, `retry`, `resync_dossiers`, `reconcile`, `deliver_pending`, `purge` |
| `app/services/ds_federation/accounts.rb` | Comptes rapprochés par e-mail (usagers, instructeurs, experts, administrateurs) |
| `app/services/ds_federation/jsonb_value.rb` | Lecture des colonnes JSON brutes, forme stable et empreinte des images |
| `app/services/ds_federation/maintenance.rb` | Relance des files et purge des journaux |
| `app/services/ds_federation/restoration.rb` | Instance restaurée depuis une sauvegarde : envois renumérotés, dossiers à reprendre |
| `app/services/ds_federation/reconciliation.rb`, `fingerprint.rb` | Comparaison nocturne et empreinte d'un dossier commune aux deux instances |
| `app/services/ds_federation/supervision.rb`, `alerts.rb` | Problèmes par démarche, actions du manager, courriel d'alerte |
| `app/models/ds_federation/failed_publication.rb` | Images à refaire |
| `app/services/ds_federation/conflicts.rb` | Conflits sur un dossier : la version de l'origine l'emporte |
| `lib/ds_federation/replica_guard.rb` | Réplique en consultation (refus des écritures d'administration) |
| `lib/ds_federation/advisory_lock.rb` | Verrou PostgreSQL par démarche (envoi, application) |
| `test/` | Banc d'essai (Rails + PostgreSQL, faux schéma DS) |
