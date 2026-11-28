# Altair — the batteries-included web framework for Crystal.
#
# Guards for values that are placed in message headers or SMTP commands.
module Altair
  module Mail
    # Rejects values that could split a header or inject a new SMTP command.
    module Validation
      # Rejects CR and LF in a value.
      def self.reject_newlines!(value : String, field : String) : Nil
        raise ArgumentError.new("#{field} must not contain CR or LF") if value.includes?('\r') || value.includes?('\n')
      end

      # Validates an address used in a header or as an envelope address.
      def self.address!(value : String, field : String = "address") : Nil
        raise ArgumentError.new("#{field} must not be empty") if value.empty?
        reject_newlines!(value, field)
        if value.includes?('<') || value.includes?('>')
          raise ArgumentError.new("#{field} must not contain angle brackets")
        end
      end

      # Validates a field name against the RFC 5322 ftext grammar.
      def self.header_name!(name : String) : Nil
        raise ArgumentError.new("header name must not be empty") if name.empty?
        reject_newlines!(name, "header name")
        raise ArgumentError.new("invalid header name: #{name.inspect}") unless name.matches?(/\A[!-9;-~]+\z/)
      end

      # Validates a field value before it is emitted with CRLF line endings.
      def self.header_value!(value : String, field : String) : Nil
        reject_newlines!(value, "#{field} header")
      end
    end
  end
end
