# frozen_string_literal: true

module DsFederation
  # Adresse e-mail du compte gérée par le fournisseur de connexion (Keycloak) : le changement d'adresse
  # depuis le profil de Démarches Numériques est refusé (PATCH /update_email), ainsi que l'acceptation d'une
  # fusion de comptes demandée par ce biais (POST /accept_merge). Le formulaire reste affiché, son envoi est refusé.
  #
  # Réglage : DS_FEDERATION_PROFILE_EMAIL_CHANGE = blocked (défaut) ou allowed.
  # Actif même si la fédération est désactivée.
  class ProfileEmailGuard
    PATHS = %w[/update_email /accept_merge].freeze
    WRITE_METHODS = %w[POST PATCH PUT].freeze
    MESSAGE = "L'adresse e-mail de votre compte est gérée par votre fournisseur de connexion : " \
              "elle ne peut pas être modifiée ici."

    def initialize(app)
      @app = app
    end

    def call(env)
      request = ActionDispatch::Request.new(env)
      return @app.call(env) unless WRITE_METHODS.include?(request.request_method) && PATHS.include?(request.path.chomp("/"))

      Rails.logger.info("[ds_federation] changement d'adresse depuis le profil refusé (#{request.path})")
      refuse(request)
    end

    private

    def refuse(request)
      message = I18n.t("ds_federation.profile_email_locked", default: MESSAGE)
      if request.format.json? || request.xhr?
        return [403, { "content-type" => "application/json" }, [JSON.generate(error: "profile_email_locked", detail: message)]]
      end

      request.flash[:alert] = message
      request.commit_flash
      [303, { "location" => "/profil", "content-type" => "text/html" }, []]
    rescue StandardError
      [403, { "content-type" => "text/plain; charset=utf-8" }, [MESSAGE]]
    end
  end
end
