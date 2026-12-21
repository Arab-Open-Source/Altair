# <p align="center"><img src=".github/assets/logo.png" width="180" alt="Altair Logo"></p>

<h1 align="center">Altair</h1>

<p align="center">
  The batteries-included web framework for Crystal.
</p>

<p align="center">
  <strong>Fast.</strong> • <strong>Elegant.</strong> • <strong>Productive.</strong>
</p>

---

Altair is a modern, batteries-included web framework for Crystal, built around
the principles of convention over configuration and developer happiness.

Its goal is to provide an exceptional developer experience while taking
advantage of Crystal's native performance, low memory usage and single-binary
deployment.

> **Status:** Altair 0.6.0 (released 2026-11-28) — Phases 0–8 and 10 complete,
> Phase 9 in progress; 1185 specs, 0 failures, 5 pending with Redis and
> PostgreSQL. Requires Crystal 1.22.3; the release ships with gcry 0.40.0.

> **Website:** <https://arab-open-source.github.io/Altair/> — install, usage and
> what is implemented, generated from markdown in [`website/`](website/).

## Where things stand

Altair is built in phases, each ending with something working and visible.
The foundation phases are complete: the application core, router, controllers, the
view stack, the ORM (`Altair::Record`) and the CLI with generators all ship
with passing specs. The ORM supports SQLite3 and PostgreSQL, with migration
runner, schema generation, CRUD, validations, associations, callbacks, and
a contract test suite that runs against both backends. The CLI can scaffold
 a fresh project (`altair new`), generate model/migration/controller/scaffold
 files (`altair g ...`), and — inside a generated project — boot the server
 (`bin/altair server`), print the route table (`bin/altair routes`) and run migrations
 (`bin/altair db:migrate` / `bin/altair db:rollback` / `bin/altair db:seed`). Phase 6 hardening
shipped sessions, flash, CSRF, auth helpers, JWT, `.env` / `database.yml`,
multipart uploads and a security middleware set. Phase 7 added background
jobs, full authentication (`altair g auth`), the asset pipeline and
first-class testing utilities. Phases 8 (database ergonomics) and 10 (router
and future features) are complete, including read replicas, cache, storage,
Cable, API mode, observability and the admin generator. Phase 9 (CLI
ergonomics) is in progress: hot reload shipped; the remaining items are in
[ROADMAP.md](ROADMAP.md). v0.6.0 ships the production-readiness Step 5
(generated Docker/Compose deployment, offline docs and examples, clean-machine
smoke) and the Step 6 security completion: CSRF-protected generated auth,
password reset with mail delivery, webhook signature verification, JWT and
CORS hardening, upload limits and diagnostics redaction.

What is already in place:

