# Journal des versions

## 0.20.4 (courriel d'alerte, protocole 1.7 inchangé)

Aucune migration, aucun réglage, aucune nouvelle adresse WSO2. A et B peuvent être mises à jour dans n'importe quel ordre.

- Le courriel d'alerte de synchronisation ne contient plus l'adresse du manager. Il indique seulement où trouver le
  détail : menu « Démarches partagées » du manager.

## 0.20.3 (champs préremplis, protocole 1.7 inchangé)

Aucune migration, aucun réglage, aucune nouvelle adresse WSO2. A et B peuvent être mises à jour dans n'importe quel ordre.

- Un dossier prérempli sur une instance (référentiel, `ds_auto_remplissage`) y garde la valeur d'origine de ses champs
  quand il revient de l'autre instance. Avant, elle était effacée : l'indication de l'instructeur et le bouton « Remplir
  à nouveau automatiquement » disparaissaient. Cette valeur n'est toujours pas envoyée à l'autre instance.
- Les dossiers déjà revenus de l'autre instance ne sont pas réparés : leur valeur d'origine est perdue.

## 0.20.2 (reprise après une panne de passerelle, protocole 1.7 inchangé)

Aucune migration, aucun réglage, aucune nouvelle adresse WSO2. A et B peuvent être mises à jour dans n'importe quel ordre ;
chacune profite de la correction dès sa propre mise à jour.

- **404 de WSO2** (route supprimée, API non déployée) : il n'est plus pris pour un refus de l'instance partenaire. L'envoi
  attend et repart seul. Un refus ne compte que s'il porte un code de la gem (`{"error":"not_found"}`).
- **Page de maintenance en 200** : l'envoi ne tourne plus en boucle. Il attend et repart seul.
- **Pièces jointes** : un refus de la passerelle (403…), ou une réponse illisible de son point `/token`, n'écarte plus le
  dossier reçu. Il attend, comme pour une instance injoignable.
- **Création du partage** : une page de maintenance en 200 n'est plus prise pour la création de la réplique.

Un envoi déjà refusé à cause d'un 404 de WSO2 avant la mise à jour reste à relancer (« Réessayer » dans le manager).

## 0.20.1 (restauration d'une seule instance, protocole 1.7 inchangé)

Aucune migration, aucun réglage, aucune nouvelle adresse WSO2. A et B peuvent être mises à jour dans n'importe quel ordre,
mais la correction ne joue qu'une fois les deux à jour : c'est l'instance non restaurée qui repère le problème.

- **Envois perdus sans avertissement** : une instance restaurée depuis une sauvegarde reprenait des numéros d'envoi déjà
  reçus par l'autre, qui les prenait pour des doublons. Ils sont maintenant refusés, puis renumérotés et renvoyés.
- **Origine restaurée** : la comparaison nocturne ne ramène plus la réplique à l'état de la sauvegarde. Les dossiers plus
  récents sur la réplique sont repris par l'origine, sauf ceux qui ont été modifiés sur l'origine depuis la restauration.
- **Supervision et alertes** : nombre de dossiers à reprendre après une restauration.

## 0.20.0 (entretien, protocole 1.7 inchangé)

Aucune migration, aucune nouvelle adresse WSO2. A et B peuvent être mises à jour dans n'importe quel ordre.

- **Deux règles changent de gem**, parce qu'elles ne concernent pas le partage :
  - changement d'adresse refusé depuis le profil : dans `ds_keycloak` 0.4.0 (`KEYCLOAK_PROFILE_EMAIL_CHANGE`), actif seulement
    si Keycloak est réglé ;
  - types de champ retirés de l'éditeur : dans `ds_offline` 0.2.0 (`DS_OFFLINE_TYPES_DE_CHAMP_RETIRES`), même sur une
    instance reliée à Internet.
  Les anciens noms, `DS_FEDERATION_PROFILE_EMAIL_CHANGE` et `DS_FEDERATION_HIDDEN_TYPE_CHAMPS`, sont encore lus.
