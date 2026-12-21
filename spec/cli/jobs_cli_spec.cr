# Altair — the batteries-included web framework for Crystal.
#
# Specs for the jobs operations commands in `Altair::CLI::Project`:
# aligned list output, show payload/error details, guarded retry/discard,
# cleanup with age and failed-row refusal, production confirmation, and
# exit codes.
require "../spec_helper"

class CliRetryJob < Altair::Jobs::Job
  params token : String

  class_getter performed : Array(String) = [] of String

  def perform : Nil
    CliRetryJob.performed << token
  end
end

private def seed_cli_job(job_class : String = "NightlyReportJob", payload : String = "{}",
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

private def run_jobs_cli(command : String, args : Array(String), input : IO = IO::Memory.new)
  io = IO::Memory.new
  err = IO::Memory.new
  code = case command
         when "list"
           Altair::CLI::Project.jobs_list(SpecApp, args, io: io, err: err)
         when "show"
           Altair::CLI::Project.jobs_show(SpecApp, args, io: io, err: err)
         when "retry"
           Altair::CLI::Project.jobs_retry(SpecApp, args, io: io, err: err, input: input)
         when "discard"
           Altair::CLI::Project.jobs_discard(SpecApp, args, io: io, err: err, input: input)
         when "clear"
           Altair::CLI::Project.jobs_clear(SpecApp, args, io: io, err: err, input: input)
         else
           raise "unknown jobs command #{command}"
         end
  {code: code, out: io.to_s, err: err.to_s}
end

private def listed_ids(output : String) : Array(Int64)
  output.lines[1..].map do |line|
    match = line.match(/\A\s*(\d+)/)
    match.not_nil![1].to_i64
  end
end

describe "jobs CLI commands" do
  before_each do
    Altair.env = Altair::Env::Test
    Altair::Jobs::Queue.test_mode = false
    Altair::Jobs::Queue.clear_enqueued!
    Altair::Record.connection.exec("DROP TABLE IF EXISTS altair_jobs")
    CliRetryJob.performed.clear
  end

  after_each do
    Altair.env = Altair::Env::Test
  end

  describe "jobs:list" do
    it "renders aligned columns with seeded ids, newest first, and filters" do
      base = Time.utc(2026, 8, 24, 3, 0, 0)
      older = seed_cli_job("NightlyReportJob", queue: "default", status: "failed",
        attempts: 5, last_error: "ConnectionRefused: refused", updated_at: base)
      newest = seed_cli_job("NightlyReportJob", queue: "default", status: "failed",
        attempts: 5, last_error: "Timeout", updated_at: base + 2.minutes)
      pricing = seed_cli_job("SyncPricesJob", queue: "pricing", status: "failed",
        attempts: 5, last_error: "RateLimited", updated_at: base + 1.minute)
      done = seed_cli_job("QuietJob", queue: "default", status: "done",
        attempts: 0, updated_at: base + 3.minutes)

      result = run_jobs_cli("list", ["--status", "failed", "--limit", "10"])
      result[:code].should eq(0)

      output = result[:out]
      output.should contain("ID")
      output.should contain("STATUS")
      output.should contain("JOB")
      output.should contain("QUEUE")
      output.should contain("ATTEMPTS")
      output.should contain("LAST ERROR")
      listed_ids(output).should eq([newest, pricing, older])

      lines = output.lines
      lines.size.should eq(4)
      header = lines.first
      status_col = header.index!("STATUS")
      job_col = header.index!("JOB")
      queue_col = header.index!("QUEUE")
      lines[1..].each do |line|
        line[status_col, 6].should eq("failed")
        job_start = line.index("NightlyReportJob") || line.index("SyncPricesJob")
        job_start.should eq(job_col)
        expected_queue = line.includes?("pricing") ? "pricing" : "default"
        line[queue_col, 7].should eq(expected_queue)
      end

      by_queue = run_jobs_cli("list", ["--status=failed", "--queue=pricing", "--limit=10"])
      by_queue[:code].should eq(0)
      listed_ids(by_queue[:out]).should eq([pricing])

      by_class = run_jobs_cli("list", ["--status", "failed", "--job-class", "NightlyReportJob", "--limit", "10"])
      by_class[:code].should eq(0)
      listed_ids(by_class[:out]).should eq([newest, older])

      limited = run_jobs_cli("list", ["--status", "failed", "--limit", "1"])
      limited[:code].should eq(0)
      listed_ids(limited[:out]).should eq([newest])

      all = run_jobs_cli("list", ["--limit", "10"])
      all[:code].should eq(0)
      listed_ids(all[:out]).should eq([done, newest, pricing, older])
    end

    it "exits 1 with a message when nothing matches or a filter is invalid" do
      empty = run_jobs_cli("list", ["--status", "failed", "--queue", "missing"])
      empty[:code].should eq(1)
      empty[:out].should contain("No jobs matched")

      invalid = run_jobs_cli("list", ["--limit", "nope"])
      invalid[:code].should eq(1)
      invalid[:err].should contain("--limit")

      bad_status = run_jobs_cli("list", ["--status", "bogus"])
      bad_status[:code].should eq(1)
      bad_status[:err].should contain("bogus")

      unknown = run_jobs_cli("list", ["--wat"])
      unknown[:code].should eq(1)
      unknown[:err].should contain("--wat")
    end
  end

  describe "jobs:show" do
    it "prints the payload JSON and last error" do
      at = Time.utc(2026, 8, 24, 3, 2, 0)
      id = seed_cli_job("NightlyReportJob", payload: %({"report_date":"2026-08-23"}),
        queue: "default", status: "failed", attempts: 5,
        last_error: "ConnectionRefused: connection to api.provider.com refused",
        run_at: at - 2.minutes, created_at: at - 2.minutes, updated_at: at)

      result = run_jobs_cli("show", [id.to_s])
      result[:code].should eq(0)
      output = result[:out]
      output.should contain("NightlyReportJob (id #{id})")
      output.should contain("failed")
      output.should contain("attempts 5")
      output.should contain("default")
      output.should contain(%({"report_date":"2026-08-23"}))
      output.should contain("ConnectionRefused: connection to api.provider.com refused")
      output.should contain("Payload")
      output.should contain("Last error")
    end

    it "exits 1 with a message when the id is missing" do
      result = run_jobs_cli("show", ["999999"])
      result[:code].should eq(1)
      result[:err].should contain("Job 999999 not found")
      result[:out].should be_empty

      invalid = run_jobs_cli("show", ["abc"])
      invalid[:code].should eq(1)
      invalid[:err].should contain("invalid job id")

      no_arg = run_jobs_cli("show", [] of String)
      no_arg[:code].should eq(1)
      no_arg[:err].should contain("jobs:show <id>")
    end
  end

  describe "jobs:retry" do
    it "retries a failed row, resets state and reports the affected id" do
      id = seed_cli_job("NightlyReportJob", status: "failed", attempts: 5,
        last_error: "ConnectionRefused")

      result = run_jobs_cli("retry", [id.to_s])
      result[:code].should eq(0)
      result[:out].should contain("Retried job #{id}")

      row = Altair::Jobs::Queue.get(id).not_nil!
      row.status.should eq("pending")
      row.attempts.should eq(0)
      row.last_error.should be_nil
    end

    it "executes the retried job on the next worker cycle" do
      id = seed_cli_job(CliRetryJob.name, payload: %({"token":"cli"}),
        status: "failed", attempts: 1, last_error: "boom")

      run_jobs_cli("retry", [id.to_s])[:code].should eq(0)
      Altair::Jobs::Worker.new.work_one.should be_true
      CliRetryJob.performed.should eq(["cli"])
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("done")
    end

    it "exits 1 on non-failed or missing rows without touching them" do
      pending = seed_cli_job(status: "pending", attempts: 2, last_error: "keep")
      result = run_jobs_cli("retry", [pending.to_s])
      result[:code].should eq(1)
      result[:err].should contain("not in failed state")
      result[:err].should contain("pending")
      row = Altair::Jobs::Queue.get(pending).not_nil!
      row.status.should eq("pending")
      row.attempts.should eq(2)
      row.last_error.should eq("keep")

      running = seed_cli_job(status: "running", attempts: 1)
      running_result = run_jobs_cli("retry", [running.to_s])
      running_result[:code].should eq(1)
      Altair::Jobs::Queue.get(running).not_nil!.status.should eq("running")

      missing = run_jobs_cli("retry", ["999999"])
      missing[:code].should eq(1)
      missing[:err].should contain("not found")
    end

    it "bulk-retries all failed rows or one job class, printing counts and ids" do
      first = seed_cli_job("SyncPricesJob", status: "failed", attempts: 5, last_error: "boom")
      second = seed_cli_job("NightlyReportJob", status: "failed", attempts: 5, last_error: "boom")
      pending = seed_cli_job("SyncPricesJob", status: "pending", attempts: 1)

      all = run_jobs_cli("retry", ["--all-failed"])
      all[:code].should eq(0)
      all[:out].should contain("Retried 2 job(s), skipped 0")
      all[:out].should contain(first.to_s)
      all[:out].should contain(second.to_s)
      Altair::Jobs::Queue.get(first).not_nil!.status.should eq("pending")
      Altair::Jobs::Queue.get(second).not_nil!.status.should eq("pending")
      Altair::Jobs::Queue.get(pending).not_nil!.status.should eq("pending")

      scoped_sync = seed_cli_job("SyncPricesJob", status: "failed", attempts: 5, last_error: "boom")
      scoped_nightly = seed_cli_job("NightlyReportJob", status: "failed", attempts: 5, last_error: "boom")
      scoped = run_jobs_cli("retry", ["--job-class", "SyncPricesJob"])
      scoped[:code].should eq(0)
      scoped[:out].should contain("Retried 1 job(s), skipped 0")
      affected_line = scoped[:out].lines.find!(&.starts_with?("Affected ids:"))
      affected_line.should eq("Affected ids: #{scoped_sync}")
      Altair::Jobs::Queue.get(scoped_sync).not_nil!.status.should eq("pending")
      Altair::Jobs::Queue.get(scoped_nightly).not_nil!.status.should eq("failed")

      remaining = run_jobs_cli("retry", ["--all-failed"])
      remaining[:code].should eq(0)
      Altair::Jobs::Queue.get(scoped_nightly).not_nil!.status.should eq("pending")

      none = run_jobs_cli("retry", ["--all-failed"])
      none[:code].should eq(1)
      none[:err].should contain("failed")

      usage = run_jobs_cli("retry", [] of String)
      usage[:code].should eq(1)
      usage[:err].should contain("jobs:retry")

      combined = run_jobs_cli("retry", [first.to_s, "--all-failed"])
      combined[:code].should eq(1)
      combined[:err].should contain("--all-failed")
    end
  end

  describe "jobs:discard" do
    it "dead-letters failed rows, hides them from claiming and appears in stats" do
      id = seed_cli_job("NightlyReportJob", status: "failed", attempts: 5,
        last_error: "ConnectionRefused")

      result = run_jobs_cli("discard", [id.to_s])
      result[:code].should eq(0)
      result[:out].should contain("Discarded job #{id}")
      row = Altair::Jobs::Queue.get(id).not_nil!
      row.status.should eq("discarded")
      row.attempts.should eq(5)
      row.last_error.should eq("ConnectionRefused")

      Altair::Jobs::Queue.claim(["default"]).should be_nil
      Altair::Jobs::Worker.new.work_one.should be_false
      Altair::Jobs::Queue.retry(id).should be_false

      stats_out = IO::Memory.new
      Altair::CLI::Project.jobs_stats(SpecApp, io: stats_out).should eq(0)
      stats_out.to_s.should contain("discarded")
      stats_out.to_s.should contain("1")
    end

    it "exits 1 for non-failed or missing rows" do
      pending = seed_cli_job(status: "pending")
      result = run_jobs_cli("discard", [pending.to_s])
      result[:code].should eq(1)
      result[:err].should contain("not in failed state")
      result[:err].should contain("pending")
      Altair::Jobs::Queue.get(pending).not_nil!.status.should eq("pending")

      running = seed_cli_job(status: "running")
      running_result = run_jobs_cli("discard", [running.to_s])
      running_result[:code].should eq(1)
      Altair::Jobs::Queue.get(running).not_nil!.status.should eq("running")

      missing = run_jobs_cli("discard", ["888888"])
      missing[:code].should eq(1)
      missing[:err].should contain("not found")
    end
  end

  describe "jobs:clear" do
    it "deletes eligible done/discarded rows and only touches failed with --all" do
      now = Time.utc
      old_done = seed_cli_job(status: "done", updated_at: now - 10.days)
      recent_done = seed_cli_job(status: "done", updated_at: now - 1.day)
      old_discarded = seed_cli_job(status: "discarded", updated_at: now - 40.days)
      old_failed = seed_cli_job(status: "failed", attempts: 5, updated_at: now - 10.days)
      old_pending = seed_cli_job(status: "pending", updated_at: now - 10.days)
      old_running = seed_cli_job(status: "running", updated_at: now - 10.days)

      done_result = run_jobs_cli("clear", ["--done", "--older-than", "7d"])
      done_result[:code].should eq(0)
      done_result[:out].should contain("Deleted 1 job(s)")
      Altair::Jobs::Queue.get(old_done).should be_nil
      Altair::Jobs::Queue.get(recent_done).should_not be_nil
      Altair::Jobs::Queue.get(old_discarded).should_not be_nil
      Altair::Jobs::Queue.get(old_failed).should_not be_nil
      Altair::Jobs::Queue.get(old_pending).should_not be_nil
      Altair::Jobs::Queue.get(old_running).should_not be_nil

      discarded_result = run_jobs_cli("clear", ["--discarded", "--older-than", "30d"])
      discarded_result[:code].should eq(0)
      discarded_result[:out].should contain("Deleted 1 job(s)")
      Altair::Jobs::Queue.get(old_discarded).should be_nil

      refused = run_jobs_cli("clear", ["--failed", "--older-than", "7d"])
      refused[:code].should eq(1)
      refused[:err].should contain("--all")
      Altair::Jobs::Queue.get(old_failed).should_not be_nil

      all_result = run_jobs_cli("clear", ["--all", "--older-than", "7d"])
      all_result[:code].should eq(0)
      all_result[:out].should contain("Deleted 1 job(s)")
      Altair::Jobs::Queue.get(old_failed).should be_nil
      Altair::Jobs::Queue.get(old_pending).should_not be_nil
      Altair::Jobs::Queue.get(old_running).should_not be_nil
    end

    it "refuses mixed --done --failed without --all and deletes nothing" do
      now = Time.utc
      old_done = seed_cli_job(status: "done", updated_at: now - 10.days)
      old_failed = seed_cli_job(status: "failed", updated_at: now - 10.days)

      result = run_jobs_cli("clear", ["--done", "--failed", "--older-than", "7d"])
      result[:code].should eq(1)
      result[:err].should contain("--all")
      Altair::Jobs::Queue.get(old_done).should_not be_nil
      Altair::Jobs::Queue.get(old_failed).should_not be_nil
    end

    it "clears all matching rows when --older-than is omitted" do
      done = seed_cli_job(status: "done", updated_at: Time.utc - 1.minute)
      failed = seed_cli_job(status: "failed", updated_at: Time.utc - 1.minute)

      result = run_jobs_cli("clear", ["--done"])
      result[:code].should eq(0)
      result[:out].should contain("Deleted 1 job(s)")
      Altair::Jobs::Queue.get(done).should be_nil
      Altair::Jobs::Queue.get(failed).should_not be_nil
    end

    it "exits 1 when nothing matches or flags/duration are invalid" do
      seed_cli_job(status: "done", updated_at: Time.utc - 1.day)
      none = run_jobs_cli("clear", ["--discarded", "--older-than", "7d"])
      none[:code].should eq(1)
      none[:out].should contain("Deleted 0 job(s)")

      no_flags = run_jobs_cli("clear", ["--older-than", "7d"])
      no_flags[:code].should eq(1)
      no_flags[:err].should contain("--done")

      bad_duration = run_jobs_cli("clear", ["--done", "--older-than", "7x"])
      bad_duration[:code].should eq(1)
      bad_duration[:err].should contain("7x")

      missing_duration = run_jobs_cli("clear", ["--done", "--older-than"])
      missing_duration[:code].should eq(1)
      missing_duration[:err].should contain("--older-than")
    end
  end

  describe "production confirmation" do
    it "prompts for clear unless --force, refusing on no and proceeding on yes" do
      Altair.env = Altair::Env::Production
      id = seed_cli_job(status: "done", updated_at: Time.utc - 10.days)

      refused = run_jobs_cli("clear", ["--done", "--older-than", "7d"],
        input: IO::Memory.new("n\n"))
      refused[:code].should eq(1)
      refused[:err].should contain("production")
      refused[:err].should contain("--force")
      Altair::Jobs::Queue.get(id).should_not be_nil

      confirmed = run_jobs_cli("clear", ["--done", "--older-than", "7d"],
        input: IO::Memory.new("y\n"))
      confirmed[:code].should eq(0)
      Altair::Jobs::Queue.get(id).should be_nil
    end

    it "bypasses the prompt with --force for clear and discard" do
      Altair.env = Altair::Env::Production
      clear_id = seed_cli_job(status: "done", updated_at: Time.utc - 10.days)
      clear_result = run_jobs_cli("clear", ["--done", "--older-than", "7d", "--force"])
      clear_result[:code].should eq(0)
      clear_result[:err].should_not contain("Continue?")
      Altair::Jobs::Queue.get(clear_id).should be_nil

      discard_id = seed_cli_job(status: "failed", attempts: 5, last_error: "boom")
      prompted = run_jobs_cli("discard", [discard_id.to_s], input: IO::Memory.new("n\n"))
      prompted[:code].should eq(1)
      prompted[:err].should contain("--force")
      Altair::Jobs::Queue.get(discard_id).not_nil!.status.should eq("failed")

      forced = run_jobs_cli("discard", [discard_id.to_s, "--force"])
      forced[:code].should eq(0)
      Altair::Jobs::Queue.get(discard_id).not_nil!.status.should eq("discarded")
    end

    it "guards bulk retry in production but allows a targeted single retry" do
      Altair.env = Altair::Env::Production
      id = seed_cli_job(status: "failed", attempts: 5, last_error: "boom")

      refused = run_jobs_cli("retry", ["--all-failed"], input: IO::Memory.new("n\n"))
      refused[:code].should eq(1)
      refused[:err].should contain("--force")
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("failed")

      forced = run_jobs_cli("retry", ["--all-failed", "--force"])
      forced[:code].should eq(0)
      Altair::Jobs::Queue.get(id).not_nil!.status.should eq("pending")

      single = seed_cli_job(status: "failed", attempts: 5, last_error: "boom")
      single_result = run_jobs_cli("retry", [single.to_s])
      single_result[:code].should eq(0)
      single_result[:err].should_not contain("production")
    end
  end
end
