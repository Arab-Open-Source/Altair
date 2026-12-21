# Altair — the batteries-included web framework for Crystal.
#
# Specs for the jobs operations API: typed row inspection (`Queue.list`,
# `Queue.get`), guarded retry/discard transitions, cleanup with age
# boundaries, the `discarded` status, and race safety under fibers.
require "./../spec_helper"

class OpsJob < Altair::Jobs::Job
  params token : String

  class_getter performed : Array(String) = [] of String

  def perform : Nil
    OpsJob.performed << token
  end
end

class FlakyOpsJob < Altair::Jobs::Job
  params token : String

  class_property? should_fail : Bool = false
  class_getter performed : Array(String) = [] of String

  def perform : Nil
    raise "first attempt fails" if FlakyOpsJob.should_fail?
    FlakyOpsJob.performed << token
  end

  def self.max_attempts : Int32
    1
  end
end

private def seed_ops_job(job_class : String = "OpsJob", payload : String = "{}",
                         queue : String = "default", status : String = "pending",
                         attempts : Int32 = 0, last_error : String? = nil,
                         run_at : Time = Time.utc,
                         updated_at : Time = Time.utc,
                         created_at : Time = Time.utc) : Int64
  id = Altair::Jobs::Queue.enqueue(job_class, payload, queue, run_at: run_at)
  Altair::Record.connection.exec(
    "UPDATE altair_jobs SET status = ?, attempts = ?, last_error = ?, " \
    "created_at = ?, updated_at = ? WHERE id = ?",
    status, attempts, last_error,
    created_at.to_s("%FT%T.%9NZ"),
    updated_at.to_s("%FT%T.%9NZ"), id
  )
  id
end

