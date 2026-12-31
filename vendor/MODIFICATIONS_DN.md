# Modifications apportées au code de Démarches Numériques

Démarches Numériques (DN) n'est modifié que dans trois fichiers existants, et aucun ne contient de code de l'application.
Tout le reste est dans quatre gems, sous `vendor/ds_*`, qui changent le comportement de DN au démarrage sans toucher à ses fichiers.

Ce document a deux parties : les fichiers modifiés, puis les comportements changés par les gems. État au 31 décembre 2026,
comparé au commit `5ef5b877` de DN (24 décembre 2026), le dernier repris.

## 1. Fichiers de DN modifiés

| Fichier | Modification | Raison |
| --- | --- | --- |
| `Gemfile` | 4 lignes `gem` et leurs commentaires | Installer `ds_auto_remplissage`, `ds_federation`, `ds_keycloak` et `ds_offline` |
| `Gemfile.lock` | Les 4 gems et leurs dépendances directes | Mis à jour par Bundler. Aucune version de gem de DN n'est changée |
| `.github/workflows/ci.yml` | Variable `DS_OFFLINE_TYPES_DE_CHAMP_RETIRES: ''` et son commentaire | Exception accordée le 29 décembre 2026. Les tests de DN attendent les champs FranceConnect, que la gem retire par défaut. Sans effet sur l'application |

Fichiers ajoutés hors de `vendor/` :

| Fichier | Rôle |
| --- | --- |
| `.github/workflows/gems.yml` | Tests des gems sur chaque pull request |

Aucun fichier de `app/`, `config/`, `db/`, `lib/` ou `spec/` n'est modifié dans le dépôt.

**À l'installation**, `bin/rails ds_federation:install:migrations`, `ds_keycloak:install:migrations` et `ds_auto_remplissage:install:migrations` copient les migrations
des gems dans `db/migrate/` du serveur, et `db:migrate` peut y réécrire `db/schema.rb`. Ces fichiers ne sont pas à enregistrer dans le dépôt.

Pour vérifier cette liste, depuis la racine du dépôt :

```sh
git fetch https://github.com/demarche-numerique/demarche.numerique.gouv.fr main
git diff --stat $(git merge-base HEAD FETCH_HEAD) HEAD -- . ':!vendor/ds_*' ':!vendor/.rubocop.yml' ':!vendor/MODIFICATIONS_DN.md'
```

Elle doit afficher les quatre fichiers ci-dessus et rien d'autre.

## 2. Comportements de DN changés par les gems

Ces changements se font en mémoire. Retirer la gem du `Gemfile` les annule tous ; ses tables restent dans la base.

| Gem | Active si | Changement même si elle n'est pas activée |
| --- | --- | --- |
| `ds_federation` | `DS_FEDERATION_ENABLED=true` | Paramètre `snapshot` masqué dans les journaux |
| `ds_keycloak` | `KEYCLOAK_ISSUER` est renseigné | Paramètres `id_token_hint` et `logout_token` masqués dans les journaux |
| `ds_offline` | `DS_OFFLINE_ENABLED=true` | **Types de champ retirés de l'éditeur** (`DS_OFFLINE_TYPES_DE_CHAMP_RETIRES`, vide pour tout garder) |
| `ds_auto_remplissage` | `AUTO_REMPLISSAGE_ENABLED=true` | Un clone de démarche ne garde pas l'option. Le réglage des champs Texte est gardé à la publication et affiché parmi les modifications |

### Base de données

Aucune table de DN n'est modifiée. Tables ajoutées :

- `ds_federation` : `ds_federation_instances`, `_shared_procedures`, `_shared_records`, `_outbox_events`, `_inbox_events`,
  `_sharing_rights`, `_share_requests` et `_failed_publications` ;
- `ds_keycloak` : `ds_keycloak_identities` et `ds_keycloak_sessions` ;
- `ds_auto_remplissage` : `ds_auto_remplissage_activation_requests`.

`ds_offline` n'ajoute pas de table. `ds_offline` et `ds_auto_remplissage` déclarent des options Flipper (`ds_offline_<type>`, `auto_remplissage`).

### ds_federation

| Élément de DN | Changement |
| --- | --- |
| `Procedure#publish_or_reopen!`, `#publish_revision!` | Après l'action de DN, la démarche partagée est envoyée à l'autre instance |
| `Dossier#emit_webhook_event`, `#clean_champs_after_instruction!` | Après l'action de DN, le dossier partagé est envoyé |
| `Dossier#can_accepter_automatiquement?`, `#can_refuser_automatiquement?`, `#can_passer_automatiquement_en_instruction?` | Répondent non sur une réplique : l'instance d'origine décide seule |
| `User#merge` | Les dossiers partagés du compte fusionné sont renvoyés |
| `Expired::DossiersDeletionService` (`group_by_user_email`, `group_by_tiers_email`) | Une seule des deux instances prévient l'usager de l'expiration |
| Enregistrement de `Procedure`, `ProcedureRevision`, `Service`, `GroupeInstructeur`, `ContactInformation`, `DossierSubmittedMessage`, `Referentiel`, `Label`, `AttestationTemplate`, `EmailTemplate`, `Mails::*`, zones et étiquettes de catégorie | Rappel ajouté : envoi de la démarche partagée |
| Enregistrement de `Dossier`, `Commentaire`, `Avis`, `DossierLabel`, `DossierCorrection`, `DossierPendingResponse`, `Attestation`, `Invite`, annotations privées, `User` (adresse) et fichiers Active Storage | Rappel ajouté : envoi du dossier ou de la démarche partagés |
| Pièces jointes des champs, messages, avis et décisions | Validation ajoutée, démarches partagées seulement : JPEG, PNG, PDF ou texte, 8 Mo au plus |
| `Attachment::Validation` | Formats et taille affichés selon la même règle |
| 12 mutations GraphQL de démarche, de groupe et de webhook (`GraphqlGuard::MUTATIONS`) | Refusées sur une réplique |
| Écritures sur `/admin/procedures/<id>`, `/admin/services/<id>` et `/manager/procedures/<id>` | Refusées sur une réplique par un filtre placé avant DN (`ReplicaGuard`), sauf instructeurs, experts et exports |
| Page de gestion et liste des démarches | Carte « Partage » et badge insérés dans la page produite par DN |
| `ProcedureHelper#procedure_badge` | Badge « Partagée » ajouté pour les instructeurs et les experts |
| Manager | Champ « Partage de démarches » sur la fiche administrateur (`AdministrateurDashboard`, `Administrateur`), lien « Démarches partagées » dans le menu |
| Adresses | `/api/federation`, `/api/files`, `/admin/procedures/<id>/partage`, `/manager/administrateurs/<id>/partage` et `/manager/demarches_partagees` ajoutées |
| Tâches planifiées | `Cron::DsFederationHourlyJob` et `Cron::DsFederationNightlyJob` ajoutées |