| Area | What is implemented |
|------|---------------------|
| Application | subclassed per project, typed config, per-env settings, singleton instance, `rescue_from` exception mapping |
| HTTP | request/response wrappers, merged param bag (route > query > body), typed param fetching (`fetch`/`require`/`permit`), file streaming with `send_file`, JSON/HTML/redirect helpers |
| Routing | compile-time DSL, typed references to controller actions, path params, named helpers as real methods, 404/405 from the router |
| Controllers | per-request instances, `render`/`redirect_to`/`head`, `_method` override |
| Views | compile-time `.ecr` templates with typed locals, layouts, partials, helpers (incl. block components), form builder, auto-escaping |
| htmx | `hx_*` attributes, `hx_request?`, trigger/redirect/retarget response headers, fragment rendering |
| Middleware | `use`-based pipeline, request logging, static files with traversal protection |
| Errors | `rescue_from`, smart debug pages (404 suggestions, 405 methods, 500 diagnostics), plain in production |
| Hardening | 2 MB request-body limit, `413` before the body is read |
| Config & security | `.env` + `config/database.yml`, multipart uploads (`params.upload`), `SecurityHeaders` / `RequestId` / `RateLimit` (sliding-window, per-path, `MemoryStore`/`RedisStore`) / opt-in `Cors` middleware |
| Sessions & auth | signed-cookie sessions, flash, CSRF tokens on protected forms, `require_login`/`authenticate!`, `Altair::Auth::JWT` |
| Testing utilities | `Altair::Test.boot` with a `configure:` hook, stateless HTTP helpers plus a cookie-jar `Test::Client` with redirect following, `migrate!` and transactional wrappers |
| Full authentication | `altair g auth` writes model + migration + controllers + views + routes; `password_auth` macro hashes through PBKDF2-SHA256 (`Altair::Auth::PasswordHasher`) |
| Asset pipeline | `altair assets:precompile` fingerprints `assets/` into `public/assets/` with a manifest; `stylesheet_link_tag` / `javascript_asset_tag` / `asset_url`; immutable caching |
| Background jobs | typed `params` jobs, compile-checked `enqueue`/`enqueue_in`/`enqueue_at`, lazy `altair_jobs` table, atomic claiming, backoff retries, declarative recurring schedules (`config.jobs.recurring` with `every:`/`at:` or 5-field `cron:`/`tz:`, atomic single-fire, catch-up), `altair jobs:work` / `jobs:stats` / `jobs:list` / `jobs:show` / `jobs:retry` / `jobs:discard` / `jobs:clear`, typed `Queue` operations, in-memory test mode |
| ORM (`Altair::Record`) | adapter interface + SQLite3 and PostgreSQL adapters, connection pooling (warm defaults 2/2/10), migrations DSL + runner, `db/schema.cr` generation, CRUD + finders, validations (`valid?` + errors), timestamps + callbacks, associations (`belongs_to` / `has_many` / `has_one`) with batched eager loading, `dependent:` handling, `validates_uniqueness_of` and the list/range/format/confirmation rules, multi-database support via `ALTAIR_DB_URL`, `find_each` batching that keeps filters and preloaders, `COUNT(*)` relation counting, parallel execution on boot, and a development N+1 detector |
| Read replicas | `config.db_replica_url` routes plain SELECTs to a replica; writes, transactions and `Relation#on_primary` stay on the primary, with per-fiber read stickiness after a write, request cleanup, failover cooldown and per-target query metrics — experimental (`examples/read_replica_postgres` is the streaming-replica demo) |
| Deployment | `altair new` generates a multi-stage Dockerfile (Crystal 1.22.3, static image), `.dockerignore` and Compose for SQLite, PostgreSQL and `--api`; non-root runtime, `/health` HEALTHCHECK, asset precompile, named data volumes, explicit migrations via `docker compose run --rm web ./bin/altair db:migrate`, secrets from the environment |
| Offline docs & examples | curated `bundle/` guides and starters ship in the repo and release source archive; `altair docs [<topic>]`, `altair docs --refresh`, `altair examples [--copy NAME]`, and `altair new --with-examples`; nothing is written into `lib/` |
| Security | CSRF-protected generated auth, PBKDF2-HMAC-SHA256 with 600k iterations and rehash-on-login, one-time password reset with mail delivery, HS256 JWT hardening, CORS `Vary`, rate limits, body/upload limits and redacted diagnostics |
| Mail & webhooks | `Altair::Mail` test/file/SMTP adapters with STARTTLS and header-injection guards; `Altair::Webhooks` HMAC signatures with timestamp tolerance and replay protection; controller `verify_webhook` / `verify_webhook!` for Stripe/GitHub/Shopify/Slack/generic schemes over the raw body in constant time |
| CLI | builds a standalone `altair` binary; inside a project `bin/altair server`, `bin/altair routes`, `bin/altair db:migrate` / `bin/altair db:rollback` / `bin/altair db:seed` / `bin/altair assets:precompile` / `bin/altair jobs:work` / `bin/altair jobs:stats` / `bin/altair jobs:list` / `bin/altair jobs:show` / `bin/altair jobs:retry` / `bin/altair jobs:discard` / `bin/altair jobs:clear`; `altair docs` / `altair examples` work offline; releases ship checksummed framework source archives and the installers take a `--framework` switch for offline installs |
| Generators | `altair new <name> [-d sqlite|postgresql] [--api] [--with-examples]` scaffolds the standard layout; `altair g model` / `g migration` / `g controller` / `g scaffold Post title:string body:text` write ready-to-edit files (model, migration, controller, views, routes, schema) |

