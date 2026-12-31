# frozen_string_literal: true

# Page de la tuile « Auto-remplissage » : demande d'activation envoyée au contact de l'instance (CONTACT_EMAIL).
class DsAutoRemplissage::ActivationRequestsController < Administrateurs::AdministrateurController
  before_action :retrieve_procedure
  before_action :ensure_available
  before_action :set_state

  def show
    @activation_request = DsAutoRemplissage::ActivationRequest.build_for(@procedure)
  end

  def create
    # Activée ou demandée par un autre administrateur depuis l'affichage du formulaire : la page le dit.
    return redirect_to(ds_auto_remplissage_activation_request_path(@procedure)) if @active || @pending

    @activation_request = DsAutoRemplissage::ActivationRequest.new(procedure: @procedure, requester_email: current_administrateur.email, **request_params)
    return render(:show, status: :unprocessable_content) unless save_request

    DsAutoRemplissageMailer.activation_request(@activation_request).deliver_later
    redirect_to admin_procedure_path(@procedure), notice: t(".sent")
  end

  private

  def ensure_available
    redirect_to admin_procedure_path(@procedure) unless DsAutoRemplissage::ActivationRequest.available?
  end

  # « Envoyer une nouvelle demande » (document ou DPO erroné) : le formulaire revient malgré la demande en attente.
  def set_state
    @active = DsAutoRemplissage::Activation.active?(@procedure)
    @again = params[:nouvelle].present?
    @pending = DsAutoRemplissage::ActivationRequest.last_pending(@procedure) unless @active || @again
  end

  def save_request
    @activation_request.save
  rescue StandardError => e
    # Antivirus ou stockage des fichiers indisponible.
    Sentry.capture_exception(e)
    flash.now.alert = t(".failed")
    false
  end

  # Un vrai fichier seulement : une chaîne désignerait un fichier déjà déposé dans DN.
  def request_params
    submitted = params.fetch(:activation_request, {}).permit(:dpo_email, :document)
    document = submitted[:document]
    { dpo_email: submitted[:dpo_email].to_s, document: (document if document.is_a?(ActionDispatch::Http::UploadedFile)) }
  end
end
