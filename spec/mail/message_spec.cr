require "../spec_helper"
require "../../src/altair/mail/mail"

private def rendered_message(to = ["reader@example.test"], from : String? = "sender@example.test",
                             subject = "Hello", text = "Body line", html : String? = nil,
                             headers = {} of String => String)
  Altair::Mail::Message.new(to: to, from: from, subject: subject, text: text,
    html: html, headers: headers)
end

describe Altair::Mail::Message do
  it "renders required headers with CRLF line endings" do
    msg = rendered_message
    rendered = msg.render
    rendered.should start_with("From: sender@example.test\r\n")
    rendered.should contain("To: reader@example.test\r\n")
    rendered.should contain("Subject: Hello\r\n")
    rendered.should match(/^Date: \w{3}, \d{2} \w{3} \d{4} \d{2}:\d{2}:\d{2} [+-]\d{4}/m)
    rendered.should match(/Message-ID: <[0-9a-f]+@altair>\r\n/)
    rendered.should contain("MIME-Version: 1.0\r\n")
    rendered.should contain("Content-Type: text/plain; charset=utf-8\r\n\r\n")
    rendered.should end_with("Body line\r\n")
    rendered.gsub("\r\n", "").should_not contain('\n')
    rendered.gsub("\r\n", "").should_not contain('\r')
    rendered.should eq(msg.to_s)
  end

  it "joins multiple recipients and emits custom headers" do
    rendered = rendered_message(
      to: ["one@example.test", "two@example.test"],
      headers: {"X-Campaign" => "welcome"}
    ).render
    rendered.should contain("To: one@example.test, two@example.test\r\n")
    rendered.should contain("X-Campaign: welcome\r\n")
  end

  it "normalizes LF-only body lines to CRLF" do
    rendered = rendered_message(text: "first\nsecond").render
    rendered.should end_with("first\r\nsecond\r\n")
  end

  it "renders a multipart/alternative message when html is present" do
    rendered = rendered_message(text: "plain", html: "<b>rich</b>").render
    rendered.should match(/Content-Type: multipart\/alternative; boundary="----altair_[0-9a-f]+"\r\n/)
    boundary = rendered[/boundary="(----altair_[0-9a-f]+)"/, 1]
    rendered.should contain("--#{boundary}\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nplain\r\n")
    rendered.should contain("--#{boundary}\r\nContent-Type: text/html; charset=utf-8\r\n\r\n<b>rich</b>\r\n")
    rendered.should end_with("--#{boundary}--\r\n")
  end

  it "keeps the generated id and date stable across renders" do
    msg = rendered_message
    msg.render.should eq(msg.render)
  end

  it "returns a copy of the envelope recipients" do
    msg = rendered_message(to: ["one@example.test", "two@example.test"])
    recipients = msg.envelope_recipients
    recipients.should eq(["one@example.test", "two@example.test"])
    recipients.clear
    msg.envelope_recipients.should eq(["one@example.test", "two@example.test"])
  end

  it "rejects newlines in recipient addresses" do
    expect_raises(ArgumentError, /CR or LF/) do
      rendered_message(to: ["a@example.test\r\nBcc: victim@example.test"])
    end
  end

  it "rejects newlines in the from address" do
    expect_raises(ArgumentError, /CR or LF/) { rendered_message(from: "a@example.test\nBcc: victim@example.test") }
  end

  it "rejects newlines in the subject" do
    expect_raises(ArgumentError, /CR or LF/) { rendered_message(subject: "Hi\r\nBcc: victim@example.test") }
  end

  it "rejects newlines in custom header names and values" do
    expect_raises(ArgumentError, /header name/) { rendered_message(headers: {"X-A\r\nBcc" => "v"}) }
    expect_raises(ArgumentError, /CR or LF/) { rendered_message(headers: {"X-A" => "v\r\nBcc: victim@example.test"}) }
  end

  it "rejects invalid mutations at render time" do
    msg = rendered_message
    msg.subject = "Hi\nBcc: victim@example.test"
    expect_raises(ArgumentError, /CR or LF/) { msg.render }
  end

  it "requires a sender and at least one recipient" do
    expect_raises(ArgumentError, /from address/) { rendered_message(from: nil).render }
    expect_raises(ArgumentError, /recipient/) { rendered_message(to: [] of String) }
  end
end
