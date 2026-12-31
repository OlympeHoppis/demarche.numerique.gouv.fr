# Changelog

## 0.2.1

- L'éditeur des démarches s'affiche de nouveau en développement : le mode strict de Flipper refusait aussi d'ajouter un
  flag `ds_offline_<type>` inconnu (« Could not find feature »), ce que la correction 0.1.1 ne couvrait pas.

## 0.2.0

- **Types de champ retirés même sur une instance reliée à Internet** : règle reprise de `ds_federation`. Réglage
  `DS_OFFLINE_TYPES_DE_CHAMP_RETIRES`, par défaut `france_connect,rna,rnf,annuaire_education,epci` ; l'ancien nom
  `DS_FEDERATION_HIDDEN_TYPE_CHAMPS` est encore lu. Hors ligne, ces types s'ajoutent à ceux qui appellent Internet.
- Le flag Flipper `ds_offline_<type>` rend aussi ces types à une démarche.
- Des tests échouent quand une version de DN ajoute une tâche planifiée ou un type de champ qui n'est pas classé, ou retire un
  point d'accroche.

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
