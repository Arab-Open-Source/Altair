---
title: "Webhooks guide"
nav_title: "Webhooks"
description: "Verify signed webhook deliveries with provider schemes, constant-time comparison, timestamp tolerance and replay guidance."
group: "Guides"
order: 12
icon: "webhooks"
---

# Webhooks

`Altair::Webhooks` verifies inbound webhook deliveries against their HMAC
signature using the **raw request body** captured before parsing. Five
schemes are built in:

| Scheme | Header read | Signed material | Replay guard |
|---|---|---|---|
| `:stripe` | `Stripe-Signature` | `"{t}.{raw_body}"` | timestamp `t` within tolerance |
| `:github` | `X-Hub-Signature-256` | `raw_body` | application event-id dedup |
| `:shopify` | `X-Shopify-Hmac-Sha256` | `raw_body` | application event-id dedup |
| `:slack` | `X-Slack-Signature` + `X-Slack-Request-Timestamp` | `"v0:{ts}:{raw_body}"` | timestamp `ts` within tolerance |
| `:generic` | caller-named | `raw_body` | optional timestamp header |

Every candidate digest is compared with
`Crypto::Subtle.constant_time_compare`, so signature checks do not leak
timing information. The default timestamp tolerance is five minutes in
either direction; pass `tolerance:` to override it. Webhook endpoints are
called by another service, not a browser, so skip CSRF on those actions
with `skip_before_action :verify_authenticity_token` and verify the
signature **before** touching the payload.

## Controller helper

`Altair::Controller` exposes two helpers over `request.body`:

- `verify_webhook(secret:, scheme: :stripe, tolerance: 5.minutes)` returns
  `false` for a missing, malformed, stale or wrong signature instead of
  raising.
- `verify_webhook!(...)` raises
  `Altair::Webhooks::InvalidSignature` with `reason` set to
  `:missing_header`, `:expired` or `:bad_signature`.

Both accept `header:` to override or supply a raw signature value,
`header_name:` to name a custom header, and `now:` for deterministic tests.
`verify_webhook_reason(...)` returns `nil` or the reason symbol directly.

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
    # process the verified event
    head :ok
  end
end
```

For APIs that prefer exceptions, rescue the generic error and return a
plain failure status — never echo the expected signature, the secret or the
payload back to the caller:

```crystal
class StrictWebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token
  rescue_from Altair::Webhooks::InvalidSignature, handle_with: :invalid_webhook

  def stripe : Nil
    verify_webhook!(secret: ENV["STRIPE_WEBHOOK_SECRET"]?,
                    scheme: :stripe, tolerance: 5.minutes)
    head :ok
  end

  def invalid_webhook(error : Altair::Webhooks::InvalidSignature) : Nil
    render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
  end
end
```

## Per-provider recipes

**Stripe** (`Stripe-Signature: t=<unix>,v1=<hex>`, HMAC-SHA256 over
`"<t>.<raw_body>"`; multiple `v1` entries are accepted when any one
matches):

```crystal
verify_webhook(secret: ENV["STRIPE_WEBHOOK_SECRET"]?, scheme: :stripe)
```

**GitHub** (`X-Hub-Signature-256: sha256=<hex>`, HMAC-SHA256 over the raw
body):

```crystal
verify_webhook(secret: ENV["GITHUB_WEBHOOK_SECRET"]?, scheme: :github)
```

**Shopify** (`X-Shopify-Hmac-Sha256: <base64>`, base64 HMAC-SHA256 digest
over the raw body):

```crystal
verify_webhook(secret: ENV["SHOPIFY_WEBHOOK_SECRET"]?, scheme: :shopify)
```

**Slack** (`X-Slack-Signature: v0=<hex>` over `"v0:<ts>:<raw_body>"` with
`X-Slack-Request-Timestamp: <ts>`):

```crystal
verify_webhook(secret: ENV["SLACK_SIGNING_SECRET"]?, scheme: :slack)
```

**Generic** (caller names the header; hex, base64 or `sha256=<hex>` HMAC
over the raw body; optional timestamp header):

```crystal
verify_webhook(secret: ENV["WEBHOOK_SECRET"]?,
               scheme: :generic,
               header: "X-Custom-Signature",
               timestamp_header: "X-Custom-Timestamp")
```

## Testing an endpoint locally

Each snippet signs the exact bytes sent with `--data-binary`:

```sh
body='{"hello":"world"}'
secret='your-webhook-secret'

# GitHub
sig="sha256=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')"
curl -X POST http://localhost:3000/webhooks/github \
  -H "Content-Type: application/json" \
  -H "X-Hub-Signature-256: $sig" \
  --data-binary "$body"

# Stripe
ts=$(date +%s)
sig=$(printf '%s.%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')
curl -X POST http://localhost:3000/webhooks/stripe \
  -H "Content-Type: application/json" \
  -H "Stripe-Signature: t=$ts,v1=$sig" \
  --data-binary "$body"

# Shopify
sig=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -binary | base64)
curl -X POST http://localhost:3000/webhooks/shopify \
  -H "Content-Type: application/json" \
  -H "X-Shopify-Hmac-Sha256: $sig" \
  --data-binary "$body"

# Slack
ts=$(date +%s)
sig=$(printf 'v0:%s:%s' "$ts" "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')
curl -X POST http://localhost:3000/webhooks/slack \
  -H "Content-Type: application/json" \
  -H "X-Slack-Signature: v0=$sig" \
  -H "X-Slack-Request-Timestamp: $ts" \
  --data-binary "$body"
```

## Replays, retries and rate limits

Timestamped schemes (`:stripe`, `:slack`, and `:generic` with a timestamp
header) reject timestamps outside the tolerance window. Provider retries
within that window pass verification again — event-id de-duplication and
idempotent side effects remain application concerns. For explicit one-shot
replay protection with Stripe-style signatures,
`Altair::Webhooks::Verifier` adds a bounded per-process `ReplayCache`;
multi-process deployments must share replay state or rely on event-id
deduplication in the database.

`RateLimit` applies normally to webhook paths; keep limits generous enough
for provider retries. Development error pages redact signature headers
along with `Authorization` and `Cookie`, and production error responses are
plain text that never includes the secret, header or payload.

See [Security](./security.html) for the full security checklist and
[Rate limiting](./security.html#rate-limiting) for configuring limits.
