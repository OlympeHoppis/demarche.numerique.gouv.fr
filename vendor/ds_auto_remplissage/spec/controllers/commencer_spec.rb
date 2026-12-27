# frozen_string_literal: true

describe Users::CommencerController, type: :controller do
  let(:procedure) { create(:procedure, :published, :for_individual, public_type_de_champs: [{ type: :text }]) }
  let(:user) { create(:user) }

  before do
    type_de_champ = procedure.published_revision.public_root_type_de_champs.first
    type_de_champ.update_column(:options, type_de_champ.options.merge("auto_remplissage_block_id" => "1", "auto_remplissage_name" => "prenom"))
    Flipper.enable(:auto_remplissage, procedure)
  end

  def open_page = get(:commencer, params: { path: procedure.path })

  it "cherche l'UID en tâche de fond pour un usager connecté, si la démarche est activée" do
    expect { open_page }.not_to have_enqueued_job(DsAutoRemplissage::UidLookupJob)

    sign_in(user)
    expect { open_page }.to have_enqueued_job(DsAutoRemplissage::UidLookupJob).with(user)

    Flipper.disable(:auto_remplissage, procedure)
    expect { open_page }.not_to have_enqueued_job(DsAutoRemplissage::UidLookupJob)
  end
end
