# frozen_string_literal: true

module DsKeycloak
  # Rend le bouton Keycloak une seule fois par page : les pages de DN qui affichaient
  # FranceConnect et ProConnect côte à côte n'en montrent plus qu'un.
  module LoginButton
    RENDERED_KEY = "ds_keycloak.login_button_rendered"

    def self.render(view, url:, heading_level: :h2)
      env = view.request.env
      return "".html_safe if env[RENDERED_KEY]

      env[RENDERED_KEY] = true
      heading = I18n.t("ds_keycloak.button.title", provider: DsKeycloak.config.provider_name, default: "")
      view.render(partial: "ds_keycloak/login_button", locals: { url:, heading:, heading_level: })
    end
  end
end
