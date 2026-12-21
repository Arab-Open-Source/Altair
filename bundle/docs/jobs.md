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
