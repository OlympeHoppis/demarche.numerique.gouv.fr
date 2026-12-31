# frozen_string_literal: true

describe "Publication d'un champ auto-rempli", type: :component do
  let(:procedure) { create(:procedure, :published, public_type_de_champs: [{ type: :text, libelle: "Prénom" }]) }
  let(:changes) { Procedure::RevisionChangesComponent.new(new_revision: procedure.draft_revision, previous_revision: procedure.published_revision) }

  before do
    draft = procedure.draft_revision
    type_de_champ = draft.find_and_ensure_exclusive_use(draft.public_root_type_de_champs.first.stable_id)
    draft.update_type_de_champ(type_de_champ, auto_remplissage_enabled: true, auto_remplissage_block_id: "1", auto_remplissage_name: "prenom")
  end

  it "est annoncée même si le titre ne change pas, et garde le réglage" do
    render_inline(changes)
    expect(page).to have_text("Le champ « Prénom » est désormais rempli automatiquement par serviceAdministratif.")

    procedure.publish_revision!(procedure.administrateurs.first)
    expect(procedure.reload.published_revision.public_root_type_de_champs.first)
      .to have_attributes(auto_remplissage_enabled?: true, auto_remplissage_block_id: "1", auto_remplissage_name: "prenom")
  end

  it "oublie le réglage d'un champ changé en un autre type" do
    draft = procedure.draft_revision
    type_de_champ = draft.find_and_ensure_exclusive_use(draft.public_root_type_de_champs.first.stable_id)
    draft.update_type_de_champ(type_de_champ, type_champ: "email")
    expect(procedure.reload.draft_revision.public_root_type_de_champs.first).to be_libelle_configurable

    procedure.publish_revision!(procedure.administrateurs.first)
    expect(procedure.reload.published_revision.public_root_type_de_champs.first)
      .to have_attributes(type_champ: "email", options: be_empty)
  end
end
