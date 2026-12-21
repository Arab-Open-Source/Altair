# Altair — the batteries-included web framework for Crystal.
#
# End-to-end webhook verification through `Altair::Test.boot` and the
# controller helpers: raw-body fidelity, all five provider schemes, failure
# statuses without secret leakage, raising reasons, and CSRF skipping.
require "../spec_helper"
require "base64"
require "openssl/hmac"

module WebhookGatewayConfig
  SECRET = "whsec_gateway_test_secret"
end

class WebhookGatewayBaseController < Altair::Controller
  protect_from_forgery
end

class WebhookGatewayController < WebhookGatewayBaseController
  skip_before_action :verify_authenticity_token

  def stripe : Nil
    unless verify_webhook(secret: WebhookGatewayConfig::SECRET, scheme: :stripe)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    request.json
    head :ok
  end

  def github : Nil
    unless verify_webhook(secret: WebhookGatewayConfig::SECRET, scheme: :github)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end

  def github_vector : Nil
    unless verify_webhook(secret: "It's a Secret to Everybody", scheme: :github)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end

  def shopify : Nil
    unless verify_webhook(secret: WebhookGatewayConfig::SECRET, scheme: :shopify)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end

  def slack : Nil
    unless verify_webhook(secret: WebhookGatewayConfig::SECRET, scheme: :slack)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end

  def generic : Nil
    unless verify_webhook(secret: WebhookGatewayConfig::SECRET, scheme: :generic, header: "X-Custom-Signature")
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end

  def strict : Nil
    verify_webhook!(secret: WebhookGatewayConfig::SECRET, scheme: :stripe)
    head :ok
  rescue ex : Altair::Webhooks::InvalidSignature
    render text: ex.reason.to_s, status: ::HTTP::Status::BAD_REQUEST
  end
end

class WebhookGatewayApp < Altair::Application
  routes do
    post "/webhooks/stripe", to: "webhook_gateway#stripe"
    post "/webhooks/github", to: "webhook_gateway#github"
    post "/webhooks/github-vector", to: "webhook_gateway#github_vector"
    post "/webhooks/shopify", to: "webhook_gateway#shopify"
    post "/webhooks/slack", to: "webhook_gateway#slack"
    post "/webhooks/generic", to: "webhook_gateway#generic"
    post "/webhooks/strict", to: "webhook_gateway#strict"
  end
end

private def gateway_stripe_header(body : String, secret : String = WebhookGatewayConfig::SECRET,
                                  timestamp : Time = Time.utc) : String
  digest = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, "#{timestamp.to_unix}.#{body}")
  "t=#{timestamp.to_unix},v1=#{digest}"
end

private def gateway_github_header(body : String, secret : String = WebhookGatewayConfig::SECRET) : String
  "sha256=" + OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, body)
end

private def gateway_shopify_header(body : String, secret : String = WebhookGatewayConfig::SECRET) : String
  Base64.strict_encode(OpenSSL::HMAC.digest(OpenSSL::Algorithm::SHA256, secret, body))
end

private def gateway_slack_headers(body : String, secret : String = WebhookGatewayConfig::SECRET,
                                  timestamp : Time = Time.utc) : HTTP::Headers
  ts = timestamp.to_unix.to_s
  signature = "v0=" + OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, secret, "v0:#{ts}:#{body}")
  HTTP::Headers{
    "X-Slack-Signature"         => signature,
    "X-Slack-Request-Timestamp" => ts,
  }
end

private def gateway_post(port : Int32, path : String, body : String, headers : HTTP::Headers) : HTTP::Client::Response
  headers["Content-Type"] = "application/json" unless headers.has_key?("Content-Type")
  ::HTTP::Client.post("http://127.0.0.1:#{port}#{path}", body: body, headers: headers)
end

private def with_webhook_gateway(&)
  Altair::Test.boot(WebhookGatewayApp, configure: ->(app : WebhookGatewayApp) {
    app.config.secret_key_base = "webhook-gateway-spec-secret"
    nil
  }) do |port|
    yield port
  end
end

