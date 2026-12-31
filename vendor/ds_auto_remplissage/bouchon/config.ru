# frozen_string_literal: true

# Bouchon du service, pour le développement seulement (données inventées) :
#   bundle exec puma -C - -p 4010 vendor/ds_auto_remplissage/bouchon/config.ru
# Annuaire : POST /annuaire. Le début du courriel choisit le cas :
#   inconnu… : absent de l'annuaire        sanscompte… : pas de compte dans le service
#   cgu… : conditions non acceptées        panne… : erreur 500 du service        lent… : réponse après 5 secondes
#   tout autre courriel : jean.dupont, dont les données sont remplies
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

VALEURS = { "prenom" => "Jean", "nom" => "Dupont", "naissance" => "1980-05-12", "adresse" => "1 rue de la Paix, 35000 Rennes", "telephone" => "0600000000" }.freeze
CAS = %w[sanscompte cgu panne lent].freeze

annuaire_data = -> (uid) { %(<?xml version="1.0" encoding="UTF-8"?><data><userdata><sn>Dupont</sn><uid><![CDATA[#{uid}]]></uid></userdata></data>) }
annuaire = -> (uid) { <<~XML }
  <?xml version="1.0" encoding="UTF-8"?>
  <SOAP-ENV:Envelope xmlns:SOAP-ENV="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ns1="urn:bouchon"><SOAP-ENV:Body>
    <ns1:searchUsersResponse><response>
      <demandeRecue>true</demandeRecue><demandeRealisee>true</demandeRealisee><codeErreur>0</codeErreur>
      <xml>#{CGI.escapeHTML(annuaire_data.call(uid))}</xml>
    </response></ns1:searchUsersResponse>
  </SOAP-ENV:Body></SOAP-ENV:Envelope>
XML

run(lambda do |env|
  if env["REQUEST_METHOD"] == "POST" && env["PATH_INFO"] == "/annuaire"
    mail = env["rack.input"].read[/<mail>([^<]*)/, 1].to_s
    next [404, {}, []] if mail.start_with?("inconnu")

    uid = CAS.find { |cas| mail.start_with?(cas) } || "jean.dupont"
    next [200, { "content-type" => "text/xml" }, [annuaire.call(uid)]]
  end

  status, body = case [env["REQUEST_METHOD"], *env["PATH_INFO"].delete_prefix("/api/public/administres").split("/").drop(1)]
  in ["POST", "token"] then [200, { access_token: "bouchon", token_type: "Bearer", expires_in: 2061 }]
  in ["GET", "bloc-donnees"] then [200, BLOCS]
  in ["GET", "sanscompte", *] then [404, { error: "inconnu" }]
  in ["GET", "panne", *] then [500, { error: "panne" }]
  in ["GET", uid]
    sleep 5 if uid == "lent"
    [200, { id: 1, uid:, activated: true, touaStatus: uid == "cgu" ? "PENDING" : "ACCEPTED" }]
  in ["GET", _uid, "bloc-donnees", id] if (bloc = BLOCS.find { |b| b[:blockId] == id })
    data = bloc[:dataList].map { |d| d.merge(values: d[:values].map { |v| v.merge(value: VALEURS[d[:name]], error: false) }) }
    [200, bloc.merge(dataList: data)]
  else [404, { error: "inconnu" }]
  end
  [status, { "content-type" => "application/json" }, [JSON.generate(body)]]
end)
