# Altair — the batteries-included web framework for Crystal.
#
# In-memory delivery backend for tests.
require "./adapter"

module Altair
  module Mail
    # Keeps delivered messages in memory without touching the network.
    class TestAdapter < Adapter
      getter sent : Array(Message) = [] of Message

      # Records a delivered message.
      def deliver(message : Message) : Nil
        sent << message
      end

      # Returns the most recently delivered message, if any.
      def last : Message?
        sent.last?
      end

      # Forgets every recorded message.
      def clear : Nil
        sent.clear
      end
    end
  end
end
