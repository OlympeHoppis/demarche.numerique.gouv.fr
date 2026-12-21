# ds_keycloak

Connexion **Keycloak** (OpenID Connect) à la place de **FranceConnect** et de **ProConnect** dans Démarches Numériques,
sans modifier le code de l'application : la gem s'installe par une ligne du `Gemfile` et se règle par variables d'environnement.

## Ce que fait la gem

- **Boutons** : le bloc FranceConnect et le bouton ProConnect des pages de connexion, d'inscription et « commencer »
  deviennent un seul bouton « Se connecter avec Keycloak ». L'annonce « ProConnect pour les administrateurs » disparaît.
- **Adresses** : `/france_connect`, `/france_connect_plus`, `/pro_connect`, `/pro_connect/login` et `/pro_connect/required`
  mènent à Keycloak. Les pages « commencer » de DN mémorisent la démarche avant d'y renvoyer : l'usager revient donc sur
  la démarche une fois connecté.
- **Compte** : le compte DN est rattaché à l'identifiant Keycloak (`sub`), qui ne change jamais. À la première connexion,
  il est trouvé par adresse e-mail (comme ProConnect) ou créé confirmé, puis rattaché.
  Une adresse non vérifiée dans Keycloak (`email_verified` faux) est refusée.
- **Changement d'adresse** : quand l'adresse change dans Keycloak, celle du compte DN est mise à jour à la connexion
  suivante, sans e-mail de confirmation. Dossiers, rôles (instructeur, expert, administrateur) et historique restent sur
  le même compte. Si la nouvelle adresse appartient déjà à un autre compte DN, la connexion est refusée avec un message
  (pas de fusion) : un administrateur règle le doublon. Une adresse changée dans le profil DN est remise à celle de
  Keycloak à la connexion suivante.
- **Identité du dossier** : au démarrage d'un dossier, le prénom et le nom donnés par Keycloak (`given_name`,
  `family_name`, relus à chaque connexion) remplissent les cases restées vides, modifiables par l'usager. Sur un dossier
  pour un tiers, ils vont au mandataire, pas au bénéficiaire. Le préremplissage FranceConnect ou ProConnect de DN passe avant.
- **Instructeurs** : si Keycloak atteste d'un double facteur (valeurs `amr` ou `acr` réglables), l'instructeur est dispensé
  du lien de confirmation par e-mail, comme avec ProConnect. Sinon, le parcours de DN est inchangé.
- **Déconnexion** : après celle de DN, la session Keycloak est fermée aussi (déconnexion initiée par le client).
- **Mode exclusif** (`KEYCLOAK_EXCLUSIVE=true`) : Keycloak devient la seule connexion. La connexion par mot de passe,
  l'inscription et la réinitialisation du mot de passe de DN renvoient vers Keycloak.

Points d'accroche dans DN (tous par la gem) : routes ajoutées avant celles de l'application, gabarit
`shared/_france_connect_login` remplacé (`app/view_overrides`), `Module#prepend` sur `ProConnectLoginComponent`,
`ProConnectAdministrateurAnnouncementComponent`, `Users::SessionsController` et `Dossier` (voir `lib/ds_keycloak/hooks.rb`).

## Installation

```ruby
# Gemfile de Démarches Numériques
gem 'ds_keycloak', path: 'vendor/ds_keycloak'
```

Puis créer la table de la gem (et ses colonnes) (`ds_keycloak_identities`, aucune table de DN modifiée) :

```sh
bin/rails ds_keycloak:install:migrations
bin/rails db:migrate
```

Tant que la table n'existe pas, le rapprochement se fait par adresse e-mail seule (comportement de 0.1.0).

Ne pas renseigner les variables FranceConnect (`FC_PARTICULIER_*`) ni ProConnect (`PRO_CONNECT_*`).

## Réglages

| Variable | Défaut | Rôle |
|---|---|---|
| `KEYCLOAK_ISSUER` | — | URL du royaume, ex. `https://sso.exemple.fr/realms/dn`. **Active la gem.** |
| `KEYCLOAK_CLIENT_ID` | — | Identifiant du client (confidentiel) |
| `KEYCLOAK_CLIENT_SECRET` | — | Secret du client |
| `KEYCLOAK_REDIRECT_URI` | `<hôte>/keycloak/callback` | Adresse de retour, à déclarer dans « Valid redirect URIs » |
| `KEYCLOAK_POST_LOGOUT_REDIRECT_URI` | racine du site | À déclarer dans « Valid post logout redirect URIs » |
| `KEYCLOAK_SCOPES` | `openid email profile` | Portées demandées |
| `KEYCLOAK_EXCLUSIVE` | `false` | `true` : Keycloak seule connexion (plus de mot de passe DN) |
| `KEYCLOAK_PROVIDER_NAME` | `Keycloak` | Nom affiché sur le bouton |
| `KEYCLOAK_REQUIRE_VERIFIED_EMAIL` | `true` | `false` : accepter une adresse non vérifiée dans Keycloak (déconseillé) |
| `KEYCLOAK_MFA_AMR_VALUES` | `mfa,otp,hwk` | Valeurs `amr` qui prouvent un double facteur |
| `KEYCLOAK_MFA_ACR_VALUES` | — | Valeurs `acr` qui prouvent un double facteur |
| `KEYCLOAK_SESSION_LOGIN_METHOD` | `password` | Méthode enregistrée sur la session DN ; `pro_connect` fait passer Keycloak pour ProConnect (démarches réservées à ProConnect) |

Textes : clés `ds_keycloak.*` (`config/locales`), surchargeables dans les traductions de l'application
(`ds_keycloak.button.title` et `ds_keycloak.button.explanation` ajoutent un titre et un texte au-dessus du bouton).

### Client Keycloak

Client OpenID Connect confidentiel, flux standard (authorization code), authentification du client par secret.
L'adresse e-mail doit être dans le jeton ou dans userinfo (portée `email`).

## Limites

- Les démarches qui exigent FranceConnect+ (niveau eIDAS substantiel) restent inaccessibles : Keycloak ne remplace pas
  FranceConnect+.
- Le pré-remplissage de l'identité depuis FranceConnect (champ « FranceConnect », nom et prénom de l'usager) n'a pas d'équivalent.
- En mode exclusif, les parcours d'invitation de DN qui font choisir un mot de passe (activation d'un instructeur, expert
  invité) restent en place ; la personne se connecte ensuite par Keycloak avec la même adresse.

## Tests

Tests dans DN, Keycloak simulé par WebMock (depuis la racine de DN) :

```sh
bundle exec rspec --options vendor/ds_keycloak/spec/dn.rspec
```
