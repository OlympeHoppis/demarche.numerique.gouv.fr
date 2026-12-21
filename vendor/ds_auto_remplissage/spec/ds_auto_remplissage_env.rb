# frozen_string_literal: true

# Tests fonctionnels de la gem dans Démarches Numériques (voir README, « Tests »).
# Chargé avant rails_helper : la configuration de la gem est lue au démarrage de l'application.
ENV["AUTO_REMPLISSAGE_ENABLED"] = "true"
ENV["AUTO_REMPLISSAGE_SERVICE_NAME"] = "serviceAdministratif"
ENV["AUTO_REMPLISSAGE_API_URL"] = "https://api.exemple.test"