- **Page « Partage », carte, badges et messages de refus** en français et en anglais. En anglais, la carte ne s'affichait pas.
- **Champ SIRET** : l'établissement recopié est réutilisé, et supprimé quand le numéro change. Avant, chaque réception en
  laissait un de plus dans la base.
- **Code** : recopie des dossiers et points d'accroche découpés par sujet ; compatibilité avec d’anciens noms de
  tables et de classes de DN retirée.
- **Tests** : la suite échoue si une version de DN retire un point d'accroche. Intégration continue propre aux gems.

## 0.19.0 (confort et complétude, protocole 1.7)

Aucune migration, aucun réglage, aucune nouvelle adresse WSO2. Mettre à jour B puis A le même jour : tant que l'autre
instance est en protocole 1.6, la comparaison nocturne n'est pas envoyée et les invités ne sont pas repris.

- **Pastilles des instructeurs** créées pour ce qui arrive de l'autre instance, sans courriel (constat 8).
- **Recherche** : dossier réindexé après chaque réception (constat 9).
- **Invités** recopiés dans les deux sens, ajout et retrait (constat 10, événement `dossier.invites_updated`).
- **Prolongation de conservation** recopiée. Une prolongation ou une reprise d'instruction reçue annule l'avertissement
  d'expiration déjà donné ici (constat 11).
- **Courriels d'expiration** à l'usager envoyés par la seule instance où le dossier a été déposé (constat 12).
- **Page « Partage »** : liste des modifications simultanées écartées, sur l'instance d'origine (constat 13).

## 0.18.0 (exploitation, protocole 1.6)

**Une migration** (`bin/rails ds_federation:install:migrations`, puis `bin/rails db:migrate`) et **deux tâches planifiées**
(`bin/rails jobs:schedule`). Mettre à jour B puis A. Aucune nouvelle adresse à déclarer dans WSO2 : tout passe par les
routes existantes. Tant que l'autre instance est en 0.17.0, aucun relevé ne lui est envoyé.

- **Pannes isolées** : un événement refusé ne retient plus que son dossier. L'image suivante du même dossier, complète,
  le remplace. Une image de démarche refusée retient encore les dossiers arrivés après elle, jusqu'à l'image suivante. Une
  pièce jointe momentanément injoignable ne fait attendre que son dossier.
- **Envois jamais perdus** : une image impossible à construire est notée (`ds_federation_failed_publications`) et refaite.
  Avant, l'erreur était journalisée et rien ne repartait.
- **Comparaison nocturne** des deux instances (événements `sync.report` et `sync.request`), sans donnée personnelle.
- **Supervision** dans le manager et **alertes** par courriel (`DS_FEDERATION_ALERT_EMAILS`).
- **Tâches planifiées** livrées avec la gem : relance horaire, comparaison et purge nocturnes. Une crontab qui lançait
  `ds_federation:deliver_pending` ou `ds_federation:purge` peut être retirée.

## 0.17.0 (fiabilité et protection des données)

Aucune migration. Protocole 1.5 inchangé (champs facultatifs ajoutés). **Mettre à jour B puis A, et lancer ensuite sur
chaque instance `bin/rails ds_federation:resync_procedures`** : les répliques déjà créées reçoivent la nature de leurs
pièces jointes. Les règles sur les décisions automatiques et les conflits ne valent pleinement qu'avec les deux
instances en 0.17.0.

- **Titres d'identité** : la nature des pièces jointes (titre d'identité, RIB…) est recopiée. Avant, la réplique les
  traitait en pièces ordinaires, sans filigrane ni suppression après la décision. Un fichier déjà filigrané ne l'est pas
  une seconde fois, et un fichier effacé après la décision l'est aussi sur l'autre instance.
- **Images réécrites par DN** (photo redressée, filigrane) : l'envoi attend la fin du traitement (dix minutes au plus) et
  relit la taille et l'empreinte. Si l'image change plus tard, une image à jour est envoyée. À la réception, une annonce
  périmée est remplacée par la suivante au lieu de bloquer la démarche.
- **Réponse 401** : le jeton WSO2 est redemandé et l'appel rejoué une fois. Si le refus persiste, l'envoi reste en attente
  au lieu de passer en échec définitif.
