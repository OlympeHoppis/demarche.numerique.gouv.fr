# frozen_string_literal: true

module DsFederation
  # Retire des types de champ du menu de l'éditeur de formulaire, sans toucher au code de DS.
  #
  # DS masque déjà un type quand son drapeau de fonctionnalité (TypeDeChamp.feature_flag)
  # n'est pas activé pour la démarche. On donne aux types visés un drapeau Flipper
  # qui n'est activé nulle part : ils disparaissent du menu. Les champs déjà présents
  # dans les formulaires continuent de fonctionner.
  #
  # Réglage : DS_FEDERATION_HIDDEN_TYPE_CHAMPS, liste séparée par des virgules de types
  # (rna, rnf, annuaire_education…) ou de catégories (france_connect, referentiel…).
  # Vide = aucun type masqué. Pour réafficher sur une démarche précise :
  #   Flipper.add(:ds_federation_type_champ_masque)
  #   Flipper.enable(:ds_federation_type_champ_masque, Procedure.find(N))
  module TypeChampMasking
    FLAG = :ds_federation_type_champ_masque

    # DS utilise l'adaptateur Flipper « strict » : interroger un drapeau non déclaré lève
    # une erreur. Tant que le drapeau n'a pas été créé, on répond « non » sans appeler Flipper.
    #
    # Méthode redéfinie sur la classe, et non ajoutée par prepend : les tests de DS simulent
    # feature_enabled? avec allow_any_instance_of, que RSpec refuse sur un module placé devant la classe.
    module_function

    def guard_flag!(klass)
      return if klass.instance_variable_get(:@ds_federation_flag_guarded)

      original = klass.instance_method(:feature_enabled?)
      klass.define_method(:feature_enabled?) do |feature|
        next false if feature.to_s == FLAG.to_s && !(defined?(::Flipper) && ::Flipper.exist?(FLAG))

        original.bind_call(self, feature)
      end
      klass.instance_variable_set(:@ds_federation_flag_guarded, true)
    end

    def install!
      wanted = DsFederation.config.hidden_type_champs
      return [] if wanted.empty?
      return warn_unsupported("TypeDeChamp") unless defined?(::TypeDeChamp)
      return warn_unsupported("TypeDeChamp.feature_flag") unless ::TypeDeChamp.respond_to?(:feature_flag)

      if defined?(::Procedure) && ::Procedure.method_defined?(:feature_enabled?)
        guard_flag!(::Procedure)
      end

      classes_to_hide(wanted).each do |klass|
        klass.define_singleton_method(:feature_flag) { FLAG }
      end
    end

    def classes_to_hide(wanted)
      ::TypeDeChamp.type_champs.values.filter_map do |type_champ|
        klass = ::TypeDeChamp.find_sti_class(type_champ)
        category = klass.respond_to?(:category) ? klass.category.to_s : nil
        klass if wanted.include?(type_champ.to_s) || (category && wanted.include?(category))
      rescue NameError
        nil
      end.uniq
    end

    def warn_unsupported(what)
      Rails.logger.warn("[ds_federation] masquage des types de champ impossible : #{what} absent de cette version de DS")
      []
    end
  end
end
