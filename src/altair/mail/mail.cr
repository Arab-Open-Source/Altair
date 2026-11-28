# Altair — the batteries-included web framework for Crystal.
#
# Configuration and delivery entry point for the mail subsystem.
require "./adapter"
require "./errors"
require "./file_adapter"
require "./message"
require "./smtp_adapter"
require "./test_adapter"
require "./validation"

module Altair
  module Mail
    # Holds the default sender and delivery backend.
    class Configuration
      getter from : String? = nil
      getter adapter : Adapter? = nil

      def initialize
      end

      # Sets the default From address used when a message omits one.
      def from=(value : String?) : Nil
        Validation.reject_newlines!(value.not_nil!, "from") unless value.nil?
        @from = value
      end

      # Sets the delivery backend, rejecting objects without `deliver`.
      def adapter=(adapter : Adapter?) : Nil
        unless adapter.nil? || adapter.responds_to?(:deliver)
          raise ArgumentError.new("mail adapter must respond to deliver")
        end
        @adapter = adapter
      end

      # Delivers a message, filling in the default sender when needed.
      def deliver(message : Message) : Nil
        adapter = @adapter
        unless adapter && adapter.responds_to?(:deliver)
          raise DeliveryError.new("no mail adapter configured")
        end
        message.from ||= @from
        adapter.deliver(message)
      end
    end

    @@configuration : Configuration? = nil

    # Returns the shared mail configuration.
    def self.configuration : Configuration
      @@configuration ||= Configuration.new
    end

    # Yields the shared configuration for setup.
    def self.configure(&) : Nil
      yield configuration
    end

    # Returns the default From address.
    def self.from : String?
      configuration.from
    end

    # Sets the default From address.
    def self.from=(value : String?) : Nil
      configuration.from = value
    end

    # Returns the configured delivery backend.
    def self.adapter : Adapter?
      configuration.adapter
    end

    # Sets the delivery backend.
    def self.adapter=(value : Adapter?) : Nil
      configuration.adapter = value
    end

    # Delivers a message through the configured backend.
    def self.deliver(message : Message) : Nil
      configuration.deliver(message)
    end

    # Discards the shared configuration, mainly useful between tests.
    def self.reset : Nil
      @@configuration = nil
    end
  end
end
