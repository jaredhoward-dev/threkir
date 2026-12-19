# Local testing — Backend (Supabase)

The backend must be running before any client app can authenticate or sync data. Start this first.

---

## Prerequisites

| Tool | Install |
|---|---|
| Docker Desktop | `docker.com/products/docker-desktop` |
| Node | the repo's nvm version; `bin/supabase` fetches the Supabase CLI itself |

---

## Running the Supabase CLI

Run the CLI as **`bin/supabase`** from the repo root (or `pnpm supabase …`), never a bare `supabase`. Every command on this page does; `--workdir` defaults to `apps/backend`.

```bash
bin/supabase status
bin/supabase db reset
bin/supabase status --workdir /path/to/isolated/project   # another project dir
```

Why: `config.toml` names the Mailpit section `[local_smtp]`, which only Supabase CLI 2.108.0+ loads, while CI pins 2.84.2 and renames the section in its own checkout (`.github/actions/setup-supabase-cli/local_smtp_compat.sh`). A workstation CLI in between (2.95.4, say) refuses the file with `'config.config' has invalid keys: local_smtp`, and a CLI of any other version formats `gen types` differently from CI. `bin/supabase` ([apps/backend/scripts/supabase_cli.mjs](scripts/supabase_cli.mjs)):

- runs the installed `supabase` only when it **is** the `ci.yml` pin; otherwise it downloads that release once into `~/.cache/threkir/supabase-cli/<version>/`, verified against the release's checksums file the way CI's `setup-supabase-cli` does. `npx supabase@<pin>` is not a substitute: npm 11.16+ skips the package's binary-download postinstall, and npx then silently runs whatever `supabase` is on `PATH`.
- when that CLI predates `[local_smtp]`, points it at a temporary sibling project, `apps/.supabase-cli-XXXX/`, holding a renamed copy of `config.toml` and a symlink to everything else, removed when the command exits. The repo's `config.toml` is never edited, since several sessions share one checkout. It is a sibling so the Edge Functions' `../../../../web/...` imports still resolve.
- after `start`, `db start` or `db reset`, checks the project's database container. When it runs a `supabase/postgres` 17.6.1.100–.112 image (a stack a CLI from 2.84.7 to 2.101.0 started, which includes 2.95.4), whose supautils 3.2.0 segfaults the server when `anon` or `authenticated` is refused EXECUTE on a function, it rewrites `supautils.hint_roles` to `''` in that container's `supautils.conf` and runs `pg_ctl reload`, then says so on stderr. A refused call then raises `42501` instead of restarting the stack. The edit lives in the container, not the data volume, so `bin/supabase stop && bin/supabase start` (which keeps your data) moves the stack to the pin's 17.6.1.095, the durable fix. A bare `supabase start` from such a CLI gets no protection until `bin/supabase start` runs (decisions § 2721).
- passes every other argument through unchanged; set `THREKIR_SUPABASE_CLI=<path>` to run a specific binary instead (offline, say), with the same config handling.

`npm run gen:types`, the root `dev:db:*` scripts, `bin/dev-core.sh`, `bin/payments-dev.sh`, `scripts/seed-run-tracks.mjs` and the web e2e harness (`tests-e2e/fixtures/local-supabase.ts`, `start-livehub.sh`, `start-exporthub.sh`) all go through it. In CI the installed CLI is the pin and the config is already renamed, so it runs that CLI as is.

---

## Starting the local stack

```bash
# Start Postgres, Auth, Storage, and REST API (from the repo root)
bin/supabase start --exclude vector
```

On first run this pulls Docker images — takes a few minutes. On success it prints URLs, database credentials, and API keys. You can retrieve them at any time with:

```bash
bin/supabase status
```

Key values for client apps:

| Field | Example |
|---|---|
| Project URL | `http://127.0.0.1:24321` |
| Publishable key | `sb_publishable_...` |
| Database URL | `postgresql://postgres:postgres@127.0.0.1:24322/postgres` |

These are local defaults and are regenerated on each `bin/supabase start` — no need to save them.

---

## Apply database migrations and seed data

```bash
bin/supabase db reset
```

This drops and recreates the local database using the migration files in `supabase/migrations/`, then runs `seed.sql` which creates a test user and populates all tables with realistic mock data.

**Test user credentials:**
- Email: `runner@test.com`
- Password: `testtest`

