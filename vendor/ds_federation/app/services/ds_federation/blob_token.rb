# frozen_string_literal: true

module DsFederation
  # Jeton de téléchargement d'une pièce jointe, propre à la gem.
  # Démarches Numériques redéfinit Blob#signed_id (finalité et durée imposées) :
  # on ne s'appuie donc pas dessus pour les jetons émis.
  # Le jeton seul ne suffit pas : BlobsController vérifie aussi que le fichier appartient
  # à une démarche partagée avec l'instance qui le demande.
  module BlobToken
    # Assez long pour qu'un événement resté en attente (instance partenaire arrêtée) reste applicable.
    EXPIRES_IN = 30.days

    module_function

    def generate(blob)
      verifier.generate(blob.id, expires_in: EXPIRES_IN, purpose: :ds_federation_blob)
    end

    def find(token)
      id = blob_id(token)
      id && ActiveStorage::Blob.find_by(id: id)
    end

    # nil si le jeton est inconnu ou expiré.
    def blob_id(token)
      verifier.verified(token.to_s, purpose: :ds_federation_blob)
    rescue ActiveSupport::MessageVerifier::InvalidSignature
      nil
    end

    def verifier
      Rails.application.message_verifier("ds_federation_blob")
    end
  end
end