- **Décisions automatiques** (SVA/SVR, démarche déclarative, passage en instruction à la clôture) : prises par l'instance
  d'origine seulement, et leurs dates sont recopiées.
- **Conflits** : une décision rendue sur la réplique est gardée si l'origine n'a changé entre-temps que des étiquettes, des
  annotations privées ou l'archivage. Dans les autres cas, l'origine l'emporte toujours.
- **Dossier supprimé** sur une instance : plus recréé, ni en double, par les événements suivants.
- **Verrou de la réplique** : ne se contourne plus en écrivant l'adresse autrement (`/admin/procedures/17-x`). Il couvre
  toutes les écritures du manager sur la démarche.
- **Appairage** : un partenaire approuvé dont la clé ou l'adresse change repasse en attente. `instances:add` et `status`
  affichent les empreintes de clé à comparer.
- Nouvelle tâche `ds_federation:resync_procedures`. Nouveau test de couverture des colonnes de DN.

## 0.16.0 (service et autres paramètres de la démarche)

Aucune migration. Protocole 1.5 inchangé (B ignore les attributs qu'il ne connaît pas : A et B peuvent être mis
à jour séparément).

- Sur la réplique, `ReplicaGuard` refuse aussi la modification ou la suppression d'un service utilisé par une
  réplique (`/admin/services/<id>`), l'affectation d'un autre service à une réplique
  (`/admin/services/add_to_procedure`) et les écritures du manager sur la démarche (`/manager/procedures/<id>` :
  paramètres, suppression, restauration, modèle de pièce justificative). Avant, un administrateur de B pouvait
  modifier le service, qui divergeait de A.
- Sur A, un service modifié (nom, adresse, contact…) est renvoyé pour chaque démarche partagée qui l'utilise, et un
  changement de service de la démarche part aussi vers B.
- Paramètres désormais recopiés : SVA/SVR, Chorus, rendez-vous, e-mail déclaratif groupé, restriction d'auto-gestion
  par domaine d'e-mail, restriction ProConnect, ProConnect pour les personnes morales, FranceConnect+ exigé.

## 0.15.1 (migration 0.14.0 dans Démarches Numériques)

Aucune nouvelle migration. Protocole 1.5 inchangé.

- `bin/rails db:migrate` échouait dans Démarches Numériques sur la migration de 0.14.0 (colonne `files_url`) :
  DN déclare l'acronyme `URL` et cherchait `AddFilesURLToDsFederationInstances`. La migration répond désormais aux
  deux noms. Une instance où la migration copiée a échoué : refaire `bin/rails ds_federation:install:migrations`
  ne suffit pas (le fichier existe déjà) ; remplacer le fichier copié dans `db/migrate` par celui de la gem, en
  gardant son numéro, puis relancer `bin/rails db:migrate`.
- Tests fonctionnels : les migrations de la gem sont rejouées à chaque lancement (celles déjà passées sont ignorées),
  une base de test existante reçoit donc aussi les nouvelles colonnes. Le test de clôture accepte le nouveau libellé
  de DN (« Cette démarche est close »).

## 0.15.0 (état de santé pour la passerelle WSO2)

Aucune migration. Protocole 1.5, compatible avec 1.4 (route ajoutée).

