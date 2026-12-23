# Altair — the batteries-included web framework for Crystal.
#
# This file defines the `Altair::Record` module, the ORM layer's public
# entry: the application connection, the query instrumentation hook and
# the migration runner. Models (Phase 4 wave 2) build on top of it.
module Altair
  module Record
    # The application's connection, opened lazily from `config.db_url` on
    # first use. Raises `Altair::ConfigurationError` when no database is
    # configured. The steady path is lock-free: once open, `@@connection` is
    # read directly on every call, so high-concurrency workloads never
    # serialize on the init mutex. The mutex is only taken to open the pool
    # on first touch (double-checked) and to close/reopen it.
    def self.connection : Connection
      conn = @@connection
      return conn if conn
      app = Altair.application_instance
      raise Altair::ConfigurationError.new("No application instance") unless app
      @@connection_lock.synchronize do
        @@connection ||= Connection.for(app)
      end
    end

    # The connection for the given application, used before the instance
    # is set (e.g. by migration runner scripts).
    def self.connection_for(app : Altair::Application) : Connection
      Connection.for(app)
    end

    # Timing details for a single executed statement. Unlike the legacy
    # `on_query` hook — which reports one total duration — the event records
    # how long acquisition vs. execution vs. result-reading each took, so pool
    # or admission wait is never mistaken for SQL time. Values always travel
    # as bind parameters, so the SQL holds no data. An event fires for every
    # statement, whether it completes or raises.
    struct QueryEvent
      # The kind of operation inferred from the statement's leading keyword.
      enum Operation
        Query
        Insert
        Update
        Delete
        Other

        # Maps a SQL string to its operation, based on its leading keyword.
        def self.from_sql(sql : String) : Operation
          prefix = sql.lstrip[0, 8].upcase
          case
          when prefix.starts_with?("INSERT") then Operation::Insert
          when prefix.starts_with?("UPDATE") then Operation::Update
          when prefix.starts_with?("DELETE") then Operation::Delete
          when prefix.starts_with?("SELECT") then Operation::Query
          else                                    Operation::Other
          end
        end
      end

      # The database target that served the statement.
      enum Target
        Primary
        Replica
      end

      getter sql : String
      getter adapter : String
      getter operation : Operation
      getter checkout_wait : Time::Span
      getter sql_time : Time::Span
      getter decode_time : Time::Span
      getter? success : Bool
      getter target : Target

      def initialize(
        @sql : String,
        @adapter : String,
        @operation : Operation,
        @checkout_wait : Time::Span,
        @sql_time : Time::Span,
        @decode_time : Time::Span,
        @success : Bool,
        @target : Target = Target::Primary,
      )
      end

      # The total wall-clock time the statement spanned.
      def total : Time::Span
        checkout_wait + sql_time + decode_time
      end
    end

    private alias QueryHook = Proc(String, Time::Span, Nil)
    private alias QueryEventHook = Proc(QueryEvent, Nil)
    private alias CheckoutHook = Proc(Proc(Nil), Nil)

    private struct HookEntry(T)
      getter id : Symbol?
      getter handler : T

      def initialize(@id : Symbol?, @handler : T)
      end
    end

    private struct HookSnapshot
      getter query : Array(HookEntry(QueryHook))
      getter query_event : Array(HookEntry(QueryEventHook))
      getter checkout : Array(HookEntry(CheckoutHook))

      def initialize(@query, @query_event, @checkout)
      end
    end

    # Registers a hook called after every executed query with the SQL and
    # its duration:
    #
    # ```
    # Altair::Record.on_query do |sql, duration|
    #   Log.info { "#{sql} took #{duration}" }
    # end
    # ```
    #
    # Passing `id:` gives the registration a name: registering another hook
    # with the same id replaces it in place, and `.remove_hook` can remove
    # it without disturbing unrelated hooks.
    def self.on_query(id : Symbol? = nil, &handler : Proc(String, Time::Span, Nil)) : Nil
      @@hooks_lock.synchronize { register_entry(@@query_handlers, id, handler) }
    end

    # Whether any query handler is registered. The connection skips the
    # per-statement timing entirely when this is false.
    def self.query_handlers? : Bool
      !@@query_handlers.empty?
    end

    # Notifies the instrumentation hooks. Called by the connection.
    def self.notify_query(sql : String, duration : Time::Span) : Nil
      @@query_handlers.each(&.handler.call(sql, duration))
    end

    # Registers a hook called after every executed statement with a granular
    # `QueryEvent` that separates acquisition wait from SQL time and decode
    # time, and records whether the statement succeeded. The hook is called
    # in an `ensure`, so it also fires when the statement raises — without
    # ever receiving bind values or sensitive data:
    #
    # ```
    # Altair::Record.on_query_event do |event|
    #   Log.info {
    #     "#{event.operation} checkout=#{event.checkout_wait} " \
    #     "sql=#{event.sql_time} decode=#{event.decode_time}"
    #   }
    # end
    # ```
    #
    # This API is independent of the legacy `on_query`, which keeps reporting
    # a single total duration. Registering either arms the per-statement
    # timing; a bare application with neither hook pays no clock reads.
    # Passing `id:` names the registration, as with `on_query`.
    def self.on_query_event(id : Symbol? = nil, &handler : Proc(QueryEvent, Nil)) : Nil
      @@hooks_lock.synchronize { register_entry(@@query_event_handlers, id, handler) }
    end

    # Whether any granular event handler is registered.
    def self.query_event_handlers? : Bool
      !@@query_event_handlers.empty?
    end

    # Notifies the granular event handlers. Called by the connection.
    def self.notify_query_event(
      sql : String,
      adapter : String,
      operation : QueryEvent::Operation,
      checkout_wait : Time::Span,
      sql_time : Time::Span,
      decode_time : Time::Span,
      success : Bool,
      target : QueryEvent::Target = QueryEvent::Target::Primary,
    ) : Nil
      @@query_event_handlers.each do |entry|
        entry.handler.call(
          QueryEvent.new(sql, adapter, operation, checkout_wait, sql_time, decode_time, success, target)
        )
      end
    end

    # Registers a hook run around every connection acquisition. The hook
    # receives a continuation proc it must call to perform the actual work:
    #
    # ```
    # Altair::Record.on_checkout do |run|
    #   acquire
    #   run.call
    #   release
    # end
    # ```
    #
    # Hooks run inside out in registration order. The connection skips the
    # seam entirely when no hook is registered. Passing `id:` names the
    # registration, as with `on_query`.
    def self.on_checkout(id : Symbol? = nil, &handler : Proc(Proc(Nil), Nil)) : Nil
      @@hooks_lock.synchronize { register_entry(@@checkout_handlers, id, handler) }
    end

    # Applies an include spec to already-loaded records: a Symbol loads
    # that association in one batched query; a NamedTuple loads each named
    # association and recurses into the rows it read. Dispatch goes
    # through the records' metaclass, so one call covers every model, and
    # every level stays a single batched statement — never per-record.
    def self.__apply_nested(records : Array(Model), spec : Symbol | NamedTuple) : Nil
      case spec
      when Symbol
        records.first.class.__preloader_for(spec).call(records)
      when NamedTuple
        spec.each do |key, sub|
          children = records.first.class.__preloader_for(key).call(records)
          __apply_nested(children, sub) unless children.empty?
        end
      else
        raise ArgumentError.new("Unsupported include spec: #{spec.inspect}")
      end
    end

    # Whether any checkout hook is registered. The connection takes its
    # zero-cost path when this is false.
    def self.checkout_hooks? : Bool
      !@@checkout_handlers.empty?
    end

    # Runs the registered checkout hooks around the block, preserving the
    # block's return value. The first registered hook runs first.
    def self.run_checkout_hooks(&block : -> U) : U forall U
      if @@checkout_handlers.empty?
        block.call
      else
        value = uninitialized U
        inner = -> { value = block.call; nil }
        @@checkout_handlers.reverse_each do |entry|
          prev = inner
          inner = -> { entry.handler.call(prev); nil }
        end
        inner.call
        value
      end
    end

    # Runs `block` with the given hooks temporarily registered, then restores
    # the previous hook tables — including when the block raises. Omitted
    # hooks leave their registry untouched; hooks registered inside the block
    # are discarded on return. The block's value is returned.
    #
    # ```
    # count = 0
    # Altair::Record.with_hooks(query: ->(sql : String, elapsed : Time::Span) { count += 1 }) do
    #   Post.all.to_a
    # end
    # ```
    def self.with_hooks(
      *,
      checkout : Proc(Proc(Nil), Nil)? = nil,
      query : Proc(String, Time::Span, Nil)? = nil,
      query_event : Proc(QueryEvent, Nil)? = nil,
      &block : -> U
    ) : U forall U
      snapshot = capture_hooks
      begin
        if handler = checkout
          on_checkout(&handler)
        end
        if handler = query
          on_query(&handler)
        end
        if handler = query_event
          on_query_event(&handler)
        end
        block.call
      ensure
        restore_hooks(snapshot)
      end
    end

    # Removes the hook registered under `id` from `kind` (`:query`,
    # `:query_event` or `:checkout`). Raises `ArgumentError` when the kind is
    # unknown or no matching registration exists.
    def self.remove_hook(kind : Symbol, *, id : Symbol) : Nil
      @@hooks_lock.synchronize do
        case kind
        when :query
          remove_entry(@@query_handlers, kind, id)
        when :query_event
          remove_entry(@@query_event_handlers, kind, id)
        when :checkout
          remove_entry(@@checkout_handlers, kind, id)
        else
          raise ArgumentError.new("Unknown hook kind #{kind.inspect} (expected :query, :query_event or :checkout)")
        end
      end
    end

    # Whether a hook with `id` is currently registered for `kind`.
    def self.hook_registered?(kind : Symbol, *, id : Symbol) : Bool
      @@hooks_lock.synchronize do
        case kind
        when :query       then @@query_handlers.any? { |entry| entry.id == id }
        when :query_event then @@query_event_handlers.any? { |entry| entry.id == id }
        when :checkout    then @@checkout_handlers.any? { |entry| entry.id == id }
        else                   raise ArgumentError.new("Unknown hook kind #{kind.inspect} (expected :query, :query_event or :checkout)")
        end
      end
    end

    # Number of hooks currently registered for `kind` (`:query`,
    # `:query_event` or `:checkout`). Raises `ArgumentError` for an unknown
    # kind.
    def self.hook_count(kind : Symbol) : Int32
      @@hooks_lock.synchronize do
        case kind
        when :query       then @@query_handlers.size
        when :query_event then @@query_event_handlers.size
        when :checkout    then @@checkout_handlers.size
        else                   raise ArgumentError.new("Unknown hook kind #{kind.inspect} (expected :query, :query_event or :checkout)")
        end
      end
    end

    @@query_handlers = [] of HookEntry(QueryHook)
    @@query_event_handlers = [] of HookEntry(QueryEventHook)
    @@checkout_handlers = [] of HookEntry(CheckoutHook)
    @@hooks_lock = Mutex.new
    @@connection : Connection? = nil
    @@connection_lock = Mutex.new

    private def self.register_entry(handlers : Array(HookEntry(T)), id : Symbol?, handler : T) : Nil forall T
      if id
        if index = handlers.index { |entry| entry.id == id }
          handlers[index] = HookEntry.new(id, handler)
          return
        end
      end
      handlers << HookEntry.new(id, handler)
      nil
    end

    private def self.remove_entry(handlers : Array(HookEntry(T)), kind : Symbol, id : Symbol) : Nil forall T
      if index = handlers.index { |entry| entry.id == id }
        handlers.delete_at(index)
        nil
      else
        raise ArgumentError.new("No #{kind} hook is registered with id #{id.inspect}")
      end
    end

    private def self.capture_hooks : HookSnapshot
      @@hooks_lock.synchronize do
        HookSnapshot.new(@@query_handlers.dup, @@query_event_handlers.dup, @@checkout_handlers.dup)
      end
    end

    private def self.restore_hooks(snapshot : HookSnapshot) : Nil
      @@hooks_lock.synchronize do
        @@query_handlers = snapshot.query.dup
        @@query_event_handlers = snapshot.query_event.dup
        @@checkout_handlers = snapshot.checkout.dup
      end
    end

    # Clears all instrumentation and checkout handlers, and resets the
    # environment-owned hook state (`NDetector`, `PermitGate`) so no armed
    # component can be left without its hook. Used by specs to return the
    # framework to a pristine state between examples.
    def self.clear_handlers! : Nil
      @@hooks_lock.synchronize do
        @@query_handlers.clear
        @@query_event_handlers.clear
        @@checkout_handlers.clear
      end
      NDetector.reset!
      PermitGate.reset!
    end

    # SQL template cache health (hits/misses/evictions/size) from the active
    # connection, for observability endpoints and spec assertions.
    def self.sql_template_metrics
      connection.sql_template_metrics
    end

    # Per-target statement counters, or nil when no connection is open.
    def self.query_target_metrics
      connection = @@connection_lock.synchronize { @@connection }
      connection.try(&.query_target_metrics)
    end

    # Prometheus exposition for database target counters.
    def self.prometheus_query_metrics : String
      metrics = query_target_metrics
      return "" unless metrics

      String.build do |io|
        io << "# TYPE altair_db_queries_total counter\n"
        io << "altair_db_queries_total{target=\"primary\"} " << metrics[:primary] << '\n'
        io << "altair_db_queries_total{target=\"replica\"} " << metrics[:replica] << '\n'
        io << "# TYPE altair_db_replica_failovers_total counter\n"
        io << "altair_db_replica_failovers_total " << metrics[:failovers] << '\n'
      end
    end

    # Clears request-scoped state on the current connection without opening
    # one. Request handlers call this when a request finishes.
    def self.clear_fiber_state : Nil
      connection = @@connection_lock.synchronize { @@connection }
      connection.try(&.clear_fiber_state)
    end

    # Closes the pooled connection (used by specs and runner scripts). The
    # nil write happens under the lock so a concurrent fast-path reader
    # either sees the previous connection (about to be closed, already
    # returned to the pool) or sees nil and reopens — never a dangling
    # reference.
    def self.close_connection : Nil
      @@connection_lock.synchronize do
        @@connection.try(&.close)
        @@connection = nil
      end
    end
  end
end
