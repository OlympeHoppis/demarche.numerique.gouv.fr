# frozen_string_literal: true

module DsKeycloak
  # Jeton d'identité gardé côté serveur (cache de Rails, Redis en production) jusqu'à la déconnexion, où Keycloak
  # le demande pour fermer sa session sans confirmation. Le navigateur n'en garde qu'une référence : un cookie est
  # limité à 4 Ko, qu'un jeton dépasse dès que la personne appartient à de nombreux groupes.
  # Jeton absent du cache (vidé, expiré) : la déconnexion passe quand même par Keycloak, qui demande de confirmer.
  module IdTokenStore
    TTL = 2.weeks

    module_function

    # Renvoie la référence à garder dans le cookie.
    def write(id_token)
      reference = SecureRandom.urlsafe_base64(32)
      Rails.cache.write(key(reference), id_token, expires_in: TTL)
      reference
    end

    # Lu une seule fois, à la déconnexion.
    def take(reference)
      return if reference.blank?

      Rails.cache.read(key(reference)).tap { Rails.cache.delete(key(reference)) }
    end

    # Référence hachée : la lecture du cache ne donne pas de quoi reconstituer un cookie.
    def key(reference) = "ds_keycloak:id_token:#{Digest::SHA256.hexdigest(reference.to_s)}"
  end
end
