# Altair — the batteries-included web framework for Crystal.
#
# This file defines provider-specific webhook signature verification:
# Stripe's timestamped `t=...,v1=...` header, GitHub's `sha256=<hex>`,
# Shopify's base64 `X-Shopify-Hmac-Sha256`, Slack's `v0=<hex>` over
# `v0:<timestamp>:<body>` and generic caller-named HMAC headers. Every
# candidate digest is compared through `Crypto::Subtle.constant_time_compare`.
require "base64"
require "openssl"
require "openssl/hmac"
require "crypto/subtle"
require "./signature"

module Altair
  module Webhooks
    # Verifies the provider-specific webhook header formats. Returns nil
    # for a valid delivery or a reason symbol (`:missing_header`, `:expired`
    # or `:bad_signature`) for failures.
    module Schemes
      extend self

      # The default timestamp tolerance in either direction.
      DEFAULT_TOLERANCE = Signature::DEFAULT_TOLERANCE

      # Provider header names.
      STRIPE_HEADER          = "Stripe-Signature"
      GITHUB_HEADER          = "X-Hub-Signature-256"
      SHOPIFY_HEADER         = "X-Shopify-Hmac-Sha256"
      SLACK_HEADER           = "X-Slack-Signature"
      SLACK_TIMESTAMP_HEADER = "X-Slack-Request-Timestamp"

      # Verifies `signature` (the raw header value) against `body` for
      # `scheme`. `timestamp` is required for `:slack` and optional for
      # `:generic`; timestamped schemes enforce `tolerance` against `now`.
      # `secret` nil or empty, malformed headers and wrong signatures return
      # `:bad_signature`; absent headers return `:missing_header`; a parsed
      # timestamp outside the window returns `:expired`.
      def verify(body : String, secret : String?, scheme : Symbol,
                 signature : String?,
                 timestamp : String? = nil,
                 tolerance : Time::Span = DEFAULT_TOLERANCE,
                 now : Time = Time.utc) : Symbol?
        return :bad_signature if secret.nil? || secret.empty? || tolerance < Time::Span.zero
        return :missing_header if signature.nil? || signature.empty?

        case scheme
        when :stripe
          Signature.check(body, signature, secret, tolerance: tolerance, now: now)
        when :github
          verify_github(body, secret, signature)
        when :shopify
          verify_shopify(body, secret, signature)
        when :slack
          verify_slack(body, secret, signature, timestamp, tolerance, now)
        when :generic
          verify_generic(body, secret, signature, timestamp, tolerance, now)
        else
          raise ArgumentError.new("Unknown webhook scheme #{scheme.inspect}")
        end
      end

      private def verify_github(body : String, secret : String, signature : String) : Symbol?
        prefix = "sha256="
        return :bad_signature unless signature.starts_with?(prefix)
        candidate = signature[prefix.size..]
        expected = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, body)
        compare(expected, candidate.downcase)
      end

      private def verify_shopify(body : String, secret : String, signature : String) : Symbol?
        expected = Base64.strict_encode(
          OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, secret, body)
        )
        compare(expected, signature)
      end

      private def verify_slack(body : String, secret : String, signature : String,
                               timestamp : String?, tolerance : Time::Span,
                               now : Time) : Symbol?
        return :missing_header if timestamp.nil? || timestamp.empty?
        seconds = timestamp.to_i64?
        return :bad_signature unless seconds
        return :expired if (seconds - now.to_unix).abs > tolerance.total_seconds
        prefix = "v0="
        return :bad_signature unless signature.starts_with?(prefix)
        candidate = signature[prefix.size..]
        expected = OpenSSL::HMAC.hexdigest(
          OpenSSL::Algorithm::SHA256, secret, "v0:#{timestamp}:#{body}"
        )
        compare(expected, candidate.downcase)
      end

      private def verify_generic(body : String, secret : String, signature : String,
                                 timestamp : String?, tolerance : Time::Span,
                                 now : Time) : Symbol?
        if timestamp
          seconds = timestamp.to_i64?
          return :bad_signature unless seconds
          return :expired if (seconds - now.to_unix).abs > tolerance.total_seconds
        end
        digest = OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, secret, body)
        expected_hex = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, body)
        if signature.starts_with?("sha256=")
          candidate = signature[7..].downcase
          return compare(expected_hex, candidate)
        end
        return if compare(expected_hex, signature.downcase).nil?
        compare(Base64.strict_encode(digest), signature)
      end

      private def compare(expected : String, candidate : String) : Symbol?
        if Crypto::Subtle.constant_time_compare(expected, candidate)
          nil
        else
          :bad_signature
        end
      end
    end
  end
end
