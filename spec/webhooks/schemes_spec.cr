# Altair — the batteries-included web framework for Crystal.
#
# Contract-style specs for provider webhook signature schemes: Stripe,
# GitHub, Shopify, Slack and generic HMAC, including exact header formats,
# timestamps, failure reasons and constant-time comparison.
require "../spec_helper"
require "../../src/altair/webhooks/schemes"
require "base64"
require "openssl/hmac"

private def schemes_secret : String
  "whsec_scheme_test_secret"
end

private def stripe_header(body : String, secret : String = schemes_secret,
                          timestamp : Time = Time.utc) : String
  digest = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, "#{timestamp.to_unix}.#{body}")
  "t=#{timestamp.to_unix},v1=#{digest}"
end

describe Altair::Webhooks::Schemes do
  it "verifies Stripe headers and distinguishes expired timestamps" do
    body = %({"id":"evt_1"})
    now = Time.unix(1_700_000_000)
    header = Altair::Webhooks::Signature.sign(body, schemes_secret, now)

    Altair::Webhooks::Schemes.verify(body, schemes_secret, :stripe, header, now: now).should be_nil
    Altair::Webhooks::Schemes.verify(body, "another-secret", :stripe, header, now: now).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body + " ", schemes_secret, :stripe, header, now: now).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :stripe, nil, now: now).should eq(:missing_header)

    expired = Altair::Webhooks::Signature.sign(body, schemes_secret, now - 6.minutes)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :stripe, expired, now: now).should eq(:expired)

    future = Altair::Webhooks::Signature.sign(body, schemes_secret, now + 6.minutes)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :stripe, future, now: now).should eq(:expired)

    malformed = "t=#{now.to_unix},v1=not-hex"
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :stripe, malformed, now: now).should eq(:bad_signature)
  end

  it "verifies GitHub sha256 headers, including the documented example vector" do
    secret = "It's a Secret to Everybody"
    body = "Hello, World!"
    header = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"

    Altair::Webhooks::Schemes.verify(body, secret, :github, header).should be_nil
    Altair::Webhooks::Schemes.verify("Hello, World", secret, :github, header).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, "another-secret", :github, header).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, secret, :github, nil).should eq(:missing_header)

    malformed = "sha1=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
    Altair::Webhooks::Schemes.verify(body, secret, :github, malformed).should eq(:bad_signature)
  end

  it "verifies Shopify base64 headers" do
    body = %({"gid":"gid://shopify/Order/1"})
    header = Base64.strict_encode(OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, schemes_secret, body))

    Altair::Webhooks::Schemes.verify(body, schemes_secret, :shopify, header).should be_nil
    Altair::Webhooks::Schemes.verify(body + "!", schemes_secret, :shopify, header).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, "another-secret", :shopify, header).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :shopify, nil).should eq(:missing_header)
  end

  it "verifies Slack v0 signatures with timestamp tolerance" do
    body = "token=abc"
    now = Time.unix(1_700_000_000)
    timestamp = now.to_unix.to_s
    signature = "v0=" + OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, schemes_secret, "v0:#{timestamp}:#{body}")

    Altair::Webhooks::Schemes.verify(body, schemes_secret, :slack, signature, timestamp, now: now).should be_nil
    Altair::Webhooks::Schemes.verify(body, "another-secret", :slack, signature, timestamp, now: now).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body + "!", schemes_secret, :slack, signature, timestamp, now: now).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :slack, signature, nil, now: now).should eq(:missing_header)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :slack, signature, "not-a-timestamp", now: now).should eq(:bad_signature)

    expired_timestamp = (now - 6.minutes).to_unix.to_s
    expired_signature = "v0=" + OpenSSL::HMAC.hexdigest(
      OpenSSL::Algorithm::SHA256, schemes_secret, "v0:#{expired_timestamp}:#{body}"
    )
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :slack, expired_signature, expired_timestamp, now: now).should eq(:expired)
  end

  it "verifies generic HMAC headers with optional timestamp tolerance" do
    body = "payload"
    now = Time.unix(1_700_000_000)
    hex = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, schemes_secret, body)
    base64 = Base64.strict_encode(OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, schemes_secret, body))

    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, hex).should be_nil
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, "sha256=#{hex}").should be_nil
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, base64).should be_nil
    Altair::Webhooks::Schemes.verify(body, "another-secret", :generic, hex).should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, "not-a-signature").should eq(:bad_signature)
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, nil).should eq(:missing_header)

    timestamp = now.to_unix.to_s
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, hex, timestamp, now: now).should be_nil
    expired = (now - 6.minutes).to_unix.to_s
    Altair::Webhooks::Schemes.verify(body, schemes_secret, :generic, hex, expired, now: now).should eq(:expired)
  end

  it "rejects an unknown scheme" do
    expect_raises(ArgumentError, /Unknown webhook scheme/) do
      Altair::Webhooks::Schemes.verify("body", schemes_secret, :unknown, "sig")
    end
  end

  it "uses constant-time comparison for every signature check" do
    root = File.join(__DIR__, "..", "..", "src", "altair", "webhooks")
    File.read(File.join(root, "schemes.cr")).should contain("Crypto::Subtle.constant_time_compare")
    File.read(File.join(root, "signature.cr")).should contain("Crypto::Subtle.constant_time_compare")
  end
end

describe Altair::Webhooks::Signature do
  it "reports failure reasons through check" do
    body = "payload"
    now = Time.unix(1_700_000_000)
    header = Altair::Webhooks::Signature.sign(body, schemes_secret, now)

    Altair::Webhooks::Signature.check(body, header, schemes_secret, now: now).should be_nil
    Altair::Webhooks::Signature.check(body, nil, schemes_secret, now: now).should eq(:missing_header)
    Altair::Webhooks::Signature.check("other", header, schemes_secret, now: now).should eq(:bad_signature)
    expired = Altair::Webhooks::Signature.sign(body, schemes_secret, now - 6.minutes)
    Altair::Webhooks::Signature.check(body, expired, schemes_secret, now: now).should eq(:expired)
  end
end

describe Altair::Webhooks::InvalidSignature do
  it "carries a failure reason without exposing secrets" do
    expired = Altair::Webhooks::InvalidSignature.for(:expired)
    expired.reason.should eq(:expired)
    expired.message.not_nil!.should contain("expired")

    missing = Altair::Webhooks::InvalidSignature.for(:missing_header)
    missing.reason.should eq(:missing_header)
    missing.message.not_nil!.should contain("missing")

    bad = Altair::Webhooks::InvalidSignature.for(:bad_signature)
    bad.reason.should eq(:bad_signature)
    bad.message.should eq("Webhook signature is invalid")
  end
end