The seed includes 12 runs (across app, Strava, parkrun, HealthKit sources), 5 routes, a user profile, and a connected Strava integration. The parkrun runs stand for history imported before the parkrun import was removed (decisions § 2467). This is enough to test the dashboard, run history, route library, and all other pages with real data.

### Demo data (optional)

To click through every page with realistic data (a crowd of runners in the feed, the real park catalogue with a board on every course, races, 58 routes, six months of activities, clubs with events, challenges, messages, a past plan, gym, food and weight history), load the demo dataset on top of the seed:

```bash
bin/supabase db reset
bin/seed-demo.sh                  # add --db-url <url> for a stack on other ports
```

The script first loads the real park catalogue: every park committed under `scripts/parks/catalogue/`, staged ones included (Deep Run Park, the Virginia Capital Trail, Pocahontas), through the same SQL the backend release runs (`scripts/parks/local_load.mjs`). No park or course is invented. Because no local stack has the official club, it creates one (`threkir`, the id in `scripts/parks/publisher.json`, verified, owned by `runner@test.com`), which then appears in the club lists. The demo runs are then timed on those courses, so every course has a board. A park added to the catalogue later loads on the next run, and its boards fill in.

It refuses any host other than `localhost`, `127.0.0.1` or `::1`, is safe to run twice (the second run adds nothing), and is dated relative to the day it runs; to move the dates forward, reset and run it again. Every demo runner signs in with `testtest` (for example `sam.patel@test.com`). Demo runs have no GPS track, so a demo effort is planted on its course rather than matched from a trace. Never use it for test fixtures: specs count against `seed.sql` alone ([decisions § 2521](../../docs/architecture/decisions.md)).

### Regenerate client row types

After `bin/supabase db reset` picks up a new migration, refresh the generated row classes both clients depend on:

```bash
# From repo root
npm run gen:types                       # writes apps/web/src/lib/database.types.ts
dart run scripts/gen_dart_models.dart   # writes packages/core_models/lib/src/generated/db_rows.dart
```

`npm run gen:types:check` is the exact command CI runs in the `parity-types` job — use it to verify your committed types match the schema before pushing. Full reference in [schema_codegen.md](../../docs/architecture/schema_codegen.md).

---

## Start Edge Functions

```bash
cd apps/backend
# Create .env.local from the example
cp .env.example .env.local
# Fill in STRAVA_CLIENT_ID, STRAVA_CLIENT_SECRET (optional for basic testing)

../../bin/supabase functions serve --env-file .env.local   # or: pnpm dev:run:fns from the root
```

Functions are now available at `http://localhost:24321/functions/v1/{function-name}`.

You can test them with curl:

```bash
# Example: ask race-results-import whether the RunSignUp leg is available
curl -X POST http://localhost:24321/functions/v1/race-results-import \
  -H "Authorization: Bearer <user-jwt>" \
  -H "Content-Type: application/json" \
  -d '{"provider": "runsignup", "probe": true}'
```

### The Claude connector (`mcp`) and the local OAuth server

The connector ([decisions § 3031](../../docs/architecture/decisions.md)) runs on the local stack with no extra setup:

- **Authorization server.** `config.toml`'s `[auth.oauth_server]` block turns on Supabase Auth's OAuth 2.1 server (beta) locally, with dynamic client registration and the consent page at `/oauth/consent`, resolved against `site_url`. That is the web app's consent screen (`apps/web/src/routes/oauth/consent/`), so run the web dev server on 7777 to click through a sign-in. The hosted projects are configured in the dashboard instead ([deployment.md § Claude connector](../../docs/ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off)).
- **The function.** `supabase/functions/.env` (committed, non-secret) sets `MCP_CONNECTOR_ENABLED=true`, so the auto-started edge runtime serves `http://localhost:24321/functions/v1/mcp`, with its protected-resource metadata at `/functions/v1/mcp/.well-known/oauth-protected-resource`. Unset or anything but `true`, every path is a 404, which is production's default. `list_food_log` is gated by the `mcp_food_log` row in `private.feature_flags`, which `seed.sql` turns on, so the tool is listed locally; it answers only for a user with health-data consent on record, which the seeded runner has. `update private.feature_flags set enabled = false where name = 'mcp_food_log'` hides it from the next request.
- **Auth version.** The spike ran on Auth `v2.200.0` (the latest release on 2026-12-17), not the CLI pin's default image, and the OAuth server is beta and moving. To run the version the spike used, write `v2.200.0` to `supabase/.temp/gotrue-version` (gitignored, read by the CLI on `start`) before `bin/supabase start`; see [claude_connector_oauth_spike.md](../../docs/architecture/claude_connector_oauth_spike.md).

