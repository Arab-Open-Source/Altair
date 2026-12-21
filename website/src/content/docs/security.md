---
title: "Security guide"
nav_title: "Security"
description: "Cookies, CSRF, password hashing, JWT, CORS, rate limits, upload caps and log redaction in Altair."
group: "Guides"
order: 10
icon: "security"
---

# Security

The default middleware stack ships eight layers, four of them security
layers, safe-by-default and each overridable through `config`. Conditional
GET and compression ride along as pass-throughs until enabled. On top of that
sit signed-cookie sessions, CSRF protection, hardened password storage, strict
JWT verification and opt-in signed webhooks. A generated project is hardened
without writing a line of it yourself.

## Security headers

`Altair::Middleware::SecurityHeaders` stamps conservative headers on every
response:

- `X-Content-Type-Options: nosniff`
- `X-Frame-Options: SAMEORIGIN`
- `Referrer-Policy: strict-origin-when-cross-origin`

Each header is only written when the application did not set it itself.
The set is driven by `config.security_headers`, so it is a plain hash you
can extend or replace:

```crystal
config.security_headers["X-Content-Type-Options"] = "nosniff"
config.security_headers["Content-Security-Policy"] = "default-src 'self'"
```

Set the hash to `{} of String => String` to disable the layer entirely.

## Request ids

`Altair::Middleware::RequestId` gives every request an identifier you can
carry end-to-end:

- An inbound `X-Request-Id` header is **honored** (echoed back, not replaced).
- Otherwise a fresh UUID is generated.
- The value is exposed as `request.request_id`, echoed back on the response
  header, and appended to the request log line — so a log entry and the
  response header correlate across distributed traces.

The header name is configurable via `config.request_id_header`:

```crystal
config.request_id_header = "X-Correlation-Id"
```

## Session cookies

The signed session cookie sets `HttpOnly`, `SameSite=Lax` and a `/` path;
`Secure` turns on automatically in production and can be forced with
`config.session_cookie_secure`. The deletion cookie carries the same flags, so
signing out always clears the session reliably — no stray cookie survives with
weaker attributes.

Always set a strong `SECRET_KEY_BASE`. That signing key is what stops a client
from editing or forging its own session. See
[Sessions and auth](./sessions.html) for the cookie API.

## CSRF

A controller opts in with `protect_from_forgery`; generated non-API
`ApplicationController`s already do. Every state-changing request
(`POST`/`PATCH`/`PUT`/`DELETE`) must carry the session's authenticity token —
a hidden `_csrf` field or an `X-CSRF-Token` header — or answers **422**.
Tokens are compared in constant time. `altair g auth` adds the declaration to
an existing app controller when needed, and all generated auth forms include
`_csrf`.

Webhook endpoints are exempt because they are called by another service,
not a browser: use `skip_before_action :verify_authenticity_token` and
authenticate the delivery with [webhook signatures](./webhooks.html).

## Webhook verification

Verify the HMAC signature over the raw request body before parsing or
acting on the payload. `Altair::Controller` provides `verify_webhook`
(returns `false` on failure) and `verify_webhook!` (raises
`Altair::Webhooks::InvalidSignature` with `reason` `:missing_header`,
`:expired` or `:bad_signature`). Every comparison uses
`Crypto::Subtle.constant_time_compare`; timestamped schemes enforce a
five-minute tolerance by default.

```crystal
class WebhooksController < ApplicationController
  skip_before_action :verify_authenticity_token

  def stripe : Nil
    unless verify_webhook(secret: ENV["STRIPE_WEBHOOK_SECRET"]?, scheme: :stripe)
      return render text: "invalid signature", status: ::HTTP::Status::BAD_REQUEST
    end
    head :ok
  end
end
```

Per-provider recipes use the same helper:

```crystal
verify_webhook(secret: ENV["STRIPE_WEBHOOK_SECRET"]?, scheme: :stripe)
verify_webhook(secret: ENV["GITHUB_WEBHOOK_SECRET"]?, scheme: :github)
verify_webhook(secret: ENV["SHOPIFY_WEBHOOK_SECRET"]?, scheme: :shopify)
verify_webhook(secret: ENV["SLACK_SIGNING_SECRET"]?, scheme: :slack)
verify_webhook(secret: ENV["WEBHOOK_SECRET"]?, scheme: :generic,
               header: "X-Custom-Signature")
```

`:stripe` reads `Stripe-Signature` (`t=...,v1=...` over `"{t}.{body}"`),
`:github` reads `X-Hub-Signature-256` (`sha256=<hex>`), `:shopify` reads
`X-Shopify-Hmac-Sha256` (base64 digest), `:slack` reads
`X-Slack-Signature` plus `X-Slack-Request-Timestamp` (`v0:{ts}:{body}`),
and `:generic` uses the caller-named header (optionally with
`timestamp_header:`). Provider retries within the tolerance window pass
again; de-duplicate event ids in the application. Failure responses must
never echo the secret, expected signature or payload, and debug error pages
redact signature headers.

Compute a valid signature locally to test an endpoint:

```sh
body='{"hello":"world"}'
secret='your-webhook-secret'
sig="sha256=$(printf '%s' "$body" | openssl dgst -sha256 -hmac "$secret" -hex | awk '{print $NF}')"
curl -X POST http://localhost:3000/webhooks/github \
  -H "Content-Type: application/json" \
  -H "X-Hub-Signature-256: $sig" \
  --data-binary "$body"
```