What is still missing (in rough order): the remaining Phase 9 CLI ergonomics
(`destroy`, job generator, `db:status`, assets helpers), the remaining
rich-query DSL (`group`/`having`) and a development console; multi-tenancy is
a Phase 12 candidate (see
`docs/architecture/orm-audit-and-tenancy-plan.md`). `examples/rate_limit_demo`
shows the limiter live, and `examples/read_replica_postgres` demonstrates
streaming replication with the experimental replica routing.

---

## Features

### Implemented

- **Application core** — a conventional application subclass with typed
  configuration, per-environment settings, a singleton application
  instance, and `rescue_from`, which maps exception classes to status
  codes or handler methods instead of a bare 500.
- **HTTP layer** — framework-owned request and response wrappers, a unified
  parameter bag (route, query and body precedence), typed parameter
  fetching — `params.fetch("id", Int32)` returns an `Int32` or raises a
  422, `params.require("title")`/`params.permit("title", "body")` for the
  strong-params pattern, `params.fetch_all("tags")` for repeated
  parameters — and `send_file`/`stream` for file downloads. JSON, HTML and
  redirect helpers included.
- **Routing** — a compile-time route DSL with `get`, `post`, `put`, `patch`,
  `delete`, `root`, `namespace` and `resources`; path parameters; named path
  helpers generated as real methods; 404/405 responses served by the
  router; and typed references to actions — `to: PagesController.index` —
  so renaming an action breaks the build instead of the page. `resources`
  accepts blocks with custom `member`/`collection` routes and nested
  resources; per-route `constraints: { id: /\d+/ }` and the implicit
  `.{ext}` format suffix (`/posts/5.json` → `params["format"]`) refine
  matching; glob segments (`/files/*path` → `path` = `"a/b"`), singular
  `resource :profile` (six id-less routes, plural controller, no-argument
  helpers) and permanent `redirect "/old", to: "/new"` (301 for every
  method) round out the DSL.
- **Controllers** — per-request instances of `Altair::Controller` with
  `render` (html/text/json), `redirect_to`, `head` and a merged parameter
  bag; generated path helpers available in controllers via the
  `RouteHelpers` module.
- **Views** — compile-time templates (`.ecr`) transpiled into typed
  `render_*` methods — locals are declared with their types, so a wrong
  local is a compile error — with auto-escaping (`<%= %>` escapes,
  `<%== %>` is raw), layouts with `yield`, partials, helpers including
  block components (`content_tag(:article, class: "card") { ... }`), and
  an optional htmx layer (`hx_*` attributes, `request.hx_request?`, the
  full set of response headers — `hx_trigger` variants, `hx_retarget`,
  `hx_stop_polling`, ... — and fragment rendering).
- **Middleware pipeline** — a `use`-based stack around the router, with
  built-in request logging and static-file serving from `public/` (with
  path-traversal protection).
- **Smart error pages** — in development, 404s link the routes closest to
  the requested path and show the exact route line to add (copyable with
  one click), 405s list the accepted methods and how to send them from a
  form, and 500s render a full diagnostic: request context, the route
  that was handling it, the exception chain and a highlighted source
  preview of the failing line. Production stays plain text so the route
  table never leaks.
- **Request hardening** — a 2 MB request-body limit out of the box
  (configurable, and disablable per environment), so oversized payloads
  get a `413 Payload Too Large` before they are ever read, and the
  response never echoes the rejected body.
