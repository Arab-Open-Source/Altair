# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Jobs::Scheduler`, which turns due recurring
# schedules into ordinary `altair_jobs` rows. Last-run state lives in a
# lazily-created `altair_schedules` table; each occurrence is claimed by a
# conditional UPDATE inside a transaction so concurrent workers never
# enqueue the same occurrence twice.
module Altair
  module Jobs
    # Evaluates recurring schedules and enqueues their due occurrences.
    module Scheduler
      extend self

      # Enqueues every schedule due at `now` and returns the ids of the new
      # job rows. When `schedules` is nil, the active application's
      # configured schedules are used. Empty schedule lists take no database
      # path at all.
      def enqueue_due(now : Time = Time.utc,
                      schedules : Array(ScheduleEntry)? = nil) : Array(Int64)
        entries = schedules || app_schedules
        return [] of Int64 if entries.empty?

        ensure_schedules_table
        ids = [] of Int64
        entries.each do |entry|
          if id = enqueue_one(entry, now)
            ids << id
          end
        end
        ids
      end

      # Alias for `enqueue_due`.
      def run_due(now : Time = Time.utc,
                  schedules : Array(ScheduleEntry)? = nil) : Array(Int64)
        enqueue_due(now, schedules)
      end

      private def app_schedules : Array(ScheduleEntry)
        Altair.application_instance.try(&.config.jobs.schedules) || [] of ScheduleEntry
      end

      private def enqueue_one(entry : ScheduleEntry, now : Time) : Int64?
        due_text = next_due_text(entry, now)
        return unless due_text

        due = parse_timestamp(due_text)
        return if now < due

        following_text = timestamp(entry.next_occurrence(now, inclusive: false))
        enqueued : Int64? = nil
        connection.transaction do
          claimed = connection.exec(
            "UPDATE altair_schedules SET last_run_at = ?, next_due_at = ?, updated_at = ? " \
            "WHERE name = ? AND next_due_at = ?",
            due_text, following_text, timestamp(now), entry.name, due_text
          )
          if claimed.rows_affected == 1
            enqueued = Queue.enqueue(
              entry.job_class_name,
              entry.payload,
              entry.queue_name,
              run_at: due,
              schedule_name: entry.name
            )
          end
        end
        enqueued
      end

      private def ensure_schedules_table : Nil
        connection.exec(
          "CREATE TABLE IF NOT EXISTS altair_schedules (" \
          "name TEXT PRIMARY KEY, job_class TEXT NOT NULL, " \
          "last_run_at TEXT, next_due_at TEXT NOT NULL, updated_at TEXT)"
        )
      end

      private def next_due_text(entry : ScheduleEntry, now : Time) : String?
        existing = connection.query_one?(
          "SELECT next_due_at FROM altair_schedules WHERE name = ?",
          entry.name
        ) { |rs| rs.read(String) }
        return existing if existing

        next_due = timestamp(entry.next_occurrence(now, inclusive: true))
        connection.exec(
          "INSERT INTO altair_schedules (name, job_class, last_run_at, next_due_at, updated_at) " \
          "VALUES (?, ?, NULL, ?, ?) ON CONFLICT(name) DO NOTHING",
          entry.name, entry.job_class_name, next_due, timestamp(now)
        )
        connection.query_one?(
          "SELECT next_due_at FROM altair_schedules WHERE name = ?",
          entry.name
        ) { |rs| rs.read(String) }
      end

      private def parse_timestamp(value : String) : Time
        Time::Format::RFC_3339.parse(value)
      rescue Time::Format::Error
        Time.parse(value, "%F %T", location: Time::Location::UTC)
      end

      private def timestamp(time : Time) : String
        time.to_utc.to_s("%FT%T.%9NZ")
      end

      private def connection : Altair::Record::Connection
        Altair::Record.connection
      end
    end

    class Queue
      # Runs due recurring schedules synchronously and returns the enqueued
      # job ids. Works with `Queue.test_mode` so specs can trigger due
      # schedules without a running worker.
      def self.run_due_schedules(now : Time = Time.utc,
                                 schedules : Array(ScheduleEntry)? = nil) : Array(Int64)
        Scheduler.enqueue_due(now, schedules)
      end

      # Alias for `run_due_schedules`.
      def self.enqueue_due_schedules(now : Time = Time.utc,
                                     schedules : Array(ScheduleEntry)? = nil) : Array(Int64)
        Scheduler.enqueue_due(now, schedules)
      end
    end
  end
end
