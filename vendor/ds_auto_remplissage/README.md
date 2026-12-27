# ds_auto_remplissage

Remplit des champs du formulaire usager avec les données que l'administration connaît déjà, sans modifier le code de
Démarches Numériques (DN) : la gem s'installe par une ligne du `Gemfile` et se règle par variables d'environnement.

**État : lots 1 et 2.** Activation par démarche et choix de la donnée dans l'éditeur. Lot 3 commencé :
le client de l'annuaire est prêt, mais aucune page ne l'appelle encore. Le remplissage des champs chez l'usager reste à faire.

## Activer une démarche

Dans le manager, écran **Features** (`/manager/features`), ouvrir `auto_remplissage` et ajouter l'acteur
`Procedure;1234` (numéro de la démarche). Le retirer pour désactiver. À faire séparément sur chaque instance.

- Désactivée par défaut, y compris sur une démarche clonée.
- Une activation globale (« Fully Enable ») est ignorée par la gem. Elle efface en revanche la liste des démarches
  activées : ne pas l'utiliser.
- DN limite chaque option Flipper à 500 acteurs (`config.flipper.actor_limit`), donc à 500 démarches activées.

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

## Essayer en développement

```sh
bundle exec puma -C - -p 4010 vendor/ds_auto_remplissage/bouchon/config.ru
```

Dans le `.env` : `AUTO_REMPLISSAGE_ENABLED='true'` et `AUTO_REMPLISSAGE_API_URL='http://localhost:4010'`. Pour l'annuaire :
`AUTO_REMPLISSAGE_ANNUAIRE_URL='http://localhost:4010/annuaire'`. Arrêter le
bouchon permet de voir l'écran de panne.

## Réglages

Voir `env.example`.

## Points d'accroche dans DN

Tous par `Module#prepend` (voir `lib/ds_auto_remplissage/hooks.rb`) ; si une cible disparaît, un avertissement est
journalisé au démarrage.

| Cible | Rôle |
| --- | --- |
| `Procedure#clone` | Retire l'option du clone (même quand la gem est coupée) |
| `Procedure::APIEntrepriseTokenExpirationAlertComponent#render_in` | Ajoute le bandeau en haut de la page de gestion |
| `TypesDeChampEditor::TypeDeChampSelectorComponent#render_in` | Affiche l'option sous le choix du type |
| `Administrateurs::TypesDeChampController` (`update`, `type_de_champ_update_params`) | Enregistre l'option |
| `TypesDeChamp::TextTypeDeChamp`, `TextareaTypeDeChamp` | Clés dans `options`, titre et description verrouillés (clés gardées même quand la gem est coupée) |
| `Procedure::RevisionChangesComponent#render_in` | Annonce le changement avant publication |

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