- **Example applications** — `examples/hello_world`, a working demo with a RESTful resource, static assets and verified behavior over real HTTP; `examples/htmx`, showing the view stack and the htmx layer in the browser; `examples/blog`, the persistence demo with posts and comments surviving restarts (SQLite3 by default, PostgreSQL via `ALTAIR_DB_URL`); `examples/sqlite_crud` and `examples/postgresql_crud`, full MVC CRUD examples for the ORM on each backend; `examples/rate_limit_demo`, the live sliding-window limiter; `examples/read_replica` and `examples/read_replica_postgres`, replica routing demos (the latter with a real PostgreSQL streaming standby); and `examples/showcase`, a broad feature demo.
- **Sessions & authentication** — HMAC-signed cookie sessions with flash
  and CSRF protection on state-changing forms, `require_login` /
  `authenticate!` filters, `Altair::Auth::JWT` for API tokens, multipart
  uploads (`params.upload`), `.env` + `config/database.yml`, and a security
  middleware set (`SecurityHeaders`, `RequestId`, opt-in `Cors`). Full
  registration/login/logout ships through **`altair g auth`**: a User model,
  migration with unique email, sessions and registrations controllers with
  views and routes — passwords hashed via the `password_auth` macro and
  PBKDF2-SHA256 (`Altair::Auth::PasswordHasher`), no extra dependencies.
- **Background jobs** — declare typed parameters once (`params user_id :
  Int64`) and get compile-checked `enqueue` / `enqueue_in` / `enqueue_at`,
  JSON payload persistence in a lazily-created table, atomic claiming so
  concurrent workers never double-run a job, exponential-backoff retries
  inside a per-job attempt budget, `altair jobs:work` / `jobs:stats`
  commands with graceful shutdown, inspection and recovery via `jobs:list` /
  `jobs:show` / `jobs:retry` / `jobs:discard` / `jobs:clear` (backed by typed
  `Queue` methods, with production confirmation guards), declarative
  recurring schedules in `config.jobs.recurring` (`every:`/`at:` or 5-field
  `cron:` with time zones, atomically claimed per occurrence, single catch-up
  after downtime), and an in-memory test mode that drains synchronously in
  specs.
- **Asset pipeline** — `assets/` compiles into fingerprinted files under
  `public/assets/` plus a manifest (`altair assets:precompile`);
  `stylesheet_link_tag`, `javascript_asset_tag` and `asset_url` prefer the
  manifest while falling back to plain copies in development; fingerprinted
  responses carry immutable caching.
- **Testing utilities** — `Altair::Test.boot(App)` binds an ephemeral port
  (with a `configure:` hook for per-spec settings), plain HTTP helpers for
  one-off requests, `Altair::Test::Client` keeping cookies across requests
  with browser-like redirects, `Altair::Test.migrate!` to prepare the test
  database, and `Altair::Test.transactional` for rolled-back examples.
- **Read replicas (experimental)** — `config.db_replica_url` sends plain
  SELECTs to a replica while writes and transactions stay on the primary;
  reads stick to the primary for the rest of a request after a write, and
  that state is cleared when the request ends. `Relation#on_primary` and
  `Altair::Record.connection.with_primary` force primary routing;
  `QueryEvent#target` is `:primary` or `:replica`, with
  `altair_db_queries_total{target="primary"}`,
  `altair_db_queries_total{target="replica"}` and
  `altair_db_replica_failovers_total` on `/metrics`. Failed replicas enter a
  five-second failover cooldown and log recovery; PostgreSQL
  `INSERT ... RETURNING` is pinned to the primary. See
  `examples/read_replica_postgres` for a real streaming-standby demo.
- **Deployment** — `altair new` writes a multi-stage Dockerfile (Crystal
  1.22.3, static build on Alpine), `.dockerignore` and `compose.yml` for
  SQLite, PostgreSQL and `--api` projects. The runtime image holds only the
  compiled server and launcher, public assets/config and `db/migrations`;
  database files live in named volumes (`sqlite_data` at `/app/db/data`,
  `pg_data` for PostgreSQL). It runs as a non-root `app` user with a
  `/health` HEALTHCHECK. Migrations are never automatic: build with
  `docker compose build`, run `docker compose run --rm web ./bin/altair db:migrate`,
  then `docker compose up -d` and check `/health`. Secrets come from the
  environment (`${VAR:?...}` in Compose), never from image layers.
