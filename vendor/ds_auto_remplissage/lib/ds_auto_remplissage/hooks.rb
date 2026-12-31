# frozen_string_literal: true

module DsAutoRemplissage
  # Accroches dans Démarches Numériques, toutes par Module#prepend : aucun fichier de DN n'est modifié.
  # Chacune vérifie que sa cible existe ; sinon elle n'est pas posée et un avertissement est journalisé.
  module Hooks
    BANNER_HOST = "Procedure::APIEntrepriseTokenExpirationAlertComponent"
    TILE_HOST = "Procedure::Card::SVASVRComponent"
    TEXT_CLASSES = %w[TypesDeChamp::TextTypeDeChamp TypesDeChamp::TextareaTypeDeChamp].freeze
    DIFF_KEY = :auto_remplissage_enabled

    # DN recopie sur le clone les options Flipper de la démarche d'origine. Celle-ci demande une validation
    # du DPO pour chaque démarche : le clone démarre donc sans elle.
    module ProcedureClone
      def clone(...)
        super.tap { |procedure| DsAutoRemplissage::Activation.deactivate!(procedure) if procedure&.persisted? }
      end
    end

    # Alerte que DN place toujours en haut de la page de gestion d'une démarche : le bandeau de la gem
    # s'affiche à la suite, même quand cette alerte n'a rien à dire.
    module Banner
      def render_in(view_context, ...)
        view_context.safe_join([super, view_context.render(DsAutoRemplissage::InactiveBannerComponent.new(procedure: @procedure))])
      end
    end

    # Tuile « Auto-remplissage », juste après « Silence vaut accord ou rejet ».
    module SettingsTile
      def render_in(view_context, ...)
        view_context.safe_join([super, view_context.render(DsAutoRemplissage::ActivationTileComponent.new(procedure: @procedure))])
      end
    end

    # Bloc de la gem sous le choix du type, dans la carte du champ et dans le même formulaire.
    module TypeSelector
      def render_in(view_context, ...)
        view_context.safe_join([super, view_context.render(DsAutoRemplissage::ChampOptionComponent.new(type_de_champ: @type_de_champ, form: @form))])
      end
    end

    # Enregistrement d'un champ depuis l'éditeur.
    module TypesDeChampController
      # Une donnée choisie ou libérée, ou une liste redemandée, change la carte des autres champs, y compris
      # au-dessus de celui-ci.
      def update
        before = DsAutoRemplissage::ChampOption.choices(draft)
        super
        return if @morphed.nil?
        return if !@auto_remplissage_retry && before == DsAutoRemplissage::ChampOption.choices(draft)

        refreshed = @morphed.map { |component| component.type_de_champ.stable_id }
        others = draft.type_de_champs.filter { |tdc| DsAutoRemplissage::ChampOption.supported?(tdc) && tdc.auto_remplissage_enabled? && refreshed.exclude?(tdc.stable_id) }
        @morphed = champ_components_from(others) + @morphed
      end

      private

      def type_de_champ_update_params(type_de_champ)
        submitted = params.required(:type_de_champ).permit(:auto_remplissage_enabled, :auto_remplissage_source, :auto_remplissage_retry)
        @auto_remplissage_retry = submitted[:auto_remplissage_retry].present?
        DsAutoRemplissage::Catalogue.refresh! if @auto_remplissage_retry

        editor_params = DsAutoRemplissage::EditorParams.new(type_de_champ:, procedure: @procedure, permitted: super, submitted:)
        editor_params.to_params.tap { flash.alert = editor_params.error if editor_params.error }
      end
    end

    # Réglage gardé dans options (jsonb). DN n'y conserve, à la publication, que les clés déclarées par option_keys.
    # Beaucoup de types de DN (courriel, téléphone, explication…) héritent de Texte court : eux ne les ont pas.
    module TextOptionKeys
      def option_keys = auto_remplissage_type? ? super | DsAutoRemplissage::ChampOption::KEYS : super
      def auto_remplissage_type? = TEXT_CLASSES.include?(name)
    end

    module TextOptions
      # Sans store_accessor, qui déclarerait aussi ces options sur les types hérités de Texte court.
      DsAutoRemplissage::ChampOption::KEYS.each do |key|
        define_method(key) { read_store_attribute(:options, key) }
        define_method(:"#{key}=") { |value| write_store_attribute(:options, key, value) }
      end

      def auto_remplissage_enabled? = ActiveModel::Type::Boolean.new.cast(auto_remplissage_enabled) || false

      # Le titre et la description viennent de la donnée choisie.
      def libelle_configurable? = super && !auto_remplissage_locked?
      def description_configurable? = super && !auto_remplissage_locked?

      # Une seule modification à publier, plutôt qu'une par clé : la donnée choisie, portée par la première.
      def revision_diff_options
        return super unless self.class.auto_remplissage_type?

        super.merge(DsAutoRemplissage::ChampOption::KEYS.index_with(nil), DIFF_KEY => DsAutoRemplissage::ChampOption.value_of(self))
      end

      private

      def auto_remplissage_locked? = DsAutoRemplissage.enabled? && self.class.auto_remplissage_type? && auto_remplissage_enabled?
    end

    # Modifications à publier : DN ignore les attributs qu'il ne connaît pas, la gem décrit donc le sien.
    module RevisionChanges
      def render_in(view_context, ...)
        changes, others = @tdc_changes.partition { |change| change.op == :update && change.attribute == DIFF_KEY }
        return super if changes.empty?

        @tdc_changes = others
        # Sans autre modification, DN écrirait « Aucun changement ».
        rest = super if others.any? || @ineligibilite_rules_changes.present? || @previous_revision.procedure.routing_enabled?
        view_context.safe_join([rest, view_context.render(DsAutoRemplissage::RevisionChangesComponent.new(changes:))].compact)
      end
    end

    # Première ouverture du brouillon, une fois passés tous les contrôles d'accès de DN.
    module BrouillonPage
      FLASH_KEY = :auto_remplissage_unavailable

      def brouillon
        result = DsAutoRemplissage::Autofill.run(dossier, current_user)
        if result == :no_account
          # Garde « Identité enregistrée » pour la page suivante.
          flash.keep
          return redirect_to(ds_auto_remplissage_account_path(dossier))
        end

        @auto_remplissage_unavailable = result == :unavailable || flash[FLASH_KEY].present?
        super
      end
    end

    # Composant que DN place toujours en tête du formulaire. Pas de message flash : DN y affiche déjà
    # « Identité enregistrée », sur fond vert.
    module FormHeader
      def render_in(view_context, ...)
        return super unless view_context.instance_variable_get(:@auto_remplissage_unavailable)

        view_context.safe_join([super, view_context.render(DsAutoRemplissage::UnavailableComponent.new)])
      end
    end

    # Champ rempli par la gem, vu par un instructeur : mêmes conditions d'affichage que DN, textes de la gem.
    module PrefilledBadge
      def render_in(view_context, ...)
        return super unless render? && DsAutoRemplissage::Autofill.filled?(@champ)

        view_context.render(DsAutoRemplissage::PrefilledBadgeComponent.new(champ: @champ))
      end
    end

    # Page « commencer » : la recherche dans l'annuaire part en tâche de fond.
    module CommencerPage
      def commencer
        super
        return unless user_signed_in? && response.ok? && @procedure && @revision
        return unless DsAutoRemplissage::Autofill.ready?(@procedure) && DsAutoRemplissage::Autofill.configured(@revision).any?
        # Une seule recherche par minute, même si la page est rechargée.
        return unless Rails.cache.write("ds_auto_remplissage:lookup:#{current_user.id}", true, expires_in: 1.minute, unless_exist: true)

        DsAutoRemplissage::UidLookupJob.perform_later(current_user)
      end
    end

    class << self
      # Posée même si la gem est coupée : sinon une démarche clonée pendant la coupure garderait l'option,
      # et serait remplie à la remise en marche.
      def install_clone!
        klass = "Procedure".safe_constantize
        return warn_missing("Procedure#clone") unless klass&.method_defined?(:clone) && klass.instance_method(:clone).owner != Kernel

        prepend_once(klass, ProcedureClone)
      end

      def install_banner!
        install(BANNER_HOST, :render_in, Banner)
      end

      def install_tile!
        install(TILE_HOST, :render_in, SettingsTile)
      end

      # Posée même si la gem est coupée : sinon une publication pendant la coupure effacerait les réglages des champs.
      def install_options!
        TEXT_CLASSES.each do |name|
          klass = name.safe_constantize
          next warn_missing("#{name}.option_keys") unless klass.respond_to?(:option_keys) && klass.method_defined?(:revision_diff_options)

          prepend_once(klass.singleton_class, TextOptionKeys)
          prepend_once(klass, TextOptions)
        end
        install("Procedure::RevisionChangesComponent", :render_in, RevisionChanges)
      end

      # Un contrôleur de DN ne se charge qu'une fois les routes chargées : Devise y définit current_user, dont
      # ApplicationController a besoin. Le charger avant (to_prepare au démarrage) empêche DN de démarrer.
      def routes_loaded!
        @routes_loaded = true
        install_editor!
        install_user_pages!
      end

      def install_user_pages!
        return unless @routes_loaded

        install("Users::DossiersController", :brouillon, BrouillonPage)
        install("Dossiers::ErrorsFullMessagesComponent", :render_in, FormHeader)
        install("Dossiers::ChampPrefilledBadgeComponent", :render_in, PrefilledBadge)
        install("Users::CommencerController", :commencer, CommencerPage)
      end

      # Tout ou rien : sans l'enregistrement, l'interrupteur affiché ne ferait rien.
      def install_editor!
        return unless @routes_loaded

        install("Administrateurs::TypesDeChampController", :type_de_champ_update_params, TypesDeChampController) &&
          install("TypesDeChampEditor::TypeDeChampSelectorComponent", :render_in, TypeSelector)
      end

      private

      def install(name, method, mod)
        klass = name.safe_constantize
        return warn_missing("#{name}##{method}") unless klass && (klass.method_defined?(method) || klass.private_method_defined?(method))

        prepend_once(klass, mod)
        true
      end

      # La classe seule compte, pas ses parents : Texte long hérite de Texte court.
      def prepend_once(target, mod)
        target.prepend(mod) unless target.ancestors.take_while { |ancestor| ancestor != target }.include?(mod)
      end

      def warn_missing(what)
        Rails.logger.warn("[ds_auto_remplissage] accroche non posée, #{what} absent de cette version de DN")
        nil
      end
    end
  end
end
