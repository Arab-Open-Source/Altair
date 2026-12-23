# Altair — the record connection layer.
#
# Specs for the connection wrapper: opening from the application config,
# executing statements with bound parameters, the last-insert-id path and
# the instrumentation hook every query passes through.
require "../spec_helper"

private def spec_connection : Altair::Record::Connection
  conn = Altair::Record.connection_for(SpecApp.instance)
  conn.exec("DROP TABLE IF EXISTS widgets")
  conn.exec("CREATE TABLE widgets (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL)")
  conn
end

# A connection allowed to grow beyond the single-connection test pool, so
# concurrent transactions each get their own pooled connection. The pool is
# fully warm (initial = idle = max) so the leak assertions below can compare
# open versus idle counts exactly.
private def concurrent_connection : Altair::Record::Connection
  app = SpecApp.instance
  original = {
    initial: app.config.db_initial_pool_size,
    max:     app.config.db_max_pool_size,
    idle:    app.config.db_max_idle_pool_size,
  }
  app.config.db_initial_pool_size = 16
  app.config.db_max_pool_size = 16
  app.config.db_max_idle_pool_size = 16
  begin
    conn = Altair::Record.connection_for(app)
    conn.exec("DROP TABLE IF EXISTS widgets")
    conn.exec("CREATE TABLE widgets (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL)")
    conn
  ensure
    app.config.db_initial_pool_size = original[:initial]
    app.config.db_max_pool_size = original[:max]
    app.config.db_max_idle_pool_size = original[:idle]
  end
end

# Whether the backend allows several concurrent writers across connections.
# SQLite is single-writer, so true concurrency is only possible on a server
# database (PostgreSQL). Global hook state is isolated centrally by
# `spec_helper` — see the adapter-contract suite.
private def parallel_writers?(conn : Altair::Record::Connection) : Bool
  !conn.adapter.class.name.includes?("SQLite")
end

