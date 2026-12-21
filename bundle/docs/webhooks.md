# Webhooks

`Altair::Webhooks` verifies inbound webhook deliveries against their HMAC
signature using the raw request body captured before parsing. Built-in
schemes:

| Scheme | Header | Signed material |
|---|---|---|
| `:stripe` | `Stripe-Signature` (`t=...,v1=...`) | `"{t}.{raw_body}"` |
| `:github` | `X-Hub-Signature-256` (`sha256=<hex>`) | `raw_body` |
| `:shopify` | `X-Shopify-Hmac-Sha256` (base64) | `raw_body` |
| `:slack` | `X-Slack-Signature` + `X-Slack-Request-Timestamp` | `"v0:{ts}:{raw_body}"` |
| `:generic` | caller-named | `raw_body` |

Signature comparisons use `Crypto::Subtle.constant_time_compare`. Schemes
carrying timestamps enforce a five-minute tolerance by default
(`tolerance:` overrides it).

## Controller helper

```crystal
class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token

  def stripe : Nil
    unless verify_webhook(secret: ENV["STRIPE_WEBHOOK_SECRET"]?,
                          scheme: :stripe, tolerance: 5.minutes)
      return render text: "invalid signature",
                    status: ::HTTP::Status::BAD_REQUEST
    end
    event = request.json.not_nil!
    head :ok
  end
end
```

`verify_webhook` returns `false` on failure. `verify_webhook!` raises
`Altair::Webhooks::InvalidSignature` whose `reason` is `:missing_header`,
`:expired` or `:bad_signature`; rescue it and answer with a plain failure
status that never echoes the secret, header or payload.
`verify_webhook_reason` returns `nil` or the reason symbol.

Options: `header:` (raw value or header name), `header_name:` (for
`:generic`), `timestamp_header:` (optional timestamp for `:generic`) and
`now:` (deterministic tests).

Per-provider calls:

```crystal
verify_webhook(secret: ENV["STRIPE_WEBHOOK_SECRET"]?, scheme: :stripe)
verify_webhook(secret: ENV["GITHUB_WEBHOOK_SECRET"]?, scheme: :github)
verify_webhook(secret: ENV["SHOPIFY_WEBHOOK_SECRET"]?, scheme: :shopify)
verify_webhook(secret: ENV["SLACK_SIGNING_SECRET"]?, scheme: :slack)
verify_webhook(secret: ENV["WEBHOOK_SECRET"]?, scheme: :generic,
               header: "X-Custom-Signature")
```

## Command-line checks

GitHub (`X-Hub-Signature-256: sha256=<hex>`):

```sh
body='{"hello":"world"}'
secret='your-webhook-secret'
sig="sha256=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')"
curl -X POST http://localhost:3000/webhooks/github \
  -H "Content-Type: application/json" \
  -H "X-Hub-Signature-256: $sig" --data-binary "$body"
```

Stripe (`Stripe-Signature: t=<ts>,v1=<hex>` over `"<ts>.<body>"`):

```sh
ts=$(date +%s)
sig=$(printf '%s.%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')
curl -X POST http://localhost:3000/webhooks/stripe \
  -H "Content-Type: application/json" \
  -H "Stripe-Signature: t=$ts,v1=$sig" --data-binary "$body"
```

Shopify (`X-Shopify-Hmac-Sha256: <base64>`):

```sh
sig=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -binary | base64)
curl -X POST http://localhost:3000/webhooks/shopify \
  -H "Content-Type: application/json" \
  -H "X-Shopify-Hmac-Sha256: $sig" --data-binary "$body"
```

Slack (`v0:<ts>:<body>`):

```sh
ts=$(date +%s)
sig=$(printf 'v0:%s:%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')
curl -X POST http://localhost:3000/webhooks/slack \
  -H "Content-Type: application/json" \
  -H "X-Slack-Signature: v0=$sig" \
  -H "X-Slack-Request-Timestamp: $ts" --data-binary "$body"
```

## Replays, retries and CSRF

Webhook routes typically `skip_before_action :verify_authenticity_token`;
verify the signature before parsing or acting on the payload. Provider
retries within the timestamp tolerance pass again — de-duplicate by event
id in the application and keep side effects idempotent. The older
`Altair::Webhooks::Verifier` adds a bounded per-process one-shot
`ReplayCache` for Stripe-style headers; multi-process deployments must
share it or rely on event-id de-duplication. `RateLimit` applies normally.
Debug error pages redact signature headers, and failure responses never
echo the secret or expected signature.
