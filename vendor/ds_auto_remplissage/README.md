# ds_auto_remplissage

Remplit des champs du formulaire usager avec les données que l'administration connaît déjà, sans modifier le code de
Démarches Numériques (DN) : la gem s'installe par une ligne du `Gemfile` et se règle par variables d'environnement.

**État : premier lot.** La gem sait activer une démarche et prévenir ses administrateurs. Le choix de la donnée dans
l'éditeur, les appels à l'annuaire et à l'API, et le remplissage des champs restent à faire.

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

## Réglages

Voir `env.example`.

## Points d'accroche dans DN

Tous par `Module#prepend` (voir `lib/ds_auto_remplissage/hooks.rb`) ; si une cible disparaît, un avertissement est
journalisé au démarrage.

| Cible | Rôle |
| --- | --- |
| `Procedure#clone` | Retire l'option du clone (même quand la gem est coupée) |
| `Procedure::APIEntrepriseTokenExpirationAlertComponent#render_in` | Ajoute le bandeau en haut de la page de gestion |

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