### ds_keycloak

| Élément de DN | Changement |
| --- | --- |
| Gabarit `shared/_france_connect_login` | Remplacé par le bouton Keycloak |
| `ProConnectLoginComponent#render_in` | Affiche le bouton Keycloak |
| `ProConnectAdministrateurAnnouncementComponent#render?` | Annonce ProConnect masquée |
| `Users::SessionsController#destroy`, `#respond_to_on_destroy` | La déconnexion ferme aussi la session Keycloak |
| `Users::ConfirmationsController#sign_in_after_confirmation?` | Répond non si `KEYCLOAK_EXCLUSIVE=true` : confirmer une adresse n'ouvre pas de session |
| `Dossier#prefill_individual_from`, `#assign_for_tiers` | Prénom et nom Keycloak proposés dans les cases restées vides |
| Adresses FranceConnect et ProConnect | Mènent à Keycloak |
| Connexion, inscription, mot de passe, activation de compte et invitation d'expert | Mènent à Keycloak si `KEYCLOAK_EXCLUSIVE=true` |
| `PATCH /update_email` et `POST /accept_merge` | Refusés par un filtre placé avant DN (`KEYCLOAK_PROFILE_EMAIL_CHANGE=allowed` pour les permettre) |
| Adresses | `/keycloak/login`, `/keycloak/callback` et `/keycloak/backchannel_logout` ajoutées |

### ds_offline

| Élément de DN | Changement |
| --- | --- |
| `feature_flag` des types de champ masqués (`TypesDeChamp::*`) | L'éditeur ne les propose plus, sauf si un super-admin active `ds_offline_<type>` pour la démarche. Les champs déjà posés restent |
| `schedulable?` des tâches `Cron::*` qui n'appellent qu'Internet | Jamais programmées |
| `URLValidator.private_ip?` | Webhooks acceptés vers les plages internes réglées, jamais vers le serveur lui-même |
| `LasuiteGaufreComponent#render?` et gabarit `layouts/_lasuite_gaufre_button` | Menu « La Suite » masqué |
| Configuration de Geocoder | Réponse immédiate sans résultat |

### ds_auto_remplissage

| Élément de DN | Changement |
| --- | --- |
| `Procedure#clone` | Le clone démarre sans l'option |
| `Procedure::APIEntrepriseTokenExpirationAlertComponent#render_in` | Bandeau d'alerte ajouté en haut de la page de gestion |
| `Procedure::Card::SVASVRComponent#render_in` | Tuile « Auto-remplissage » ajoutée à la suite, dans « Autres paramètres » |
| `TypesDeChampEditor::TypeDeChampSelectorComponent#render_in` | Interrupteur et choix de la donnée ajoutés sous le type du champ (Texte court, Texte long) |
| `Administrateurs::TypesDeChampController#update`, `#type_de_champ_update_params` | Enregistre la donnée choisie ; les autres champs auto-remplis sont réaffichés |
| `TypesDeChamp::TextTypeDeChamp` et `TextareaTypeDeChamp` (`.option_keys`, `#revision_diff_options`, `#libelle_configurable?`, `#description_configurable?`) | Réglage rangé dans `options` ; titre et description verrouillés quand ils viennent de la donnée |
| `Procedure::RevisionChangesComponent#render_in` | Changement de donnée décrit dans les modifications à publier |
| `Users::CommencerController#commencer` | Recherche de l'usager dans l'annuaire lancée en tâche de fond |
| `Users::DossiersController#brouillon` | Champs vides remplis à la première ouverture du brouillon, ou page « pas de compte » |
| `Dossiers::ErrorsFullMessagesComponent#render_in` | Bandeau ajouté en tête du formulaire si les données sont indisponibles |
| `Dossiers::ChampPrefilledBadgeComponent#render_in` | Texte de la gem pour l'instructeur, sur les seuls champs remplis par elle |
| Adresses | `/dossiers/<id>/auto-remplissage`, `/continuer` et `/ignorer`, `/admin/procedures/<id>/auto-remplissage` ajoutées |

## Tenir ce document à jour

- Toute modification d'un fichier de DN demande l'accord du responsable du projet et une ligne en partie 1.
- Tout nouveau point d'accroche demande une ligne en partie 2.
- Si une version de DN retire un point d'accroche, les tests `accroches_spec.rb` des quatre gems échouent.
