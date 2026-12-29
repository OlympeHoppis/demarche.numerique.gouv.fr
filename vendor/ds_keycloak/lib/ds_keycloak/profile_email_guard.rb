# frozen_string_literal: true

module DsKeycloak
  # Adresse e-mail du compte gérée par le fournisseur de connexion (Keycloak) : le changement d'adresse
  # depuis le profil de Démarches Numériques est refusé (PATCH /update_email), ainsi que l'acceptation d'une
  # fusion de comptes demandée par ce biais (POST /accept_merge). Le formulaire reste affiché, son envoi est refusé.
  #
  # Réglage : KEYCLOAK_PROFILE_EMAIL_CHANGE = blocked (défaut) ou allowed.
  class ProfileEmailGuard
    PATHS = %w[/update_email /accept_merge].freeze
    WRITE_METHODS = %w[POST PATCH PUT].freeze

    def initialize(app)
      @app = app
    end

    def call(env)
      request = ActionDispatch::Request.new(env)
      return @app.call(env) unless WRITE_METHODS.include?(request.request_method) && PATHS.include?(request.path.chomp("/"))

      Rails.logger.info("[ds_keycloak] changement d'adresse depuis le profil refusé (#{request.path})")
      refuse(request)
    end

    private

    # Le refus est rendu avant les contrôleurs de DN : la langue est lue comme ils le font
    # (choix gardé en cookie, langue du compte, puis langue du navigateur).
    def locale_of(request)
      accepted = Rack::Utils.q_values(request.accept_language.to_s.scrub).sort_by.with_index { |(_, quality), index| [-quality, index] }
        .map { |language, _| language.to_s.partition("-").first.downcase }
      [request.cookies["locale"], request.get_header("warden")&.user(:user)&.locale, *accepted]
        .filter_map { |value| I18n.available_locales.find { it.to_s == value.to_s } }.first || I18n.default_locale
    end

    def refuse(request)
      message = I18n.t("ds_keycloak.profile_email_locked", locale: locale_of(request))
      if request.format.json? || request.xhr?
        return [403, { "content-type" => "application/json" }, [JSON.generate(error: "profile_email_locked", detail: message)]]
      end

      request.flash[:alert] = message
      request.commit_flash
      [303, { "location" => "/profil", "content-type" => "text/html" }, []]
    rescue StandardError
      [403, { "content-type" => "text/plain; charset=utf-8" }, [message]]
    end
  end
end
