# Altair — the batteries-included web framework for Crystal.
#
# A minimal SMTP client: EHLO/HELO, optional AUTH PLAIN, optional TLS,
# envelope commands and dot-stuffed DATA transfer.
require "base64"
require "openssl"
require "socket"
require "time"
require "./adapter"
require "./errors"
require "./validation"

module Altair
  module Mail
    # Delivers messages to an SMTP server over plain TCP or TLS.
    class SMTPAdapter < Adapter
      # A parsed SMTP reply, including every line of a multiline response.
      private struct Reply
        getter code : Int32
        getter lines : Array(String)

        def initialize(@code : Int32, @lines : Array(String))
        end
      end

      def initialize(@host : String, @port : Int32 = 587, @tls : Symbol = :none,
                     @username : String? = nil, @password : String? = nil,
                     @from : String? = nil, @domain : String = "localhost",
                     @read_timeout : Time::Span = 10.seconds)
        unless @tls == :none || @tls == :starttls || @tls == :implicit
          raise ArgumentError.new("tls must be :none, :starttls or :implicit")
        end
        if @username.nil? != @password.nil?
          raise ArgumentError.new("username and password must both be set for AUTH PLAIN")
        end
      end

      # Sends one message through the configured SMTP server.
      def deliver(message : Message) : Nil
        sender = message.from || @from
        if sender.nil? || sender.empty?
          raise DeliveryError.new("no sender address for SMTP delivery")
        end
        Validation.address!(sender.not_nil!, "from")
        recipients = message.envelope_recipients
        raise DeliveryError.new("no recipients for SMTP delivery") if recipients.empty?

        tcp = TCPSocket.new(@host, @port)
        begin
          tcp.read_timeout = @read_timeout
          io : IO = tcp
          io = start_tls(tcp) if @tls == :implicit
          expect(io, "greeting", 220)
          extensions = hello(io)
          if @tls == :starttls
            unless extensions.any?(&.upcase.includes?("STARTTLS"))
              raise DeliveryError.new("SMTP server does not advertise STARTTLS")
            end
            send_command(io, "STARTTLS")
            expect(io, "STARTTLS", 220)
            io = start_tls(tcp)
            extensions = hello(io)
          end
          authenticate(io, extensions)
          send_command(io, "MAIL FROM:<#{sender.not_nil!}>")
          expect(io, "MAIL FROM", 250)
          recipients.each do |recipient|
            send_command(io, "RCPT TO:<#{recipient}>")
            expect(io, "RCPT TO", 250)
          end
          send_command(io, "DATA")
          expect(io, "DATA", 354)
          write_data(io, message.render)
          expect(io, "DATA end", 250)
          send_command(io, "QUIT")
          expect(io, "QUIT", 221)
        rescue ex : IO::Error | OpenSSL::SSL::Error
          raise DeliveryError.new("SMTP connection to #{@host}:#{@port} failed: #{ex.class}")
        ensure
          tcp.close
        end
      end

      private def start_tls(tcp : TCPSocket) : OpenSSL::SSL::Socket::Client
        context = OpenSSL::SSL::Context::Client.new
        socket = OpenSSL::SSL::Socket::Client.new(tcp, context, hostname: @host)
        socket.sync_close = false
        socket
      end

      private def hello(io : IO) : Array(String)
        Validation.reject_newlines!(@domain, "SMTP HELO domain")
        send_command(io, "EHLO #{@domain}")
        reply = read_reply(io)
        return reply.lines if reply.code == 250
        send_command(io, "HELO #{@domain}")
        expect(io, "HELO", 250).lines
      end

      private def authenticate(io : IO, extensions : Array(String)) : Nil
        return if @username.nil? || @password.nil?
        supports_plain = extensions.any? do |line|
          upcased = line.upcase
          upcased.includes?("AUTH") && upcased.includes?("PLAIN")
        end
        raise DeliveryError.new("SMTP server does not advertise AUTH PLAIN") unless supports_plain
        token = Base64.strict_encode("\0#{@username.not_nil!}\0#{@password.not_nil!}")
        send_command(io, "AUTH PLAIN #{token}")
        expect(io, "AUTH PLAIN", 235)
      end

      private def send_command(io : IO, command : String) : Nil
        Validation.reject_newlines!(command, "SMTP command")
        io << command << "\r\n"
      end

      private def read_reply(io : IO) : Reply
        lines = [] of String
        code = 0
        loop do
          raw = io.gets('\n', chomp: false)
          raise DeliveryError.new("SMTP server closed the connection") if raw.nil?
          line = raw.not_nil!.chomp
          unless line.size >= 3 && line[0, 3].matches?(/\A\d{3}\z/)
            raise DeliveryError.new("malformed SMTP reply")
          end
          code = line[0, 3].to_i
          lines << line
          break unless line[3]? == '-'
        end
        Reply.new(code, lines)
      end

      private def expect(io : IO, command : String, expected : Int32) : Reply
        reply = read_reply(io)
        unless reply.code == expected
          raise DeliveryError.new("SMTP #{command}: expected #{expected}, got #{reply.code}")
        end
        reply
      end

      private def write_data(io : IO, rendered : String) : Nil
        rendered.chomp.split('\n').each do |raw|
          line = raw.ends_with?('\r') ? raw[0...-1] : raw
          line = ".#{line}" if line.starts_with?('.')
          io << line << "\r\n"
        end
        io << ".\r\n"
      end
    end
  end
end
