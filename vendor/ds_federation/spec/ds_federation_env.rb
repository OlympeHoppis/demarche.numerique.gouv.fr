# frozen_string_literal: true

# Tests fonctionnels de la gem dans Démarches Numériques (voir README, « Tests fonctionnels »).
# Chargé avant rails_helper : la configuration de la gem est lue au démarrage de l'application.
# Ce processus est l'instance A ; l'instance B n'existe que par sa clé (requêtes signées simulées).
require "openssl"

ENV["DS_FEDERATION_ENABLED"] = "true"
ENV["DS_FEDERATION_INSTANCE_ID"] = "instance-a.test"
ENV["DS_FEDERATION_API_URL"] = "http://instance-a.test/api/federation"
ENV["DS_FEDERATION_PRIVATE_KEY"] = OpenSSL::PKey::EC.generate("prime256v1").to_pem
