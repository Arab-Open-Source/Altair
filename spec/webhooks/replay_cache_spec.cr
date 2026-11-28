# Altair — the in-memory webhook replay cache.
#
# Specs for `Altair::Webhooks::ReplayCache`: one-shot keys, expiry and
# pruning, the entry bound, clearing, and atomic consumption under
# concurrent fibers.
require "../spec_helper"
require "../../src/altair/webhooks/replay_cache"

private def later : Time
  Time.utc + 1.hour
end

describe Altair::Webhooks::ReplayCache do
  it "consumes a key once" do
    cache = Altair::Webhooks::ReplayCache.new
    cache.consume("key", later).should be_true
    cache.consume("key", later).should be_false
    cache.consume("other", later).should be_true
  end

  it "lets an expired key be consumed again" do
    cache = Altair::Webhooks::ReplayCache.new
    cache.consume("key", Time.utc - 1.second).should be_true
    cache.consume("key", later).should be_true
  end

  it "prunes expired entries when it reaches capacity" do
    cache = Altair::Webhooks::ReplayCache.new(2)
    cache.consume("old", Time.utc - 1.minute).should be_true
    cache.consume("live", later).should be_true
    cache.consume("new", later).should be_true
    cache.size.should eq(2)
    cache.consume("old", later).should be_true
    cache.size.should eq(2)
  end

  it "evicts the oldest live entry to stay bounded" do
    cache = Altair::Webhooks::ReplayCache.new(3)
    %w[a b c d].each { |key| cache.consume(key, later).should be_true }
    cache.size.should eq(3)
    cache.consume("a", later).should be_true
    cache.consume("c", later).should be_false
  end

  it "clears all keys" do
    cache = Altair::Webhooks::ReplayCache.new
    cache.consume("key", later).should be_true
    cache.clear
    cache.size.should eq(0)
    cache.consume("key", later).should be_true
  end

  it "rejects a non-positive capacity" do
    expect_raises(ArgumentError) { Altair::Webhooks::ReplayCache.new(0) }
  end

  it "consumes a shared key exactly once across concurrent fibers" do
    cache = Altair::Webhooks::ReplayCache.new
    results = Channel(Bool).new(24)
    24.times { spawn { results.send(cache.consume("same-key", later)) } }
    accepted = 24.times.count { results.receive }
    accepted.should eq(1)
    cache.size.should eq(1)
  end

  it "accepts distinct keys concurrently" do
    cache = Altair::Webhooks::ReplayCache.new(64)
    results = Channel(Bool).new(16)
    16.times do |number|
      key = "key-#{number}"
      spawn { results.send(cache.consume(key, later)) }
    end
    accepted = 16.times.count { results.receive }
    accepted.should eq(16)
    cache.size.should eq(16)
  end
end
