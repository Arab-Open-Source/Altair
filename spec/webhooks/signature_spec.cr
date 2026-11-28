# Altair — the batteries-included web framework for Crystal.
#
# Specs for `Altair::Webhooks::Signature`: round-tripping a signed header,
# rejecting tampered payloads, wrong secrets, skewed timestamps and
# malformed headers, and accepting any one of several candidate digests.
require "../spec_helper"
require "../../src/altair/webhooks/signature"

private def signing_time : Time
  Time.unix(1_700_000_000)
end

private def signing_secret : String
  "a-webhook-testing-secret"
end

private def signature_part(header : String) : String
  header.split(',').last.split('=', 2).last
end

describe Altair::Webhooks::Signature do
  it "signs and verifies a payload" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    header.should eq("t=1700000000,v1=#{signature_part(header)}")
    Altair::Webhooks::Signature.valid?("payload", header, signing_secret, now: signing_time).should be_true
  end

  it "rejects a wrong secret" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    Altair::Webhooks::Signature.valid?("payload", header, "another-secret", now: signing_time).should be_false
  end

  it "rejects a tampered payload" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    Altair::Webhooks::Signature.valid?("payload!", header, signing_secret, now: signing_time).should be_false
  end

  it "accepts timestamps at the tolerance boundary in both directions" do
    old = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time - 5.minutes)
    recent = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time + 5.minutes)
    Altair::Webhooks::Signature.valid?("payload", old, signing_secret, now: signing_time).should be_true
    Altair::Webhooks::Signature.valid?("payload", recent, signing_secret, now: signing_time).should be_true
  end

  it "rejects stale and future timestamps" do
    old = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time - 6.minutes)
    future = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time + 6.minutes)
    Altair::Webhooks::Signature.valid?("payload", old, signing_secret, now: signing_time).should be_false
    Altair::Webhooks::Signature.valid?("payload", future, signing_secret, now: signing_time).should be_false
  end

  it "honors a custom tolerance" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time - 30.seconds)
    Altair::Webhooks::Signature.valid?("payload", header, signing_secret, tolerance: 1.minute, now: signing_time).should be_true
    Altair::Webhooks::Signature.valid?("payload", header, signing_secret, tolerance: 10.seconds, now: signing_time).should be_false
  end

  it "rejects malformed headers" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    seconds = signing_time.to_unix
    digest = signature_part(header)
    non_hex = "t=#{seconds},v1=not-a-signature"
    [
      "",
      "v1=#{digest}",
      "t=#{seconds}",
      "t=not-a-timestamp,v1=#{digest}",
      "t=#{seconds},t=#{seconds},v1=#{digest}",
      "t=#{seconds},v1",
      non_hex,
      "t=#{seconds},v1=#{digest},orphan",
      "t=#{seconds},v1=#{digest}\r\nX-Injected: yes",
      "t=#{seconds},v1=#{digest}\nX-Injected: yes",
    ].each do |candidate|
      Altair::Webhooks::Signature.valid?("payload", candidate, signing_secret, now: signing_time).should be_false
    end
  end

  it "accepts a header when any v1 entry matches" do
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    wrong = signature_part(Altair::Webhooks::Signature.sign("payload", "another-secret", signing_time))
    seconds = signing_time.to_unix
    digest = signature_part(header)

    Altair::Webhooks::Signature.valid?("payload", "t=#{seconds},v1=#{wrong},v1=#{digest}", signing_secret, now: signing_time).should be_true
    Altair::Webhooks::Signature.valid?("payload", "t=#{seconds},v1=#{digest},v1=#{wrong}", signing_secret, now: signing_time).should be_true
    Altair::Webhooks::Signature.valid?("payload", "t=#{seconds},v0=ignored,v1=#{digest}", signing_secret, now: signing_time).should be_true
    Altair::Webhooks::Signature.valid?("payload", "t=#{seconds},v1=#{wrong}", signing_secret, now: signing_time).should be_false
  end

  it "rejects empty secrets" do
    expect_raises(ArgumentError) { Altair::Webhooks::Signature.sign("payload", "", signing_time) }
    header = Altair::Webhooks::Signature.sign("payload", signing_secret, signing_time)
    Altair::Webhooks::Signature.valid?("payload", header, "", now: signing_time).should be_false
  end
end
