# Altair — the batteries-included web framework for Crystal.
#
# Specs for `Altair::Webhooks::Verifier`: signature checks tied to one-shot
# replay protection, the generic `InvalidSignature` error, and safe use of
# a single verifier from concurrent fibers.
require "../spec_helper"
require "../../src/altair/webhooks/verifier"

private def verifier_secret : String
  "a-webhook-testing-secret"
end

private def signed(payload : String, secret = verifier_secret, timestamp = Time.utc) : String
  Altair::Webhooks::Signature.sign(payload, secret, timestamp)
end

describe Altair::Webhooks::Verifier do
  it "verifies a signed payload once" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: Altair::Webhooks::ReplayCache.new)
    header = signed("payload")
    verifier.verify("payload", header).should be_true
    verifier.verify("payload", header).should be_false
  end

  it "rejects a replayed delivery by default" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret)
    header = signed("payload")
    verifier.verify("payload", header).should be_true
    verifier.verify("payload", header).should be_false
  end

  it "raises a generic InvalidSignature error" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret)
    header = signed("payload")
    error = expect_raises(Altair::Webhooks::InvalidSignature) { verifier.verify!("payload!", header) }
    error.should be_a(Altair::Error)
    message = error.message.not_nil!
    message.should eq("Webhook signature is invalid")
    message.should_not contain(verifier_secret)
    message.should_not contain(header)
    message.should_not contain("payload!")
  end

  it "raises on a replay" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: Altair::Webhooks::ReplayCache.new)
    header = signed("payload")
    verifier.verify!("payload", header).should be_true
    expect_raises(Altair::Webhooks::InvalidSignature) { verifier.verify!("payload", header) }
  end

  it "rejects a wrong secret, tampered payload and stale timestamp" do
    header = signed("payload")
    wrong_secret = Altair::Webhooks::Verifier.new("another-secret")
    stale = Altair::Webhooks::Verifier.new(verifier_secret, tolerance: 1.minute)
    old_header = signed("payload", verifier_secret, Time.utc - 1.hour)

    wrong_secret.verify("payload", header).should be_false
    Altair::Webhooks::Verifier.new(verifier_secret).verify("payload!", header).should be_false
    stale.verify("payload", old_header).should be_false
  end

  it "does not consume a replay slot for an invalid signature" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: Altair::Webhooks::ReplayCache.new)
    header = signed("payload")
    verifier.verify("tampered", header).should be_false
    verifier.verify("payload", header).should be_true
  end

  it "shares replay protection between verifiers that share a cache" do
    cache = Altair::Webhooks::ReplayCache.new
    first = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: cache)
    second = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: cache)
    header = signed("payload")

    first.verify("payload", header).should be_true
    second.verify("payload", header).should be_false
  end

  it "accepts different payloads with the same timestamp" do
    cache = Altair::Webhooks::ReplayCache.new
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: cache)
    verifier.verify("first", signed("first")).should be_true
    verifier.verify("second", signed("second")).should be_true
    cache.size.should eq(2)
  end

  it "raises for an empty secret" do
    expect_raises(ArgumentError) { Altair::Webhooks::Verifier.new("") }
  end

  it "is safe to share across fibers" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: Altair::Webhooks::ReplayCache.new(16))
    results = Channel(Bool).new(8)
    8.times do |number|
      payload = "payload-#{number}"
      spawn { results.send(verifier.verify(payload, signed(payload))) }
    end
    accepted = 8.times.count { results.receive }
    accepted.should eq(8)
  end

  it "accepts a duplicated signature from concurrent fibers only once" do
    verifier = Altair::Webhooks::Verifier.new(verifier_secret, replay_cache: Altair::Webhooks::ReplayCache.new)
    header = signed("payload")
    results = Channel(Bool).new(8)
    8.times { spawn { results.send(verifier.verify("payload", header)) } }
    accepted = 8.times.count { results.receive }
    accepted.should eq(1)
  end
end
