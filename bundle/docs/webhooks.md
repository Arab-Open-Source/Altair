# Webhooks

`Altair::Webhooks` verifies signed webhook deliveries and rejects replays.
The signature header is Stripe-style: `t=<unix-seconds>,v1=<hex>`, where
`v1` is HMAC-SHA256 over `"<timestamp>.<payload>"`.

```crystal
verifier = Altair::Webhooks::Verifier.new(ENV["WEBHOOK_SECRET"])
verifier.verify(request.body.to_s, request.headers["Stripe-Signature"]?)
```

`verify` checks the signature in constant time, rejects timestamps outside
a five-minute tolerance (configure with `tolerance:`), and consumes the
signature once. `verify!` raises `Altair::Webhooks::InvalidSignature` with a
generic message. The default `ReplayCache` is per-process; multi-process
deployments must share a cache or accept that a replay may reach another
process during the tolerance window.

A webhook controller should skip CSRF and verify the signature before
touching the payload:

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
