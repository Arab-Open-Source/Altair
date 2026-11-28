# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Auth::PasswordReset`, the token lifecycle used
# by generated password-reset controllers. The raw token goes to the user;
# only its SHA-256 digest is stored, and the digest is single-use and
# time-bound.
require "digest/sha256"
require "random/secure"
require "base64"
require "crypto/subtle"

module Altair
  module Auth
    # Generates and validates single-use password-reset tokens.
    module PasswordReset
      # How long a reset token remains valid by default.
      DEFAULT_TTL = 30.minutes

      # The number of random bytes in a reset token.
      TOKEN_BYTES = 32

      # Returns `{raw_token, digest}`. Send the raw token to the user and
      # store only the digest.
      def self.generate : {String, String}
        raw = Base64.urlsafe_encode(Random::Secure.random_bytes(TOKEN_BYTES), padding: false)
        {raw, digest(raw)}
      end

      # The hex SHA-256 digest stored for `token`.
      def self.digest(token : String) : String
        Digest::SHA256.hexdigest(token)
      end

      # Whether `token` matches `stored_digest` and was issued within
      # `ttl` of `sent_at`. Comparison is constant-time.
      def self.valid?(stored_digest : String?, sent_at : Time?, token : String,
                      *, now : Time = Time.utc, ttl : Time::Span = DEFAULT_TTL) : Bool
        return false unless stored_digest && sent_at
        return false if token.empty? || ttl <= Time::Span.zero
        return false if sent_at.not_nil! > now
        return false if now - sent_at.not_nil! > ttl
        Crypto::Subtle.constant_time_compare(digest(token), stored_digest.not_nil!)
      end
    end
  end
end
