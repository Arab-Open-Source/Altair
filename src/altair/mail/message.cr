# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Mail::Message`, an RFC 5322 message that renders
# itself with CRLF line endings. Text-only messages use a text/plain part;
# messages with an HTML body use multipart/alternative.
require "random/secure"
require "time"
require "./validation"

module Altair
  module Mail
    # A message ready for rendering or delivery.
    class Message
      property to : Array(String)
      property from : String?
      property subject : String
      property text : String
      property html : String?
      property headers : Hash(String, String)
      getter date : Time
      getter message_id : String

      def initialize(@to : Array(String), @subject : String, @text : String,
                     @from : String? = nil, @html : String? = nil,
                     @headers : Hash(String, String) = {} of String => String)
        @date = Time.utc
        @message_id = "<#{Random::Secure.hex(12)}@altair>"
        @boundary = "----altair_#{Random::Secure.hex(12)}"
        validate!
      end

      # Renders the message with CRLF line endings.
      def render : String
        validate!
        sender = @from
        raise ArgumentError.new("message requires a from address") if sender.nil?
        io = ::IO::Memory.new
        emit(io, "From", sender.not_nil!)
        emit(io, "To", @to.join(", "))
        emit(io, "Subject", @subject)
        emit(io, "Date", @date.to_s("%a, %d %b %Y %H:%M:%S %z"))
        emit(io, "Message-ID", @message_id)
        emit(io, "MIME-Version", "1.0")
        @headers.each { |name, value| emit(io, name, value) }
        if html = @html
          emit(io, "Content-Type", %(multipart/alternative; boundary="#{@boundary}"))
          io << "\r\n"
          io << "--" << @boundary << "\r\n"
          emit(io, "Content-Type", "text/plain; charset=utf-8")
          io << "\r\n"
          append_body(io, @text)
          io << "--" << @boundary << "\r\n"
          emit(io, "Content-Type", "text/html; charset=utf-8")
          io << "\r\n"
          append_body(io, html)
          io << "--" << @boundary << "--\r\n"
        else
          emit(io, "Content-Type", "text/plain; charset=utf-8")
          io << "\r\n"
          append_body(io, @text)
        end
        io.to_s
      end

      # Renders the message with CRLF line endings.
      def to_s : String
        render
      end

      # Returns the addresses used for SMTP RCPT TO commands.
      def envelope_recipients : Array(String)
        @to.each { |address| Validation.address!(address, "recipient") }
        @to.dup
      end

      private def validate! : Nil
        raise ArgumentError.new("message requires at least one recipient") if @to.empty?
        @to.each { |address| Validation.address!(address, "recipient") }
        if sender = @from
          Validation.address!(sender, "from")
        end
        Validation.header_value!(@subject, "subject")
        @headers.each do |name, value|
          Validation.header_name!(name)
          Validation.header_value!(value, name)
        end
      end

      private def emit(io : ::IO, name : String, value : String) : Nil
        Validation.header_name!(name)
        Validation.header_value!(value, name)
        io << name << ": " << value << "\r\n"
      end

      private def append_body(io : ::IO, body : String) : Nil
        body.split('\n').each do |raw|
          line = raw.ends_with?('\r') ? raw[0...-1] : raw
          io << line << "\r\n"
        end
      end
    end
  end
end
