# Authentication

`altair g auth` generates a User model, migration, sessions and registrations
controllers, views and routes. It also generates a one-time password-reset
flow (`/password/new`, `/password/edit`) backed by `Altair::Mail` (configured by the generator) and the
`reset_password_token`/`reset_password_sent_at` columns. `password_auth`
hashes with PBKDF2-HMAC-SHA256 (600,000 iterations) and no extra dependency.
Controller helpers include `sign_in`, `sign_out`, `current_user_id`,
`require_login` and `authenticate!`.

```crystal
class User < Altair::Record::Model
  table :users
  password_auth min_length: 8
end
```

Session cookies are signed with `SECRET_KEY_BASE` and default to `Secure` in
production, `HttpOnly` and `SameSite=Lax`. Generated auth controllers use
`protect_from_forgery`; forms include the `_csrf` token. A successful login
rehashes a password digest stored with an older PBKDF2 iteration count.
Reset tokens are stored as SHA-256 digests, expire after 30 minutes, and are
consumed once. JWT signing is available through `Altair::Auth::JWT`. Set a
real secret in production; never commit `.env`.
