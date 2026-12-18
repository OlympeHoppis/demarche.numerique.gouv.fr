# frozen_string_literal: true

# Tests fonctionnels de la gem dans Démarches Numériques (voir README, « Tests »).
# Chargé avant rails_helper : la configuration de la gem est lue au démarrage de l'application.
ENV["KEYCLOAK_ISSUER"] = "https://sso.test/realms/dn"
ENV["KEYCLOAK_CLIENT_ID"] = "demarches"
ENV["KEYCLOAK_CLIENT_SECRET"] = "secret-keycloak"
ENV["KEYCLOAK_PROVIDER_NAME"] = "Keycloak"
ENV["KEYCLOAK_MFA_ACR_VALUES"] = "gold"
