# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::CLI::Project`, the app-context commands a
# generated project's `bin/altair` wrapper exposes: `server`, `routes`,
# `db:*`, `assets:precompile` and the `jobs:*` family. These need the
# concrete application class, so the generated wrapper requires the whole
# application and calls in here with that class — the `forall A` dispatch
# keeps the concrete type through to `run!`, `route_set_for`, the migration
# runner and jobs operations.
module Altair
  module CLI
    module Project
      extend self

      # The registered seed blocks, filled when a project's `db/seeds.cr`
      # is required and executed only by `seed`.
      SEED_BLOCKS = [] of Proc(Nil)

      # Registers a seed block. Called at require time from a project's
      # `db/seeds.cr`; nothing runs until `bin/altair db:seed` executes
      # the blocks in registration order:
      #
      # ```
      # Altair::CLI::Project.seeds do
      #   Post.create(title: "Hello") unless Post.exists?
      # end
      # ```
      #
      # Requiring the file is safe from every entry point — booting a
      # server never plants data.
      def seeds(&block : Proc(Nil)) : Nil
        SEED_BLOCKS << block
      end

      # Runs every registered seed block and returns the process exit
      # code. Blocks re-run on every invocation; guarding with
      # `unless Model.exists?` keeps repeated seeds idempotent.
      def seed : Int32
        if SEED_BLOCKS.empty?
          puts "No seeds registered — add them to db/seeds.cr with Altair::CLI::Project.seeds { ... }."
          return 0
        end
        SEED_BLOCKS.each &.call
        puts "Seeded #{SEED_BLOCKS.size} block(s)."
        0
      end

      # Clears the registry. Suites use it so seed registrations from one
      # example never leak into another.
      def reset_seeds! : Nil
        SEED_BLOCKS.clear
      end

      # Boots the HTTP server for the given application class, honoring
      # CLI options (`-p`, `-b`, `-e`, `-w`, `--no-watch`, `--delay`, `--entry`).
      # In development mode, the Watcher supervises the application process.
      def server(app : A.class, args : Array(String) = ARGV) : Int32 forall A
        app.run!(args)
        0
      end

      # Applies CLI flags to the application and global environment.
      def apply_server_options(app_class, options : Watcher::Options) : Nil
        if env_name = options.env
          case env_name.downcase
          when "production", "prod"
            Altair.env = Altair::Env::Production
          when "test"
            Altair.env = Altair::Env::Test
          when "development", "dev"
            Altair.env = Altair::Env::Development
          end
        end

        app = app_class.instance rescue nil
        return unless app

        if port = options.port
          app.config.port = port
        end
        if host = options.host
          app.config.host = host
        end
        if delay = options.delay
          app.config.reload.delay = delay
        end
        if entry = options.entry
          app.config.reload.entry = entry
        end
      end

      # Boots the HTTP server for the given application class.
      def run!(app : A.class) : Int32 forall A
        server(app, [] of String)
      end

      # Prints the application's route table: method, pattern and named
      # helper, in registration order. Used by `bin/altair routes`.
      def print_routes(app : A.class) : Int32 forall A
        set = Altair::Routing.route_set_for(app)
        if set.routes.empty?
          puts "No routes defined."
          return 0
        end
        table = set.routes.map do |route|
          method = route.method.ljust(6)
          pattern = route.pattern
          name = route.name ? "  (#{route.name})" : ""
          "#{method}  #{pattern}#{name}"
        end
        puts table.join('\n')
        0
      end

      # Builds fingerprinted assets from `assets/` into
      # `public/assets/` and writes the manifest. Returns a process exit
      # code; prints the count of compiled files.
      def precompile_assets(app : A.class) : Int32 forall A
        entries = Altair::Assets::Pipeline.new(app.instance.root).precompile
        if entries.empty?
          puts "No assets found in assets/ — nothing to compile."
        else
          puts "Compiled #{entries.size} asset(s):"
          entries.each { |entry| puts "  #{entry.logical} -> #{entry.url}" }
        end
        0
      end

      # Applies pending migrations and regenerates `db/schema.cr`. Returns
      # a process exit code; prints the count of applied migrations.
      def migrate(app : A.class) : Int32 forall A
        runner, conn = build_runner(app)
        count = runner.migrate
        if count.zero?
          puts "Already up to date."
        else
          puts "Applied #{count} migration(s)."
        end
        conn.close
        0
      end

      # Rolls back one migration and regenerates `db/schema.cr`. Returns a
      # process exit code.
      def rollback(app : A.class) : Int32 forall A
        runner, conn = build_runner(app)
        if runner.rollback
          puts "Rolled back one migration."
        else
          puts "Nothing to roll back."
        end
        conn.close
        0
      end

      # Creates the databases declared in `config/database.yml` — one per
      # environment section. PostgreSQL targets are created through a
      # connection to the maintenance database; SQLite paths materialize
      # as empty files (the schema arrives with `db:migrate`). Idempotent:
      # existing databases are skipped. Returns a process exit code.
      def create_databases(root : Path = Path.new(".")) : Int32
        manage_databases(root) do |url|
          case url.scheme
          when "sqlite3"
            path = Path.new("./#{url.path.lstrip('/')}")
            Dir.mkdir_p(path.dirname)
            DB.open(url.to_s) { }
            puts "Prepared #{path}"
            true
          when "postgres", "postgresql"
            name = url.path.lstrip('/')
            next false if name.empty?
            maintenance = maintenance_url(url)
            exists = false
            DB.open(maintenance.to_s) do |db|
              db.query("SELECT 1 FROM pg_database WHERE datname = $1", name) do |rs|
                exists = rs.move_next
              end
              db.exec(%(CREATE DATABASE "#{name}")) unless exists
              puts exists ? "Exists: #{name}" : "Created #{name}"
            end
            !exists
          else
            false
          end
        end
      end

      # Drops the databases declared in `config/database.yml`. Refuses in
      # production unless `force:` — dropping is not undoable. Returns a
      # process exit code: `0` on success, `-1` on refusal.
      def drop_databases(root : Path = Path.new("."), force : Bool = false) : Int32
        if Altair.env.production? && !force
          STDERR.puts "Refusing to drop databases in production — pass --force to override."
          return -1
        end
        manage_databases(root) do |url|
          case url.scheme
          when "sqlite3"
            path = Path.new("./#{url.path.lstrip('/')}")
            if File.exists?(path)
              File.delete(path)
              true
            else
              false
            end
          when "postgres", "postgresql"
            name = url.path.lstrip('/')
            next false if name.empty?
            DB.open(maintenance_url(url).to_s) do |db|
              db.exec(%(DROP DATABASE IF EXISTS "#{name}"))
            end
            true
          else
            false
          end
        end
      end

      # The server-maintenance URL for a postgres target: same credentials
      # and host, connected to the always-present `postgres` database so
      # CREATE / DROP DATABASE can run outside the target itself.
      def maintenance_url(url : URI) : URI
        clone = url.dup
        clone.path = "/postgres"
        clone
      end

      private def manage_databases(root : Path, &handler : URI -> Bool) : Int32
        # `ENV["DATABASE_URL"]` wins over the file — one target, same rule
        # as application boot.
        if override = ENV["DATABASE_URL"]?
          handled = handler.call(URI.parse(override))
          puts "Done: #{override}" if handled
          return handled ? 1 : 0
        end
        path = root.join("config").join("database.yml")
        return 0 unless File.exists?(path)
        parsed = YAML.parse(File.read(path))
        sections = parsed.as_h?
        return 0 unless sections

        changed = 0
        sections.each do |env_name, section|
          next unless raw_url = section["url"]?
          next unless raw = raw_url.as_s?
          url = URI.parse(raw)
          if handler.call(url)
            changed += 1
            puts "[#{env_name.to_s.downcase}] #{url}"
          end
        end
        changed
      end

      # Runs the background-jobs worker until interrupted. Blocks the
      # process; returns a process exit code once stopped.
      def jobs_work(app : A.class) : Int32 forall A
        instance = app.instance
        config = instance.config
        worker = Altair::Jobs::Worker.new(config.jobs_poll_interval, config.jobs_queues)
        puts "Starting background worker on queues #{config.jobs_queues.join(", ")} — Ctrl-C to stop."
        worker.run
        0
      end

      # Prints the status counts of the background-jobs table.
      def jobs_stats(app : A.class, io : IO = STDOUT) : Int32 forall A
        app.instance
        counts = Altair::Jobs::Queue.stats
        if counts.empty?
          io.puts "No background jobs recorded."
        else
          width = counts.keys.max_of(&.size)
          counts.each { |status, count| io.puts "#{status.ljust(width)}  #{count}" }
        end
        schedule_counts = Altair::Jobs::Queue.stats_by_schedule
        unless schedule_counts.empty?
          io.puts ""
          io.puts "Scheduled jobs:"
          width = schedule_counts.keys.max_of(&.size)
          schedule_counts.each { |name, count| io.puts "#{name.ljust(width)}  #{count}" }
        end
        0
      end

      # Lists background jobs in aligned columns, filtered by `--status`,
      # `--limit`, `--queue` and `--job-class`. Returns an exit code: 0 with
      # matches, 1 when nothing matched or options are invalid.
      def jobs_list(app : A.class, args : Array(String) = [] of String,
                    io : IO = STDOUT, err : IO = STDERR) : Int32 forall A
        app.instance
        begin
          values, _flags, positional = parse_job_options(
            args, ["--status", "--limit", "--queue", "--job-class"], [] of String
          )
          raise ArgumentError.new("unexpected argument #{positional.first.inspect}") unless positional.empty?
          status = values["--status"]?
          if status && !%w[pending running done failed discarded].includes?(status)
            raise ArgumentError.new(
              "unknown status #{status.inspect} (expected pending, running, done, failed or discarded)"
            )
          end
          limit = 20
          if raw_limit = values["--limit"]?
            parsed = raw_limit.to_i32?
            raise ArgumentError.new("--limit must be a non-negative integer") unless parsed && parsed >= 0
            limit = parsed
          end
          rows = Altair::Jobs::Queue.list(
            status: status,
            limit: limit,
            queue: values["--queue"]?,
            job_class: values["--job-class"]?
          )
          if rows.empty?
            io.puts "No jobs matched."
            return 1
          end
          headers = ["ID", "STATUS", "JOB", "QUEUE", "SCHEDULE", "ATTEMPTS", "LAST ERROR", "UPDATED"]
          table = rows.map do |row|
            [
              row.id.to_s,
              row.status,
              row.job_class,
              row.queue,
              row.schedule_name || "-",
              row.attempts.to_s,
              display_job_error(row.last_error),
              format_job_time(row.updated_at),
            ]
          end
          render_jobs_table(io, headers, table)
          0
        rescue ex : ArgumentError
          err.puts "Error: #{ex.message}"
          1
        end
      end

      # Prints one background job's payload, timestamps and last error.
      # Returns 0 when found, 1 when missing or arguments are invalid.
      def jobs_show(app : A.class, args : Array(String) = [] of String,
                    io : IO = STDOUT, err : IO = STDERR) : Int32 forall A
        app.instance
        begin
          _values, _flags, positional = parse_job_options(args, [] of String, [] of String)
          unless positional.size == 1
            raise ArgumentError.new("usage: jobs:show <id>")
          end
          id = parse_job_id(positional.first)
          row = Altair::Jobs::Queue.get(id)
          unless row
            err.puts "Job #{id} not found."
            return 1
          end
          fields = [
            {"Job", "#{row.job_class} (id #{row.id})"},
            {"Status", "#{row.status} (attempts #{row.attempts})"},
            {"Queue", row.queue},
            {"Schedule", row.schedule_name || "-"},
            {"Run at", format_job_time(row.run_at)},
            {"Enqueued", format_job_time(row.created_at)},
            {"Updated", format_job_time(row.updated_at)},
            {"Payload", row.payload},
            {"Last error", row.last_error || "-"},
          ]
          fields.each do |label, value|
            io.puts "#{label.ljust(11)}#{value}"
          end
          0
        rescue ex : ArgumentError
          err.puts "Error: #{ex.message}"
          1
        end
      end

      # Retries one failed job by id, or every failed job (optionally scoped
      # by `--job-class`), resetting attempts and last_error. Prints affected
      # ids. Returns 0 when at least one row changed, 1 otherwise.
      def jobs_retry(app : A.class, args : Array(String) = [] of String,
                     io : IO = STDOUT, err : IO = STDERR, input : IO = STDIN) : Int32 forall A
        app.instance
        begin
          values, flags, positional = parse_job_options(
            args, ["--job-class"], ["--all-failed", "--force"]
          )
          job_class = values["--job-class"]?
          if positional.size > 1
            raise ArgumentError.new("usage: jobs:retry <id> | --all-failed [--job-class NAME]")
          end
          if id_arg = positional.first?
            retry_single_job(id_arg, job_class, flags, io, err)
          else
            retry_bulk_jobs(job_class, flags, io, err, input)
          end
        rescue ex : ArgumentError
          err.puts "Error: #{ex.message}"
          1
        end
      end

      private def retry_single_job(id_arg : String, job_class : String?,
                                   flags : Hash(String, Bool), io : IO, err : IO) : Int32
        if flags.fetch("--all-failed", false) || !job_class.nil?
          raise ArgumentError.new("cannot combine an id with --all-failed or --job-class")
        end
        id = parse_job_id(id_arg)
        if Altair::Jobs::Queue.retry(id)
          io.puts "Retried job #{id}."
          return 0
        end
        row = Altair::Jobs::Queue.get(id)
        if row
          err.puts "Job #{id} is not in failed state (status: #{row.status}); nothing retried."
        else
          err.puts "Job #{id} not found."
        end
        1
      end

      private def retry_bulk_jobs(job_class : String?, flags : Hash(String, Bool),
                                  io : IO, err : IO, input : IO) : Int32
        if job_class.nil? && !flags.fetch("--all-failed", false)
          raise ArgumentError.new("usage: jobs:retry <id> | --all-failed | --job-class NAME")
        end
        action = "retry failed#{job_class ? " #{job_class}" : ""} jobs"
        unless confirm_production(action, flags.fetch("--force", false), err, input)
          return 1
        end
        retried, skipped = collect_retried_jobs(job_class)
        if retried.empty?
          if skipped > 0
            err.puts "No jobs retried (skipped #{skipped})."
          else
            err.puts "No failed jobs matched."
          end
          return 1
        end
        io.puts "Retried #{retried.size} job(s), skipped #{skipped}."
        io.puts "Affected ids: #{retried.join(", ")}"
        0
      end

      private def collect_retried_jobs(job_class : String?) : {Array(Int64), Int32}
        retried = [] of Int64
        skipped = 0
        loop do
          rows = Altair::Jobs::Queue.list(status: "failed", limit: 100, job_class: job_class)
          break if rows.empty?
          progressed = false
          rows.each do |row|
            if Altair::Jobs::Queue.retry(row.id)
              retried << row.id
              progressed = true
            else
              skipped += 1
            end
          end
          break unless progressed
        end
        {retried, skipped}
      end

      # Dead-letters one failed job as discarded. Returns 0 on success, 1
      # when missing, not failed, refused in production, or already changed.
      def jobs_discard(app : A.class, args : Array(String) = [] of String,
                       io : IO = STDOUT, err : IO = STDERR, input : IO = STDIN) : Int32 forall A
        app.instance
        begin
          _values, flags, positional = parse_job_options(args, [] of String, ["--force"])
          unless positional.size == 1
            raise ArgumentError.new("usage: jobs:discard <id>")
          end
          id = parse_job_id(positional.first)
          row = Altair::Jobs::Queue.get(id)
          unless row
            err.puts "Job #{id} not found."
            return 1
          end
          if row.status != "failed"
            err.puts "Job #{id} is not in failed state (status: #{row.status}); nothing discarded."
            return 1
          end
          unless confirm_production("discard job #{id}", flags.fetch("--force", false), err, input)
            return 1
          end
          unless Altair::Jobs::Queue.discard(id)
            err.puts "Job #{id} could not be discarded (status changed)."
            return 1
          end
          io.puts "Discarded job #{id}."
          0
        rescue ex : ArgumentError
          err.puts "Error: #{ex.message}"
          1
        end
      end

      # Deletes old rows for the selected statuses (`--done`, `--discarded`,
      # `--all`), honoring `--older-than`. Refuses failed rows without
      # `--all` and never touches pending or running rows. Returns 0 when
      # rows were deleted, 1 otherwise.
      def jobs_clear(app : A.class, args : Array(String) = [] of String,
                     io : IO = STDOUT, err : IO = STDERR, input : IO = STDIN) : Int32 forall A
        app.instance
        begin
          values, flags, positional = parse_job_options(
            args, ["--older-than"], ["--done", "--discarded", "--failed", "--all", "--force"]
          )
          raise ArgumentError.new("unexpected argument #{positional.first.inspect}") unless positional.empty?
          cutoff = Time.utc
          if raw = values["--older-than"]?
            cutoff = Time.utc - parse_job_duration(raw)
          end
          all = flags.fetch("--all", false)
          failed_flag = flags.fetch("--failed", false)
          if failed_flag && !all
            err.puts "Refusing to clear failed jobs without --all — failed rows are failure evidence."
            return 1
          end
          statuses = [] of String
          statuses << "done" if flags.fetch("--done", false)
          statuses << "discarded" if flags.fetch("--discarded", false)
          statuses << "failed" if failed_flag
          statuses.concat(["done", "failed", "discarded"]) if all
          statuses.uniq!
          if statuses.empty?
            raise ArgumentError.new("specify at least one of --done, --discarded, or --all")
          end
          unless confirm_production("clear #{statuses.join(", ")} jobs", flags.fetch("--force", false), err, input)
            return 1
          end
          deleted = Altair::Jobs::Queue.clear(statuses, cutoff)
          io.puts "Deleted #{deleted} job(s)."
          deleted > 0 ? 0 : 1
        rescue ex : ArgumentError
          err.puts "Error: #{ex.message}"
          1
        end
      end

      private def parse_job_options(args : Array(String), value_flags : Array(String),
                                    bool_flags : Array(String)) : {Hash(String, String), Hash(String, Bool), Array(String)}
        values = {} of String => String
        flags = {} of String => Bool
        positional = [] of String
        index = 0
        while index < args.size
          arg = args[index]
          if arg.starts_with?("--")
            if sep = arg.index('=')
              flag = arg[0, sep]
              value = arg[(sep + 1)..]
              unless value_flags.includes?(flag)
                raise ArgumentError.new("unknown option #{flag}")
              end
              raise ArgumentError.new("#{flag} requires a value") if value.empty?
              values[flag] = value
            elsif bool_flags.includes?(arg)
              flags[arg] = true
            elsif value_flags.includes?(arg)
              value = args[index + 1]?
              if value.nil? || value.starts_with?("--")
                raise ArgumentError.new("#{arg} requires a value")
              end
              values[arg] = value
              index += 1
            else
              raise ArgumentError.new("unknown option #{arg}")
            end
          elsif arg.starts_with?("-") && arg != "-"
            raise ArgumentError.new("unknown option #{arg}")
          else
            positional << arg
          end
          index += 1
        end
        {values, flags, positional}
      end

      private def parse_job_id(raw : String) : Int64
        value = raw.to_i64?
        raise ArgumentError.new("invalid job id #{raw.inspect}") unless value && value > 0
        value
      end

      private def parse_job_duration(raw : String) : Time::Span
        match = raw.match(/\A(\d+)([smhdw])\z/i)
        raise ArgumentError.new("invalid duration #{raw.inspect} (use e.g. 7d, 24h)") unless match
        amount = match[1].to_i64
        raise ArgumentError.new("duration must be positive") unless amount > 0
        case match[2].downcase
        when "s" then amount.seconds
        when "m" then amount.minutes
        when "h" then amount.hours
        when "d" then amount.days
        else          amount.weeks
        end
      end

      private def confirm_production(action : String, force : Bool, err : IO, input : IO) : Bool
        return true unless Altair.env.production?
        return true if force
        err.print "This will #{action} in production. Continue? [y/N] "
        err.flush
        answer = input.gets
        if answer && {"y", "yes"}.includes?(answer.strip.downcase)
          true
        else
          err.puts
          err.puts "Refusing to #{action} in production — pass --force to override."
          false
        end
      end

      private def display_job_error(text : String?, limit : Int32 = 60) : String
        return "-" if text.nil? || text.empty?
        clean = text.gsub(/[\r\n\t]+/, " ")
        clean.size > limit ? "#{clean[0, limit - 3]}..." : clean
      end

      private def format_job_time(time : Time?) : String
        return "-" unless time
        time.to_utc.to_s("%F %H:%M:%S")
      end

      private def render_jobs_table(io : IO, headers : Array(String), rows : Array(Array(String))) : Nil
        widths = headers.map(&.size)
        rows.each do |row|
          row.each_with_index do |cell, index|
            widths[index] = cell.size if cell.size > widths[index]
          end
        end
        ([headers] + rows).each do |cells|
          line = cells.map_with_index do |cell, index|
            index == cells.size - 1 ? cell : cell.ljust(widths[index])
          end.join("  ")
          io.puts line
        end
      end

      # Builds a migration runner wired to the application's database and
      # paths, plus the connection the caller must close.
      private def build_runner(app : A.class) : {Altair::Record::Migrations::Runner, Altair::Record::Connection} forall A
        instance = app.instance
        conn = Altair::Record::Connection.for(instance)
        runner = Altair::Record::Migrations::Runner.new(
          conn,
          Path.new("db/migrations"),
          Path.new("db/schema.cr"),
          conn.adapter
        )
        {runner, conn}
      end
    end
  end
end
