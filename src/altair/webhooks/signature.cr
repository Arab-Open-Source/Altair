# Altair — the batteries-included web framework for Crystal.
#
# Stripe-style webhook signatures: an HMAC-SHA256 over
# `"<timestamp>.<payload>"`, carried in a header of the form
# `t=<unix-seconds>,v1=<hex>`. Verification rejects stale or future
# timestamps in both directions and compares every candidate digest in
# constant time.
require "openssl"
require "openssl/hmac"
require "crypto/subtle"

module Altair
  module Webhooks
    # Signs and verifies webhook payload signatures.
    module Signature
      # The default maximum acceptable clock skew in either direction.
      DEFAULT_TOLERANCE = 5.minutes

      # Builds the signature header for `payload` at `timestamp`.
      # Raises `ArgumentError` when `secret` is empty.
      def self.sign(payload : String, secret : String, timestamp : Time = Time.utc) : String
        raise ArgumentError.new("Webhook signing secret must not be empty") if secret.empty?

        seconds = timestamp.to_unix
        "t=#{seconds},v1=#{digest(seconds, payload, secret)}"
      end

      # Returns whether `header` carries a timely, correct signature for
      # `payload`. Malformed headers, empty secrets and timestamps outside
      # `tolerance` are rejected; a header with several `v1` entries is
      # accepted when any one of them matches.
      def self.valid?(payload : String, header : String, secret : String, *, tolerance : Time::Span = DEFAULT_TOLERANCE, now : Time = Time.utc) : Bool
        check(payload, header, secret, tolerance: tolerance, now: now).nil?
      end

      # Classifies `header` for `payload`: returns nil when valid, else
      # `:missing_header`, `:expired` or `:bad_signature`. Every candidate
      # digest is compared in constant time.
      def self.check(payload : String, header : String?, secret : String, *, tolerance : Time::Span = DEFAULT_TOLERANCE, now : Time = Time.utc) : Symbol?
        return :missing_header if header.nil? || header.empty?
        return :bad_signature if secret.empty? || tolerance < Time::Span.zero
        fields = parse(header)
        return :bad_signature unless fields

        timestamp, signatures = fields
        return :expired if (timestamp - now.to_unix).abs > tolerance.total_seconds

        expected = digest(timestamp, payload, secret)
        if signatures.any? { |candidate| Crypto::Subtle.constant_time_compare(expected, candidate) }
          nil
        else
          :bad_signature
        end
      end

      # The hex HMAC of `"<seconds>.<payload>"`.
      private def self.digest(seconds : Int64, payload : String, secret : String) : String
        OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, "#{seconds}.#{payload}")
      end

      # Extracts the timestamp and candidate digests, or `nil` for a
      # malformed header. Control characters are rejected outright: the
      # header is parsed, never echoed back.
      private def self.parse(header : String) : Tuple(Int64, Array(String))?
        return if header.empty? || header.includes?('\r') || header.includes?('\n')

        timestamp : Int64? = nil
        signatures = [] of String
        header.split(',').each do |field|
          pair = field.strip.split('=', 2)
          return if pair.size != 2

          key = pair[0]
          value = pair[1].strip
          case key
          when "t"
            return if timestamp
            timestamp = value.to_i64?
            return unless timestamp
          when "v1"
            return unless hex64?(value)
            signatures << value
          end
        end

        return unless timestamp
        return if signatures.empty?
        {timestamp.not_nil!, signatures}
      end

      # Lower- or upper-case 64-character hexadecimal digest.
      private def self.hex64?(value : String) : Bool
        return false unless value.bytesize == 64

        value.each_byte.all? do |byte|
          (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102) || (byte >= 65 && byte <= 70)
        end
      end
    end
  end
end