- `GET /api/federation/health`, exigé par la passerelle WSO2 : `{"status":"ok"}` (200) ou `{"status":"ko"}` (503),
  toujours avec `Content-Length`, sans cache. Aucune authentification de l'application, seulement celle de la passerelle.
  `ok` = fédération active, identité et clé de signature présentes, base qui répond. Aucun détail en cas de `ko`
  (la cause est dans le journal de l'application).
- Swaggers `docs/openapi-instance-{a,b}-1.5.yaml`.

## 0.14.0 (API de fédération derrière WSO2)

Migration : `bin/rails ds_federation:install:migrations && bin/rails db:migrate` (une colonne). Protocole 1.4 :
**mettre à jour A et B en même temps**, puis refaire `ds_federation:instances:add` des deux côtés pour retenir
l'adresse des fichiers.

- Chaque instance est derrière sa propre passerelle WSO2 (adresse et basic différents pour A et B). Avant d'appeler
  l'instance partenaire, la gem demande un jeton à **sa** passerelle : `POST /token`, en-tête `Authorization: Basic …`,
  `grant_type=client_credentials`. Le jeton est gardé en cache jusqu'à 60 s avant son expiration, oublié sur un 401
  de la passerelle, et envoyé dans `Authorization: Bearer …` sur tous les appels, appairage compris.
  Réglages : `DS_FEDERATION_WSO2_TOKEN_URL` et `DS_FEDERATION_WSO2_BASIC` (passerelle de l'instance partenaire).
- Le jeton signé de l'instance passe dans l'en-tête `X-DS-Federation-Token`. Sans passerelle, il est encore envoyé
  et accepté dans `Authorization`.
- Chemin signé (`htu`) ramené à `/api/federation/…` ou `/api/files/…` : le chemin publié sur la passerelle ou un
  préfixe de montage différent ne casse plus la signature.
- Adresse publique de l'API des fichiers : `DS_FEDERATION_FILES_URL`, annoncée par `GET /instance` (`files_url`) et
  retenue à l'appairage (nouvelle colonne `files_url`). Par défaut, l'hôte de l'API suivi de `/api/files`.
- `ds_federation:status` affiche l'adresse des fichiers et la passerelle réglée.
- Swaggers `docs/openapi-instance-{a,b}-1.4.yaml` : passerelle de chaque instance et sécurité WSO2 + jeton d'instance.

## 0.13.0 (API des fichiers : contenu seul, sous /api/files)

Aucune migration. Protocole 1.3 : **mettre à jour A et B en même temps**. Une instance en 1.2 cherche les fichiers
sous l'ancienne adresse et reçoit 404 ; les fichiers sont alors signalés comme manquants jusqu'à la mise à jour.

- Une seule route pour les fichiers : `GET /api/files/:jeton`, qui renvoie le contenu brut. Les routes
  `GET /api/file/:jeton/metadata` et `GET /api/file/:jeton/content` sont supprimées.
- Plus de route de métadonnées : l'annonce du fichier dans l'image (nom, type, taille, MD5), reçue dans un appel signé,
  en tient lieu. Le contenu reçu est comparé à l'annonce (taille, MD5, type), et le SHA-256 de l'en-tête
  `X-Content-SHA256`, désormais obligatoire, est vérifié sur le contenu.
- Rien ne change dans le sens des échanges : aucun fichier n'est poussé ; l'instance B ne peut pas envoyer de fichier
  à A, c'est A qui vient le chercher chez B. Aucun corps `multipart/form-data`.
- `DS_FEDERATION_FILE_MOUNT_PATH` vaut désormais `/api/files` par défaut.
- Descriptions OpenAPI par rôle et versionnées : `docs/openapi-instance-a-1.3.yaml` et `docs/openapi-instance-b-1.3.yaml`
  (`rake openapi:instances`), à côté de celles du protocole 1.2. `info.version` = version du protocole,
  `info.x-gem-version` = version de la gem.

## 0.12.1 (tests fonctionnels dans Démarches Numériques)

Aucune migration. Protocole inchangé (1.2).

- Tests de bout en bout dans le vrai Démarches Numériques (`spec/system/`, RSpec + Capybara, voir README,
  « Tests fonctionnels ») : page « Partage », droit de partage, publication, synchronisation des dossiers A → B et
  B → A, réplique en consultation. Aucun test de DN n'est modifié.
- Correction : avec la 0.12.0 activée, Démarches Numériques ne démarrait plus en développement et en test
  (`undefined method 'current_user' for class 'ApplicationController'`). La carte « Partage » chargeait le contrôleur
  de la gestion des démarches avant les routes, donc avant que Devise ne définisse `current_user`. L'accroche est
  maintenant posée une fois les routes chargées.
- Correction : la carte « Partage » et les badges de la liste des démarches de l'administrateur n'apparaissaient
  jamais. Les pages HAML de DN écrivent `class='fr-h6'` (apostrophes) et la gem ne reconnaissait que `class="fr-h6"`.

## 0.12.0 (page « Partage » revue)

Migration : `bin/rails ds_federation:install:migrations && bin/rails db:migrate` (2 tables, 2 colonnes, sur les deux
instances). Protocole 1.2, compatible avec 1.1 : une instance en 1.1 répond 404 à la nouvelle requête et la page
affiche « numéro inconnu ». Mettre à jour A et B pour avoir le numéro et les liens.

- Droit de partage des administrateurs, donné ou retiré par un super-admin sur la fiche administrateur du manager.
  Tous les administrateurs voient la page « Partage » ; seuls ceux qui ont le droit activent le partage
  (`DS_FEDERATION_SHARING_RIGHT=everyone` pour tous). Retirer le droit n'arrête pas les partages en place.
- Carte « Partage avec une autre instance » dans la gestion de la démarche, dans une section « Partage ».
- Démarche en brouillon : bouton on/off ; le partage est effectif à la publication et se désactive tant qu'elle
  n'est pas publiée. Échec à la publication affiché sur la page, avec « Réessayer le partage ».
- Démarche partagée : instance B, numéro de la démarche sur B, liens vers sa gestion et son adresse de dépôt sur B
  (nouvelle requête `GET /shared_procedures/:shared_id`, numéro retenu à la création de la réplique).
- Badges « Partagée », « Partagée (réplique) » et « Partage prévu » (administrateurs seulement) dans les listes
  de démarches de l'administrateur et de l'instructeur.

## 0.11.5 (décision : justificatif refusé affiché comme erreur d'annotations)

Aucune migration. Protocole inchangé (1.1).

- Le contrôle des fichiers (0.9.0) ne s'applique plus dans les contrôles de DS propres aux champs
  (contextes `champs_*`, dont `champs_private_completeness`). La fenêtre « Rendre une décision » de DS relance ce
  contrôle pour vérifier les annotations privées : un justificatif refusé (trop lourd, type interdit) y
  apparaissait comme une erreur d'annotations, avec une liste vide. Le refus reste signalé à l'enregistrement de la
  décision.

## 0.11.4 (messagerie : fichier refusé qui revenait)

Aucune migration. Protocole inchangé (1.1).

- Un fichier refusé par les règles des fichiers (0.9.0) est retiré de l'enregistrement en même temps que l'erreur
  est ajoutée. DS réaffichait le formulaire de messagerie avec ce fichier ; supprimé à l'écran, il repartait quand
  même avec l'envoi suivant, à côté du nouveau. Le message d'erreur reste affiché.

## 0.11.3 (correctif : plus aucun envoi depuis la 0.6.0 dans DS)

Aucune migration. Protocole inchangé (1.1).

- `JsonValue` (0.6.0) renommé `JsonbValue` : DS déclare l'acronyme JSON, son chargeur attendait donc `JSONValue`
  dans `json_value.rb`. Toute image de démarche ou de dossier échouait (`NameError`, journalisée sans arrêter
  l'action) : depuis la 0.6.0, rien ne partait vers l'instance partenaire.
- Banc d'essai : acronymes de DS reproduits et essai de chargement complet de la gem, qui échoue avec l'ancien nom.
- Après la mise à jour : renvoyer l'image de la démarche et des dossiers (voir README, « Rattrapage »).

Rattrapage après la 0.11.3 :

Entre la 0.6.0 et la 0.11.2, aucune image ne partait (voir CHANGELOG). Sur l'instance d'origine (A) :

```bash
bin/rails runner 'DsFederation::SharedProcedure.where(origin_instance_id: nil).active.find_each { DsFederation::Publisher.procedure_changed(_1.procedure, "procedure.revision_published", dedupe: false); DsFederation::DeliverJob.perform_now(_1.id) }'
bin/rails "ds_federation:resync_dossiers[sp_...]"   # pour chaque démarche partagée, sur A puis sur B
```

## 0.11.2 (adresse e-mail non modifiable depuis le profil)

Aucune migration. Protocole inchangé (1.1).

- L'adresse e-mail des comptes est gérée par le fournisseur de connexion (Keycloak) : le changement d'adresse depuis
  le profil DN (`PATCH /update_email`) et l'acceptation d'une fusion demandée par ce biais (`POST /accept_merge`)
  sont refusés, avec un message (fr/en) et un retour au profil. Le formulaire reste affiché.
- Actif même si la fédération est désactivée ; `DS_FEDERATION_PROFILE_EMAIL_CHANGE=allowed` pour le permettre.
- 2 essais de plus (80 au total).

## 0.11.1 (pas de changement de compte)

Aucune migration. Protocole inchangé (1.1).

- Le renommage de compte de la 0.11.0 est retiré (`DS_FEDERATION_RENAME_ACCOUNTS` n'existe plus) : l'identité est
  gérée par le fournisseur de connexion de chaque instance (Keycloak), un compte n'est jamais modifié depuis
  l'instance partenaire.
- Changement d'adresse ou fusion de comptes sur l'instance partenaire : le dossier reste au même compte local,
  qui garde son adresse. La nouvelle adresse est retenue comme alias de ce compte (images suivantes, autres
  dossiers du même usager reçus ensuite). Un vrai transfert à une autre personne change toujours le propriétaire.

## 0.11.0 (changement d'adresse e-mail d'un usager)

Aucune migration. Protocole inchangé (1.1) ; une instance plus ancienne ignore la nouvelle clé de l'image
(`user_previous_email`) et transfère le dossier comme avant.

- Adresse changée (après confirmation) ou comptes fusionnés : les dossiers partagés déposés de l'usager partent
  tout de suite, avec l'ancienne adresse.
- Sur l'autre instance, le compte qui porte l'ancienne adresse est renommé, si la nouvelle adresse y est libre et
  si le compte n'a aucun rôle d'agent (instructeur, expert, administrateur, gestionnaire). L'usager garde son mot
  de passe et tous ses dossiers. Sinon, transfert vers un compte à la nouvelle adresse, comme avant.
  `DS_FEDERATION_RENAME_ACCOUNTS=false` désactive le renommage.
- 6 essais de plus (79 au total).

## 0.10.0 (API GraphQL de DS et démarches partagées)

Aucune migration. Protocole inchangé (1.1). Une réplique en 0.9.0 lit les images d'une origine en 0.10.0 (le
nouvel identifiant de groupe y est simplement ignoré) ; mettre à jour les deux instances reste conseillé.

- Réplique : les mutations GraphQL qui modifient la démarche sont refusées (erreur dans le champ `errors`, fr/en),
  comme les pages d'administration depuis la 0.7.0 : `demarchePublier`, `demarcheModifierParametres`,
  `demarcheAjouterAdministrateur`, `demarcheSupprimerAdministrateur`, `groupeInstructeurCreer`,
  `groupeInstructeurModifier`, `webhook*`. Restent permises : mutations des dossiers (synchronisées),
  gestion des instructeurs des groupes, `demarcheCloner` (démarche distincte, non partagée).
  Exceptions : `DS_FEDERATION_REPLICA_GRAPHQL_ALLOWED` (noms de mutations séparés par des virgules).
- Origine : la création ou la modification d'un groupe d'instructeurs (libellé, fermeture, règle de routage),
  par l'interface ou l'API, envoie tout de suite l'image de la démarche (sans renvoi si rien n'a changé).
- Groupes suivis par un identifiant partagé (`sg_`) : un groupe renommé sur l'origine est renommé sur la réplique
  au lieu d'y être recréé. Groupes déjà répliqués : rapprochés par leur libellé au premier envoi.
- 6 essais de plus (73 au total).

## 0.9.0 (fichiers déposés dans l'interface)

Aucune migration. Protocole inchangé (1.1) : A et B peuvent être mis à jour séparément, mais le contrôle n'agit
que sur l'instance qui a la 0.9.0.

- Démarches partagées : les fichiers déposés dans l'interface suivent les règles de l'API des fichiers (JPEG, PNG,
  PDF, texte, 8 Mo au plus, extension et contenu conformes). Pièces jointes des champs et des annotations privées,
  messagerie, avis d'experts (pièce jointe et fichier d'introduction), justificatif de décision (y compris par lot).
  Les envois par l'API GraphQL de DS, qui passent par les mêmes identifiants signés, sont aussi contrôlés.
- Refus : erreur de validation traduite (fr, en), affichée par DS comme ses propres erreurs de pièce jointe.
- Indications de l'interface (`Attachment::Validation`) : formats proposés (attribut accept) et taille maximale
  restreints, sans changer les options des champs.
- Non contrôlés : fichiers déjà présents, copie d'un fichier existant (clonage), application des événements reçus.
- `DS_FEDERATION_UPLOAD_POLICY=off` pour désactiver. Démarches non partagées : aucun changement.
- 10 essais de plus (67 au total).

## 0.8.0 (API des fichiers, règles du 2026-12-10)

Aucune migration. **Protocole 1.1 : mettre à jour les deux instances ensemble** (l'ancien point d'accès
`GET /api/federation/blobs/:jeton` est retiré ; un événement en attente venant d'une 0.7 ne pourrait plus
récupérer ses fichiers : après la mise à jour, `ds_federation:retry` puis `resync_dossiers` si besoin).

- Points d'accès des fichiers sous `/api/file/` (réglable par `DS_FEDERATION_FILE_MOUNT_PATH`), sur l'hôte de
  l'instance : `GET /api/file/:jeton/metadata` (JSON) puis `GET /api/file/:jeton/content` (corps brut).
- Pas de multipart, pas de dépôt de fichier : l'instance qui reçoit une image vient chercher les fichiers annoncés
  (B ne peut pas envoyer de fichier à A). L'envoi d'événements refuse tout corps autre que JSON (415). L'adresse de
  récupération n'est jamais lue dans l'image : toujours l'hôte appairé.
- Règles (`FilePolicy`) : JPEG, PNG, PDF, texte (`text/plain`, `text/csv`), 8 Mo au plus, extension cohérente,
  contenu conforme (signature du fichier ; texte sans caractère de contrôle). Appliquées par l'instance qui sert
  le fichier (413, 415, 422 avec code et message) et par celle qui le récupère.
- Fichier hors règle : non recopié, l'événement est appliqué sans lui et la page Partage le signale.
- Intégrité : métadonnées comparées à l'annonce signée de l'image (taille, MD5, type), puis contenu vérifié (taille,
  SHA-256, MD5, type réel). Écart : fichier non gardé, nouvel essai automatique, puis événement refusé avec le motif.
- 12 essais de plus (57 au total).

## 0.7.1 (DS amont du 2026-12-10)

Aucune migration. Protocole inchangé (1.0).

- Coordonnées des groupes : le lien de contact (`contact_link`), que DS accepte désormais à la place de l'e-mail,
  est recopié. Avant, une coordonnée sans e-mail arrivait vide sur l'autre instance. Une instance plus ancienne,
  sans cette colonne, l'ignore.
- Vérifié contre l'amont du 2026-12-10 : arbre des champs (`type_de_champ_tree`, suppression de
  `procedure_revision_types_de_champ`), noms anglais des événements webhook, `Blob#signed_id`, inflections,
  transitions AASM des démarches : rien d'autre à adapter.