- **Offline docs and examples** — the curated `bundle/` ships with the repo
  and the release source archive; `altair docs [<topic>]` prints guides
  without network access, `altair examples` lists and reads starter
  programs, and `altair new --with-examples` copies a curated set into
  `examples/altair/`. Generated projects record provenance in
  `.altair/bundle.yml` and cache copies under `.altair/cache/`; nothing is
  written into `lib/`.
- **Security completion** — generated auth uses `protect_from_forgery` and
  CSRF tokens; passwords use PBKDF2-HMAC-SHA256 (600,000 iterations) with
  rehash-on-login; password reset uses one-time SHA-256 token digests that
  expire after 30 minutes; JWT verification requires HS256 and a non-empty
  secret; CORS adds `Vary: Origin`; `max_upload_size` bounds multipart files;
  and development diagnostics redact password, token and API-key parameters.
- **Mail and webhooks** — `Altair::Mail` delivers through test, file or SMTP
  adapters with AUTH PLAIN, STARTTLS/implicit TLS and header-injection guards.
  `Altair::Webhooks` verifies Stripe-style HMAC signatures in constant time,
  enforces a timestamp tolerance and rejects replays; controller helpers
  `verify_webhook` / `verify_webhook!` cover Stripe, GitHub, Shopify, Slack
  and generic schemes over the raw request body before parsing.
- **CLI** — a standalone `altair` binary (`shards build altair`): `altair new <name>` scaffolds a runnable project (Windows and Linux aware, with `bin/altair`, `bin/altair.cr` and `bin/altair.cmd` launchers), `altair g` generates model/migration/controller/scaffold/auth files with a typed column DSL (`Post title:string body:text`), and inside a generated project `bin/altair server`, `bin/altair routes`, `bin/altair db:migrate`, `bin/altair db:rollback`, `bin/altair db:seed`, `bin/altair assets:precompile`, `bin/altair jobs:work`, `bin/altair jobs:stats`, `bin/altair jobs:list`, `bin/altair jobs:show`, `bin/altair jobs:retry`, `bin/altair jobs:discard` and `bin/altair jobs:clear` drive the app. Generated scaffold files ship with RESTful CRUD, views, a migration, and a seeded `db/schema.cr` so the model compiles before the first migration runs.

### Planned

- Multi-tenancy (candidate)
- Full-text search

---

## Benchmarks

Altair ships a public load-test harness —
[`examples/benchmark_k6`](examples/benchmark_k6) — that compares it with
**Express** (Node.js), **Fiber** (Go) and a **Ruby** (Puma + ActiveRecord) app
on identical PostgreSQL-backed CRUD endpoints, driven by k6 over real HTTP.
Every framework gets the same **20-connection / 6-worker budget** at the
realistic profile (**100 VUs, 60 seconds**); a discarded warm-up run precedes
each measured phase. The committed results below are **historical**: they were
measured with gcry **0.38.0** (the Crystal version for that session was not
recorded). The current release uses gcry **0.40.0** and Crystal **1.22.3**;
no new benchmark session was run for it, and these numbers are unchanged.

