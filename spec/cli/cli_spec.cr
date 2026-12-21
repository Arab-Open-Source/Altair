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
      %w[server routes db:migrate db:rollback db:seed assets:precompile jobs:work jobs:stats
        jobs:list jobs:show jobs:retry jobs:discard jobs:clear].each do |command|
        Altair::CLI.project_command?(command).should be_true
      end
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
    end

    it "returns help for each jobs operations command" do
      %w[jobs:list jobs:show jobs:retry jobs:discard jobs:clear].each do |command|
        help = Altair::CLI.help_for(command)
        help.should contain(command)
        help.should contain("Usage: altair #{command}")
      end
    end
  end
end
