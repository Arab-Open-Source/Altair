# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::Jobs::Worker`, the long-running loop that
# claims due jobs from the queue and executes them. Each claimed row runs
# exactly once (the queue's conditional update guarantees it), failures
# retry with exponential backoff inside the job's attempt budget, and the
# loop parks between empty polls, waking on shutdown signals.
module Altair
  module Jobs
    class Worker
      @stopped = false
      @schedules : Array(ScheduleEntry)?

      getter poll_interval : Time::Span
      getter queues : Array(String)
      property clock : Proc(Time)

      # Creates a worker polling `queues` every `poll_interval`. `clock` is
      # the time source used for schedules and claims (injectable in specs),
      # and `schedules` overrides the active application's configured
      # recurring schedules when given.
      def initialize(@poll_interval : Time::Span = 1.second,
                     @queues : Array(String) = ["default"],
                     @clock : Proc(Time) = -> { Time.utc },
                     @schedules : Array(ScheduleEntry)? = nil)
      end

      # Runs the worker until `stop` is called. Blocks the calling fiber.
      def run : Nil
        install_signal_handlers
        Log.for("altair.jobs").info { "worker started on queues #{queues.join(", ")}" }
        until @stopped
          worked = work_one
          sleep(poll_interval) unless worked
        end
        Log.for("altair.jobs").info { "worker stopped" }
      end

      # Claims and executes at most one job, first enqueueing any recurring
      # schedules due at `now` (or the worker clock) so a due scheduled job
      # runs on the same cycle. Returns whether a job was executed — callers
      # use it to decide whether to poll again immediately or park. Specs
      # drive this directly instead of spinning `run`.
      def work_one(now : Time? = nil) : Bool
        return false if @stopped
        current = now || @clock.call
        enqueue_due_schedules(current)
        claimed = Queue.claim(queues, current)
        return false unless claimed

        execute(claimed)
        true
      end

      # Enqueues every recurring schedule due at `now` (or the worker
      # clock) and returns the new job ids.
      def enqueue_due_schedules(now : Time? = nil) : Array(Int64)
        current = now || @clock.call
        entries = @schedules ||
                  Altair.application_instance.try(&.config.jobs.schedules) ||
                  [] of ScheduleEntry
        Scheduler.enqueue_due(current, entries)
      end

      # Synchronous test helper mirroring `Queue.run_due_schedules`.
      def run_due_schedules(now : Time? = nil) : Array(Int64)
        enqueue_due_schedules(now)
      end

      # Requests a graceful stop; the current job finishes first.
      def stop : Nil
        @stopped = true
      end

      # Executes one claimed job: decode through the registry, call
      # `perform`, then mark done — or record the failure for retry.
      def execute(claimed : ClaimedJob) : Nil
        klass = Job.registry[claimed.job_class]?
        unless klass
          Log.for("altair.jobs").error { "unknown job class #{claimed.job_class} (job ##{claimed.id})" }
          Queue.fail(claimed.id, Altair::Error.new("unknown job class #{claimed.job_class}"), 1)
          return
        end

        job = klass.from_payload(claimed.payload)
        started = Time.instant
        job.perform
        Queue.complete(claimed.id)
        Log.for("altair.jobs").info do
          "#{claimed.job_class} finished in #{Time.instant - started} (job ##{claimed.id})"
        end
      rescue ex
        budget = klass ? klass.max_attempts : 1
        Queue.fail(claimed.id, ex, budget)
        Log.for("altair.jobs").warn do
          "#{claimed.job_class} failed (#{ex.class}: #{ex.message}) — retry scheduled (job ##{claimed.id})"
        end
      end

      private def install_signal_handlers : Nil
        Process.on_terminate { stop }
      end
    end
  end
end
