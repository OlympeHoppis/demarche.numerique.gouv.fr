# frozen_string_literal: true

describe DsAutoRemplissage::Annuaire do
  let(:url) { "https://annuaire.exemple.test/soap" }
  let(:person) { "<userdata><sn>Dupont</sn><uid><![CDATA[jean.dupont]]></uid><mail>x</mail></userdata>" }

  before do
    allow(DsAutoRemplissage.config).to receive_messages(annuaire_url: url, annuaire_namespace: "urn:annuaire", annuaire_login: "dn", annuaire_password: "a&b<c")
  end

  def document(people) = %(<?xml version="1.0" encoding="UTF-8"?>\n<data>#{people}</data>)

  def reply(content, code: "0", realisee: "true")
    stub_request(:post, url).to_return(headers: { "Content-Type" => "text/xml" }, body: <<~XML)
      <?xml version="1.0" encoding="UTF-8"?>
      <SOAP-ENV:Envelope xmlns:SOAP-ENV="http://schemas.xmlsoap.org/soap/envelope/" xmlns:ns1="urn:annuaire"><SOAP-ENV:Body>
        <ns1:searchUsersResponse><response>
          <demandeRecue>true</demandeRecue><demandeRealisee>#{realisee}</demandeRealisee>
          <compteRendu>Succès : Fin de recherche de personnel.</compteRendu><codeErreur>#{code}</codeErreur>
          <xml>#{content}</xml>
        </response></ns1:searchUsersResponse>
      </SOAP-ENV:Body></SOAP-ENV:Envelope>
    XML
  end

  it "envoie le courriel et le compte technique, et lit l'UID du document échappé" do
    request = reply(CGI.escapeHTML(document(person.sub("Dupont", "Élodie"))))

    expect(described_class.uid("jean+dn@exemple.fr")).to eq("jean.dupont")
    expect(request.with do |sent|
      search = Nokogiri::XML(sent.body).at_xpath("//a:searchUsers", a: "urn:annuaire")
      search.element_children.to_h { [it.name, it.text] } == { "mail" => "jean+dn@exemple.fr", "login" => "dn", "password" => "a&b<c" }
    end).to have_been_requested.once
  end

  it "lit aussi le second document écrit tel quel" do
    reply(document(person))

    expect(described_class.uid("jean@exemple.fr")).to eq("jean.dupont")
  end

  it "ne donne pas d'UID si le courriel est vide, inconnu ou sans fiche" do
    expect(described_class.uid(nil)).to be_nil

    stub_request(:post, url).to_return(status: 404)
    expect(described_class.uid("jean@exemple.fr")).to be_nil

    reply(CGI.escapeHTML(document("")))
    expect(described_class.uid("jean@exemple.fr")).to be_nil
  end

  it "échoue sans choisir, ni citer le courriel, dans tous les autres cas" do
    failures = [
      -> { reply(CGI.escapeHTML(document(person * 2))) },
      -> { reply(CGI.escapeHTML(document(person)), code: "12") },
      -> { reply(CGI.escapeHTML(document(person)), realisee: "false") },
      -> { stub_request(:post, url).to_return(status: 500) },
      -> { stub_request(:post, url).to_return(body: "<html>panne") },
      -> { stub_request(:post, url).to_timeout },
    ]

    failures.each do |failure|
      failure.call
      expect { described_class.uid("jean@exemple.fr") }.to raise_error(DsAutoRemplissage::Failure) { expect(it.message).not_to match(/jean/) }
    end
  end
end
