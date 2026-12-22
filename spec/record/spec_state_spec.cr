# Altair — the batteries-included web framework for Crystal.
#
# Specs for the spec harness's central global-state reset: hooks, the N+1
# detector, the admission gate and jobs test mode are cleared between
# examples and environment-owned hooks are re-armed through the same path
# `RequestHandler` uses.
require "../spec_helper"

describe "SpecState global reset" do
  it "clears hooks, detector, gate and jobs test mode" do
    Altair::Record.on_query(id: :leaked) { |_sql, _duration| }
    Altair::Record::NDetector.enable(Altair::Env::Development, true, 3)
    Altair::Record::PermitGate.enable(1)
    Altair::Jobs::Queue.test_mode = true

    SpecState.reset!

    Altair::Jobs::Queue.test_mode?.should be_false
    Altair::Record.hook_registered?(:query, id: :leaked).should be_false
    Altair::Record::NDetector.enabled?.should be_false
    Altair::Record::PermitGate.enabled?.should be_false
    Altair::Record.hook_count(:query).should eq(0)
    Altair::Record.hook_count(:checkout).should eq(0)
  end

  it "re-arms environment-owned hooks from the current config" do
    previous_env = Altair.env
    app = SpecApp.instance
    previous_limit = app.config.db_max_active_queries
    previous_detect = app.config.detect_n_plus_one?
    previous_threshold = app.config.n_plus_one_threshold
    begin
      Altair.env = Altair::Env::Development
      app.config.db_max_active_queries = 2
      app.config.detect_n_plus_one = true
      app.config.n_plus_one_threshold = 4

      SpecState.reset!

      Altair::Record::NDetector.enabled?.should be_true
      Altair::Record::PermitGate.enabled?.should be_true
      Altair::Record.hook_registered?(:query, id: Altair::Record::NDetector::HOOK_ID).should be_true
      Altair::Record.hook_registered?(:checkout, id: Altair::Record::PermitGate::HOOK_ID).should be_true
      Altair::Record.hook_count(:query).should eq(1)
      Altair::Record.hook_count(:checkout).should eq(1)
    ensure
      Altair.env = previous_env
      app.config.db_max_active_queries = previous_limit
      app.config.detect_n_plus_one = previous_detect
      app.config.n_plus_one_threshold = previous_threshold
      SpecState.reset!
    end
  end

  it "skips the reset inside without_reset" do
    Altair::Jobs::Queue.test_mode = true
    Altair::Record.on_query(id: :kept) { |_sql, _duration| }

    SpecState.without_reset do
      SpecState.reset!
      Altair::Jobs::Queue.test_mode?.should be_true
      Altair::Record.hook_registered?(:query, id: :kept).should be_true
    end

    SpecState.skip_reset?.should be_false
    SpecState.reset!
    Altair::Jobs::Queue.test_mode?.should be_false
    Altair::Record.hook_registered?(:query, id: :kept).should be_false
  end
end
