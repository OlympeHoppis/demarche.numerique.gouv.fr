# frozen_string_literal: true

# Bouchon du service, pour le développement seulement (données inventées) :
#   bundle exec puma -C - -p 4010 vendor/ds_auto_remplissage/bouchon/config.ru
require "json"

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

run(lambda do |env|
  status, body = case [env["REQUEST_METHOD"], env["PATH_INFO"]]
  when ["POST", "/token"] then [200, { access_token: "bouchon", token_type: "Bearer", expires_in: 2061 }]
  when ["GET", "/api/public/administres/bloc-donnees"] then [200, BLOCS]
  else [404, { error: "inconnu" }]
  end
  [status, { "content-type" => "application/json" }, [JSON.generate(body)]]
end)
