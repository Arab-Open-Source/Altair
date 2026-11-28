# Altair — the batteries-included web framework for Crystal.
#
# Delivery errors raised by the mail subsystem.
require "../exceptions/error"

module Altair
  module Mail
    # Raised when a message cannot be delivered or an SMTP dialog fails.
    class DeliveryError < Altair::Error
    end
  end
end
