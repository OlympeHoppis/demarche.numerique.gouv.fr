# ds_offline

Démarches Numériques sur un **réseau sans accès à Internet**, sans modifier le code de l'application :
la gem s'installe par une ligne du `Gemfile` et se règle par variables d'environnement.
Elle neutralise ce qui dépend d'Internet et que la configuration de DN ne permet pas de couper.

## Ce que fait la gem

| Fonction | Réglage | Par défaut |
| --- | --- | --- |
| Retire de l'éditeur des démarches les types de champ qui appellent Internet (Carte, SIRET, RNA, RNF, Annuaire Éducation, API Particulier, engagement juridique). Un super-admin peut en rendre un à une démarche en activant le flag Flipper `ds_offline_<type>` pour elle (ex. `ds_offline_carte`). | `DS_OFFLINE_TYPES_DE_CHAMP_MASQUES` | voir `Configuration::TYPES_DE_CHAMP_MASQUES` |
| Retire de l'éditeur d'autres types ou catégories de champ, **même si `DS_OFFLINE_ENABLED` n'est pas à `true`** : il suffit que la gem soit installée. Même flag Flipper pour les rendre à une démarche. | `DS_OFFLINE_TYPES_DE_CHAMP_RETIRES` | `france_connect,rna,rnf,annuaire_education,epci` |
| Ne programme jamais les tâches planifiées qui n'appellent qu'Internet (contrôle API Entreprise toutes les 2 minutes, reprises API Entreprise et cadastre, purges Brevo et Crisp). | `DS_OFFLINE_TACHES_DESACTIVEES` | voir `Configuration::TACHES_DESACTIVEES` |
| Autorise les webhooks vers le réseau interne. DN refuse toute adresse privée ; la gem accepte les plages réglées, mais refuse toujours la boucle locale (127.0.0.0/8, ::1) et les adresses link-local (169.254.0.0/16, fe80::/10). | `DS_OFFLINE_RESEAUX_WEBHOOKS` | plages RFC 1918 et `fc00::/7` |
| Masque le menu « La Suite » des administrateurs et instructeurs, dont le script vient d'Internet. | `DS_OFFLINE_MASQUER_LA_SUITE` | `true` |
| Neutralise le géocodage Geocoder (BAN) : réponse immédiate sans résultat, au lieu d'attendre l'expiration. | `DS_OFFLINE_DESACTIVER_GEOCODAGE` | `true` |

Une liste présente mais vide coupe la fonction correspondante (ex. `DS_OFFLINE_TACHES_DESACTIVEES=""`).

Points d'accroche dans DN (tous par `Module#prepend`, voir `lib/ds_offline/hooks.rb`) : `feature_flag` des classes
`TypesDeChamp::*TypeDeChamp` masquées, `schedulable?` des tâches `Cron::*` listées, `URLValidator.private_ip?`,
`LasuiteGaufreComponent#render?`, et le gabarit
`layouts/_lasuite_gaufre_button` remplacé (`app/view_overrides`).

## Installation

```ruby
# Gemfile de Démarches Numériques
gem 'ds_offline', path: 'vendor/ds_offline'
```

Recopier ensuite `env.hors-ligne.example` dans le `.env` de l'instance et l'adapter : il réunit les réglages de la gem
et ceux de DN utiles hors ligne (relais SMTP interne, mode dégradé des communes, Sentry, Matomo, Crisp et Certigna
coupés, liens d'aide internes). Après un changement de `DS_OFFLINE_TACHES_DESACTIVEES`, relancer
`bin/rails jobs:schedule` : DN retire alors de Redis les tâches qui ne sont plus programmables.

Pour une cible de webhook, DN exige aussi que son domaine figure dans `ALLOWED_API_DOMAINS_FROM_FRONTEND` (ou finisse
par `.gouv.fr`), et refuse les noms sans point (`http://serveur/`) : utiliser un nom complet ou une adresse IP.

## Limites connues

- Un champ déjà présent dans une démarche garde son type : la gem ne retire que la possibilité d'en ajouter.
- Une démarche partagée reçue d'une autre instance (`ds_federation`) garde ses champs, Carte compris.
- Le bouton du menu « La Suite » disparaît, mais l'élément de liste qui le contient dans l'en-tête de DN reste, vide.
- Le fond de carte, la carte des PDF et les démarches « personne morale » (SIRET du demandeur) dépendent toujours
  d'Internet : voir la cartographie du projet.

## Tests

Depuis la racine de DN :

```sh
bundle exec rspec --options vendor/ds_offline/spec/dn.rspec
```

`spec/system/navigateur_spec.rb` se joue dans Chromium (Playwright, comme les tests `js: true` de DN) :
`bun playwright install chromium` une fois.

`spec/jobs/classement_spec.rb` échoue quand une version de DN ajoute une tâche planifiée ou un type de champ : regarder si la
nouveauté appelle Internet, puis la classer dans `Configuration` ou dans le test.
