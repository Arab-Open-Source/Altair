# Altair — the batteries-included web framework for Crystal.
#
# Specs for the record-layer hook registry: scoped `with_hooks`
# registration with restore guarantees (including on raise), named
# registration and removal, id replacement, and clear removal errors.
# These examples drive the raw registration API directly on purpose and
# clean up through `with_clean_hooks`.
require "../spec_helper"

private def with_clean_hooks(&block : -> Nil) : Nil
  begin
    block.call
  ensure
    Altair::Record.clear_handlers!
  end
end

describe "Altair::Record hook registry" do
  it "runs with_hooks handlers and restores the previous table even on raise" do
    with_clean_hooks do
      prior = 0
      inside = 0
      Altair::Record.on_query(id: :prior) { |_sql, _duration| prior += 1 }
      before_query = Altair::Record.hook_count(:query)

      value = Altair::Record.with_hooks(
        query: ->(_sql : String, _duration : Time::Span) { inside += 1 }
      ) do
        Altair::Record.hook_count(:query).should eq(before_query + 1)
        Altair::Record.notify_query("SELECT 1", 1.millisecond)
        7
      end
      value.should eq(7)
      Altair::Record.hook_count(:query).should eq(before_query)
      Altair::Record.hook_registered?(:query, id: :prior).should be_true

      Altair::Record.notify_query("SELECT 2", 1.millisecond)
      prior.should eq(2)
      inside.should eq(1)

      expect_raises(Exception, "boom") do
        Altair::Record.with_hooks(
          checkout: ->(run : Proc(Nil)) { run.call },
          query: ->(_sql : String, _duration : Time::Span) { inside += 1 },
          query_event: ->(_event : Altair::Record::QueryEvent) { }
        ) do
          Altair::Record.hook_count(:query).should eq(before_query + 1)
          Altair::Record.hook_count(:checkout).should eq(1)
          raise "boom"
        end
      end
      Altair::Record.hook_count(:query).should eq(before_query)
      Altair::Record.hook_count(:query_event).should eq(0)
      Altair::Record.hook_count(:checkout).should eq(0)

      Altair::Record.notify_query("SELECT 3", 1.millisecond)
      prior.should eq(3)
      inside.should eq(1)
    end
  end

  it "scopes query-event and checkout handlers to the block" do
    with_clean_hooks do
      events = 0
      checkouts = 0
      Altair::Record.with_hooks(
        checkout: ->(run : Proc(Nil)) { checkouts += 1; run.call },
        query_event: ->(_event : Altair::Record::QueryEvent) { events += 1 }
      ) do
        Altair::Record.run_checkout_hooks { }.should be_nil
        Altair::Record.notify_query_event(
          "SELECT 1", "SQLite", Altair::Record::QueryEvent::Operation::Query,
          0.milliseconds, 1.millisecond, 0.milliseconds, true
        )
      end

      checkouts.should eq(1)
      events.should eq(1)
      Altair::Record.checkout_hooks?.should be_false
      Altair::Record.query_event_handlers?.should be_false
      Altair::Record.run_checkout_hooks { 5 }.should eq(5)
    end
  end

  it "replaces a named hook in place and removes it by id" do
    with_clean_hooks do
      first = 0
      second = 0
      Altair::Record.on_query(id: :counter) { |_sql, _duration| first += 1 }
      Altair::Record.on_query(id: :counter) { |_sql, _duration| second += 1 }
      Altair::Record.hook_count(:query).should eq(1)

      Altair::Record.notify_query("SELECT 1", 1.millisecond)
      first.should eq(0)
      second.should eq(1)

      Altair::Record.remove_hook(:query, id: :counter)
      Altair::Record.hook_registered?(:query, id: :counter).should be_false
      Altair::Record.hook_count(:query).should eq(0)
    end
  end

  it "raises a clear error when removing a missing id or unknown kind" do
    with_clean_hooks do
      error = expect_raises(ArgumentError) do
        Altair::Record.remove_hook(:checkout, id: :missing)
      end
      error.message.not_nil!.should contain("checkout")
      error.message.not_nil!.should contain("missing")

      expect_raises(ArgumentError, /Unknown hook kind/) do
        Altair::Record.remove_hook(:bogus, id: :missing)
      end
    end
  end

  it "preserves unnamed hooks when removing a named one" do
    with_clean_hooks do
      unnamed = 0
      Altair::Record.on_query { |_sql, _duration| unnamed += 1 }
      Altair::Record.on_query(id: :temp) { |_sql, _duration| }
      Altair::Record.hook_count(:query).should eq(2)

      Altair::Record.remove_hook(:query, id: :temp)
      Altair::Record.hook_count(:query).should eq(1)
      Altair::Record.notify_query("SELECT 1", 1.millisecond)
      unnamed.should eq(1)
    end
  end
end
