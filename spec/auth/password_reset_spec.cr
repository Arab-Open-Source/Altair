# Altair — the batteries-included web framework for Crystal.
#
# Specs for the password-reset token lifecycle: random raw tokens, stored
# digests only, expiry, and constant-time matching.
require "../spec_helper"

describe Altair::Auth::PasswordReset do
  it "generates a random token and stores its digest" do
    raw, digest = Altair::Auth::PasswordReset.generate
    raw.should_not be_empty
    digest.should eq(Altair::Auth::PasswordReset.digest(raw))
    Altair::Auth::PasswordReset.generate[0].should_not eq(raw)
  end

  it "accepts a matching unexpired token" do
    raw, digest = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(digest, Time.utc, raw).should be_true
  end

  it "rejects an expired token" do
    _raw, digest = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(digest, Time.utc - 1.hour, _raw).should be_false
  end

  it "rejects a wrong or empty token" do
    _raw, digest = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(digest, Time.utc, "wrong").should be_false
    Altair::Auth::PasswordReset.valid?(digest, Time.utc, "").should be_false
  end

  it "rejects a missing digest or issue time" do
    raw, _ = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(nil, Time.utc, raw).should be_false
    Altair::Auth::PasswordReset.valid?("digest", nil, raw).should be_false
  end

  it "rejects a token issued in the future" do
    raw, digest = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(digest, Time.utc + 1.hour, raw).should be_false
  end

  it "honors a custom TTL" do
    raw, digest = Altair::Auth::PasswordReset.generate
    Altair::Auth::PasswordReset.valid?(digest, Time.utc, raw, ttl: 0.seconds).should be_false
  end
end
