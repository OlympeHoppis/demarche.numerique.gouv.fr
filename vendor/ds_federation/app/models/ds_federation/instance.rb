# frozen_string_literal: true

module DsFederation
  # Instance partenaire appairée.
  # L'appairage est manuel et doit être fait des deux côtés par un super-admin
  # (tâches rake ds_federation:instances:add puis :approve).
  class Instance < ApplicationRecord
    STATUSES = %w[pending active revoked].freeze

    has_many :shared_procedures, foreign_key: :partner_instance_id, inverse_of: :partner_instance, dependent: :restrict_with_error

    validates :identifier, presence: true, uniqueness: true
    validates :api_url, presence: true, format: { with: %r{\Ahttps?://} }
    validates :status, inclusion: { in: STATUSES }
    validate :jwks_has_keys

    scope :active, -> { where(status: "active") }

    def self.register!(api_url)
      check_scheme!(api_url)
      identity = Client.fetch_identity(api_url)
      if identity["protocol_version"].to_s.split(".").first != PROTOCOL_VERSION.split(".").first
        raise Error, "Version de protocole incompatible : #{identity['protocol_version']}"
      end
      if identity["instance_id"] == DsFederation.config.instance_id
        raise Error, "Impossible d'appairer une instance avec elle-même"
      end

      announced_url = identity.fetch("api_url", api_url)
      check_scheme!(announced_url)

      instance = find_or_initialize_by(identifier: identity.fetch("instance_id"))
      instance.update!(api_url: announced_url, public_jwks: identity.fetch("jwks"))
      instance
    end

    # Les images transportent des données personnelles : https obligatoire en production.
    def self.check_scheme!(url)
      return if url.to_s.start_with?("https://") || DsFederation.config.http_allowed?

      raise Error, "#{url} : https obligatoire en production (DS_FEDERATION_ALLOW_HTTP=true pour passer outre)"
    end

    def https?
      api_url.to_s.start_with?("https://")
    end

    def approve!
      update!(status: "active", approved_at: Time.current)
    end

    def revoke!
      update!(status: "revoked")
    end

    def active?
      status == "active"
    end

    def client
      Client.new(self)
    end

    private

    def jwks_has_keys
      keys = public_jwks.is_a?(Hash) ? (public_jwks["keys"] || public_jwks[:keys]) : nil
      errors.add(:public_jwks, "ne contient aucune clé") if keys.blank?
    end
  end
end