describe Altair::Jobs::Queue do
  before_each do
    Altair::Jobs::Queue.test_mode = false
    Altair::Jobs::Queue.clear_enqueued!
    Altair::Record.connection.exec("DROP TABLE IF EXISTS altair_jobs")
    OpsJob.performed.clear
    FlakyOpsJob.performed.clear
    FlakyOpsJob.should_fail = false
  end

  describe ".list" do
    it "filters by status, queue, job class and limit, newest first" do
      base = Time.utc(2026, 8, 24, 3, 0, 0)
      older = seed_ops_job("NightlyReportJob", queue: "default", status: "failed",
        attempts: 5, last_error: "ConnectionRefused: refused", updated_at: base - 1.minute)
      newest = seed_ops_job("NightlyReportJob", queue: "default", status: "failed",
        attempts: 5, last_error: "Timeout", updated_at: base + 2.minutes)
      pricing = seed_ops_job("SyncPricesJob", queue: "pricing", status: "failed",
        attempts: 5, last_error: "RateLimited", updated_at: base + 1.minute)
      done = seed_ops_job("QuietJob", queue: "default", status: "done",
        attempts: 0, updated_at: base + 3.minutes)

      failed = Altair::Jobs::Queue.list(status: "failed", limit: 10)
      failed.map(&.id).should eq([newest, pricing, older])

      limited = Altair::Jobs::Queue.list(status: "failed", limit: 1)
      limited.map(&.id).should eq([newest])

      by_queue = Altair::Jobs::Queue.list(status: "failed", limit: 10, queue: "pricing")
      by_queue.map(&.id).should eq([pricing])

      by_class = Altair::Jobs::Queue.list(status: "failed", limit: 10, job_class: "NightlyReportJob")
      by_class.map(&.id).should eq([newest, older])

      all = Altair::Jobs::Queue.list(limit: 10)
      all.map(&.id).should eq([done, newest, pricing, older])
    end

    it "returns typed rows with payload, error and UTC timestamps" do
      at = Time.utc(2026, 8, 24, 3, 2, 0)
      id = seed_ops_job("NightlyReportJob", payload: %({"report_date":"2026-08-23"}),
        queue: "daily", status: "failed", attempts: 5,
        last_error: "ConnectionRefused: refused", run_at: at - 2.minutes,
        created_at: at - 2.minutes, updated_at: at)

      row = Altair::Jobs::Queue.list(status: "failed", limit: 1).first
      row.id.should eq(id)
      row.job_class.should eq("NightlyReportJob")
      row.payload.should eq(%({"report_date":"2026-08-23"}))
      row.queue.should eq("daily")
      row.status.should eq("failed")
      row.attempts.should eq(5)
      row.last_error.should eq("ConnectionRefused: refused")
      row.run_at.should eq(at - 2.minutes)
      row.created_at.should eq(at - 2.minutes)
      row.updated_at.should eq(at)
      row.updated_at.not_nil!.location.should eq(Time::Location::UTC)
    end

    it "returns an empty array when nothing matches" do
      Altair::Jobs::Queue.list(status: "failed", limit: 20).should be_empty
    end
  end

  describe ".get" do
    it "returns one row by id and nil when missing" do
      id = seed_ops_job("NightlyReportJob", payload: %({"n":1}), status: "failed",
        attempts: 2, last_error: "boom")

      row = Altair::Jobs::Queue.get(id)
      row.should_not be_nil
      row.not_nil!.id.should eq(id)
      row.not_nil!.payload.should eq(%({"n":1}))
      row.not_nil!.last_error.should eq("boom")
      row.not_nil!.attempts.should eq(2)

      Altair::Jobs::Queue.get(id + 100_000).should be_nil
    end
  end

  describe ".retry" do
    it "flips only failed rows to pending and resets attempts and last_error" do
      id = seed_ops_job("NightlyReportJob", status: "failed", attempts: 5,
        last_error: "ConnectionRefused")
      Altair::Jobs::Queue.retry(id).should be_true

      row = Altair::Jobs::Queue.get(id).not_nil!
      row.status.should eq("pending")
      row.attempts.should eq(0)
      row.last_error.should be_nil

      pending_id = seed_ops_job(status: "pending", attempts: 2, last_error: "keep")
      Altair::Jobs::Queue.retry(pending_id).should be_false
      pending = Altair::Jobs::Queue.get(pending_id).not_nil!
      pending.status.should eq("pending")
      pending.attempts.should eq(2)
      pending.last_error.should eq("keep")

      done_id = seed_ops_job(status: "done", attempts: 0)
      Altair::Jobs::Queue.retry(done_id).should be_false
      Altair::Jobs::Queue.get(done_id).not_nil!.status.should eq("done")

      running_id = seed_ops_job(status: "running", attempts: 1)
      Altair::Jobs::Queue.retry(running_id).should be_false
      Altair::Jobs::Queue.get(running_id).not_nil!.status.should eq("running")

      Altair::Jobs::Queue.retry(999_999_i64).should be_false
    end

    it "is picked up and executed by the next worker cycle" do
      FlakyOpsJob.should_fail = true
      id = FlakyOpsJob.enqueue(token: "retry-me")
      worker = Altair::Jobs::Worker.new
      worker.work_one.should be_true

      failed = Altair::Jobs::Queue.get(id).not_nil!
      failed.status.should eq("failed")
      failed.attempts.should eq(1)
      failed.last_error.not_nil!.should contain("first attempt fails")

      FlakyOpsJob.should_fail = false
      Altair::Jobs::Queue.retry(id).should be_true
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("pending")

      worker.work_one.should be_true
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("done")
      FlakyOpsJob.performed.should eq(["retry-me"])
    end

    it "guards retry against concurrent claims under fibers" do
      10.times do
        Altair::Record.connection.exec("DROP TABLE IF EXISTS altair_jobs")
        id = seed_ops_job("OpsJob", payload: %({"token":"x"}), queue: "race",
          status: "failed", attempts: 3, last_error: "boom")

        retry_results = Channel(Bool).new(8)
        claims = Channel(Altair::Jobs::ClaimedJob?).new(8)

        spawn do
          8.times { retry_results.send(Altair::Jobs::Queue.retry(id)) }
        end
        8.times do
          spawn do
            claims.send(Altair::Jobs::Queue.claim(["race"]))
          end
        end

        retries = Array.new(8) { retry_results.receive }
        outcomes = Array.new(8) { claims.receive }

        retries.count(true).should eq(1)
        outcomes.compact.size.should be <= 1

        row = Altair::Jobs::Queue.get(id).not_nil!
        {"pending", "running"}.should contain(row.status)
        Altair::Jobs::Queue.list(limit: 10).size.should eq(1)
      end
    end
  end

  describe ".discard" do
    it "dead-letters failed rows, hides them from claim and reports a stats bucket" do
      id = seed_ops_job("NightlyReportJob", status: "failed", attempts: 5,
        last_error: "ConnectionRefused")
      Altair::Jobs::Queue.discard(id).should be_true

      row = Altair::Jobs::Queue.get(id).not_nil!
      row.status.should eq("discarded")
      row.attempts.should eq(5)
      row.last_error.should eq("ConnectionRefused")

      stats = Altair::Jobs::Queue.stats
      stats["discarded"].should eq(1)
      stats["failed"]?.should be_nil

      Altair::Jobs::Queue.claim(["default"]).should be_nil
      Altair::Jobs::Worker.new.work_one.should be_false
      Altair::Jobs::Queue.retry(id).should be_false
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("discarded")
    end

    it "is a no-op for non-failed rows" do
      pending = seed_ops_job(status: "pending")
      running = seed_ops_job(status: "running", attempts: 1)
      done = seed_ops_job(status: "done", attempts: 0)

      Altair::Jobs::Queue.discard(pending).should be_false
      Altair::Jobs::Queue.discard(running).should be_false
      Altair::Jobs::Queue.discard(done).should be_false
      Altair::Jobs::Queue.discard(999_999_i64).should be_false

      Altair::Jobs::Queue.get(pending).not_nil!.status.should eq("pending")
      Altair::Jobs::Queue.get(running).not_nil!.status.should eq("running")
      Altair::Jobs::Queue.get(done).not_nil!.status.should eq("done")
    end
  end

  describe ".clear" do
    it "deletes exactly the rows matching selected statuses older than the cutoff" do
      now = Time.utc
      old_done = seed_ops_job(status: "done", updated_at: now - 10.days)
      recent_done = seed_ops_job(status: "done", updated_at: now - 1.day)
      old_failed = seed_ops_job(status: "failed", attempts: 5, updated_at: now - 10.days)
      old_discarded = seed_ops_job(status: "discarded", updated_at: now - 10.days)
      old_pending = seed_ops_job(status: "pending", updated_at: now - 10.days)
      old_running = seed_ops_job(status: "running", updated_at: now - 10.days)

      deleted = Altair::Jobs::Queue.clear(["done"], now - 7.days)
      deleted.should eq(1)
      Altair::Jobs::Queue.get(old_done).should be_nil
      Altair::Jobs::Queue.get(recent_done).should_not be_nil
      Altair::Jobs::Queue.get(old_failed).should_not be_nil
      Altair::Jobs::Queue.get(old_discarded).should_not be_nil
      Altair::Jobs::Queue.get(old_pending).should_not be_nil
      Altair::Jobs::Queue.get(old_running).should_not be_nil

      Altair::Jobs::Queue.clear(["failed", "discarded"], now - 7.days).should eq(2)
      Altair::Jobs::Queue.get(old_failed).should be_nil
      Altair::Jobs::Queue.get(old_discarded).should be_nil
      Altair::Jobs::Queue.get(old_pending).should_not be_nil
      Altair::Jobs::Queue.get(old_running).should_not be_nil
    end

    it "keeps rows exactly at the cutoff" do
      cutoff = Time.utc(2026, 8, 17, 12, 0, 0)
      exact = seed_ops_job(status: "done", updated_at: cutoff)
      older = seed_ops_job(status: "done", updated_at: cutoff - 1.second)

      Altair::Jobs::Queue.clear(["done"], cutoff).should eq(1)
      Altair::Jobs::Queue.get(exact).should_not be_nil
      Altair::Jobs::Queue.get(older).should be_nil
    end

    it "never deletes running rows even if requested" do
      now = Time.utc
      id = seed_ops_job(status: "running", updated_at: now - 30.days)
      done = seed_ops_job(status: "done", updated_at: now - 30.days)

      Altair::Jobs::Queue.clear(["running"], now).should eq(0)
      Altair::Jobs::Queue.get(id).should_not be_nil

      Altair::Jobs::Queue.clear(["running", "done"], now).should eq(1)
      Altair::Jobs::Queue.get(id).should_not be_nil
      Altair::Jobs::Queue.get(done).should be_nil
    end
  end
end
