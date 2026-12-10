# frozen_string_literal: true

module DsFederation
  class ApplicationRecord < ActiveRecord::Base
    self.abstract_class = true
  end
end
