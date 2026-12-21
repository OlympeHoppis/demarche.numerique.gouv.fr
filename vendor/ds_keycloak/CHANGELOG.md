# Changelog

## 0.2.0

- Compte DN rattaché à l'identifiant Keycloak (`sub`) : un changement d'adresse dans Keycloak met à jour l'adresse du
  compte DN à la connexion suivante, qui garde ses dossiers et son historique. Comptes existants rattachés à leur
  première connexion. Nouvelle adresse déjà prise par un autre compte DN : connexion refusée, sans fusion.
- Nouvelle table `ds_keycloak_identities` : `bin/rails ds_keycloak:install:migrations` puis `bin/rails db:migrate`.

## 0.1.0

- Connexion Keycloak (OpenID Connect) à la place de FranceConnect et de ProConnect : bouton unique, adresses
  FranceConnect et ProConnect renvoyées vers Keycloak, retour sur la démarche, déconnexion Keycloak.
- Mode exclusif (`KEYCLOAK_EXCLUSIVE=true`) : plus de mot de passe, d'inscription ni de réinitialisation dans DN.
- Double facteur attesté par Keycloak : instructeur dispensé du lien de confirmation par e-mail.
