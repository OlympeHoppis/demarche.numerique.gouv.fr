# frozen_string_literal: true

# Tire de docs/openapi.yaml (description commune) une description par rôle, versionnée par la version du protocole
# (info.version, égale à DsFederation::PROTOCOL_VERSION) :
#   docs/openapi-instance-a-<version>.yaml : API exposée par l'instance A, d'origine de la démarche, appelée par B ;
#   docs/openapi-instance-b-<version>.yaml : API exposée par l'instance B, réplique, appelée par A.
# Les fichiers des versions précédentes sont gardés tels quels, à côté.
# Lancer depuis la gem : `rake openapi:instances` (ou `ruby docs/openapi_instances.rb`).
require "yaml"
require_relative "../lib/ds_federation/version"

module OpenapiInstances
  DOCS = __dir__

  PROCEDURE_IMAGE_EVENTS = %w[procedure.published procedure.revision_published procedure.updated].freeze

  ROLES = {
    "a" => {
      title: "instance A (origine)",
      label: "A",
      port: 3000,
      host: "https://instance-a.example.gouv.fr",
      gateway: "https://passerelle-a.example.gouv.fr",
      caller: "B",
      intro: <<~MD,
        ## Rôle de cette instance
        **Instance A, d'origine de la démarche partagée.** L'administrateur y crée et modifie la démarche ; elle
        l'emporte en cas de modification simultanée d'un dossier. Cette API n'est appelée que par l'instance B (réplique).

        - B n'appelle pas `POST /shared_procedures` : c'est A qui crée la réplique sur B.
        - B ne livre jamais d'image de démarche (`procedure.published|revision_published|updated`) : la démarche
          n'est pas modifiable depuis B.
        - Une image de dossier venue de B, faite sur un état que A a déjà dépassé (`base_state_id` différent de
          l'état courant), est acceptée puis écartée : A n'en garde que les nouveaux messages et avis.

        Une même instance peut être A pour une démarche et B pour une autre : la description commune
        (`openapi.yaml`) couvre les deux rôles.
      MD
    },
    "b" => {
      title: "instance B (réplique)",
      label: "B",
      port: 3001,
      host: "https://instance-b.example.gouv.fr",
      gateway: "https://passerelle-b.example.gouv.fr",
      caller: "A",
      intro: <<~MD,
        ## Rôle de cette instance
        **Instance B, réplique de la démarche partagée.** La démarche y est créée et mise à jour par l'instance A
        (administration en lecture seule sur B). Cette API n'est appelée que par l'instance A (origine).

        - `POST /shared_procedures` crée ici la réplique quand l'administrateur de A partage la démarche.
        - B reçoit de A les images de démarche (`procedure.*`) et de dossier (`dossier.*`).
        - B n'émet que des changements d'état de la démarche (clôture, dépublication, réouverture) et des images
          de dossier ; en cas de modification simultanée d'un dossier, l'image de A l'emporte.

        Une même instance peut être A pour une démarche et B pour une autre : la description commune
        (`openapi.yaml`) couvre les deux rôles.
      MD
    },
  }.freeze

  module_function

  def build(role)
    conf = ROLES.fetch(role)
    spec = YAML.safe_load_file(File.join(DOCS, "openapi.yaml"))
    paths = spec["paths"]
    schemas = spec["components"]["schemas"]
    all_types = schemas["Event"]["properties"]["type"]["enum"]
    replica_types = all_types - PROCEDURE_IMAGE_EVENTS

    spec["info"]["title"] = "API de fédération ds_federation — #{conf[:title]}"
    spec["info"]["x-gem-version"] = DsFederation::VERSION
    spec["info"]["description"] = spec["info"]["description"].sub(
      "Elle n'est appelée que par l'instance partenaire.",
      "Elle n'est appelée que par l'instance partenaire.\n\n#{conf[:intro].chomp}"
    )

    local = "http://127.0.0.1:#{conf[:port]}"
    spec["servers"] = servers(local, conf, "/api/federation", "/federation/1.0")
    paths["/api/files/{token}"]["servers"] = servers(local, conf, "", "/files/1.0")
    wso2 = spec["components"]["securitySchemes"]["wso2"]
    if wso2
      wso2["flows"]["clientCredentials"]["tokenUrl"] = "#{conf[:gateway]}/token"
      wso2["description"] = "Jeton de la passerelle WSO2 de l'instance #{role.upcase} (adresse et basic propres à #{role.upcase}), " \
                            "demandé par l'instance #{conf[:caller]} avec le basic que #{role.upcase} lui a remis."
    end

    if role == "a"
      paths.delete("/shared_procedures")
      schemas["ReceivedEvent"] = event_schema(schemas["Event"], replica_types, "Événement émis par B et livré à A")
      schemas["EmittedEvent"] = event_schema(schemas["Event"], all_types, "Événement émis par A, rendu au rattrapage")
    else
      paths["/shared_procedures"]["post"]["description"] =
        "Appelée par l'instance A quand son administrateur partage une démarche (page « Partage »).\n" \
        "Idempotente : un second appel avec le même `shared_id` par la même instance renvoie 200.\n"
      schemas["ReceivedEvent"] = event_schema(schemas["Event"], all_types, "Événement émis par A et livré à B")
      schemas["EmittedEvent"] = event_schema(schemas["Event"], replica_types, "Événement émis par B, rendu au rattrapage")
    end
    schemas.delete("Event")

    events = paths["/shared_procedures/{shared_id}/events"]
    events["post"]["summary"] = "Livre un lot d'événements émis par l'instance #{conf[:caller]}"
    events["post"]["requestBody"]["content"]["application/json"]["schema"]["properties"]["events"]["items"] =
      { "$ref" => "#/components/schemas/ReceivedEvent" }
    events["get"]["summary"] = "Rattrapage des événements émis par cette instance (#{role.upcase})"
    events["get"]["responses"]["200"]["content"]["application/json"]["schema"]["properties"]["events"]["items"] =
      { "$ref" => "#/components/schemas/EmittedEvent" }

    paths["/shared_procedures/{shared_id}"]["get"]["description"] =
      "Appelée par la page « Partage » de l'instance #{conf[:caller]} quand elle ne connaît pas encore le numéro\n" \
      "de la démarche sur cette instance (partages faits avant la 1.2).\n" \
      "Seule l'instance partenaire de ce partage obtient une réponse.\n"

    spec
  end

  # Passerelle de l'instance (exemple : le chemin dépend de la publication de l'API dans WSO2), puis accès direct.
  def servers(local, conf, suffix, gateway_path)
    [
      {
        "url" => "{passerelle}#{gateway_path}", "description" => "Passerelle WSO2 de l'instance #{conf[:label]}",
        "variables" => { "passerelle" => { "default" => conf[:gateway] } },
      },
      { "url" => "#{local}#{suffix}", "description" => "Instance #{conf[:label]} locale, sans passerelle" },
      {
        "url" => "{base}#{suffix}", "description" => "Instance #{conf[:label]}, accès direct",
        "variables" => { "base" => { "default" => conf[:host] } },
      },
    ]
  end

  def event_schema(base, types, title)
    schema = Marshal.load(Marshal.dump(base))
    schema["title"] = title
    type = schema["properties"]["type"]
    type["enum"] = types
    lines = type["description"].lines.filter do |line|
      PROCEDURE_IMAGE_EVENTS.any? { line.include?(_1) } ? types.include?(PROCEDURE_IMAGE_EVENTS.first) : true
    end
    type["description"] = lines.join
    unless types.include?(PROCEDURE_IMAGE_EVENTS.first)
      schema["properties"]["payload"]["oneOf"].reject! { _1["title"] == "Image de démarche" }
    end
    schema
  end

  def write_all
    version = YAML.safe_load_file(File.join(DOCS, "openapi.yaml")).dig("info", "version")
    if version != DsFederation::PROTOCOL_VERSION
      abort "docs/openapi.yaml est en version #{version}, le protocole en #{DsFederation::PROTOCOL_VERSION} : mettre info.version à jour"
    end

    ROLES.each_key do |role|
      path = File.join(DOCS, "openapi-instance-#{role}-#{version}.yaml")
      header = "# Généré par docs/openapi_instances.rb à partir de docs/openapi.yaml : ne pas modifier à la main.\n"
      File.write(path, header + YAML.dump(build(role), line_width: -1))
      puts path
    end
  end
end

OpenapiInstances.write_all if $PROGRAM_NAME == __FILE__
