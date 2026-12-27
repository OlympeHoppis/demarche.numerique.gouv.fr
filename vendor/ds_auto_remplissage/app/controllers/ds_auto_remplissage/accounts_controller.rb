# frozen_string_literal: true

# Page « pas de compte » : invite l'usager à créer son compte dans le service, puis ouvre son brouillon.
# Réservée au titulaire d'un brouillon dont le compte n'a pas été trouvé (voir Autofill).
class DsAutoRemplissage::AccountsController < Users::UserController
  before_action :set_dossier

  def show
  end

  # « Continuer » : nouvel essai, le dernier. Sans données, le formulaire s'ouvre vide avec l'information d'échec.
  def retry
    result = DsAutoRemplissage::Autofill.retry(@dossier, current_user)
    flash[DsAutoRemplissage::Hooks::BrouillonPage::FLASH_KEY] = true if result == :unavailable
    redirect_to brouillon_dossier_path(@dossier), status: :see_other
  end

  # « Continuer sans auto-remplissage » : choix retenu pour ce dossier.
  def skip
    DsAutoRemplissage::Autofill.skip(@dossier)
    redirect_to brouillon_dossier_path(@dossier), status: :see_other
  end

  private

  def set_dossier
    @dossier = current_user.dossiers.visible_by_user.find(params[:dossier_id])
    Sentry.set_tags(dossier: @dossier.id, procedure: @dossier.procedure.id)
    # Page déjà quittée, ou démarche désactivée entre-temps.
    redirect_to brouillon_dossier_path(@dossier) unless DsAutoRemplissage::Autofill.waiting_for_account?(@dossier, current_user)
  end
end
