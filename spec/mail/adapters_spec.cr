require "../spec_helper"
require "file_utils"
require "../../src/altair/mail/mail"

describe Altair::Mail::TestAdapter do
  it "records, returns and clears delivered messages" do
    adapter = Altair::Mail::TestAdapter.new
    first = Altair::Mail::Message.new(to: ["a@example.test"], from: "from@example.test",
      subject: "First", text: "body")
    second = Altair::Mail::Message.new(to: ["b@example.test"], from: "from@example.test",
      subject: "Second", text: "body")

    adapter.last.should be_nil
    adapter.deliver(first)
    adapter.deliver(second)
    adapter.sent.should eq([first, second])
    adapter.last.should eq(second)
    adapter.clear
    adapter.sent.should be_empty
    adapter.last.should be_nil
  end
end

describe Altair::Mail::FileAdapter do
  it "creates the directory and writes each message as an .eml file" do
    root = Path.new(Dir.tempdir, "altair_mail_#{Random.rand(1_000_000)}")
    begin
      adapter = Altair::Mail::FileAdapter.new(root)
      message = Altair::Mail::Message.new(to: ["a@example.test"], from: "from@example.test",
        subject: "Saved", text: "hello")
      adapter.deliver(message)
      adapter.deliver(message)

      files = Dir.glob(root.join("*.eml").to_s)
      files.size.should eq(2)
      files.each do |file|
        Path.new(file).parent.should eq(root)
        Path.new(file).basename.should match(/\A\d{14}_[0-9a-f]{16}\.eml\z/)
        ::File.read(file).should eq(message.render)
      end
    ensure
      FileUtils.rm_rf(root)
    end
  end
end