The spike script walks the whole Claude sign-in (discovery, registration, authorize, consent, code exchange, refresh, revoke) against the local stack and prints one line per step with its HTTP status. It never prints a token, code, key or password. From the repo root:

```bash
bin/supabase start -x studio,imgproxy,vector,logflare,supavisor,realtime,edge-runtime,storage-api
node apps/backend/scripts/spike/claude_connector_oauth.mjs
bin/supabase stop
```

The committed end-to-end test (`supabase/functions/mcp/connector_e2e.test.ts`, [decisions § 3048](../../docs/architecture/decisions.md)) takes the same sign-in and then calls every tool through MCP and checks every door a connector token must not open. It needs the full stack (the edge runtime and Storage included) on Auth `v2.200.0`, and it writes a run, a food entry and a session plan for the seed users, so run it on a stack you can reset:

```bash
mkdir -p apps/backend/supabase/.temp && printf v2.200.0 > apps/backend/supabase/.temp/gotrue-version
bin/supabase start
cd apps/backend && MCP_E2E_ANON_KEY=<ANON_KEY from bin/supabase status -o env> deno test --no-check --allow-net --allow-env supabase/functions/mcp/connector_e2e.test.ts
```

`MCP_E2E_URL` points it at another stack (default `http://127.0.0.1:24321`). With no stack answering it skips and says why; under `CI=true` it fails instead. It spends the runner's per-minute tool-call ceiling on purpose, so a second run within a minute of the first fails at the read steps.

That start command leaves the edge runtime out, so it tests the authorization server only; start the full stack to reach the `mcp` function.

---

## Supabase Studio

Open `http://localhost:24323` in your browser to:

- Browse and edit table data
- Run SQL queries
- Inspect auth users and sessions
- View storage buckets

---

## Environment variables

| Variable | Where to set | Value |
|---|---|---|
| `STRAVA_CLIENT_ID` | `apps/backend/.env.local` | From Strava developer portal (optional) |
| `STRAVA_CLIENT_SECRET` | `apps/backend/.env.local` | From Strava developer portal (optional) |
| `RACE_IMPORT_USER_AGENT` | `apps/backend/.env.local` | Any user agent string (optional; defaults to `RunApp/1.0`) |

---

## Stopping

```bash
bin/supabase stop
```

To stop and remove all local data (full reset):

```bash
bin/supabase stop --no-backup
```

---

## Troubleshooting

### "Port 24321 already in use"

A previous Supabase instance is still running:

```bash
bin/supabase stop
bin/supabase start
```

### Something still dials 54321 / 54322 / 54324

The stack used to publish the CLI's default 5432x ports. It now pins every host port below 32768 (API 24321, DB 24322, Studio 24323, Mailpit 24324 / SMTP 24325 / POP3 24326, analytics 24327), outside Linux's ephemeral source-port range, so an outbound connection can never take one before docker binds it (issue #963). A checkout from before the move needs two things: restart the stack (`bin/supabase stop && bin/supabase start`) so it republishes on the new ports, and regenerate any **uncommitted** env file copied from the old values — `apps/web/.env`, `apps/backend/.env.local`, a mobile `.env` — plus any `adb reverse tcp:54321` set by hand (`npm run dev:core` re-runs it on 24321 / 24322). The committed `.env.development` / `.env.example` files already carry the new ports.

### `'config.config' has invalid keys: local_smtp`

A bare `supabase` older than 2.108.0 read the repo's `config.toml`. Run it as `bin/supabase` ([§ Running the Supabase CLI](#running-the-supabase-cli)).

### Docker not running

`bin/supabase start` requires Docker Desktop to be running. Open Docker Desktop and wait for it to finish starting before retrying.

### Migrations fail

Check the SQL syntax in `supabase/migrations/`. Run `bin/supabase db reset` to apply all migrations from scratch. Look at the error output — it usually points to the exact line number.

---

*Last updated: April 2026*
