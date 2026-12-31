# frozen_string_literal: true

# Tests fonctionnels de la gem dans Démarches Numériques (voir README, « Tests »).
# Chargé avant rails_helper : la configuration de la gem est lue au démarrage de l'application.
ENV["AUTO_REMPLISSAGE_ENABLED"] = "true"
ENV["AUTO_REMPLISSAGE_SERVICE_NAME"] = "serviceAdministratif"
ENV["AUTO_REMPLISSAGE_API_URL"] = "https://api.exemple.test"
ENV["AUTO_REMPLISSAGE_ANNUAIRE_URL"] = "https://annuaire.exemple.test/soap"
# Secrets et réglages du .env du poste : ils changeraient les appels attendus par les tests.
%w[WSO2_TOKEN_URL WSO2_BASIC_TOKEN API_KEY API_TIMEOUT ANNUAIRE_TIMEOUT ANNUAIRE_CA_FILE KEYCLOAK_REQUIRED IHM_URL].each { |name| ENV["AUTO_REMPLISSAGE_#{name}"] = "" }

# Les autres gems locales sont coupées, même si le .env du poste les active : ds_federation demande des tables
# absentes de la base de test de DN. Une valeur donnée sur la ligne de commande reste prioritaire.
ENV["DS_FEDERATION_ENABLED"] ||= "false"
ENV["DS_OFFLINE_ENABLED"] ||= "false"
ENV["KEYCLOAK_ISSUER"] ||= ""
