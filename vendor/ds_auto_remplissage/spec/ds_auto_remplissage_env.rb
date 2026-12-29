# frozen_string_literal: true

# Tests fonctionnels de la gem dans Démarches Numériques (voir README, « Tests »).
# Chargé avant rails_helper : la configuration de la gem est lue au démarrage de l'application.
ENV["AUTO_REMPLISSAGE_ENABLED"] = "true"
ENV["AUTO_REMPLISSAGE_SERVICE_NAME"] = "serviceAdministratif"
ENV["AUTO_REMPLISSAGE_API_URL"] = "https://api.exemple.test"

# Les autres gems locales sont coupées, même si le .env du poste les active : ds_federation demande des tables
# absentes de la base de test de DN. Une valeur donnée sur la ligne de commande reste prioritaire.
ENV["DS_FEDERATION_ENABLED"] ||= "false"
ENV["DS_OFFLINE_ENABLED"] ||= "false"
ENV["KEYCLOAK_ISSUER"] ||= ""
