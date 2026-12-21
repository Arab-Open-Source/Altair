# Altair — the batteries-included web framework for Crystal.
#
# Specs for recurring/scheduled jobs: declarative config registration,
# every/at and 5-field cron calculation with timezones, atomic single-fire
# across workers, catch-up without bursts, test-mode triggering, schedule
# names on queued rows, and graceful shutdown.
require "./../spec_helper"

class RecurringCleanupJob < Altair::Jobs::Job
  class_getter runs : Array(String) = [] of String

  def perform : Nil
    RecurringCleanupJob.runs << "cleanup"
  end
end

class RecurringSyncJob < Altair::Jobs::Job
  class_getter runs : Array(String) = [] of String

  def perform : Nil
    RecurringSyncJob.runs << "sync"
  end
end

class RecurringReportJob < Altair::Jobs::Job
  class_getter runs : Array(String) = [] of String

  def perform : Nil
    RecurringReportJob.runs << "report"
  end
end

class RecurringShutdownJob < Altair::Jobs::Job
  class_property started : Channel(Nil)? = nil
  class_property? finished : Bool = false

  def perform : Nil
    if channel = RecurringShutdownJob.started
      channel.send(nil)
    end
    sleep 30.milliseconds
    RecurringShutdownJob.finished = true
  end
end

private def clear_recurring_app
  SpecApp.config.jobs.clear_schedules!
  SpecApp.config.jobs.time_zone = "UTC"
  Altair::Jobs::Queue.test_mode = false
  Altair::Jobs::Queue.clear_enqueued!
  Altair::Record.connection.exec("DROP TABLE IF EXISTS altair_jobs")
  Altair::Record.connection.exec("DROP TABLE IF EXISTS altair_schedules")
  RecurringCleanupJob.runs.clear
  RecurringSyncJob.runs.clear
  RecurringReportJob.runs.clear
  RecurringShutdownJob.started = nil
  RecurringShutdownJob.finished = false
end

