# Altair — the batteries-included web framework for Crystal.
#
# Raised when a webhook's signature is missing, malformed, stale or does
# not match the payload. The message is deliberately generic: it never
# includes the secret, the header or the payload it rejected.
require "../exceptions/error"

module Altair
  module Webhooks
    # Signals that a webhook request failed verification.
    class InvalidSignature < Altair::Error
      # The failure category when known: `:bad_signature`, `:expired` or
      # `:missing_header`.
      getter reason : Symbol?

      # Creates the error with a fixed, non-revealing message.
      def initialize(message : String = "Webhook signature is invalid", @reason : Symbol? = nil)
        super(message)
      end

      # Builds a generic, non-revealing error for a failure `reason`.
      def self.for(reason : Symbol) : InvalidSignature
        message = case reason
                  when :missing_header then "Webhook signature header is missing"
                  when :expired        then "Webhook signature timestamp is expired"
                  else                      "Webhook signature is invalid"
                  end
        new(message, reason)
      end
    end
  end
end
