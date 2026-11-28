require "../spec_helper"
require "base64"
require "./fake_smtp_spec"
require "../../src/altair/mail/mail"

private def smtp_message(to = ["one@example.test"], text = "hello") : Altair::Mail::Message
  Altair::Mail::Message.new(to: to, from: "sender@example.test",
    subject: "Hello", text: text)
end

describe Altair::Mail::SMTPAdapter do
  it "completes a plain SMTP delivery with envelope and dot-stuffed data" do
    server = FakeSMTPServer.new
    begin
      adapter = Altair::Mail::SMTPAdapter.new("127.0.0.1", server.port)
      adapter.deliver(smtp_message(to: ["one@example.test", "two@example.test"],
        text: ".dotted line\nnormal line"))
      server.wait

      server.commands.should contain("EHLO localhost")
      server.commands.should contain("MAIL FROM:<sender@example.test>")
      server.commands.should contain("RCPT TO:<one@example.test>")
      server.commands.should contain("RCPT TO:<two@example.test>")
      server.commands.should contain("DATA")
      server.commands.should contain("QUIT")
      server.data.should contain("..dotted line")
      server.data.should contain("normal line")
      server.data.any?(&.starts_with?("From: ")).should be_true
      server.data.should_not contain(".dotted line")
    ensure
      server.close
    end
  end

  it "falls back to HELO when EHLO is rejected" do
    server = FakeSMTPServer.new(ehlo_code: 500)
    begin
      Altair::Mail::SMTPAdapter.new("127.0.0.1", server.port).deliver(smtp_message)
      server.wait
      server.commands.should contain("EHLO localhost")
      server.commands.should contain("HELO localhost")
    ensure
      server.close
    end
  end

  it "sends AUTH PLAIN without leaking credentials in errors" do
    server = FakeSMTPServer.new(auth_code: 535)
    begin
      adapter = Altair::Mail::SMTPAdapter.new("127.0.0.1", server.port,
        username: "user", password: "topsecret")
      error = expect_raises(Altair::Mail::DeliveryError) { adapter.deliver(smtp_message) }
      server.wait

      auth = server.commands.find!(&.starts_with?("AUTH PLAIN "))
      Base64.decode_string(auth["AUTH PLAIN ".size..]).should eq("\0user\0topsecret")
      error.message.to_s.should_not contain("topsecret")
      error.message.to_s.should_not contain(Base64.strict_encode("\0user\0topsecret"))
      error.message.to_s.should contain("535")
    ensure
      server.close
    end
  end

  it "raises a clear error for an unexpected greeting status" do
    server = FakeSMTPServer.new(greeting: 554)
    begin
      adapter = Altair::Mail::SMTPAdapter.new("127.0.0.1", server.port)
      error = expect_raises(Altair::Mail::DeliveryError) { adapter.deliver(smtp_message) }
      server.wait
      error.message.to_s.should contain("greeting")
      error.message.to_s.should contain("554")
    ensure
      server.close
    end
  end

  it "raises a clear error when MAIL FROM is rejected" do
    server = FakeSMTPServer.new(mail_code: 550)
    begin
      adapter = Altair::Mail::SMTPAdapter.new("127.0.0.1", server.port)
      error = expect_raises(Altair::Mail::DeliveryError) { adapter.deliver(smtp_message) }
      server.wait
      error.message.to_s.should contain("MAIL FROM")
      error.message.to_s.should contain("550")
    ensure
      server.close
    end
  end

  it "validates TLS mode and credential pairs before connecting" do
    expect_raises(ArgumentError, /tls must be/) do
      Altair::Mail::SMTPAdapter.new("127.0.0.1", tls: :bogus)
    end
    expect_raises(ArgumentError, /username and password/) do
      Altair::Mail::SMTPAdapter.new("127.0.0.1", username: "user")
    end
  end
end
