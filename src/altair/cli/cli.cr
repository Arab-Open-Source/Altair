# Altair — the batteries-included web framework for Crystal.
#
# This file defines `Altair::CLI`, the command-line surface of the
# framework. It dispatches the generator commands (`new`, `generate`) that
# create projects and scaffold files, prints help, and forwards
# app-context commands (`server`, `routes`, `db:*`) to the project
# launcher when run from inside a generated project — so `altair server`
# works from anywhere in an application, old or new, without knowing about
# `bin/altair`. The generator half lives here so it is shared between a
# fresh checkout's `bin/altair` and the framework shard.
require "process"

module Altair
  module CLI
    # The app-context commands a project launcher exposes.
    PROJECT_COMMANDS = %w[server routes db:create db:migrate db:rollback db:seed db:drop assets:precompile jobs:work jobs:stats jobs:list jobs:show jobs:retry jobs:discard jobs:clear]

    # Every command known to the standalone CLI.
    KNOWN_COMMANDS = %w[new generate g docs examples install update version help] + PROJECT_COMMANDS

    # Dispatches the given arguments to a command. Returns a process exit
    # code. Recognizes `new`, `generate`/`g`, `install`, `update`,
    # `version` and `help`. App-context commands (`server`, `routes`,
    # `db:*`, `assets:precompile`, `jobs:*`) are forwarded to the
    # surrounding project launcher when present. `altair <command> --help`
    # prints the same page as `altair help <command>` for every known
    # command.
    def self.run(args : Array(String), *, io : IO = STDOUT) : Int32
      if page = help_flag_for(args)
        io.puts page
        return 0
      end

      case args[0]?
      when "new"
        Generators::New.run(args[1..])
      when "generate", "g"
        Generators.run(args[1..])
      when "install"
        Install.run(args[1..])
      when "update"
        Update.run(args[1..])
      when "docs"
        Docs.run(args[1..])
      when "examples"
        Examples.run(args[1..])
      when "version", "-v", "--version"
        io.puts "Altair #{Altair::VERSION}"
        0
      when "help", "--help", "-h", nil
        if args[1]?
          io.puts help_for(args[1])
        else
          io.puts help
        end
        0
      else
        if project_command?(args[0]?)
          if dir = find_project_dir
            return run_project(args, dir)
          else
            abort "#{args[0]?} must be run inside an Altair project (no bin/altair.cr found walking up from #{Dir.current}) — did you run `altair new`?"
          end
        end
        abort unknown_command_message(args[0]?)
      end
    end

    # The help page requested by `<command> --help`, or nil for other
    # invocations.
    private def self.help_flag_for(args : Array(String)) : String?
      return unless args.size > 1 && args[1] == "--help"
      return unless KNOWN_COMMANDS.includes?(args[0])
      help_for(args[0])
    end

    # The unknown-command error with did-you-mean suggestions and the main
    # usage text.
    private def self.unknown_command_message(input : String?) : String
      String.build do |buf|
        buf << "Unknown command: #{input || "(none)"}"
        suggestions = did_you_mean(input || "")
        unless suggestions.empty?
          buf << "\n\nDid you mean one of these?\n"
          suggestions.each { |suggestion| buf << "  #{suggestion}\n" }
        end
        buf << "\n#{help}"
      end
    end

    # Returns up to three close matches for `input` among known commands.
    def self.did_you_mean(input : String) : Array(String)
      scored = KNOWN_COMMANDS.map { |command| {command, levenshtein(input, command)} }
        .select { |_, dist| dist <= 3 && dist > 0 }
        .sort_by! { |_, dist| dist }
        .first(3)
        .map(&.[0])
      scored
    end

    # Levenshtein distance between two strings.
    private def self.levenshtein(a : String, b : String) : Int32
      return b.size if a.empty?
      return a.size if b.empty?
      prev = (0..b.size).to_a
      curr = Array(Int32).new(b.size + 1, 0)
      a.each_char.with_index(1) do |char_a, outer_index|
        curr[0] = outer_index
        b.each_char.with_index(1) do |char_b, inner_index|
          cost = char_a == char_b ? 0 : 1
          curr[inner_index] = {prev[inner_index] + 1, curr[inner_index - 1] + 1, prev[inner_index - 1] + cost}.min
        end
        prev, curr = curr, prev
      end
      prev[b.size]
    end

    # True when `command` is an app-context command that must run against a
    # project's compiled source rather than the global binary.
    def self.project_command?(command : String?) : Bool
      PROJECT_COMMANDS.includes?(command)
    end

    # The directory of the Altair project surrounding the current working
    # directory, or nil. A project is recognized by its `bin/altair.cr`
    # launcher or its shard.yml with src/ directory.
    def self.find_project_dir : Path?
      dir = Path[Dir.current]
      loop do
        return dir if File.exists?(dir / "bin" / "altair.cr") || (File.exists?(dir / "shard.yml") && Dir.exists?(dir / "src"))
        parent = dir.parent
        break if parent == dir
        dir = parent
      end
      nil
    end

    # Forwards `args` to the project launcher in `dir`. Prefers an
    # executable `bin/altair` (the sh wrapper) and falls back to
    # `crystal run bin/altair.cr` for projects that only carry the `.cr`
    # file. Returns the child process's exit code.
    def self.run_project(args : Array(String), dir : Path) : Int32
      command, cargs = project_launcher(dir, args)
      process = Process.run(command, cargs, chdir: dir.to_s, output: STDOUT, error: STDERR, input: STDIN)
      process.exit_code
    end

    # The command and arguments that run `args` inside the project at
    # `dir`. Returns `["bin/altair", args]` when the wrapper exists,
    # otherwise `["crystal", ["run", entry, "--", *args]]`.
    def self.project_launcher(dir : Path, args : Array(String)) : {String, Array(String)}
      wrapper = dir / "bin" / "altair"
      if File.exists?(wrapper)
        {wrapper.to_s, args}
      elsif File.exists?(dir / "bin" / "altair.cr")
        {"crystal", ["run", (dir / "bin" / "altair.cr").to_s, "--"] + args}
      else
        entry = Watcher.resolve_entry(dir, nil)
        {"crystal", ["run", (dir / entry).to_s, "--"] + args}
      end
    end

    # The command-line help text.
    def self.help : String
      <<-TXT
        Altair #{Altair::VERSION} — the batteries-included web framework for Crystal.

        Usage:
          altair new <name> [-d DB] [--api]         create a new application
          altair generate <type> <args> ...         scaffold files (alias: g)
          altair docs [<topic> ...] [--open]        read offline framework guides
          altair examples [<name>] [--copy NAME]    list or copy starter examples
          altair g scaffold Post title:string       model, migration, controller and views
          altair g model Post title:string          a model + table
          altair g migration CreatePosts ...        a timestamped migration
          altair g controller Posts                 a controller + views
          altair install [--dir DIR] [--force]      copy the binary onto your PATH
          altair update [--check] [--force]         update to the latest release
          altair version                            print the framework version
          altair help [command]                     print this help or help for a command

        Project commands (inside a generated project, forwarded from any subdirectory):
          altair server [options]                   run the app (see: altair help server)
          altair routes                             print the compiled route table
          altair db:create                          create databases from config/database.yml
          altair db:migrate                         apply pending migrations
          altair db:rollback                        undo the latest migration
          altair db:seed                            run blocks in db/seeds.cr
          altair db:drop [--force]                  drop configured databases
          altair assets:precompile                  fingerprint assets/ into public/assets
          altair jobs:work                          run the background-jobs worker
          altair jobs:stats                         print background-job status counts
          altair jobs:list [--status S] [--limit N] [--queue Q] [--job-class C]
                                                    list background jobs
          altair jobs:show <id>                     show a job's payload and last error
          altair jobs:retry <id> | --all-failed     re-queue failed background jobs
          altair jobs:discard <id> [--force]        dead-letter a failed job
          altair jobs:clear --done|--discarded|--all [--older-than 7d] [--force]
                                                    delete old job rows

        Run `altair help <command>` or `altair <command> --help` for usage and
        options. Inside a generated project, these commands run against that
        project's application (the standalone binary forwards to the nearest
        project).
        TXT
    end

    # Per-command help. Falls back to the general help when unknown.
    def self.help_for(command : String) : String
      general_help_for(command) || project_help_for(command) || jobs_help_for(command) || help
    end

    private def self.general_help_for(command : String) : String?
      case command
      when "new"
        <<-TXT
          Usage: altair new <name> [-d sqlite|postgresql] [--api] [--with-examples]
                                [--framework-path DIR]

            Creates a new Altair application in <name> with a Dockerfile,
            .dockerignore and compose.yml. <name> may include a path
            (e.g. a/b or /tmp/my_app); only its basename becomes the
            application name, which must be lowercase letters, digits and
            underscores starting with a letter.

            Options:
              -d, --database DB      sqlite (default) or postgresql
                  --api              JSON-only project without views or assets
                  --with-examples    copy curated examples into examples/altair/
                  --framework-path DIR   use a local framework checkout instead of GitHub
              (also: --framework-path=DIR or ALTAIR_PATH env var)
          TXT
      when "docs"
        <<-TXT
          Usage: altair docs [<topic> ...] [--list] [--open] [--refresh]

            Lists or prints curated guides from the installed framework
            bundle, offline. Topic lookup accepts several words, e.g.
            `altair docs record associations`. --open opens the matching
            online page; --refresh updates the project-local bundle cache.
          TXT
      when "examples"
        <<-TXT
          Usage: altair examples [<name>] [--copy [name|all]]

            Lists or prints the curated starter examples. --copy copies
            their sources into examples/altair/ of the current project.
          TXT
      when "generate", "g"
        Generators.generator_help
      when "install"
        "Usage: altair install [--dir DIR] [--force]\n  Copies the built binary onto your PATH.\n"
      when "update"
        "Usage: altair update [--check] [--force]\n  Checks GitHub for the latest release and verifies the download.\n"
      when "version"
        "Usage: altair version\n  Prints the framework version.\n"
      end
    end

    private def self.project_help_for(command : String) : String?
      case command
      when "server"
        Watcher::Options.help
      when "routes"
        <<-TXT
          Usage: altair routes

            Prints the compiled route table in registration order: HTTP method,
            path pattern and named helper when present. Requires no database
            connection.
          TXT
      when "db:create"
        <<-TXT
          Usage: altair db:create

            Creates every environment database declared in config/database.yml.
            PostgreSQL targets are created through the maintenance database;
            SQLite paths are created as files. Existing databases are skipped
            and DATABASE_URL overrides the file when set.
          TXT
      when "db:migrate"
        <<-TXT
          Usage: altair db:migrate

            Applies pending migrations from db/migrations and regenerates
            db/schema.cr. Prints the applied count or "Already up to date."
          TXT
      when "db:rollback"
        <<-TXT
          Usage: altair db:rollback

            Rolls back the most recently applied migration and regenerates
            db/schema.cr. Prints "Nothing to roll back." when none are applied.
          TXT
      when "db:seed"
        <<-TXT
          Usage: altair db:seed

            Runs every block registered in db/seeds.cr in registration order.
            Blocks re-run on every invocation; guard with `unless Model.exists?`
            to keep seeds idempotent.
          TXT
      when "db:drop"
        <<-TXT
          Usage: altair db:drop [--force]

            Drops every environment database declared in config/database.yml.
            Refuses in production unless --force is passed.
          TXT
      when "assets:precompile"
        <<-TXT
          Usage: altair assets:precompile

            Fingerprints files from assets/ into public/assets/ and writes the
            manifest used by the view helpers. Prints each compiled logical path
            and URL, or a message when assets/ has no files.
          TXT
      end
    end

    private def self.jobs_help_for(command : String) : String?
      case command
      when "jobs:list"
        <<-TXT
          Usage: altair jobs:list [--status STATUS] [--limit N] [--queue QUEUE] [--job-class CLASS]

            Lists background jobs newest first in aligned columns. STATUS is one
            of pending, running, done, failed or discarded. Default limit is 20.
          TXT
      when "jobs:show"
        <<-TXT
          Usage: altair jobs:show <id>

            Prints one job's class, status, queue, timestamps, payload JSON and
            last error. Exits 1 when the id does not exist.
          TXT
      when "jobs:retry"
        <<-TXT
          Usage: altair jobs:retry <id>
                 altair jobs:retry --all-failed [--job-class CLASS] [--force]

            Re-queues failed jobs as pending, resetting attempts to zero and
            clearing last_error. Prints the affected ids. In production, bulk
            retry prompts for confirmation unless --force is passed.
          TXT
      when "jobs:discard"
        <<-TXT
          Usage: altair jobs:discard <id> [--force]

            Dead-letters a failed job as discarded so it is never claimed again.
            In production, prompts for confirmation unless --force is passed.
          TXT
      when "jobs:clear"
        <<-TXT
          Usage: altair jobs:clear --done | --discarded | --all [--older-than D] [--force]

            Deletes old job rows by updated_at. D is a duration such as 7d, 24h
            or 30d; omit it to clear every matching row. Failed rows require
            --all; pending and running rows are never touched. In production,
            prompts for confirmation unless --force is passed.
          TXT
      when "jobs:work"
        <<-TXT
          Usage: altair jobs:work

            Runs the background-jobs worker until interrupted, enqueuing due
            recurring schedules on the same loop. Uses the project's configured
            database and job queues.
          TXT
      when "jobs:stats"
        <<-TXT
          Usage: altair jobs:stats

            Prints background-job status counts (pending, running, done, failed
            and discarded), plus per-schedule counts when recurring schedules
            exist.
          TXT
      end
    end
  end
end