describe Altair::Record::Connection do
  it "opens a connection from the application config" do
    conn = Altair::Record.connection_for(SpecApp.instance)
    conn.database.is_a?(DB::Database).should be_true
    conn.close
  end

  it "passes the application's pool settings into the database pool" do
    app = SpecApp.instance
    original = {
      initial: app.config.db_initial_pool_size,
      max:     app.config.db_max_pool_size,
      idle:    app.config.db_max_idle_pool_size,
    }
    app.config.db_initial_pool_size = 2
    app.config.db_max_pool_size = 8
    app.config.db_max_idle_pool_size = 4
    begin
      conn = Altair::Record.connection_for(app)
      stats = conn.database.pool.stats
      stats.max_connections.should eq(8)
      stats.open_connections.should eq(2)
      stats.idle_connections.should eq(2)
    ensure
      conn.try(&.close)
      app.config.db_initial_pool_size = original[:initial]
      app.config.db_max_pool_size = original[:max]
      app.config.db_max_idle_pool_size = original[:idle]
    end
  end

  it "raises a configuration error without a db_url" do
    app = SpecApp.instance
    old_url = app.config.db_url
    app.config.db_url = nil
    begin
      expect_raises(Altair::ConfigurationError, /No database configured/) do
        Altair::Record::Connection.for(app)
      end
    ensure
      app.config.db_url = old_url
    end
  end

  it "executes with bound parameters and reports the last insert id" do
    conn = spec_connection
    begin
      result = conn.exec("INSERT INTO widgets (name) VALUES (?)", "alpha")
      conn.last_insert_id(result).should be > 0
    ensure
      conn.close
    end
  end

  it "queries rows through the block API" do
    conn = spec_connection
    begin
      conn.exec("INSERT INTO widgets (name) VALUES (?)", "alpha")
      names = [] of String
      conn.query("SELECT name FROM widgets ORDER BY id") do |rs|
        rs.each { names << rs.read(String) }
      end
      names.should eq(["alpha"])
    ensure
      conn.close
    end
  end

  it "surfaces a pool timeout when every connection is checked out" do
    options = DB::Pool::Options.new(
      initial_pool_size: 1,
      max_pool_size: 1,
      max_idle_pool_size: 1,
      checkout_timeout: 0.05
    )
    conn = Altair::Record::Connection.new(
      Altair::Record::Adapters::SQLite3.instance,
      "sqlite3://./spec/record/pool-timeout.db",
      options,
      5.seconds
    )
    begin
      conn.exec("CREATE TABLE IF NOT EXISTS timeout_probe (id INTEGER PRIMARY KEY)")
      held = conn.database.checkout
      begin
        expect_raises(DB::PoolTimeout) do
          conn.query_one("SELECT count(*) FROM timeout_probe") { |rs| rs.read(Int64) }
        end
      ensure
        conn.database.release(held)
      end
    ensure
      conn.close
      File.delete?("spec/record/pool-timeout.db")
      File.delete?("spec/record/pool-timeout.db-wal")
      File.delete?("spec/record/pool-timeout.db-shm")
    end
  end

  it "never interpolates values into SQL" do
    conn = spec_connection
    begin
      conn.exec("INSERT INTO widgets (name) VALUES (?)", "a'b; DROP TABLE widgets")
      count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
      count.should eq(1)
    ensure
      conn.close
    end
  end

  it "notifies query hooks with the sql and duration" do
    conn = spec_connection
    seen = [] of String
    begin
      Altair::Record.with_hooks(query: ->(sql : String, _duration : Time::Span) { seen << sql }) do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "beta")
        conn.exec("SELECT COUNT(*) FROM widgets")
      end
      seen.size.should eq(2)
      seen[0].should contain("INSERT INTO widgets")
    ensure
      conn.close
    end
  end

  it "commits a transaction when the block succeeds" do
    conn = spec_connection
    begin
      conn.transaction do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "kept")
      end
      count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
      count.should eq(1)
    ensure
      conn.close
    end
  end

  it "rolls back a transaction when the block raises" do
    conn = spec_connection
    begin
      expect_raises(Exception) do
        conn.transaction do
          conn.exec("INSERT INTO widgets (name) VALUES (?)", "doomed")
          raise "boom"
        end
      end
      count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
      count.should eq(0)
    ensure
      conn.close
    end
  end

  it "isolates concurrent transactions across fibers" do
    conn = concurrent_connection
    unless parallel_writers?(conn)
      pending! "SQLite serializes writers — run this on a server database"
      conn.close
    end
    n = 4
    arrived = Channel(Nil).new
    go = Channel(Nil).new
    completed = Channel(Int32).new

    n.times do |i|
      spawn do
        conn.transaction do
          conn.exec("INSERT INTO widgets (name) VALUES (?)", "fiber-#{i}")
          arrived.send(nil)
          go.receive
        end
        completed.send(1)
      end
    end

    n.times { arrived.receive }
    n.times { go.send(nil) }
    total = 0
    n.times { total += completed.receive }
    total.should eq(n)
    count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
    count.should eq(n)
    conn.close
  end

  it "keeps a rolling-back fiber from rolling back another fiber's work" do
    conn = concurrent_connection
    unless parallel_writers?(conn)
      pending! "SQLite serializes writers — run this on a server database"
      conn.close
    end
    arrived = Channel(Nil).new
    go = Channel(Nil).new
    done = Channel(Int32).new

    # A enters its transaction first and will roll back (raises at the end).
    spawn do
      begin
        conn.transaction do
          conn.exec("INSERT INTO widgets (name) VALUES (?)", "doomed-A")
          arrived.send(nil)
          go.receive
          raise "rollback A"
        end
      rescue
      end
      done.send(1)
    end

    arrived.receive
    # B now starts a transaction while A's transaction is still open. B is
    # independent and must commit its own insert.
    spawn do
      conn.transaction do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "kept-B")
      end
      done.send(1)
    end

    go.send(nil)
    2.times { done.receive }
    count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
    count.should eq(1)
    conn.close
  end

  it "returns every pooled connection after a batch of transactions" do
    conn = concurrent_connection
    begin
      32.times do
        conn.transaction do
          conn.exec("INSERT INTO widgets (name) VALUES (?)", "row")
        end
      end
      stats = conn.database.pool.stats
      stats.open_connections.should eq(16)
      stats.idle_connections.should eq(16)
    ensure
      conn.close
    end
  end

  it "runs checkout hooks around a connection acquisition, preserving its value" do
    conn = spec_connection
    around = 0
    Altair::Record.with_hooks(checkout: ->(run : Proc(Nil)) {
      around += 1
      run.call
    }) do
      count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
      count.should eq(0)
    end
    around.should eq(1)
    conn.close
  end

  it "wraps a transaction once as a single acquisition, not once per statement" do
    conn = spec_connection
    around = 0
    Altair::Record.with_hooks(checkout: ->(run : Proc(Nil)) {
      around += 1
      run.call
    }) do
      conn.transaction do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "one")
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "two")
      end
    ensure
      conn.close
    end
    around.should eq(1)
  end

  it "does not re-wrap statements inside an active transaction" do
    conn = spec_connection
    around = 0
    Altair::Record.with_hooks(checkout: ->(run : Proc(Nil)) {
      around += 1
      run.call
    }) do
      conn.transaction do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "one")
        count = conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
        count.should eq(1)
      end
    ensure
      conn.close
    end
    around.should eq(1)
  end

  it "reports granular timing through query events with operation and adapter" do
    conn = spec_connection
    events = [] of Altair::Record::QueryEvent
    Altair::Record.with_hooks(query_event: ->(e : Altair::Record::QueryEvent) { events << e }) do
      conn.exec("INSERT INTO widgets (name) VALUES (?)", "evt")
      conn.query_one("SELECT name FROM widgets WHERE name = ?", "evt") { |rs| rs.read(String) }
    ensure
      conn.close
    end
    events.size.should eq(2)
    events[0].operation.should eq(Altair::Record::QueryEvent::Operation::Insert)
    events[1].operation.should eq(Altair::Record::QueryEvent::Operation::Query)
    events[0].adapter.should contain("SQLite")
    events.each do |e|
      e.success?.should be_true
      e.sql_time.should be >= Time::Span::ZERO
      e.total.should eq(e.checkout_wait + e.sql_time + e.decode_time)
    end
  end

  it "records zero checkout wait for statements inside a transaction" do
    conn = spec_connection
    events = [] of Altair::Record::QueryEvent
    Altair::Record.with_hooks(query_event: ->(e : Altair::Record::QueryEvent) { events << e }) do
      conn.transaction do
        conn.exec("INSERT INTO widgets (name) VALUES (?)", "txn")
        conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }
      end
    ensure
      conn.close
    end
    events.should_not be_empty
    events.all?(&.checkout_wait.zero?).should be_true
  end

  it "keeps transaction decode time out of sql time" do
    conn = spec_connection
    events = [] of Altair::Record::QueryEvent
    Altair::Record.with_hooks(query_event: ->(e : Altair::Record::QueryEvent) { events << e }) do
      conn.transaction do
        conn.query_one("SELECT COUNT(*) FROM widgets") do |rs|
          sleep 25.milliseconds
          rs.read(Int64)
        end
      end
    ensure
      conn.close
    end
    events.size.should eq(1)
    events[0].decode_time.should be > events[0].sql_time
  end

  it "notifies query-event hooks when a statement fails, without a leak" do
    conn = spec_connection
    events = [] of Altair::Record::QueryEvent
    Altair::Record.with_hooks(query_event: ->(e : Altair::Record::QueryEvent) { events << e }) do
      expect_raises(Exception) do
        # Inserting NULL into a NOT NULL column violates the constraint.
        conn.exec("INSERT INTO widgets (name) VALUES (?)", nil)
      end
      # The failed statement's connection returned to the pool and a fresh
      # statement still works on it.
      stats = conn.database.pool.stats
      stats.idle_connections.should eq(stats.open_connections)
      conn.query_one("SELECT COUNT(*) FROM widgets") { |rs| rs.read(Int64) }.should eq(0)
    ensure
      # Closing a SQLite pool re-raises the last failed statement's residual
      # error on finalize — a crystal-sqlite3 quirk independent of Altair
      # that happens on the legacy path too. Tolerate it here.
      begin
        conn.close
      rescue SQLite3::Exception
      end
    end
    failing = events.find { |e| !e.success? }
    failing.should_not be_nil
    failing.not_nil!.operation.should eq(Altair::Record::QueryEvent::Operation::Insert)
  end

  it "measures decode time across query rows" do
    conn = spec_connection
    conn.exec("DELETE FROM widgets")
    3.times { |i| conn.exec("INSERT INTO widgets (name) VALUES (?)", "row#{i}") }
    events = [] of Altair::Record::QueryEvent
    Altair::Record.with_hooks(query_event: ->(e : Altair::Record::QueryEvent) { events << e }) do
      conn.query("SELECT name FROM widgets") { |rs| rs.each { rs.read(String) } }
    ensure
      conn.close
    end
    events.size.should eq(1)
    events[0].decode_time.should be >= Time::Span::ZERO
    events[0].success?.should be_true
  end

  it "exposes on-demand pool statistics" do
    conn = spec_connection
    begin
      stats = conn.pool_stats
      stats.not_nil!.open_connections.should be > 0
      stats.not_nil!.idle_connections.should eq(stats.not_nil!.open_connections)
    ensure
      conn.close
    end
  end

  it "shares one cached connection across concurrent first touch" do
    Altair.application_instance = SpecApp.instance
    Altair::Record.close_connection
    results = Channel(Altair::Record::Connection).new
    n = 16
    n.times do
      spawn { results.send(Altair::Record.connection) }
    end
    first = results.receive
    (n - 1).times do
      results.receive.should be(first)
    end
    Altair::Record.close_connection
  end

  describe "#sql_template" do
    it "builds a template once and returns the same string on later calls" do
      conn = spec_connection
      built = 0
      3.times do
        conn.sql_template("spec#once") do
          built += 1
          "SELECT 1"
        end
      end
      built.should eq(1)
    end

    it "keeps templates with different keys apart" do
      conn = spec_connection
      conn.sql_template("spec#a") { "SELECT 1" }
      conn.sql_template("spec#b") { "SELECT 2" }
      conn.sql_template("spec#a").should eq("SELECT 1")
      conn.sql_template("spec#b").should eq("SELECT 2")
    end

    it "does not share templates between connections" do
      first = spec_connection
      second = Altair::Record.connection_for(SpecApp.instance)
      begin
        first.sql_template("spec#fresh") { "SELECT 1" }
        second.sql_template("spec#fresh") { "SELECT 2" }
        second.sql_template("spec#fresh").should eq("SELECT 2")
        first.sql_template("spec#fresh").should eq("SELECT 1")
      ensure
        second.close
      end
    end

    it "tracks hits and misses on the template cache" do
      conn = spec_connection
      before = conn.sql_template_metrics
      conn.sql_template("spec#metrics") { "SELECT 1" }
      conn.sql_template("spec#metrics") { "SELECT 1" }
      conn.sql_template("spec#metrics") { "SELECT 1" }
      after = conn.sql_template_metrics
      (after[:misses] - before[:misses]).should eq(1)
      (after[:hits] - before[:hits]).should eq(2)
    end

    it "evicts the least-recently-used template at capacity" do
      cache = Altair::Support::LRUCache(String, String).new(2)
      cache.put("a", "1")
      cache.put("b", "2")
      cache.get("a")      # a is now most recently used
      cache.put("c", "3") # evicts b
      cache.get("b").should be_nil
      cache.get("a").should eq("1")
      cache.get("c").should eq("3")
      cache.metrics[:evictions].should eq(1)
    end
  end
end
