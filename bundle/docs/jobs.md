# Background jobs

Jobs declare typed parameters, so `enqueue` is compile-checked:

```crystal
class SendEmailJob < Altair::Jobs::Job
  params user_id : Int64, subject : String

  def perform : Nil
    # work here
  end
end

SendEmailJob.enqueue(user_id: 1_i64, subject: "Hi")
SendEmailJob.enqueue_in(2.hours, user_id: 1_i64, subject: "Hi")
```

The `altair_jobs` table is created lazily. Workers claim jobs atomically, so
concurrent workers never run the same job twice. Failed jobs retry with
exponential backoff up to `config.jobs_max_attempts` (default 5). Run a worker
with `bin/altair jobs:work` and inspect counts with `bin/altair jobs:stats`.

## Inspecting and recovering jobs

```bash
bin/altair jobs:list --status failed --limit 20 [--queue default] [--job-class NightlyReportJob]
bin/altair jobs:show 42
bin/altair jobs:retry 42
bin/altair jobs:retry --all-failed
bin/altair jobs:retry --job-class SyncPricesJob
bin/altair jobs:discard 38
bin/altair jobs:clear --done --older-than 7d
bin/altair jobs:clear --discarded --older-than 30d
bin/altair jobs:clear --all --older-than 90d
```

`jobs:list` prints aligned columns newest first. `jobs:show <id>` prints the
payload JSON, timestamps and last error. `jobs:retry` flips failed rows back
to pending, resets attempts to zero and clears `last_error`, so the next
worker cycle picks them up. `jobs:discard <id>` parks a failed row as
`discarded` (shown in `jobs:stats`, never claimed again). `jobs:clear` deletes
rows older than `--older-than` (seconds/minutes/hours/days/weeks suffix);
failed rows require `--all`, and pending and running rows are never touched.

In production, destructive forms (`jobs:discard`, `jobs:clear` and bulk
`jobs:retry`) prompt for confirmation unless `--force` is passed. The exit
code is 0 on success and 1 when nothing matched, a row was not in the
expected state, or the command was refused.

The same operations are available as typed methods on `Altair::Jobs::Queue`:
`list(status, limit, queue, job_class)`, `get(id)`, `retry(id)`,
`discard(id)` and `clear(statuses, older_than)`. Rows are returned as
`Altair::Jobs::JobRow` with UTC timestamps.

## Recurring schedules

Declare scheduled work in code; the existing `jobs:work` loop enqueues due
occurrences as ordinary `altair_jobs` rows, so claiming, retries, backoff
and operations work unchanged:

```crystal
class CleanupJob < Altair::Jobs::Job
  def perform : Nil
    # nightly work
  end
end

class Blog < Altair::Application
  config.jobs.recurring do |schedule|
    schedule.add CleanupJob, every: 1.day, at: "03:00"
    schedule.add SyncPricesJob, every: 15.minutes
    schedule.add WeeklyReportJob, cron: "0 9 * * 5"
    schedule.add ReportJob, cron: "0 9 * * 5", tz: "Africa/Cairo"
  end
end
```

- `every:` intervals accept an optional `at: "HH:MM"` daily anchor.
- `cron:` accepts standard 5-field expressions (`*`, lists, ranges, steps,
  and month/weekday names) and converts from the schedule's time zone
  (default `UTC`, configurable with `config.jobs.time_zone` or
  `config.time_zone` and per-schedule `tz:`).
- State lives in a lazily-created `altair_schedules` table. A conditional
  update inside a transaction claims each occurrence, so multiple workers
  against one database enqueue it exactly once.
- The first observation of a schedule arms its next occurrence; after that,
  if a worker was down across fire times, restart runs a single catch-up
  execution and schedules the next future occurrence — it never burst-fires
  missed runs.
- Scheduled rows carry their `schedule_name`; `jobs:list`, `jobs:show` and
  `jobs:stats` surface it.
- Specs can trigger due schedules synchronously with
  `Altair::Jobs::Queue.run_due_schedules(now)` (also works in
  `Queue.test_mode`), or drive `Worker#work_one(now)` with an injected
  `clock:`.
- Unknown job classes, invalid cron expressions and invalid time zones
  raise `Altair::ConfigurationError` at registration with the offending name
  in the message.
- Graceful shutdown uses the existing worker loop: an in-flight scheduled job
  finishes before `jobs:work` stops.
