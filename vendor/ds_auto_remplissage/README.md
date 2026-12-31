# ds_auto_remplissage

Remplit des champs du formulaire usager avec les données que l'administration connaît déjà, sans modifier le code de
Démarches Numériques (DN) : la gem s'installe par une ligne du `Gemfile` et se règle par variables d'environnement.

**État : lots 1 à 4.** Activation par démarche, choix de la donnée dans l'éditeur, remplissage du brouillon de
l'usager, page « pas de compte » et indication de l'instructeur.

## Activer une démarche

Dans le manager, écran **Features** (`/manager/features`), ouvrir `auto_remplissage` et ajouter l'acteur
`Procedure;1234` (numéro de la démarche). Le retirer pour désactiver. À faire séparément sur chaque instance.

- Désactivée par défaut, y compris sur une démarche clonée.
- Une activation globale (« Fully Enable ») est ignorée par la gem. Elle efface en revanche la liste des démarches
  activées : ne pas l'utiliser.
- DN limite chaque option Flipper à 500 acteurs (`config.flipper.actor_limit`), donc à 500 démarches activées.

## Demander l'activation

La tuile « Auto-remplissage » de la page de gestion (« Autres paramètres ») affiche « Désactivé », « Demande envoyée
le… » ou « Activé ». Sa page propose un formulaire : courriel du DPO, repris de la démarche s'il y figure, et arrêté de
traitement ou document équivalent. Les deux sont obligatoires.

- La demande part à `CONTACT_EMAIL`, avec le document en pièce jointe, le numéro de la démarche, le courriel du demandeur
  et ceux des administrateurs. Répondre au message écrit au demandeur.
- L'activation reste à faire dans le manager. Elle est alors datée sur la demande.
- Une demande en attente cache le formulaire ; « Envoyer une nouvelle demande » le rouvre, en cas d'erreur.
- PDF, DOC, DOCX, ODT, JPG ou PNG, 5 Mo au plus, analysé par ClamAV s'il est activé (`CLAMAV_ENABLED`).
- Chaque demande est gardée dans `ds_auto_remplissage_activation_requests`, avec son document, sans limite de durée.
- Jamais de tuile sans `AUTO_REMPLISSAGE_API_URL` (instance B), ni avant la création de la table :

```sh
bin/rails ds_auto_remplissage:install:migrations
bin/rails db:migrate
```

## Bandeau des administrateurs

Un bandeau rouge s'affiche sur la page de gestion quand au moins un champ (brouillon ou version publiée) utilise
l'option et que la démarche n'est pas activée. Jamais sans `AUTO_REMPLISSAGE_API_URL` (instance B).

Un champ « utilise l'option » s'il est de type Texte court ou Texte long, et si ses `options` contiennent
`auto_remplissage_block_id` et `auto_remplissage_name` (voir `ConfiguredChamps`).

## Éditeur de champs

Sous le choix du type, l'interrupteur « Auto-remplissage par … » s'affiche sur les champs Texte court et Texte long du
formulaire usager, hors blocs répétables, si la démarche est activée.

- La liste vient du serveur, groupée par bloc, réduite aux données de type `TEXT`. Elle est gardée 5 minutes en cache,
  une panne 30 secondes ; « Réessayer » la redemande aussitôt.
- Le titre devient le libellé de la donnée et se verrouille, la description est vidée. Une donnée ne sert qu'à un champ.
- Désactiver l'option vide le titre et la description ; sans donnée choisie, ceux de l'administrateur sont gardés.
- Démarche désactivée par le super-admin : l'option peut être retirée d'un champ, pas ajoutée ni modifiée.

## Remplissage chez l'usager

À la première ouverture du brouillon par son titulaire : courriel, UID (annuaire), compte, puis blocs de données en
parallèle. Le tout dispose de 3 secondes ; la première étape qui échoue arrête tout.

- Seuls les champs vides sont remplis. Le message et le bouton « Remplir à nouveau automatiquement » sont ceux de DN.
- Une seule tentative par dossier, marquée dans `champs.data`. Un brouillon commencé avant l'activation est rempli à sa
  prochaine ouverture.
- Échec, ou usager absent de l'annuaire : formulaire vide et information en tête de page. Seules les pannes vont dans
  Sentry, sans donnée personnelle.
