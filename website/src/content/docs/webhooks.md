---
title: "Webhooks guide"
nav_title: "Webhooks"
description: "Verify signed webhook deliveries with constant-time comparison, timestamp tolerance and replay protection."
group: "Guides"
order: 12
icon: "webhooks"
---

# Webhooks

`Altair::Webhooks` verifies signed webhook deliveries and rejects replays.
The signature header is Stripe-style: `t=<unix-seconds>,v1=<hex>`, where `v1`
is an HMAC-SHA256 over `"<timestamp>.<payload>"`.

```crystal
verifier = Altair::Webhooks::Verifier.new(ENV["WEBHOOK_SECRET"])
verifier.verify(request.body.to_s, request.headers["Stripe-Signature"]?)
```

## Verification

`Altair::Webhooks::Signature` parses the header and computes the digest. Every
candidate is compared in constant time; malformed headers, empty secrets and
timestamps outside the tolerance are rejected. A header with several `v1`
entries is accepted when any one matches.

- The default tolerance is **five minutes** in either direction; pass
  `tolerance:` to `Verifier` to change it.
- `verify` returns `false` for a missing, stale, incorrect or already-used
  signature. A successful verification consumes the signature, so the same
  delivery cannot be replayed.
- `verify!` raises `Altair::Webhooks::InvalidSignature` with a generic
  message instead of returning `false` — no detail about which check failed
  reaches the caller.

```crystal
Altair::Webhooks::Verifier.new(ENV["WEBHOOK_SECRET"])
  .verify!(request.body.to_s, request.headers["Stripe-Signature"]?)
```

## Webhook controllers

A webhook endpoint is called by another service, not a browser, so it must
opt out of CSRF protection and verify the signature **before** touching the
payload:

```crystal
class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token

  def create : Nil
    Altair::Webhooks::Verifier.new(ENV["WEBHOOK_SECRET"])
      .verify!(request.body.to_s, request.headers["Stripe-Signature"]?)
    head :no_content
  end
end
```

Return a plain failure status on `InvalidSignature`; do not echo the received
header or payload back in an error message.

## Replay protection caveat

The default `ReplayCache` is **per-process**. In a multi-process deployment a
replayed delivery can still reach a different worker during the tolerance
window. Share a replay cache between processes, or accept that risk knowingly.
Keep the signing secret out of source control and rotate it like any other
secret (see [Security](./security.html)).
