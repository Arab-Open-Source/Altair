# Altair — the batteries-included web framework for Crystal.
#
# Ties signature verification to replay protection: a payload is accepted
# only when its signature is timely and correct and that signature has not
# been consumed before. Instances hold only immutable configuration plus an
# optional thread-safe cache, so one verifier can be shared by many fibers.
require "./signature"
require "./replay_cache"
require "./invalid_signature"

module Altair
  module Webhooks
    # Verifies webhook signatures and enforces single delivery per
    # signature.
    class Verifier
      # Creates a verifier for `secret`, with an optional shared replay
      # cache. Raises `ArgumentError` when `secret` is empty.
      def initialize(secret : String, tolerance : Time::Span = Signature::DEFAULT_TOLERANCE, replay_cache : ReplayCache? = nil)
        raise ArgumentError.new("Webhook signing secret must not be empty") if secret.empty?

        @secret = secret
        @tolerance = tolerance
        @replay_cache = replay_cache || ReplayCache.new
      end

      # Returns whether `header` is a valid, unused signature for
      # `payload`. A successful verification consumes the signature key.
      def verify(payload : String, header : String) : Bool
        return false unless Signature.valid?(payload, header, @secret, tolerance: @tolerance)

        @replay_cache.consume(header, Time.utc + @tolerance)
      end

      # Like `verify`, but raises `InvalidSignature` instead of returning
      # `false`. Returns `true` on success.
      def verify!(payload : String, header : String) : Bool
        raise InvalidSignature.new unless verify(payload, header)

        true
      end
    end
  end
end
