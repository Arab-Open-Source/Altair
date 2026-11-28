# Altair — the batteries-included web framework for Crystal.
#
# Delivery backend that writes messages to disk as .eml files.
require "random/secure"
require "time"
require "./adapter"

module Altair
  module Mail
    # Writes each message to a generated file inside `directory`.
    class FileAdapter < Adapter
      getter directory : Path

      def initialize(directory : String | Path)
        @directory = Path.new(directory.to_s)
      end

      # Writes the rendered message to a timestamped .eml file.
      def deliver(message : Message) : Nil
        Dir.mkdir_p(@directory.to_s)
        ::File.write(@directory.join(filename).to_s, message.render)
      end

      private def filename : String
        "#{Time.utc.to_s("%Y%m%d%H%M%S")}_#{Random::Secure.hex(8)}.eml"
      end
    end
  end
end