- Pas de compte, ou conditions non acceptées : une page invite à créer le compte (`AUTO_REMPLISSAGE_IHM_URL`). Elle
  revient tant que l'usager n'a pas choisi. « Continuer » relance la recherche une dernière fois ; « Continuer sans
  auto-remplissage » ouvre le formulaire vide.
- Aucun appel pour un invité, un dossier pour un tiers, une démarche désactivée, ou sans `AUTO_REMPLISSAGE_API_URL`
  (instance B) ou `AUTO_REMPLISSAGE_ANNUAIRE_URL`.
- L'usager doit s'être connecté avec Keycloak, et `KEYCLOAK_REQUIRE_VERIFIED_EMAIL` doit rester actif : un courriel non
  vérifié donnerait accès aux données d'une autre personne.
- L'UID est cherché dès la page « commencer », en tâche de fond, et gardé 4 heures dans le cache du serveur.

## Essayer en développement

```sh
bundle exec puma -C - -p 4010 vendor/ds_auto_remplissage/bouchon/config.ru
```

Dans le `.env` :

```sh
AUTO_REMPLISSAGE_ENABLED='true'
AUTO_REMPLISSAGE_API_URL='http://localhost:4010'
AUTO_REMPLISSAGE_ANNUAIRE_URL='http://localhost:4010/annuaire'
AUTO_REMPLISSAGE_KEYCLOAK_REQUIRED='false'
```

Le début du courriel de l'usager choisit le cas : `inconnu`, `sanscompte`, `cgu`, `panne`, `lent` ; tout autre courriel
est rempli avec les données de Jean Dupont. Arrêter le bouchon permet de voir l'écran de panne de l'éditeur.

## Démarches partagées (ds_federation)

- Un dossier saisi sur B arrive sur A sans marque « prérempli » (test dans `ds_federation/spec/system`).
- Un dossier rempli sur A garde sa valeur d'origine quand il revient de B, avec `ds_federation` 0.20.3 ou plus. B ne la
  reçoit jamais.

## Réglages

Voir `env.example`.

## Points d'accroche dans DN

Tous par `Module#prepend` (voir `lib/ds_auto_remplissage/hooks.rb`) ; si une cible disparaît, un avertissement est
journalisé au démarrage.

| Cible | Rôle |
| --- | --- |
| `Procedure#clone` | Retire l'option du clone (même quand la gem est coupée) |
| `Procedure::APIEntrepriseTokenExpirationAlertComponent#render_in` | Ajoute le bandeau en haut de la page de gestion |
| `Procedure::Card::SVASVRComponent#render_in` | Ajoute la tuile « Auto-remplissage » à la suite |
| `TypesDeChampEditor::TypeDeChampSelectorComponent#render_in` | Affiche l'option sous le choix du type |
| `Administrateurs::TypesDeChampController` (`update`, `type_de_champ_update_params`) | Enregistre l'option |
| `TypesDeChamp::TextTypeDeChamp`, `TextareaTypeDeChamp` | Clés dans `options`, titre et description verrouillés (clés gardées même quand la gem est coupée) |
| `Procedure::RevisionChangesComponent#render_in` | Annonce le changement avant publication |
| `Users::DossiersController#brouillon` | Remplit les champs vides à la première ouverture |
| `Users::CommencerController#commencer` | Cherche l'UID en tâche de fond |
| `Dossiers::ErrorsFullMessagesComponent#render_in` | Affiche l'information d'échec en tête du formulaire |
| `Dossiers::ChampPrefilledBadgeComponent#render_in` | Nomme le service, au lieu du « référentiel », pour l'instructeur |

La page « pas de compte » a ses propres routes, sous `/dossiers/<numéro>/auto-remplissage`. La demande
d'activation aussi : `/admin/procedures/<numéro>/auto-remplissage`.

## Tests

Depuis la racine de DN :

```sh
bundle exec rspec --options vendor/ds_auto_remplissage/spec/dn.rspec
```

Les autres gems locales y sont coupées, quel que soit le `.env`. Pour vérifier la cohabitation avec `ds_federation`,
lancer ses propres tests avec cette gem active :

```sh
AUTO_REMPLISSAGE_ENABLED=true AUTO_REMPLISSAGE_API_URL=https://api.exemple.test \
  bundle exec rspec --options vendor/ds_federation/spec/dn.rspec
```