Stripe signs `"<timestamp>.<body>"`, Slack signs `"v0:<timestamp>:<body>"`
and Shopify sends the base64 digest; the [Webhooks guide](./webhooks.html)
has the matching snippets for every provider.

## Password hashing and reset

`password_auth` hashes through **PBKDF2-HMAC-SHA256 with 600,000 iterations**
and a per-password salt, using OpenSSL stdlib and no extra dependency. A
successful login rehashes a digest created with an older iteration count, so
old accounts are upgraded transparently.

The generated password-reset flow issues a random token, stores only its
SHA-256 digest alongside a 30-minute expiry, and consumes the digest once.
Its mail delivery goes through [Altair::Mail](./mail.html). Unknown email
addresses render the same "check your email" response as known ones, so the
endpoint cannot be used to enumerate accounts.

## JWT

`Altair::Auth::JWT` supports **HS256 only**. Verification rejects a missing or
non-HS256 `alg` header, an empty secret, malformed claims and expired tokens;
it returns `nil` on any failure. Keep the signing secret out of source control
and rotate it like the session secret.

## CORS

`Altair::Middleware::Cors` is a **pass-through until you opt in** by naming
the origins you trust. Fill `config.cors.origins` and it stamps
`Access-Control-Allow-*` on permitted requests and answers preflight
`OPTIONS` directly (methods, headers, credentials, max age):

```crystal
config.cors.origins = ["https://app.example.com"]
config.cors.credentials = true        # admit cookies cross-origin
config.cors.max_age = 3600            # seconds, preflight caching
```

Or allow any origin:

```crystal
config.cors.origins = ["*"]
```

Notes:

- Origins are exact-matched against the `Origin` header; `"*"` grants any.
- With `credentials = true` and a `"*"` entry, the **exact** origin is
  echoed instead of the wildcard — browsers refuse wildcard-plus-credentials.
- Origin-specific responses carry `Vary: Origin`, so caches do not serve a
  response built for one origin to another.
- `config.cors.methods` and `config.cors.headers` tailor the preflight
  answer; requested headers are honored when the client names extra ones.
- Combine CORS with the framework's signed session cookie, which carries
  `SameSite=Lax` by default, to keep cross-origin sessions honest.

## Rate limiting

`Altair::Middleware::RateLimit` is a **pass-through until you configure it**.
Declare rules on `config.rate_limit` — every value travels as a bind
parameter internally, and the middleware enforces the most restrictive
matching rule per request:

```crystal
config.rate_limit.configure do |rl|
  rl.store :memory          # or :redis for multi-instance deployments
  rl.limit 100, per: 1.minute
  rl.limit 5, per: 1.minute, only: ["/login"]
end
```

* `store :memory` — per-process, evicts dead keys lazily.
* `store :redis` — shared via `Altair::Redis` (set `redis_url` or `ALTAIR_REDIS_URL`).
* `only:` scopes a rule to path prefixes (`"/login"` matches `/login` and
  `/login/*`); unmatched paths are free.
* `trusted_headers` defaults to `false`. Set it to `true` to key on
  `X-Forwarded-For` only behind a proxy you control that strips
  client-supplied forwarding headers.
* Allowed responses carry `X-RateLimit-Limit` / `-Remaining` / `-Reset`;
  denied ones answer `429 Too Many Requests` with `Retry-After`.

See `examples/rate_limit_demo` for a runnable demo.

## Body and upload limits

`config.max_body_size` (2 MB by default) caps the whole request body before
parsing. Multipart uploads can additionally set `config.max_upload_size` to
cap **each file** independently, so a single large attachment cannot overwhelm
the process even when the total body stays under the limit. See
[Uploads](./uploads.html).

## Diagnostics and logs

Development error pages redact `Authorization` and `Cookie` headers,
webhook signature headers (`Stripe-Signature`, `X-Hub-Signature-256`,
`X-Shopify-Hmac-Sha256`, `X-Slack-Signature`, `X-Slack-Request-Timestamp`)
and parameters whose names look like passwords, tokens, secrets or API
keys. Request logs never include cookies, authorization headers or bodies.
Run production with `debug = false`; production error responses stay plain
and never leak request context.

## Dependencies

Production PostgreSQL drivers are pinned to audited, organization-owned
commits; see `VENDORED_DRIVERS.md`. Keep the lock file committed and review
dependency changes before deploying.

## The full stack

The default `config.middleware` runs, in order:

| Layer | Job |
|-------|-----|
| `Logger` | Request logging with the request id appended; no cookies, auth headers or bodies |
| `RequestId` | Assign and echo a request identifier |
| `RateLimit` | Sliding-window rate limiting (pass-through by default) |
| `SecurityHeaders` | Stamp safe-by-default response headers |
| `Cors` | Opt-in cross-origin support with `Vary: Origin` (pass-through by default) |
| `Static` | Serve `public/` files as-is |
| `ConditionalGet` | Automatic ETag plus `304` for matching `If-None-Match` (off by default) |
| `Compression` | gzip/deflate negotiation with `Vary: Accept-Encoding` (off by default) |

See [Configuration](./configuration.html) for building your own stack.
For signed deliveries from other services, see [Webhooks](./webhooks.html).
