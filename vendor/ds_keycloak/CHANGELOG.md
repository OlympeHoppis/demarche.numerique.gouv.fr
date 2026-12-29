# Changelog

## 0.4.0

Aucune migration.

- **Changement d'adresse depuis le profil DN refusé** : règle reprise de `ds_federation`. Réglage
  `KEYCLOAK_PROFILE_EMAIL_CHANGE` (`blocked` par défaut, `allowed` pour permettre) ; l'ancien nom
  `DS_FEDERATION_PROFILE_EMAIL_CHANGE` est encore lu. Le message suit la langue choisie dans DN.
- Un test échoue si une version de DN retire un point d'accroche, un gabarit remplacé ou une adresse détournée.

## 0.3.0

**Une migration** : `bin/rails ds_keycloak:install:migrations` puis `bin/rails db:migrate` (table `ds_keycloak_sessions`).

- Session fermée dans Keycloak : la session DN qu'elle avait ouverte est fermée aussi (back-channel logout). Adresse
  `/keycloak/backchannel_logout` à déclarer dans le client Keycloak, voir README.
- PKCE (S256) à chaque connexion. Une connexion commencée avant la mise à jour est à recommencer.
- Mode exclusif : le lien d'activation d'un compte, l'invitation d'un expert et le lien de confirmation d'une adresse
  n'ouvrent plus de session par mot de passe ou par lien ; les deux premiers mènent à Keycloak.

## 0.2.2

- Corrigé : une personne membre de nombreux groupes Keycloak ne pouvait pas se connecter. Son jeton d'identité, gardé
  dans un cookie pour la déconnexion, dépassait les 4 Ko permis. Il est désormais gardé dans le cache de Rails (Redis
  en production, `REDIS_CACHE_URL`) et le cookie n'en porte qu'une référence. Aucune migration, aucun réglage.
- Si le jeton n'est plus dans le cache (vidé, ou session ouverte avant cette version), la déconnexion passe toujours par
  Keycloak, qui demande alors de la confirmer.

## 0.2.1

- Corrigé : après un passage déconnecté sur une page de DN, l'alerte « Vous devez vous connecter ou vous enregistrer
  pour continuer » s'affichait une fois reconnecté par Keycloak (message de la page de connexion de DN, sautée pour
  aller chez Keycloak).

## 0.2.0

- Compte DN rattaché à l'identifiant Keycloak (`sub`) : un changement d'adresse dans Keycloak met à jour l'adresse du
  compte DN à la connexion suivante, qui garde ses dossiers et son historique. Comptes existants rattachés à leur
  première connexion. Nouvelle adresse déjà prise par un autre compte DN : connexion refusée, sans fusion.
- Étape d'identité du dossier préremplie avec le prénom et le nom Keycloak (`given_name`, `family_name`), modifiables :
  ceux de l'usager, ou ceux du mandataire sur un dossier pour un tiers.
- Nouvelle table `ds_keycloak_identities` : `bin/rails ds_keycloak:install:migrations` puis `bin/rails db:migrate`.

## 0.1.0

- Connexion Keycloak (OpenID Connect) à la place de FranceConnect et de ProConnect : bouton unique, adresses
  FranceConnect et ProConnect renvoyées vers Keycloak, retour sur la démarche, déconnexion Keycloak.
- Mode exclusif (`KEYCLOAK_EXCLUSIVE=true`) : plus de mot de passe, d'inscription ni de réinitialisation dans DN.
- Double facteur attesté par Keycloak : instructeur dispensé du lien de confirmation par e-mail.