describe "webhook controller verification over HTTP" do
  it "verifies a valid Stripe request over the raw JSON body and skips CSRF" do
    body = %({ "z": 1,  "a": 2 })
    header = HTTP::Headers{"Stripe-Signature" => gateway_stripe_header(body)}
    with_webhook_gateway do |port|
      response = gateway_post(port, "/webhooks/stripe", body, header)
      response.status_code.should eq(200)
      # Provider retries within the tolerance window pass twice; event-id
      # de-duplication stays an application concern.
      retry_response = gateway_post(port, "/webhooks/stripe", body, header)
      retry_response.status_code.should eq(200)
    end
  end

  it "rejects a tampered Stripe payload with 400 and no leaked secrets" do
    body = %({"event":"payment_success"})
    signature = gateway_stripe_header(body)
    tampered = %({"event":"payment_success!"})
    with_webhook_gateway do |port|
      response = gateway_post(port, "/webhooks/stripe", tampered,
        HTTP::Headers{"Stripe-Signature" => signature})
      response.status_code.should eq(400)
      response.body.should eq("invalid signature")
      response.headers.each do |name, values|
        text = "#{name}: #{values.join(",")}"
        text.should_not contain(WebhookGatewayConfig::SECRET)
        text.should_not contain(signature)
      end

      wrong = gateway_stripe_header(body, "wrong-secret")
      wrong_response = gateway_post(port, "/webhooks/stripe", body,
        HTTP::Headers{"Stripe-Signature" => wrong})
      wrong_response.status_code.should eq(400)
      wrong_response.body.should_not contain("wrong-secret")
      wrong_response.body.should_not contain(WebhookGatewayConfig::SECRET)
      wrong_response.body.should_not contain(wrong)
    end
  end

  it "returns the failure reason from the raising variant" do
    body = %({"event":"paid"})
    expired = gateway_stripe_header(body, timestamp: Time.utc - 6.minutes)
    tampered = gateway_stripe_header(body)
    with_webhook_gateway do |port|
      expired_response = gateway_post(port, "/webhooks/strict", body,
        HTTP::Headers{"Stripe-Signature" => expired})
      expired_response.status_code.should eq(400)
      expired_response.body.should eq("expired")

      missing_response = gateway_post(port, "/webhooks/strict", body, HTTP::Headers.new)
      missing_response.status_code.should eq(400)
      missing_response.body.should eq("missing_header")

      bad_response = gateway_post(port, "/webhooks/strict", body + " ", HTTP::Headers{"Stripe-Signature" => tampered})
      bad_response.status_code.should eq(400)
      bad_response.body.should eq("bad_signature")

      ok_response = gateway_post(port, "/webhooks/strict", body,
        HTTP::Headers{"Stripe-Signature" => gateway_stripe_header(body)})
      ok_response.status_code.should eq(200)
    end
  end

  it "verifies GitHub, Shopify, Slack and generic requests through their headers" do
    body = %({"hello":"world"})
    with_webhook_gateway do |port|
      github = gateway_post(port, "/webhooks/github", body,
        HTTP::Headers{"X-Hub-Signature-256" => gateway_github_header(body)})
      github.status_code.should eq(200)

      shopify = gateway_post(port, "/webhooks/shopify", body,
        HTTP::Headers{"X-Shopify-Hmac-Sha256" => gateway_shopify_header(body)})
      shopify.status_code.should eq(200)

      slack = gateway_post(port, "/webhooks/slack", body, gateway_slack_headers(body))
      slack.status_code.should eq(200)

      generic_digest = OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, WebhookGatewayConfig::SECRET, body)
      generic = gateway_post(port, "/webhooks/generic", body,
        HTTP::Headers{"X-Custom-Signature" => generic_digest})
      generic.status_code.should eq(200)

      bad_slack = gateway_post(port, "/webhooks/slack", body,
        HTTP::Headers{
          "X-Slack-Signature"         => "v0=#{OpenSSL::HMAC.hexdigest(OpenSSL::Algorithm::SHA256, WebhookGatewayConfig::SECRET, "v0:#{(Time.utc - 6.minutes).to_unix}:#{body}")}",
          "X-Slack-Request-Timestamp" => (Time.utc - 6.minutes).to_unix.to_s,
        })
      bad_slack.status_code.should eq(400)
    end
  end

  it "matches the GitHub documented signature vector over HTTP" do
    body = "Hello, World!"
    header = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
    with_webhook_gateway do |port|
      response = gateway_post(port, "/webhooks/github-vector", body,
        HTTP::Headers{"X-Hub-Signature-256" => header})
      response.status_code.should eq(200)
    end
  end
end
