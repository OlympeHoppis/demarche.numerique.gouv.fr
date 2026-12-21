# Changelog

## 0.1.2 (21/12/2026)

- `env.hors-ligne.example` : les adresses fictives (Weasyprint, SMTP, domaines autorisés) et les réglages de
  services passent en commentaire, pour ne plus écraser des valeurs qui fonctionnent (aperçu d'attestation cassé).

## 0.1.1 (21/12/2026)

- Flags `ds_offline_<type>` déclarés dans Flipper au premier usage : en développement, le mode strict de Flipper
  faisait échouer l'éditeur des démarches (« Could not find feature »).

## 0.1.0 (18/12/2026)

- Types de champ dépendant d'Internet retirés de l'éditeur (dont Carte), réactivables par démarche avec un flag Flipper.
- Tâches planifiées vers Internet jamais programmées.
- Webhooks autorisés vers les plages privées réglées ; boucle locale et link-local toujours refusées.
- Menu « La Suite » masqué, géocodage Geocoder neutralisé.
- Exemple de `.env` hors ligne (`env.hors-ligne.example`).