| Workload | Framework | req/s | avg | p95 | p99 | p99.9 | max |
|---|---|---:|---:|---:|---:|---:|---:|
| **Write** `POST /items` | Fiber | 20,300 | 4.7 ms | **7.3 ms** | **9.8 ms** | **16.3 ms** | 36.8 ms |
| | **Altair (gcry)** | **13,981** | 7.0 ms | 11.9 ms | 13.8 ms | 17.0 ms | **25.2 ms** |
| | Express | 8,074 | 12.1 ms | 18.1 ms | 23.2 ms | 33.1 ms | 65.5 ms |
| | Ruby | 2,213 | 44.5 ms | 376.6 ms | 407.0 ms | 471.2 ms | 1,071.6 ms |
| **Read** `GET /items/:id` | Fiber | 18,990 | 5.1 ms | **8.2 ms** | **12.1 ms** | **18.9 ms** | **31.4 ms** |
| | **Altair (gcry)** | **13,619** | 7.2 ms | 13.0 ms | 16.6 ms | 25.9 ms | 37.2 ms |
| | Express | 7,671 | 12.8 ms | 20.7 ms | 28.0 ms | 41.0 ms | 91.0 ms |
| | Ruby | 2,975 | 33.1 ms | 281.6 ms | 313.6 ms | 347.7 ms | 1,046.7 ms |

Highlights (all four arms measured in one interleaved session, zero
failed requests across every run):

