# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Jobs::Queue`, the persistence and claiming
# layer for background jobs. Jobs live in an `altair_jobs` table created
# lazily on first use (the same pattern as `schema_migrations`), every
# value binds as a parameter, and claiming is a conditional `UPDATE` so
# concurrent workers can never run the same row twice. A test mode swaps
# the table for an in-memory list drained synchronously in specs.
require "json"

module Altair
  module Jobs
    # One stored job row, as returned by `Queue.list` and `Queue.get`.
    # Timestamps are parsed as UTC.
    record JobRow,
      id : Int64,
      job_class : String,
      payload : String,
      queue : String,
      schedule_name : String?,
      run_at : Time,
      status : String,
      attempts : Int32,
      last_error : String?,
      created_at : Time?,
      updated_at : Time?

    # Enqueues, claims and completes jobs. The steady path talks to the
    # application's database through `Altair::Record.connection`.
    class Queue
      private COLUMNS = "id, job_class, payload, queue, schedule_name, run_at, status, attempts, last_error, created_at, updated_at"

      record PendingCall, job_name : String, payload : String, queue : String, run_at : Time,
        schedule_name : String? = nil

      @@schema_lock = Mutex.new
      @@schema_checked_connection : Altair::Record::Connection? = nil

      # Whether enqueues collect in memory for specs instead of the table.
      class_property? test_mode : Bool = false

      # The in-memory inbox used by test mode.
      def self.enqueued : Array(PendingCall)
        @@enqueued ||= [] of PendingCall
      end

      def self.clear_enqueued! : Nil
        enqueued.clear
      end

      # Creates the jobs table when missing. Idempotent and cheap; called
      # by the enqueue/claim paths so projects never migrate for jobs.
      private def self.ensure_table : Nil
        connection.exec(
          "CREATE TABLE IF NOT EXISTS altair_jobs (" \
          "id INTEGER PRIMARY KEY AUTOINCREMENT, " \
          "job_class TEXT NOT NULL, payload TEXT NOT NULL, " \
          "queue TEXT NOT NULL DEFAULT 'default', schedule_name TEXT, " \
          "run_at TEXT NOT NULL, status TEXT NOT NULL DEFAULT 'pending', " \
          "attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, " \
          "created_at TEXT, updated_at TEXT)"
        )
        ensure_schedule_name_column
      end

      # Lazily adds `schedule_name` to tables created before recurring
      # schedules existed, so no migration is needed to upgrade.
      private def self.ensure_schedule_name_column : Nil
        conn = connection
        return if @@schema_checked_connection == conn
        @@schema_lock.synchronize do
          return if @@schema_checked_connection == conn
          unless has_schedule_name_column?(conn)
            conn.exec("ALTER TABLE altair_jobs ADD COLUMN schedule_name TEXT")
          end
          @@schema_checked_connection = conn
        end
      end

      private def self.has_schedule_name_column?(conn : Altair::Record::Connection) : Bool
        if conn.adapter.class.name.includes?("SQLite")
          found = false
          conn.query("PRAGMA table_info(altair_jobs)") do |rs|
            rs.each do
              rs.read(Int32)
              name = rs.read(String)
              rs.read(String)
              rs.read(Int32)
              rs.read(String?)
              rs.read(Int32)
              found = true if name == "schedule_name"
            end
          end
          found
        else
          count = conn.query_one(
            "SELECT COUNT(*) FROM information_schema.columns " \
            "WHERE table_name = 'altair_jobs' AND column_name = 'schedule_name'"
          ) { |rs| rs.read(Int64) }
          count > 0
        end
      end

      # Inserts one job row, due immediately unless `run_at` is given.
      # `schedule_name` marks rows enqueued by a recurring schedule.
      # Returns the row id.
      def self.enqueue(job_class : String, payload : String,
                       queue : String = "default", run_at : Time = Time.utc,
                       schedule_name : String? = nil) : Int64
        if test_mode?
          enqueued << PendingCall.new(job_class, payload, queue, run_at, schedule_name)
          return -(enqueued.size.to_i64)
        end
        ensure_table
        now = Time.utc.to_s("%FT%T.%9NZ")
        result = connection.exec(
          "INSERT INTO altair_jobs (job_class, payload, queue, run_at, status, attempts, created_at, updated_at, schedule_name) " \
          "VALUES (?, ?, ?, ?, 'pending', 0, ?, ?, ?)",
          job_class, payload, queue, run_at.to_s("%FT%T.%9NZ"), now, now, schedule_name
        )
        connection.last_insert_id(result)
      end

      # Atomically claims the oldest pending, due job from the given
      # queues: only the worker whose conditional `UPDATE` affects one row
      # runs it. Returns nil when nothing is claimable.
      def self.claim(queues : Array(String), now : Time = Time.utc) : ClaimedJob?
        ensure_table
        placeholders = queues.map_with_index { |_q, index| adapter.placeholder(index + 2) }
        loop do
          candidate = connection.query_one?(
            "SELECT id, job_class, payload FROM altair_jobs " \
            "WHERE status = 'pending' AND run_at <= #{adapter.placeholder(0)} " \
            "AND queue IN (#{placeholders.join(", ")}) ORDER BY id LIMIT 1",
            values: [now.to_s("%FT%T.%9NZ")] + queues
          ) do |rs|
            {id: rs.read(Int64), job_class: rs.read(String), payload: rs.read(String)}
          end
          return unless candidate

          claimed = connection.exec(
            "UPDATE altair_jobs SET status = 'running', updated_at = #{adapter.placeholder(0)} " \
            "WHERE id = #{adapter.placeholder(1)} AND status = 'pending'",
            now.to_s("%FT%T.%9NZ"), candidate[:id]
          )
          if claimed.rows_affected == 1
            return ClaimedJob.new(candidate[:id], candidate[:job_class], candidate[:payload])
          end
          # Another worker won this row between SELECT and UPDATE; look again.
        end
      end

      # Marks a claimed job done.
      def self.complete(id : Int64) : Nil
        return if test_mode?
        connection.exec(
          "UPDATE altair_jobs SET status = 'done', updated_at = ? WHERE id = ?",
          Time.utc.to_s("%FT%T.%9NZ"), id
        )
      end

      # Records a failure: schedules the retry with exponential backoff
      # while the attempt budget lasts, then parks the job as failed.
      def self.fail(id : Int64, error : Exception, max_attempts : Int32) : Nil
        return if test_mode?
        row = connection.query_one?(
          "SELECT attempts FROM altair_jobs WHERE id = ?", id
        ) { |rs| rs.read(Int32) }
        return unless row
        attempts = row + 1
        if attempts >= max_attempts
          connection.exec(
            "UPDATE altair_jobs SET status = 'failed', attempts = ?, last_error = ?, updated_at = ? WHERE id = ?",
            attempts, "#{error.class}: #{error.message}", Time.utc.to_s("%FT%T.%9NZ"), id
          )
        else
          backoff = Retry.backoff(attempts)
          retry_at = (Time.utc + backoff).to_s("%FT%T.%9NZ")
          connection.exec(
            "UPDATE altair_jobs SET status = 'pending', attempts = ?, run_at = ?, last_error = ?, updated_at = ? WHERE id = ?",
            attempts, retry_at, "#{error.class}: #{error.message}", Time.utc.to_s("%FT%T.%9NZ"), id
          )
        end
      end

      # Status counts for observability (`{"pending" => 3, ...}`).
      def self.stats(queues : Array(String)? = nil) : Hash(String, Int64)
        ensure_table
        counts = Hash(String, Int64).new(0)
        sql = "SELECT status, COUNT(*) FROM altair_jobs"
        args = [] of String
        if queues && !queues.empty?
          placeholders = queues.map_with_index { |_q, index| adapter.placeholder(index + 1) }
          sql += " WHERE queue IN (#{placeholders.join(", ")})"
          queues.each do |queue|
            args << queue
          end
        end
        sql += " GROUP BY status"
        connection.query(sql, values: args.empty? ? nil : args) do |rs|
          rs.each do
            status = rs.read(String)
            count = rs.read(Int64)
            counts[status] = count
          end
        end
        counts
      end

      # Counts jobs enqueued by each recurring schedule.
      def self.stats_by_schedule : Hash(String, Int64)
        ensure_table
        counts = Hash(String, Int64).new(0)
        connection.query(
          "SELECT schedule_name, COUNT(*) FROM altair_jobs " \
          "WHERE schedule_name IS NOT NULL GROUP BY schedule_name"
        ) do |rs|
          rs.each do
            name = rs.read(String)
            count = rs.read(Int64)
            counts[name] = count
          end
        end
        counts
      end

      # Lists job rows filtered by status, queue and job class, newest
      # first. `status` nil lists every status; `limit` bounds the result.
      def self.list(status : String? = nil, limit : Int32 = 20,
                    queue : String? = nil, job_class : String? = nil) : Array(JobRow)
        raise ArgumentError.new("limit must be non-negative") if limit < 0
        ensure_table
        conditions = [] of String
        binds = [] of String | Int32
        if s = status
          conditions << "status = #{adapter.placeholder(binds.size)}"
          binds << s
        end
        if q = queue
          conditions << "queue = #{adapter.placeholder(binds.size)}"
          binds << q
        end
        if jc = job_class
          conditions << "job_class = #{adapter.placeholder(binds.size)}"
          binds << jc
        end
        sql = "SELECT #{COLUMNS} FROM altair_jobs"
        sql += " WHERE #{conditions.join(" AND ")}" unless conditions.empty?
        sql += " ORDER BY updated_at DESC, id DESC LIMIT #{adapter.placeholder(binds.size)}"
        binds << limit
        rows = [] of JobRow
        connection.query(sql, values: binds) do |rs|
          rs.each { rows << read_job_row(rs) }
        end
        rows
      end

      # Returns the job row with `id`, or nil when no such row exists.
      def self.get(id : Int64) : JobRow?
        ensure_table
        connection.query_one?(
          "SELECT #{COLUMNS} FROM altair_jobs WHERE id = #{adapter.placeholder(0)}",
          id
        ) { |rs| read_job_row(rs) }
      end

      # Re-queues a failed job: flips it to pending, resets attempts and
      # clears `last_error`. Guarded on `status = 'failed'` so a concurrent
      # claim or retry cannot produce duplicate work. Returns whether a row
      # changed.
      def self.retry(id : Int64) : Bool
        ensure_table
        result = connection.exec(
          "UPDATE altair_jobs SET status = 'pending', attempts = 0, last_error = NULL, " \
          "updated_at = #{adapter.placeholder(0)} " \
          "WHERE id = #{adapter.placeholder(1)} AND status = 'failed'",
          timestamp(Time.utc), id
        )
        result.rows_affected == 1
      end

      # Parks a failed job as discarded (dead-letter) so it is never
      # claimed again. Guarded on `status = 'failed'`. Returns whether a
      # row changed.
      def self.discard(id : Int64) : Bool
        ensure_table
        result = connection.exec(
          "UPDATE altair_jobs SET status = 'discarded', updated_at = #{adapter.placeholder(0)} " \
          "WHERE id = #{adapter.placeholder(1)} AND status = 'failed'",
          timestamp(Time.utc), id
        )
        result.rows_affected == 1
      end

      # Deletes rows whose status is in `statuses` and whose `updated_at`
      # is older than `older_than`. Running rows are never touched. Returns
      # the number of deleted rows.
      def self.clear(statuses : Array(String), older_than : Time) : Int64
        selected = statuses.reject { |status| status == "running" }
        selected.uniq!
        return 0_i64 if selected.empty?
        ensure_table
        cutoff = timestamp(older_than)
        total = 0_i64
        selected.each do |status|
          result = connection.exec(
            "DELETE FROM altair_jobs WHERE status = #{adapter.placeholder(0)} " \
            "AND updated_at < #{adapter.placeholder(1)}",
            status, cutoff
          )
          total += result.rows_affected
        end
        total
      end

      private def self.read_job_row(rs : DB::ResultSet) : JobRow
        JobRow.new(
          id: rs.read(Int64),
          job_class: rs.read(String),
          payload: rs.read(String),
          queue: rs.read(String),
          schedule_name: rs.read(String?),
          run_at: parse_timestamp(rs.read(String)),
          status: rs.read(String),
          attempts: rs.read(Int32),
          last_error: rs.read(String?),
          created_at: read_optional_timestamp(rs),
          updated_at: read_optional_timestamp(rs)
        )
      end

      private def self.read_optional_timestamp(rs : DB::ResultSet) : Time?
        value = rs.read(String?)
        value ? parse_timestamp(value) : nil
      end

      private def self.parse_timestamp(value : String) : Time
        Time::Format::RFC_3339.parse(value)
      rescue Time::Format::Error
        Time.parse(value, "%F %T", location: Time::Location::UTC)
      end

      private def self.timestamp(time : Time) : String
        time.to_utc.to_s("%FT%T.%9NZ")
      end

      private def self.connection : Altair::Record::Connection
        Altair::Record.connection
      end

      private def self.adapter
        connection.adapter
      end
    end

    # One job claimed by a worker, carrying its stored payload.
    record ClaimedJob, id : Int64, job_class : String, payload : String

    # Retry scheduling helpers shared by the queue and worker.
    module Retry
      # Exponential backoff with a floor of one second and a cap of five
      # minutes: attempt 1 retries in 2s, attempt 2 in 4s, ...
      def self.backoff(failed_attempts : Int32, base : Time::Span = 2.seconds,
                       cap : Time::Span = 5.minutes) : Time::Span
        span = base * (2**(failed_attempts - 1))
        span > cap ? cap : span
      end
    end
  end
end
