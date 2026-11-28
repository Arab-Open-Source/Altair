# Security

## Session cookies

The default signed-cookie session sets `HttpOnly`, `SameSite=Lax` and a `/`
path; `Secure` is on automatically in production. Override it with
`config.session_cookie_secure`. The deletion cookie carries the same flags,
so signing out clears the session reliably.

Always set a strong `SECRET_KEY_BASE`. The signing key is what prevents a
client from editing or forging its session cookie.

## CSRF

`protect_from_forgery` enables the authenticity check for a controller.
Generated non-API applications include it in `ApplicationController`;
`altair g auth` adds it to an existing controller if needed. Forms created
with `form_for`/`button_to` embed `_csrf` automatically. Raw forms must
include `form_authenticity_token` as a hidden `_csrf` field.

Webhook endpoints are exempt from CSRF because they are called by another
service, not a browser. Authenticate them with
`Altair::Webhooks::Verifier` instead; see `altair docs webhooks`.

## Passwords

`password_auth` hashes through PBKDF2-HMAC-SHA256 with 600,000 iterations
and a per-password salt. A successful login rehashes digests created with an
older iteration count. Password reset tokens are random, stored only as
SHA-256 digests, expire after 30 minutes, and are consumed once.

## JWT

`Altair::Auth::JWT` supports HS256 only. Verification rejects a missing or
non-HS256 `alg` header, an empty secret, malformed claims and expired
tokens. Keep the signing secret out of source control and rotate it like a
session secret.

## CORS

CORS is disabled by default (an empty origin list). Name exact origins when
possible. `"*"` with credentials echoes the caller's origin rather than
returning a wildcard, and origin-specific responses include
`Vary: Origin`. Do not combine permissive origins with credential-bearing
sessions without a deliberate review.

## Rate limits and request size

`config.rate_limit` is a pass-through until a rule is declared.
`trusted_headers` defaults to false; enable it only behind a proxy you
control that strips client-supplied forwarding headers. `max_body_size`
defaults to 2 MB and applies before parsing; set `max_upload_size` to cap
each multipart file as well.

## Diagnostics and logs

Development error pages redact `Authorization`/`Cookie` headers and
password, token, secret and API-key parameters. Request logs never include
cookies, authorization headers or bodies. Run production with `debug =
false`; production error responses stay plain.

## Dependencies

Production PostgreSQL drivers are pinned to audited organization-owned
commits; see `VENDORED_DRIVERS.md`. Keep the lock file committed and review
dependency changes before deploying.