- **Altair beats Express ~1.7-1.8x on throughput** in both workloads and
  carries **the best write max of all four arms** (25.2 ms - tighter than
  Fiber's 36.8 ms), with a deterministic read tail (max 37.2 ms).
- Honest picture: Fiber leads raw throughput (Altair at 0.69-0.72x); the
  Ruby full-stack arm - the closest architectural peer - trails 6.3x on
  writes and 4.6x on reads.

### The official collector: gcry

Altair ships [gcry](https://github.com/sdogruyol/gcry) as its official
garbage collector — adopted after a full root-cause investigation traced
an intermittent read-tail spike (p99.9 123-154 ms on unlucky runs) to
Boehm stop-the-world pauses. Building with a single compiler flag swaps
the collector with no code change:

```
crystal build --release -Dgc_none src/app.cr
```

Measured in an interleaved A/B (medians of three rounds per arm, unique
server processes), gcry 0.38.0 eliminates the dirty window entirely. These
are the historical 0.38.0 figures; the current release ships gcry 0.40.0 on
Crystal 1.22.3 and has not been re-benchmarked:

| Read metric | Boehm (median) | Boehm (worst round) | gcry (median) | gcry (worst round) |
|---|---:|---:|---:|---:|
| p99.9 | 25.1 ms | **123.5 ms** | **22.4 ms** | 23.3 ms |
| max | 60.1 ms | **482.2 ms** | **36.3 ms** | 37.9 ms |

Write throughput is at parity (the write penalty of gcry 0.27.1 is gone
in 0.38.0). The full evidence trail — including every mitigation that
was measured and rejected — lives in
[`examples/benchmark_k6/gcry-results.md`](examples/benchmark_k6/gcry-results.md)
and
[`examples/benchmark_k6/read-tail-investigation.md`](examples/benchmark_k6/read-tail-investigation.md).

The full report — methodology, per-framework latency tables, the
tail-latency investigation and the Wave-D allocation findings — lives in
[`examples/benchmark_k6/README.md`](examples/benchmark_k6/README.md).

---

## Quick start

The fastest way to see Altair running is the bundled example application:

```bash
crystal run examples/hello_world/src/hello_world.cr
```

Then open <http://localhost:3000>. Routes are declared in a small,
expressive DSL:

```crystal
class HelloWorld < Altair::Application
  config.name = "Hello World"
  config.port = 3000

  rescue_from KeyError, to: 404

  routes do
    root to: PagesController.index
    get "/hello/:name", to: PagesController.hello, named: :greeting
    resources :posts
  end
end
```

Routes point at controller actions with **typed references** —
`to: PagesController.index` — so a typo or a renamed action fails at
compile time instead of answering 404 at request time. The
`resources :posts` line alone expands to seven RESTful routes and
generates their path helpers (`posts_path`, `post_path(5)`,
`edit_post_path(5)`), type-checked like any other method.

Controllers are plain classes with per-request instances, and params come
in typed when you ask for them that way:

```crystal
class PostsController < Altair::Controller
  include HelloWorld::RouteHelpers

  def show : Nil
    render html: "<h1>#{params.fetch("id", Int32)}</h1>"
  end

  def create : Nil
    params.require("title")
    redirect_to posts_path
  end
end
```

A missing or malformed `id` is a `422 Unprocessable Entity` — never a 500 —
and `require` raises before the action can do anything with missing data.

Every request dispatches to a fresh controller instance
(`PostsController.new(request, response).show`), and the middleware pipeline
— request logging and static files from `public/` by default — wraps the
router.

See [examples/hello_world/README.md](examples/hello_world/README.md) for a
full walkthrough with curl and HTTP client examples.

### Persistence with Altair::Record

Altair ships a full ORM — `Altair::Record` — with SQLite3 and PostgreSQL
adapters, migrations, validations, associations, and callbacks.

The bundled blog demo persists posts and comments across restarts:

```bash
ALTAIR_DB_URL="sqlite://db/development.sqlite3" crystal run examples/blog/src/blog.cr
```

Open <http://localhost:3000> to create, read, update, and delete posts
and comments. To use PostgreSQL instead:

```bash
ALTAIR_DB_URL="postgresql://postgres:postgres@localhost:5433/blog_development" crystal run examples/blog/src/blog.cr
```

Two standalone MVC CRUD examples are available — one for each backend:

| Example | Backend | Command |
|---------|---------|---------|
| `examples/sqlite_crud` | SQLite3 | `crystal run examples/sqlite_crud/src/sqlite_crud.cr` |
| `examples/postgresql_crud` | PostgreSQL | `ALTAIR_DB_URL="postgresql://postgres:postgres@localhost:5434/crud_development" crystal run examples/postgresql_crud/src/postgresql_crud.cr` |

Each exposes full CRUD for a `Product` resource at <http://localhost:4100>
(SQLite) or <http://localhost:4200> (PostgreSQL). For replica routing,
`examples/read_replica` uses two SQLite files and
`examples/read_replica_postgres` brings up a PostgreSQL primary with a real
streaming standby (replica routing is experimental).

---

## Getting started with the CLI

**New users** — one command downloads the prebuilt binary for your platform,
verifies its SHA-256 digest and installs it onto your `PATH` (no Crystal
toolchain needed):

**Linux / macOS:**

```bash
curl -fsSL https://github.com/Arab-Open-Source/Altair/releases/latest/download/install.sh | sh
```

**Windows (PowerShell):**

```powershell
iex (irm https://github.com/Arab-Open-Source/Altair/releases/latest/download/install.ps1)
```

**Windows (cmd):**

```cmd
curl -fsSL https://github.com/Arab-Open-Source/Altair/releases/latest/download/install.cmd | cmd
```

Whichever platform, the installer downloads the platform binary, verifies
its SHA-256 digest against the published `SHA256SUMS` before writing
anything, installs it into `~/.local/bin` (Unix) or
`%USERPROFILE%\.altair\bin` (Windows), refuses to overwrite a different
existing binary without `--force` / `-Force`, and is idempotent over an
identical install. Then:

```bash
altair help
altair new blog
cd blog && shards install && altair server
```

Once installed, `altair` is available directly from any directory — and
inside a project the app-context commands (`server`, `routes`, `db:migrate`,
`db:rollback`, `db:seed`) find the project automatically, so you never need to type
`bin/`.

**From a source checkout** — build the standalone binary and install it:

```bash
shards build altair
./bin/altair install
altair help
```

`altair install` copies the running binary into `~/.local/bin` (Unix;
`%USERPROFILE%\.altair\bin` on Windows) and prints its SHA-256 digest so you
can verify the copy. It is idempotent, refuses to silently overwrite an
existing, different file (pass `--force` to replace it), and supports
`--dir DIR` for a custom location or `ALTAIR_BIN` to set the default.

Once installed, `altair` is available directly from any directory — and
inside a project the app-context commands (`server`, `routes`, `db:migrate`,
`db:rollback`, `db:seed`) find the project automatically, so you never need to type
`bin/`. The `bin/altair` launcher is still there and accepts the same
commands:

```bash
altair new blog
cd blog
shards install
altair server
```

Open <http://localhost:3000> for the welcome page, then generate a resource:

```bash
altair g scaffold Post title:string body:text
altair db:migrate
altair routes
```

`g scaffold` writes a model, a migration, a controller with RESTful actions,
ECR views, the `resources :posts` route, and seeds `db/schema.cr` so the
model compiles before the first migration. The other generators produce the
same kind of ready-to-edit files:

```bash
altair g model Post title:string
altair g migration CreatePosts
altair g controller Posts
altair help
```

`altair new` also accepts `-d sqlite|postgresql` (SQLite is the default),
`--api` for a JSON-only project without views or assets, and
`--with-examples` to copy a curated starter set into `examples/altair/`.

### Deploying a generated app

Every generated project ships a multi-stage Dockerfile, `.dockerignore` and
`compose.yml` for SQLite, PostgreSQL and `--api`. Build a static image, apply
migrations explicitly, then start the non-root container and check `/health`:

```bash
docker compose build
docker compose run --rm web ./bin/altair db:migrate
docker compose up -d
curl -fsS http://localhost:3000/health
```

Migrations never run at container boot. The runtime image keeps only the
compiled server and launcher, public assets/config and `db/migrations`;
database files live in named volumes (`sqlite_data` at `/app/db/data`,
`pg_data` for PostgreSQL). Secrets such as `SECRET_KEY_BASE` and
`POSTGRES_PASSWORD` are required environment variables — inject them from
your secret manager. `scripts/deployment_smoke.sh sqlite|postgresql|api`
exercises this exact path end to end.

Curated guides and starter programs are available offline from the release
bundle or a local framework checkout:

```bash
altair docs --list                 # available topics
altair docs record associations    # a single guide (or section)
altair examples                    # list starter programs
altair examples --copy hello       # inside a project: copy into examples/altair/
```

### Updating

`altair update` checks GitHub for the latest release, downloads the binary
for your platform, verifies its SHA-256 digest against the published
`SHA256SUMS`, and atomically replaces the running executable:

```bash
altair update          # update to the latest release
altair update --check  # report whether a newer version exists, install nothing
altair update --force  # reinstall even when already up to date
```

`--check` exits `0` when current and `1` when an update is available — safe
for automation. You can also re-run the one-line installer with `--force`,
or `shards build altair && ./bin/altair install --force` from a checkout.

Updating the `altair` binary is separate from updating a project's copy of
the framework: inside a project, `shards update altair` pulls the latest
published shard.

By default a generated project depends on the published `Altair` shard. To
point it at this development checkout instead, pass `--framework-path` (or
set `ALTAIR_PATH`) when scaffolding. A generated project records the curated
docs/examples provenance in `.altair/bundle.yml` and caches copies under
`.altair/cache/`; after upgrading Altair, run `altair docs --refresh` inside
the project to update them. The release source archive carries the same
`bundle/` directory, so `altair docs` and `altair examples` work offline from
a fresh install. Nothing is written into `lib/`.

---

## Documentation

The published guides, install instructions and API references are on the
[Altair website](https://arab-open-source.github.io/Altair/). The same
curated guides are available offline through `altair docs --list` and
`altair docs <topic>` (use `--open` for the online version), including
`deployment`, `observability`, `read_replicas`, `security`, `mail`,
`webhooks` and `docs_and_examples`.
Repository-level references: [ARCHITECTURE.md](ARCHITECTURE.md), the
[CLI reference](docs/cli.md), and phase-by-phase implementation plans in
[docs/architecture](docs/architecture).

---

## Roadmap

The project roadmap is maintained in [ROADMAP.md](ROADMAP.md).

---

## Contributing

Contributions are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md)
before opening an issue or pull request.

---

## License

Altair is released under the [MIT License](LICENSE).
