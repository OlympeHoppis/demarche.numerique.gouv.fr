# frozen_string_literal: true

require "nokogiri"

module DsAutoRemplissage
  # Annuaire SOAP de l'administration : donne l'UID d'un agent à partir de son courriel (opération searchUsers).
  # Les messages d'erreur ne contiennent ni le courriel, ni l'UID, ni la réponse.
  module Annuaire
    SOAP_NAMESPACE = "http://schemas.xmlsoap.org/soap/envelope/"
    DECLARATION = /<\?xml\s.*?\?>/mn
    SUCCESS = { "demandeRecue" => "true", "demandeRealisee" => "true", "codeErreur" => "0" }.freeze

    module_function

    def enabled?
      DsAutoRemplissage.config.annuaire_url.present?
    end

    # nil si l'annuaire ne connaît pas ce courriel ; Failure s'il est indisponible ou répond autre chose que prévu.
    def uid(mail)
      return if mail.blank?

      config = DsAutoRemplissage.config
      uri = URI.parse(config.annuaire_url)
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "text/xml; charset=utf-8"
      request.body = envelope(mail)
      status, body = Http.call(uri, request, timeout: config.annuaire_timeout, ca_file: config.annuaire_ca_file)
      # Courriel inconnu.
      return if status == 404
      raise Failure.new("annuaire : HTTP #{status}", status:) unless status == 200

      extract_uid(body)
    rescue URI::InvalidURIError
      raise Failure, "AUTO_REMPLISSAGE_ANNUAIRE_URL illisible"
    end

    def envelope(mail)
      config = DsAutoRemplissage.config
      Nokogiri::XML::Builder.new(encoding: "UTF-8") do |xml|
        xml.Envelope(xmlns: SOAP_NAMESPACE) do
          xml.Body do
            xml.searchUsers(xmlns: config.annuaire_namespace) do
              xml.mail mail
              xml.login config.annuaire_login
              xml.password config.annuaire_password
            end
          end
        end
      end.to_xml
    end

    # De la fiche trouvée, seul l'UID est lu : les autres balises sont ignorées.
    def extract_uid(body)
      response = parse(body).at_xpath("//*[local-name()='response']")
      raise Failure, "annuaire : réponse sans balise response" if response.nil?

      unless SUCCESS.all? { |tag, expected| response.at_xpath("./#{tag}")&.text.to_s.strip == expected }
        code = response.at_xpath("./codeErreur")&.text.to_s.strip.first(20)
        raise Failure, "annuaire : recherche en erreur, codeErreur #{code.presence || "absent"}"
      end

      uids = people(response).map { |person| person.at_xpath("./*[local-name()='uid']")&.text.to_s.strip }
      # Jamais de choix entre deux personnes : ce serait risquer de donner les données d'une autre.
      raise Failure, "annuaire : plusieurs personnes pour un même courriel" if uids.many?

      uids.first.presence
    end

    # La balise xml contient un second document, normalement échappé, parfois écrit tel quel.
    def people(response)
      content = response.at_xpath("./xml")
      return [] if content.nil?

      data = content.at_xpath("./*[local-name()='data']")
      data ||= parse(content.text, decoded: true).root if content.text.present?
      data ? data.xpath("./*[local-name()='userdata']").to_a : []
    end

    # Une déclaration <?xml … ?> n'est permise qu'en tête : celle du second document rendrait la réponse illisible.
    # decoded : texte déjà converti en UTF-8 par la première lecture, l'encodage annoncé ne vaut plus.
    def parse(xml, decoded: false)
      source = xml.b.strip
      head = decoded ? "" : source[/\A#{DECLARATION}/n].to_s
      Nokogiri::XML(head + source.gsub(DECLARATION, ""), nil, ("UTF-8" if decoded)) { |options| options.strict.nonet }
    rescue Nokogiri::XML::SyntaxError
      raise Failure, "annuaire : réponse XML illisible"
    end
  end
end
