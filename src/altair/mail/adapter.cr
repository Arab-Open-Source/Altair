# Altair — the batteries-included web framework for Crystal.
#
# The delivery contract shared by the mail backends.
require "./message"

module Altair
  module Mail
    # Base class for every mail delivery backend.
    abstract class Adapter
      # Delivers a message through this backend.
      abstract def deliver(message : Message) : Nil
    end
  end
end