## 0.7.0 (règles du 2026-12-10)

Aucune migration. Compatible avec une instance en 0.6.0 ou 0.5.0 (les images sans identifiant d'état sont appliquées comme avant).

- **Réplique en consultation** : un intergiciel (`ReplicaGuard`) refuse les requêtes d'écriture (POST, PATCH, PUT, DELETE)
  sur `/admin/procedures/<id>/…` quand la démarche est une réplique, avec un message et un retour à la page précédente
  (403 en JSON). Exceptions par défaut : instructeurs des groupes, réaffectation, experts, exports, archives
  (`DS_FEDERATION_REPLICA_ADMIN_ALLOWED`). Aucune modification du code de DS.
- **Conflits** : chaque image de dossier porte `state_id` et `base_state_id`. La réplique applique toujours les images
  de l'origine ; l'origine écarte une image de la réplique faite sur un état dépassé, en gardant ses nouveaux messages
  et avis. Nombre de conflits et date du dernier dans `shared_records.version_vector`.
- Clôture, dépublication et réouverture envoyées par l'instance d'origine seulement.
- 8 essais de plus (45 au total).

## 0.6.0 (revue de code)

Aucune migration, aucune nouvelle variable obligatoire. Protocole inchangé (1.0) : compatible avec une instance en 0.5.0.

### Sécurité
- Les identifiants partagés reçus (dossier, message, avis, demande de correction) ne peuvent désigner que des objets
  de la démarche partagée concernée, et du bon type. Avant, une image pouvait viser un dossier ou un message
  d'une autre démarche.
- Contrôles des données reçues : type de champ limité aux classes `Champs::…`, état de dossier connu de DS,
  identifiants d'établissement ignorés, lot d'événements mal formé refusé (400).
- Anti-rejeu : chaque jeton (`jti`) n'est accepté qu'une fois.
- Un fichier local n'est réutilisé sans téléchargement que s'il a été reçu de la même instance (empêche de se faire
  rattacher, puis de télécharger, un fichier que l'on ne possède pas).
- Appairage en `http://` refusé en production sauf `DS_FEDERATION_ALLOW_HTTP=true` ; avertissement dans `status` et
  sur la page Partage pour une liaison non chiffrée.
- Retrait des anciens jetons de pièces jointes des versions 0.3.0–0.3.1.

### Fiabilité
- Réception : une panne passagère (partenaire injoignable pendant un téléchargement) ne suspend plus la démarche :
  nouvel essai automatique, délais croissants. Les erreurs définitives suspendent comme avant.
- Application et changement de statut d'un événement validés ensemble (pas de double application après un arrêt).
- Envoi : plus de boucle sans fin quand le partenaire attend un événement refusé ; envoi suspendu et signalé.
- Les jobs d'envoi et d'application revérifient la file après avoir rendu leur verrou (un événement arrivé pendant
  un traitement n'attend plus le suivant).
- Un ancien événement renvoyé est reconnu comme doublon (et non comme un trou de séquence).
- Les images sont construites après la réservation de leur numéro : deux modifications simultanées partent dans l'ordre.
- Jetons de pièces jointes valables 30 jours (au lieu de 7) : un événement resté en attente pendant une panne reste applicable.

### Performances
- Image de dossier : pièces jointes, zones de carte, établissements, identifiants partagés lus en une requête pour tout
  le dossier (et non plus une ou plusieurs par champ ou par message).
- Une image de dossier identique à la dernière envoyée n'est pas renvoyée (une décision déclenchait 3 ou 4 envois
  identiques : événement, attestation, justificatif…). `resync_dossiers` force l'envoi.
- Même chose pour les modifications de paramétrage de la démarche (`procedure.updated`).
- Lots d'envoi limités aussi en taille (`DS_FEDERATION_MAX_BATCH_BYTES`, 5 Mo) ; 413 du serveur web : renvoi un par un.
- Pièces jointes envoyées et reçues en flux (plus de fichier entier en mémoire), taille vérifiée pendant la réception.
- Existence des tables lue dans le cache de schéma ; `last_seen_at` écrit au plus une fois par minute.

### Exploitation
- `bin/rails ds_federation:deliver_pending` : relance les envois et applications en attente (à planifier).
- `bin/rails 'ds_federation:purge[90]'` : purge des journaux, en gardant ce qui sert à la numérotation et à la comparaison.
- `status` affiche les files d'attente et les erreurs.

### Code
- Comptes (usagers, instructeurs, experts, administrateurs) regroupés dans `Accounts` ; verrou dans `AdvisoryLock` ;
  lecture JSON et empreintes dans `JsonValue` ; identifiants partagés dans `SharedRecord.for!` / `ids_for!` / `lookup`.
- Textes périmés corrigés (page Partage, README) ; documentation OpenAPI corrigée (`bdh` est en hexadécimal).
- Banc d'essai automatisé dans `test/` (37 essais).
