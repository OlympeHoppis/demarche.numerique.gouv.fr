# Changelog

## 0.5.0 (31/12/2026)

- Tuile « Auto-remplissage » dans « Autres paramètres » : état de la démarche et demande d'activation, envoyée à
  `CONTACT_EMAIL` avec le courriel du DPO et le document qui autorise le traitement.
- **Migration** : table `ds_auto_remplissage_activation_requests`, trace des demandes et de leur activation. À la mise à
  jour, lancer `bin/rails ds_auto_remplissage:install:migrations` puis `bin/rails db:migrate`.

## 0.4.1 (31/12/2026)

- Les types de champ de DN bâtis sur Texte court (courriel, téléphone, explication…) n'ont plus les options de
  l'auto-remplissage. Un champ auto-rempli changé en l'un d'eux retrouve un titre modifiable et perd le réglage à la publication.
- Test des points d'accroche dans DN.

## 0.4.0 (27/12/2026)

- Page « pas de compte » : création du compte, « Continuer » ou « Continuer sans auto-remplissage ».
- Indication de l'instructeur au nom du service, pour les seuls champs remplis par la gem.
- Adresse de création du compte réglable (`AUTO_REMPLISSAGE_IHM_URL`).

## 0.3.0 (27/12/2026)

- Remplissage des champs vides à la première ouverture du brouillon, avec le message et la restitution de DN.
- Client de l'annuaire SOAP (`searchUsers`), vérification du compte, lecture des blocs en parallèle, en 3 secondes au plus.
- Information en tête du formulaire quand les données n'ont pas pu être reprises.
- Connexion Keycloak avec courriel vérifié obligatoire (`AUTO_REMPLISSAGE_KEYCLOAK_REQUIRED`).
- Bouchon de l'annuaire et des données de l'usager, avec les cas d'échec.

## 0.2.0 (27/12/2026)

- Éditeur : interrupteur « Auto-remplissage » sur les champs Texte court et Texte long du formulaire usager, choix de
  la donnée, titre repris de la donnée et verrouillé, désactivation.
- Avertissement quand la liste est indisponible (« Réessayer ») ou quand la donnée choisie a disparu.
- Modifications de l'auto-remplissage annoncées avant la publication.
- Appel de `GET /api/public/administres/bloc-donnees`, avec jeton WSO2.
- Bouchon du service pour le développement.

## 0.1.0 (21/12/2026)

- Option Flipper `auto_remplissage`, activée démarche par démarche dans l'écran Features du manager.
- Option retirée d'une démarche clonée.
- Bandeau rouge sur la page de gestion quand des champs utilisent l'option sans qu'elle soit active.
