# frozen_string_literal: true

# Bouchon du service, pour le développement seulement (données inventées) :
#   bundle exec puma -C - -p 4010 vendor/ds_auto_remplissage/bouchon/config.ru
# Annuaire : POST /annuaire. Un courriel qui commence par « inconnu » n'y figure pas ; les autres donnent jean.dupont.
require "json"
require "cgi"

BLOCS = [
  {
    blockId: "1", displayName: "État civil",
    dataList: [
      { name: "prenom", label: "Prénom", type: "TEXT", values: [{ source: "RH", order: 1 }] },
      { name: "nom", label: "Nom de naissance", type: "TEXT", values: [{ source: "RH", order: 1 }] },
      { name: "naissance", label: "Date de naissance", type: "DATE", values: [{ source: "RH", order: 1 }] },
    ],
  },
  {
    blockId: "2", displayName: "Coordonnées",
    dataList: [
      { name: "adresse", label: "Adresse postale", type: "TEXT", values: [{ source: "RH", order: 1 }] },
      { name: "telephone", label: "Téléphone", type: "TEXT", values: [{ source: "RH", order: 1 }] },
    ],
  },
].freeze

ANNUAIRE_DATA = '<?xml version="1.0" encoding="UTF-8"?><data><userdata><sn>Dupont</sn><uid><![CDATA[jean.dupont]]></uid></userdata></data>'
ANNUAIRE = <<~XML
  <?xml version="1.0" encoding="UTF-8"?>
  <SOAP-ENV:Envelope xmlns:SOAP-ENV="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ns1="urn:bouchon"><SOAP-ENV:Body>
    <ns1:searchUsersResponse><response>
      <demandeRecue>true</demandeRecue><demandeRealisee>true</demandeRealisee><codeErreur>0</codeErreur>
      <xml>#{CGI.escapeHTML(ANNUAIRE_DATA)}</xml>
    </response></ns1:searchUsersResponse>
  </SOAP-ENV:Body></SOAP-ENV:Envelope>
XML

run(lambda do |env|
  if env["REQUEST_METHOD"] == "POST" && env["PATH_INFO"] == "/annuaire"
    next [404, {}, []] if env["rack.input"].read.include?("<mail>inconnu")

    next [200, { "content-type" => "text/xml" }, [ANNUAIRE]]
  end

  status, body = case [env["REQUEST_METHOD"], env["PATH_INFO"]]
  when ["POST", "/token"] then [200, { access_token: "bouchon", token_type: "Bearer", expires_in: 2061 }]
  when ["GET", "/api/public/administres/bloc-donnees"] then [200, BLOCS]
  else [404, { error: "inconnu" }]
  end
  [status, { "content-type" => "application/json" }, [JSON.generate(body)]]
end)
