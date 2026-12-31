# frozen_string_literal: true

# Demande d'activation de l'auto-remplissage pour une démarche. Gardée comme trace : demandeur, DPO, document, dates de
# la demande et de l'activation. Le document est un fichier Active Storage.
class DsAutoRemplissage::ActivationRequest < ApplicationRecord
  self.table_name = "ds_auto_remplissage_activation_requests"

  # Le document voyage dans le courriel, où il grossit d'un tiers : beaucoup de serveurs refusent au-delà de 10 Mo.
  MAX_SIZE = 5.megabytes
  # Mêmes formats que le cadre juridique d'une démarche dans DN, sauf le texte brut.
  CONTENT_TYPES = {
    "application/pdf" => ".pdf",
    "application/msword" => ".doc",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document" => ".docx",
    "application/vnd.oasis.opendocument.text" => ".odt",
    "image/jpeg" => ".jpg,.jpeg",
    "image/png" => ".png",
  }.freeze

  belongs_to :procedure
  has_one_attached :document

  normalizes :dpo_email, with: -> { it.strip }

  validates :dpo_email, presence: true
  validates :dpo_email, strict_email: true
  validates :document, attached: true
  validates :document, content_type: CONTENT_TYPES.keys, size: { less_than_or_equal_to: MAX_SIZE }, empty_file: true
  validate :document_safe, on: :create

  # Pas encore activée dans le manager.
  scope :pending, -> { where(activated_at: nil) }

  # Le contact du DPO d'une démarche peut aussi être un lien : il ne remplit alors pas le champ.
  def self.build_for(procedure)
    new(procedure:, dpo_email: procedure.lien_dpo.to_s[StrictEmailValidator::REGEXP])
  end

  # Migration de la gem pas encore passée : la tuile et sa page restent cachées, la page de gestion s'affiche.
  def self.available? = DsAutoRemplissage.fills? && table_exists?

  def self.last_pending(procedure) = pending.where(procedure:).order(:id).last

  # Appelée quand un super-admin active la démarche dans l'écran Features (voir Activation.track!).
  def self.activated!(procedure_id)
    pending.where(procedure_id:).update_all(activated_at: Time.current, updated_at: Time.current) if table_exists?
  end

  private

  # Avant l'envoi : l'analyse de DN n'a lieu qu'après l'enregistrement, en tâche de fond.
  def document_safe
    file = attachment_changes["document"]&.attachable
    return if errors.include?(:document) || !file.respond_to?(:path)

    errors.add(:document, :infected) unless ClamavService.safe_file?(file.path)
  end
end
