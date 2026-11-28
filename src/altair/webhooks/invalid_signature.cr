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
      # Creates the error with a fixed, non-revealing message.
      def initialize(message : String = "Webhook signature is invalid")
        super(message)
      end
    end
  end
end
