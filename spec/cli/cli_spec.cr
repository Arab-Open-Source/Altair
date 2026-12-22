# Specs for `Altair::CLI`, the top-level command dispatcher.

require "../spec_helper"
require "file_utils"

private def in_tempdir(&)
  dir = Path.new(Dir.tempdir, "altair_cli_#{Random.rand(1_000_000)}")
  FileUtils.mkdir_p(dir)
  previous = Dir.current
  begin
    Dir.cd(dir.to_s)
    yield
  ensure
    Dir.cd(previous)
    FileUtils.rm_rf(dir)
  end
end

module Altair::CLI
  describe ".project_command?" do
    it "recognizes app-context commands" do
      Altair::CLI::PROJECT_COMMANDS.each do |command|
        Altair::CLI.project_command?(command).should be_true
      end
      Altair::CLI::PROJECT_COMMANDS.should contain("db:create")
      Altair::CLI::PROJECT_COMMANDS.should contain("db:drop")
    end

    it "rejects non-app commands" do
      %w[new version help g scaffold].each do |command|
        Altair::CLI.project_command?(command).should be_false
      end
      Altair::CLI.project_command?(nil).should be_false
    end
  end

  describe ".find_project_dir" do
    it "is nil outside a project" do
      in_tempdir { Altair::CLI.find_project_dir.should be_nil }
    end

    it "finds a project by its bin/altair.cr launcher" do
      in_tempdir do
        Dir.mkdir_p("bin")
        File.write("bin/altair.cr", "require \"altair\"\n")
        Altair::CLI.find_project_dir.should eq(Path[Dir.current])
      end
    end

    it "finds the project from a nested directory" do
      in_tempdir do
        Dir.mkdir_p("bin")
        Dir.mkdir_p("src/app/models")
        File.write("bin/altair.cr", "require \"altair\"\n")
        Dir.cd("src/app/models")
        Altair::CLI.find_project_dir.should eq(Path.new("../../..").expand(Dir.current))
      end
    end
  end

  describe ".project_launcher" do
    it "prefers an executable bin/altair wrapper when present" do
      in_tempdir do
        Dir.mkdir_p("bin")
        File.write("bin/altair", "#!/usr/bin/env sh\n")
        command, args = Altair::CLI.project_launcher(Path[Dir.current], ["server"])
        command.should eq((Path[Dir.current] / "bin" / "altair").to_s)
        args.should eq(["server"])
      end
    end

    it "falls back to crystal run bin/altair.cr for old projects" do
      in_tempdir do
        Dir.mkdir_p("bin")
        File.write("bin/altair.cr", "require \"altair\"\n")
        command, args = Altair::CLI.project_launcher(Path[Dir.current], ["routes"])
        command.should eq("crystal")
        args.should eq(["run", (Path[Dir.current] / "bin" / "altair.cr").to_s, "--", "routes"])
      end
    end
  end

  describe "did-you-mean" do
    it "suggests close commands" do
      Altair::CLI.did_you_mean("servre").should contain("server")
      Altair::CLI.did_you_mean("intall").should contain("install")
      Altair::CLI.did_you_mean("jobs:lst").should contain("jobs:list")
      Altair::CLI.did_you_mean("xyzabc").should be_empty
    end

    it "suggests close generators" do
      Altair::CLI::Generators.generator_suggestions("modl").should contain("model")
      Altair::CLI::Generators.generator_suggestions("scafold").should contain("scaffold")
    end
  end

  describe ".help_for" do
    it "returns specific help for server command" do
      help = Altair::CLI.help_for("server")
      help.should contain("Usage: altair server")
      help.should contain("--watch")
      help.should contain("--no-watch")
      help.should contain("--delay")
      help.should contain("--poll")
    end

    it "returns a specific page for every project command" do
      fallback = Altair::CLI.help
      Altair::CLI::PROJECT_COMMANDS.each do |command|
        help = Altair::CLI.help_for(command)
        help.should contain("Usage: altair #{command}")
        help.should_not eq(fallback)
      end
    end

    it "documents every project command flag" do
      Altair::CLI.help_for("db:drop").should contain("--force")
      Altair::CLI.help_for("jobs:list").should contain("--status")
      Altair::CLI.help_for("jobs:list").should contain("--limit")
      Altair::CLI.help_for("jobs:list").should contain("--queue")
      Altair::CLI.help_for("jobs:list").should contain("--job-class")
      Altair::CLI.help_for("jobs:show").should contain("<id>")
      Altair::CLI.help_for("jobs:retry").should contain("--all-failed")
      Altair::CLI.help_for("jobs:retry").should contain("--job-class")
      Altair::CLI.help_for("jobs:retry").should contain("--force")
      Altair::CLI.help_for("jobs:discard").should contain("--force")
      Altair::CLI.help_for("jobs:clear").should contain("--done")
      Altair::CLI.help_for("jobs:clear").should contain("--discarded")
      Altair::CLI.help_for("jobs:clear").should contain("--all")
      Altair::CLI.help_for("jobs:clear").should contain("--older-than")
      Altair::CLI.help_for("jobs:clear").should contain("--force")
    end

    it "lists every project command in the main help output" do
      help = Altair::CLI.help
      Altair::CLI::PROJECT_COMMANDS.each do |command|
        help.should contain("altair #{command}")
      end
      help.should contain("altair help <command>")
      help.should contain("altair <command> --help")
    end
  end

  describe "help consistency" do
    it "prints the same page for help <command> and <command> --help" do
      Altair::CLI::PROJECT_COMMANDS.each do |command|
        via_help = IO::Memory.new
        Altair::CLI.run(["help", command], io: via_help).should eq(0)
        via_flag = IO::Memory.new
        Altair::CLI.run([command, "--help"], io: via_flag).should eq(0)

        via_help.to_s.should contain("Usage: altair #{command}")
        via_flag.to_s.should eq(via_help.to_s)
      end
    end

    it "documents non-project commands with --help too" do
      %w[new docs examples install update version].each do |command|
        io = IO::Memory.new
        Altair::CLI.run([command, "--help"], io: io).should eq(0)
        io.to_s.should contain("Usage: altair #{command}")
      end
    end

    it "keeps the main help and docs/cli.md in sync" do
      docs_path = (Path[__DIR__] / ".." / ".." / "docs" / "cli.md").expand
      docs = File.read(docs_path)
      Altair::CLI::PROJECT_COMMANDS.each do |command|
        Altair::CLI.help.should contain("altair #{command}")
        docs.should contain("`altair #{command}")
      end
      docs.should contain("altair help <command>")
      docs.should contain("altair <command> --help")
    end
  end
end
