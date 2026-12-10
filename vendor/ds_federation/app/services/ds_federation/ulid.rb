# frozen_string_literal: true

module DsFederation
  # ULID (identifiant triable dans le temps), sans dépendance externe.
  module Ulid
    ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

    module_function

    def generate(time = Time.now)
      ms = (time.to_r * 1000).to_i
      random = SecureRandom.random_number(2**80)
      encode(ms, 10) + encode(random, 16)
    end

    def encode(number, length)
      Array.new(length) { |i| ALPHABET[(number >> (5 * (length - 1 - i))) & 31] }.join
    end
  end
end
