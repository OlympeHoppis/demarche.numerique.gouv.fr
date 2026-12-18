# Changelog

## 0.1.0

- Connexion Keycloak (OpenID Connect) à la place de FranceConnect et de ProConnect : bouton unique, adresses
  FranceConnect et ProConnect renvoyées vers Keycloak, retour sur la démarche, déconnexion Keycloak.
- Mode exclusif (`KEYCLOAK_EXCLUSIVE=true`) : plus de mot de passe, d'inscription ni de réinitialisation dans DN.
- Double facteur attesté par Keycloak : instructeur dispensé du lien de confirmation par e-mail.
