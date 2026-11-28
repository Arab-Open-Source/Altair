require "../spec_helper"
require "../../src/altair/mail/mail"

private def mail_message(from : String? = nil) : Altair::Mail::Message
  Altair::Mail::Message.new(to: ["reader@example.test"], from: from,
    subject: "Hello", text: "body")
end

describe Altair::Mail do
  before_each { Altair::Mail.reset }
  after_each { Altair::Mail.reset }

  it "delivers through the configured adapter with the default sender" do
    adapter = Altair::Mail::TestAdapter.new
    Altair::Mail.configure do |config|
      config.from = "app@example.test"
      config.adapter = adapter
    end
    msg = mail_message

    Altair::Mail.deliver(msg)

    msg.from.should eq("app@example.test")
    adapter.last.should eq(msg)
    Altair::Mail.from.should eq("app@example.test")
    Altair::Mail.adapter.should eq(adapter)
  end

  it "keeps an explicit message sender" do
    adapter = Altair::Mail::TestAdapter.new
    Altair::Mail.from = "app@example.test"
    Altair::Mail.adapter = adapter
    msg = mail_message("other@example.test")
    Altair::Mail.deliver(msg)
    msg.from.should eq("other@example.test")
  end

  it "raises when no adapter is configured" do
    expect_raises(Altair::Mail::DeliveryError, /no mail adapter/) do
      Altair::Mail.deliver(mail_message("app@example.test"))
    end
  end

  it "rejects a default sender with a newline" do
    expect_raises(ArgumentError, /CR or LF/) do
      Altair::Mail.from = "app@example.test\nBcc: victim@example.test"
    end
  end
end