describe Altair::Jobs do
  before_each { clear_recurring_app }
  after_each { clear_recurring_app }

  describe "recurring configuration" do
    it "registers schedules in code with derived or explicit names" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00"
        schedule.add RecurringSyncJob, every: 15.minutes, name: "prices-sync"
      end

      entries = SpecApp.config.jobs.schedules
      entries.size.should eq(2)
      entries[0].name.should eq(RecurringCleanupJob.name)
      entries[0].job_class.should eq(RecurringCleanupJob)
      entries[0].job_class_name.should eq(RecurringCleanupJob.name)
      entries[0].every.should eq(1.day)
      entries[0].at.should eq("03:00")
      entries[0].time_zone.should eq("UTC")
      entries[1].name.should eq("prices-sync")
      entries[1].every.should eq(15.minutes)
      entries[1].at.should be_nil
    end

    it "rejects unknown job classes at registration with the class name" do
      expect_raises(Altair::ConfigurationError, /GhostRecurringJob/) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add "GhostRecurringJob", every: 1.day
        end
      end
      SpecApp.config.jobs.schedules.should be_empty
    end

    it "validates schedule definitions and cron expressions" do
      expect_raises(Altair::ConfigurationError) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, every: 1.day, cron: "0 3 * * *"
        end
      end
      expect_raises(Altair::ConfigurationError) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob
        end
      end
      expect_raises(Altair::ConfigurationError) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, every: Time::Span.zero
        end
      end
      expect_raises(Altair::ConfigurationError, /Not\/A\/Zone/) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, every: 1.day, tz: "Not/A/Zone"
        end
      end
      expect_raises(Altair::ConfigurationError) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, every: 1.day, at: "25:00"
        end
      end
      expect_raises(Altair::ConfigurationError, /\* \* \*/) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, cron: "* * *"
        end
      end
      expect_raises(Altair::ConfigurationError) do
        SpecApp.config.jobs.recurring do |schedule|
          schedule.add RecurringCleanupJob, cron: "61 * * * *"
        end
      end
      SpecApp.config.jobs.schedules.should be_empty
    end

    it "defaults to the app time zone and allows overriding it per schedule" do
      SpecApp.config.jobs.time_zone.should eq("UTC")
      SpecApp.config.time_zone = "Africa/Cairo"
      SpecApp.config.jobs.time_zone.should eq("Africa/Cairo")

      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringReportJob, cron: "0 9 * * 5"
        schedule.add RecurringSyncJob, cron: "0 9 * * 5", tz: "UTC", name: "utc-sync"
      end

      entries = SpecApp.config.jobs.schedules
      entries[0].time_zone.should eq("Africa/Cairo")
      entries[1].time_zone.should eq("UTC")
    end
  end

  describe "schedule calculation" do
    it "computes 5-field cron occurrences including steps, lists and ranges" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringSyncJob, cron: "*/15 * * * *", name: "quarter-hourly"
        schedule.add RecurringReportJob, cron: "5,35 1-2 * * 1-5", name: "weekday-reports"
      end
      entries = SpecApp.config.jobs.schedules

      hourly = entries[0]
      hourly.next_occurrence(Time.utc(2026, 8, 24, 3, 0, 0), inclusive: true)
        .should eq(Time.utc(2026, 8, 24, 3, 0, 0))
      hourly.next_occurrence(Time.utc(2026, 8, 24, 3, 0, 0), inclusive: false)
        .should eq(Time.utc(2026, 8, 24, 3, 15, 0))
      hourly.next_occurrence(Time.utc(2026, 8, 24, 3, 7, 30), inclusive: false)
        .should eq(Time.utc(2026, 8, 24, 3, 15, 0))

      weekday = entries[1]
      # 2026-08-24 is Monday.
      weekday.next_occurrence(Time.utc(2026, 8, 24, 1, 6, 0), inclusive: false)
        .should eq(Time.utc(2026, 8, 24, 1, 35, 0))
      weekday.next_occurrence(Time.utc(2026, 8, 24, 2, 36, 0), inclusive: false)
        .should eq(Time.utc(2026, 8, 25, 1, 5, 0))
      # Saturday 2026-08-29 is skipped to Monday.
      weekday.next_occurrence(Time.utc(2026, 8, 28, 2, 36, 0), inclusive: false)
        .should eq(Time.utc(2026, 8, 31, 1, 5, 0))
    end

    it "accepts Sunday as both 0 and 7 in cron weekday fields" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringReportJob, cron: "0 9 * * 0", name: "sunday-zero"
        schedule.add RecurringSyncJob, cron: "0 9 * * 7", name: "sunday-seven"
      end
      entries = SpecApp.config.jobs.schedules
      # Monday 2026-08-24; the next Sunday is 2026-08-30.
      expected = Time.utc(2026, 8, 30, 9, 0, 0)
      entries[0].next_occurrence(Time.utc(2026, 8, 24, 10, 0, 0)).should eq(expected)
      entries[1].next_occurrence(Time.utc(2026, 8, 24, 10, 0, 0)).should eq(expected)
    end

    it "fires short every intervals repeatedly on the epoch grid" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringSyncJob, every: 250.milliseconds, name: "short"
      end

      start = Time.utc(2026, 8, 24, 3, 0, 0, nanosecond: 100_000_000)
      Altair::Jobs::Queue.run_due_schedules(start).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0, nanosecond: 250_000_000)).size.should eq(1)
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0, nanosecond: 300_000_000)).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0, nanosecond: 500_000_000)).size.should eq(1)
    end

    it "fires a daily anchored schedule exactly once per day" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", name: "nightly"
      end

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 2, 59, 59)).should be_empty

      ids = Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0))
      ids.size.should eq(1)
      row = Altair::Jobs::Queue.get(ids.first).not_nil!
      row.job_class.should eq(RecurringCleanupJob.name)
      row.schedule_name.should eq("nightly")
      row.run_at.should eq(Time.utc(2026, 8, 24, 3, 0, 0))
      Altair::Jobs::Queue.stats["pending"].should eq(1)

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0)).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 15, 0, 0)).should be_empty

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 25, 2, 59, 59)).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 25, 3, 0, 0)).size.should eq(1)
      Altair::Jobs::Queue.stats["pending"].should eq(2)
    end

    it "evaluates cron schedules in their time zone" do
      cairo = Time::Location.load("Africa/Cairo")
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringReportJob, cron: "0 9 * * 5", tz: "Africa/Cairo", name: "weekly-report"
      end

      # 2026-08-28 is Friday.
      weekly_friday = Time.local(2026, 8, 28, 9, 0, 0, location: cairo).to_utc
      Altair::Jobs::Queue.run_due_schedules(weekly_friday - 1.minute).should be_empty
      weekly_ids = Altair::Jobs::Queue.run_due_schedules(weekly_friday)
      weekly_ids.size.should eq(1)
      Altair::Jobs::Queue.get(weekly_ids.first).not_nil!.schedule_name.should eq("weekly-report")
      Altair::Jobs::Queue.get(weekly_ids.first).not_nil!.run_at.should eq(weekly_friday)

      Altair::Jobs::Queue.run_due_schedules(weekly_friday + 1.day).should be_empty
      next_friday = Time.local(2026, 9, 4, 9, 0, 0, location: cairo).to_utc
      Altair::Jobs::Queue.run_due_schedules(next_friday).size.should eq(1)
    end

    it "evaluates anchored every/at schedules in their time zone" do
      cairo = Time::Location.load("Africa/Cairo")
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", tz: "Africa/Cairo", name: "cairo-nightly"
      end

      nightly_due = Time.local(2026, 8, 28, 3, 0, 0, location: cairo).to_utc
      # The first observation before the anchored time sets up the next due.
      Altair::Jobs::Queue.run_due_schedules(nightly_due - 1.minute).should be_empty
      nightly_ids = Altair::Jobs::Queue.run_due_schedules(nightly_due)
      nightly_ids.size.should eq(1)
      Altair::Jobs::Queue.get(nightly_ids.first).not_nil!.run_at.should eq(nightly_due)
    end

    it "runs a single catch-up after downtime and never burst-fires misses" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", name: "catchup"
      end

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 2, 0, 0)).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0)).size.should eq(1)

      # Worker is down across the Aug 25, 26, 27 and 28 fires.
      restart = Time.utc(2026, 8, 28, 10, 0, 0)
      catchup = Altair::Jobs::Queue.run_due_schedules(restart)
      catchup.size.should eq(1)
      Altair::Jobs::Queue.get(catchup.first).not_nil!.schedule_name.should eq("catchup")

      Altair::Jobs::Queue.run_due_schedules(restart + 1.minute).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 29, 2, 59, 0)).should be_empty
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 29, 3, 0, 0)).size.should eq(1)
    end
  end

  describe "worker integration" do
    it "enqueues and executes a due schedule on the next worker cycle" do
      now = Time.utc(2026, 8, 24, 3, 0, 1)
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringSyncJob, every: 15.minutes, name: "sync"
      end
      worker = Altair::Jobs::Worker.new(poll_interval: 10.milliseconds, clock: -> { now })

      worker.work_one.should be_false
      RecurringSyncJob.runs.should be_empty

      due = Time.utc(2026, 8, 24, 3, 15, 0)
      worker.work_one(due).should be_true
      RecurringSyncJob.runs.should eq(["sync"])
      Altair::Jobs::Queue.stats["done"].should eq(1)

      row = Altair::Jobs::Queue.list(status: "done", limit: 10).first
      row.schedule_name.should eq("sync")
      row.job_class.should eq(RecurringSyncJob.name)
    end

    it "enqueues a converging schedule once across two concurrent workers" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", name: "race"
      end
      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 2, 59, 0)).should be_empty

      due = Time.utc(2026, 8, 24, 3, 0, 0)
      outcomes = Channel(Bool).new(2)
      workers = [Altair::Jobs::Worker.new, Altair::Jobs::Worker.new]
      workers.each do |worker|
        spawn { outcomes.send(worker.work_one(due)) }
      end

      results = [outcomes.receive, outcomes.receive]
      results.count(true).should eq(1)
      RecurringCleanupJob.runs.size.should eq(1)
      count = Altair::Record.connection.query_one(
        "SELECT COUNT(*) FROM altair_jobs WHERE schedule_name = ?", "race"
      ) { |rs| rs.read(Int64) }
      count.should eq(1)
    end

    it "exposes schedule names through list and show output" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", name: "nightly"
      end
      ids = Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0, 0))
      ids.size.should eq(1)

      list_out = IO::Memory.new
      Altair::CLI::Project.jobs_list(SpecApp, ["--status", "pending"], io: list_out).should eq(0)
      list_out.to_s.should contain("SCHEDULE")
      list_out.to_s.should contain("nightly")

      show_out = IO::Memory.new
      Altair::CLI::Project.jobs_show(SpecApp, [ids.first.to_s], io: show_out).should eq(0)
      show_out.to_s.should contain("nightly")

      stats_out = IO::Memory.new
      Altair::CLI::Project.jobs_stats(SpecApp, io: stats_out).should eq(0)
      stats_out.to_s.should contain("Scheduled jobs:")
      stats_out.to_s.should contain("nightly")
      Altair::Jobs::Queue.stats_by_schedule["nightly"].should eq(1)
    end

    it "waits for an in-flight scheduled job before shutting down" do
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringShutdownJob, every: 1.day, at: "03:00", name: "shutdown"
      end
      started = Channel(Nil).new
      RecurringShutdownJob.started = started
      now = Time.utc(2026, 8, 24, 3, 0, 0)
      worker = Altair::Jobs::Worker.new(poll_interval: 10.milliseconds, clock: -> { now })
      done = Channel(Nil).new(1)

      spawn do
        worker.run
        done.send(nil)
      end

      started.receive
      worker.stop
      done.receive
      RecurringShutdownJob.finished?.should be_true
    end
  end

  describe "test mode" do
    it "triggers due schedules synchronously into the in-memory inbox" do
      Altair::Jobs::Queue.test_mode = true
      SpecApp.config.jobs.recurring do |schedule|
        schedule.add RecurringCleanupJob, every: 1.day, at: "03:00", name: "test-nightly"
      end

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 2, 59)).should be_empty
      ids = Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0))
      ids.size.should eq(1)
      ids.first.should be < 0
      Altair::Jobs::Queue.enqueued.size.should eq(1)
      call = Altair::Jobs::Queue.enqueued.first
      call.job_name.should eq(RecurringCleanupJob.name)
      call.schedule_name.should eq("test-nightly")
      call.run_at.should eq(Time.utc(2026, 8, 24, 3, 0, 0))

      Altair::Jobs::Queue.run_due_schedules(Time.utc(2026, 8, 24, 3, 0)).should be_empty
      Altair::Jobs::Queue.enqueued.size.should eq(1)

      worker = Altair::Jobs::Worker.new
      Altair::Jobs::Queue.enqueued.each do |pending|
        worker.execute(Altair::Jobs::ClaimedJob.new(-1_i64, pending.job_name, pending.payload))
      end
      RecurringCleanupJob.runs.should eq(["cleanup"])
    end
  end
end
