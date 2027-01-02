# Deployment overview

Where every service runs in production, who owns it, what it costs, and how it gets there.

This is the **plan**, not a record of what's already deployed. Most services are still local-only at the time of writing — the per-service docs spell out what's shipped vs. what's a forward-looking proposal. Update each section the moment something flips from "plan" to "live".

For the orthogonal "how a tag triggers a build" mechanics, see [releasing.md](releasing.md). For the strategic phase-by-phase architecture story, see [backend_scaling.md](../backend/backend_scaling.md). This file is the ops-side counterpart: where the bytes physically run.

---

## What runs where

| Service | Path | Provider | Status |
|---|---|---|---|
| Web app (static + Coach SSR) | `apps/web/` | **AWS** — S3 + CloudFront + Lambda Function URL + Route 53 (Terraform-provisioned, sops + AWS KMS for runtime secrets, OIDC-deployed) — see [decisions.md § 53](../architecture/decisions.md#53-web-app--domain-on-aws-s3--cloudfront--lambda--route-53-not-vercel-or-cloudflare-pages) | **Live** — threkir.com serves from CloudFront (verified 2026-07-20) |
| Backend (Postgres + Auth + Storage + Edge Functions) | `apps/backend/` | **Supabase Cloud** | **Live** — project `mcbgrgvegqcmdmtraikl`, East US (Ohio) |
| Job worker (Go) | `apps/job_worker/` | **Fly.io** (`threkir-worker`, region `ord`) — single machine, distroless; sited next to the Ohio Supabase project, not next to the team | **Live** — deployed 2026-07-21, queue draining + live hub serving (auth JWKS-verified, smoke matrix passed); client cutover pending (`PUBLIC_LIVE_HUB_URL` / `LIVE_HUB_URL` unset, so recorders/spectators still ride Supabase Realtime) |
| OSRM (map-matching engine) | `apps/job_worker/osrm/` | **Fly.io** (`osrm`, region `lhr`) — single machine + Volume | Plan |
| GraphHopper (`round_trip` route generator, `foot` profile) | `apps/job_worker/graphhopper/` | **Fly.io** (`graphhopper`, region `lhr`) — serves the "Generate a route by distance" loop endpoint; reached by the generate-route Lambda over public https with an `X-Engine-Key` Caddy guard | Plan |
| graph_cycle (v3 loop generator map sidecar) | `apps/graph_cycle/` | **Fly.io** (`graph-cycle`, region `lhr`) — distroless Go service, parses an OSM PBF into an in-memory foot graph; in-process `X-Engine-Key` guard | Plan |
| Coach LLM | `apps/web/src/routes/api/coach/+server.ts` (deployed as a Node 24 Lambda) | Anthropic Claude (default) — `OPENAI_BASE_URL` for self-host | Plan (web) |
| Mobile Android | `apps/mobile_android/` | **Google Play** — Internal → Beta → Production tracks | Plan |
| Mobile iOS | `apps/mobile_ios/` | **App Store Connect** — TestFlight → App Store | Plan |
| Wear OS | `apps/watch_wear/` | **Google Play** — the Wear OS form factor of the phone listing (`com.threkir.app`), Wear OS internal track | Plan |
| Apple Watch | `apps/watch_ios/` | Bundled inside the iOS app — no separate listing | Plan |
| RevenueCat | (third party) | RevenueCat dashboard — webhook to `apps/backend/supabase/functions/revenuecat-webhook` | Plan |
| MapTiler | (third party) | MapTiler Cloud — `PUBLIC_MAPTILER_KEY` shared by web + Wear OS | Plan |
| Anthropic API | (third party) | api.anthropic.com — `ANTHROPIC_API_KEY` reaches the coach Lambda as part of a KMS ciphertext the handler decrypts at cold start, never as a plaintext env var (Terraform reads it from the sops file in the private estate repo and encrypts it under the env's own CMK — [decisions § 1671](../architecture/decisions.md)) | Plan |

Per-service deep dives:

- [`apps/backend/deployment.md`](../../apps/backend/deployment.md)
- [`apps/web/deployment.md`](../../apps/web/deployment.md)
- [`apps/job_worker/deployment.md`](../../apps/job_worker/deployment.md) (covers the OSRM stack too)
- [`apps/mobile_android/deployment.md`](../../apps/mobile_android/deployment.md)
- [`apps/mobile_ios/deployment.md`](../../apps/mobile_ios/deployment.md) (covers Apple Watch bundling)
- [`apps/watch_wear/deployment.md`](../../apps/watch_wear/deployment.md)

Cross-service operator runbooks:

- [`apple_provisioning.md`](apple_provisioning.md) — every artifact the Apple Developer membership feeds (APNs, Sign in with Apple, distribution), in the only order that works, with a status ledger that is ticked as each step lands.
- [`google_provisioning.md`](google_provisioning.md) — the Google Cloud side of Google sign-in: the consent screen Google renamed to Google Auth Platform, the three OAuth clients, the Supabase provider and the two build-time gates. Same ledger shape; shares only the Supabase pages with its Apple sibling.
- [`pro_trial_setup.md`](pro_trial_setup.md) — the Pro free trial as a store introductory offer: the App Store Connect and Play Console steps, what RevenueCat needs, how to check it in the sandbox, and what the app must say before a trial starts.

---

## Topology

```
                          users
                            │
              ┌─────────────┴─────────────┐
              │                           │
              ▼                           ▼
      threkir.com                  app stores
      ─────────────                  ──────────
      Route 53 → CloudFront          Play Store (Android)
        ├── default → S3 (static)    Play Store (Wear OS)
        └── /api/coach/* → Lambda    App Store (iOS + watchOS)
            │
            ├────► api.anthropic.com (or self-hosted via OPENAI_BASE_URL)
            │
            └────► Supabase Cloud (<ref>.supabase.co)
                   ├── Postgres + PostGIS
                   ├── Auth (email + Google + Apple)
                   ├── Storage (runs/, route-files/, run-photos/)
                   ├── Realtime
                   ├── Edge Functions (refresh-tokens,
                   │                   strava-import, strava-webhook,
                   │                   revenuecat-webhook, delete-account,
                   │                   export-data)
                   └── pg_cron (mv refresh, rate-limit GC, ping cleanup)
                          ▲
                          │ service-role REST + Storage
                          │
                          ▼
                   Fly.io private network (6PN)
                   ├── job_worker  (1+ machines, shared-cpu-1x)
                   │     └─ drains kind='map_match' jobs
                   │     └─ drains future kinds (strava-webhook,
                   │        token-refresh, data-export per
                   │        backend_scaling.md)
                   └── osrm  (single machine, performance-2x, 8 GB)
                         └─ /match/v1/foot — talks only on 6PN,
                            no public route

                   third-party webhooks
                   ├── RevenueCat → revenuecat-webhook EF (HMAC)
                   └── Strava → strava-webhook EF (shared ?secret=)
```

---

## Domain and DNS

Buy `threkir.com` (or whatever the brand ends up as) at one registrar. Recommended: Cloudflare Registrar (no markup, free DNSSEC) or Porkbun.

Subdomain map:

| Subdomain | Points at | TTL |
|---|---|---|
| `threkir.com` | Route 53 ALIAS → CloudFront distribution | 300 |
| `www.threkir.com` | Route 53 ALIAS → CloudFront distribution | 300 |
| `api.threkir.com` | Reserved for the Supabase custom domain (Pro + add-on) — **not provisioned on the current Free tier**; clients use the raw `<ref>.supabase.co` | 300 |
| `live.threkir.com` | CNAME → `threkir-worker.fly.dev` — the Go live spectator hub (TLS at Fly's edge via `flyctl certs add`) | 300 |
| `worker.threkir.com` | Not exposed publicly — internal Fly.io 6PN address only | — |
| `osrm.threkir.com` | Same — never publicly resolvable | — |

The Coach endpoint lives under `threkir.com/api/coach`; CloudFront routes that path to a Lambda Function URL while everything else hits the S3 origin. Same domain, same CORS posture as the static site — see [decisions.md § 53](../architecture/decisions.md#53-web-app--domain-on-aws-s3--cloudfront--lambda--route-53-not-vercel-or-cloudflare-pages).

**Email-from domain** (for transactional email — password resets, magic links): `noreply@threkir.com` via SendGrid or Resend. Configure SPF + DKIM + DMARC at the same DNS provider. Supabase's default `noreply@mail.app.supabase.io` works in dev but ends up in spam folders for half the population in prod.

---

## Cost ladder

Numbers are USD/month at the launch tier (1000 active users, ~5 runs/user/month). Update as we scale.

| Service | Tier | Monthly |
|---|---|---|
| AWS — S3 + CloudFront + Lambda + Route 53 | Free tier covers Lambda + most CF egress for year one; Route 53 hosted zone $0.50; S3 storage <$0.50; CF egress past free tier ~$0.085/GB | $1.50 → ~$5 |
| Supabase | Pro ($25) — required for daily backups, custom domain, larger compute | $25 |
| Fly.io — job_worker | shared-cpu-1x, 256 MB | $5 |
| Fly.io — OSRM | performance-2x, 8 GB RAM, 20 GB Volume | $30 |
| Fly.io — bandwidth | mostly internal 6PN (free); Storage egress goes through Supabase | <$5 |
| MapTiler Cloud | Free tier (100k tile reqs/mo) covers development, testing and a closed pre-launch only (MapTiler Support, 2026-11-06); a public commercial launch needs a paid plan, which is also what makes a countersigned DPA available | $0 pre-launch → paid plan at launch |
| Anthropic API | Coach usage at ~$0.003 per chat turn × ~5k turns/mo | $15 |
| Domain | Cloudflare Registrar (.app cost) | ~$1.5 |
| Email (Resend) | Free tier 3k emails/mo → $20 above | $0 → $20 |
| Apple Developer Program | $99/year ÷ 12 | $8.25 |
| Google Play Console | $25 once (not recurring) | $0 |
| RevenueCat | Free up to $2.5k/mo MTR → 1% above | $0 → variable |

**Launch baseline: ~$70/month.** Scaling drivers (CloudFront egress past 1 TB once the free year ends, OSRM RAM as we add regions, Anthropic at higher coach usage) push that toward $200–300 in the 10k-user range. Detailed projections per service in each `deployment.md`.

**Cost-minimized launch:** to ship for a few dollars a month, [`deployment_lean.md`](deployment_lean.md) records which services to defer (the two Fly routing engines, the worker, mobile stores, coach) and why each degrades gracefully — a **Lean** tier (~$34–49/mo, Supabase Pro + worker, backups intact) and a **Rock-bottom** tier (~$3–4/mo, Supabase Free + web-only). Every deferral re-attaches later by setting one env var or standing up one Fly app.

**Cost-control ceilings (what stops a runaway):**

Each spend vector carries at least two independent caps — one in IaC, one (where possible) in the provider console:

- **AWS account total** — `aws_budgets_budget` in [`infra/envs/prod/budgets.tf`](../../infra/envs/prod/budgets.tf) fires at 50 % / 100 % ACTUAL and 100 % FORECASTED of `monthly_budget_limit_usd` (default $200). The FORECASTED notification is the one that catches a runaway *during* the month — ACTUAL lags by up to 24 h.
- **Lambda concurrency** — `lambda_reserved_concurrency` in [`infra/envs/{prod,preview}/main.tf`](../../infra/envs/prod/main.tf) caps per-env concurrency (prod 20, preview 5). Throttle alarms cover coach, generate-route and osrm-proxy; prod fires on the first throttled invocation (`lambda_throttle_alarm_threshold = 1`), preview at 5. Subscribed via `alert_emails` (validated non-empty + placeholder-rejected on both envs).
- **CloudFront edge cost** — `price_class = PriceClass_100` in [`infra/modules/web-stack/main.tf`](../../infra/modules/web-stack/main.tf) bills only NA + EU edge locations (skips SA + AU which 10× the per-GB cost). WAF `aws_wafv2_web_acl` ([`waf.tf`](../../infra/modules/web-stack/waf.tf)) rate-limits per IP over a 5-minute window, each rule behind a `uri_path` scope-down filter that keeps static-asset traffic outside the rate-limit envelope: `/api/coach*` (`waf_rate_limit`, module default 100, prod 30), `/api/routes/generate*` (100), `/api/routes/osrm*` (600), and `/share/*`, `/og/*` and `/recap/share/*` (`waf_share_rate_limit`, 600 per prefix). The share rules exist because every distinct share URL misses the cache and reaches a share Lambda (anon Supabase reads, a resvg render on `/og`): reserved concurrency bounds that bill, but without a per-IP cap one client's flood takes every slot and real unfurls from Slack, iMessage and crawlers are throttled behind it. A change to `waf.tf` reaches AWS only through an operator's `terraform apply`.
- **CloudWatch log retention** — every log group sets `retention_in_days` ≤ 90 (default "Never expire" is $0.50/GB/month forever).
- **S3 lifecycle** — non-current versions expire at 30 d, incomplete multipart uploads abort at 7 d (prevents version-history cost ramp).
- **Coach per-user cap** — `TIER_LIMITS.free.dailyLimit` in [`apps/web/src/lib/coach/types.ts`](../../apps/web/src/lib/coach/types.ts) caps free at 2 messages/UTC-day, server-enforced before any Anthropic call. Pro is daily-uncapped but each turn is capped at `maxTokens = 2048`.
- **Anthropic console spend limit** — **MUST be set manually** at https://console.anthropic.com/settings/limits — code cannot enforce a provider-side ceiling on a key that's leaked from a sops file. The recommended floor is ~2× the projected monthly Anthropic spend (~$30/mo at launch baseline, so $60–$100 cap). **Set by hand 2026-09-18.** Nothing in this repo can confirm that — re-verifying it means opening the console, so treat the date as the record.
- **Supabase egress alert** — **MUST be set manually** in Supabase project settings. Code cannot enforce a daily-egress ceiling at the provider level.

The full audit + arch-guard tests covering each ceiling live in [`apps/web/src/lib/infra_guards.test.ts`](../../apps/web/src/lib/infra_guards.test.ts) under the "audit:cost-controls" section.

---

## Observability

The bar for v1 is: **someone gets paged when the site is down, can read the relevant logs, and can roll back without thinking.** Anything beyond that is nice-to-have.

| Surface | Tool | What we get | Cost |
|---|---|---|---|
| Web (AWS) | CloudWatch Logs (Lambda) + CloudWatch Metrics + CloudWatch alarms | request volume, 4xx/5xx rate, cache hit ratio, Lambda p95 + cold-start rate | <$1/mo |
| Backend (Supabase) | Supabase Dashboard → Logs | Postgres slow queries, EF invocations, Auth events | included |
| Worker + OSRM (Fly.io) | `fly logs -a threkir-worker` / `fly logs -a osrm` + native metrics | per-machine CPU/RAM, restart history, log stream | included |
| Cross-service errors | **Sentry** — single org, separate projects per service | grouped exceptions, release tagging, breadcrumb trail on mobile (one `navigation` breadcrumb per screen, named by the fixed route names in `apps/mobile_android/lib/screen_names.dart` plus the shell page, hub tab and Races & courses view, so an obfuscated build reads the same; [decisions § 2700](../architecture/decisions.md), [§ 2723](../architecture/decisions.md)) | $0 (free tier) → $26 (team) |
| Uptime | **Better Stack** or **UptimeRobot** | external probe of `/`, `<ref>.supabase.co/rest/v1/…`, `threkir.com/api/coach` (HEAD-only — expect **405 + `Allow: POST`**, not a 2xx: the coach Lambda is POST-only since [decisions § 896](../architecture/decisions.md), and before that a HEAD answered 401. Either status is proof the function is alive; configure the monitor on the status, not on 2xx) | $0 (free tier) |
| RevenueCat / Stripe events | dashboards on each | subscription lifecycle, churn signals | included |

**Alerts that page someone** (Better Stack → email + push):

1. `threkir.com/` returns non-200 for >2 min
2. `<ref>.supabase.co/rest/v1/runs?select=count` returns non-200 for >2 min (proxy for "PostgREST is up + DB reachable + RLS still permits reads")
3. Worker hasn't claimed a job in >10 min while `jobs.status='queued'` count > 0 (worker stuck)
4. OSRM `/health` non-200 for >5 min
5. Sentry: any new error class with >10 events in 5 min

Not paging on:
- Single failed Edge Function call (transient, EF logs catch the trend)
- Single client-side JS error (Sentry rolls up; investigate on a schedule)
- Worker `defer_job` calls (those are the *correct* response to a transient)

### Synthetic checks on an API path assert `content-type`, not status

The distribution maps `403 -> 200 /200.html` for **every** origin at once —
`CustomErrorResponses` is a member of `DistributionConfig` and `CacheBehavior`
has no error-response member at all, so the API behaviours cannot opt out of it
([CloudFront API reference](https://docs.aws.amazon.com/cloudfront/latest/APIReference/API_CacheBehavior.html),
confirmed 2026-09-18). The mapping was load-bearing — every SPA deep link was a
missing S3 key, i.e. a 403 — and is now the fail-open path behind the
`site_router` edge function, which serves app routes `/200.html` directly
([seo.md § Edge routing](../features/seo.md#edge-routing-prerendered-pages-the-app-shell-real-404s));
its cost is unchanged: **a refusal from any origin
reaches the caller as `200 text/html`**. No status-code check can tell that from
a working endpoint, which is how a malformed request read as a production outage
in September 2026 and produced a merged fix for a bug that did not exist (#938,
reverted by #941; [decisions § 1664](../architecture/decisions.md)).

`bin/preview-status.sh <env>` step 2 runs
[`scripts/probe_api_content_type.mjs`](../../scripts/probe_api_content_type.mjs),
which derives every `/api/*` cache behaviour from
`infra/modules/web-stack/main.tf` and asserts that each answers
`application/json` on both GET and POST. Every API Lambda in this tree answers
`application/json` for its refusals too, so an unauthenticated request is a
complete test. Run it against any deployed host on its own:

```bash
node scripts/probe_api_content_type.mjs --host threkir.com
node scripts/probe_api_content_type.mjs --derive   # offline; what CI runs
```

Two things follow for anyone adding an external monitor or debugging by hand:

- **An HTML body on an `/api/*` path is a masked 403, not a broken handler.**
  Check both CloudFront invoke grants on the function (`lambda:InvokeFunctionUrl`
  **and** `lambda:InvokeFunction`, issue #590) before looking at the code — a
  Function-URL refusal happens above the function, so there is no invocation,
  no `Errors` metric and no log line to find.
- **A POST through CloudFront must carry `x-amz-content-sha256`.** CloudFront
  signs the origin request with sigv4 and "Lambda doesn't support unsigned
  payloads"
  ([OAC for Lambda function URLs](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/private-content-restricting-access-to-lambda.html)),
  so a POST without the viewer-supplied payload hash is refused at the origin
  and served as the shell. It is the caller's header, not something an origin
  request policy can add — #938 tried that and CloudFront refuses it.

---

## Backups and disaster recovery

| What | How | RTO | RPO |
|---|---|---|---|
| Postgres | **Free tier today: no automated backups** — periodic manual `pg_dump` until the Pro upgrade (Pro: daily backups, 7-day window; PITR closes the gap to ~5 min) | 30 min | last manual dump (Pro: 24 h → ~5 min with PITR) |
| Storage (`runs`, `route-files`, `run-photos`) | Supabase Storage built-in (object versioning is opt-in per bucket — turn it on for `runs`, leave off for `run-photos` to save cost) | 2 h | 24 h |
| OSRM graph | Reproducible — `make download && make build` against a Geofabrik PBF; ~15 min on the build machine. We do **not** back up the extracted graph. | 15 min | N/A (regenerable) |
| Worker state | Stateless — every claim is a fresh DB read. Restart loses nothing. | seconds | 0 |
| Mobile / watch local stores | User's device + Supabase row mirror. The local store is a cache, not a source of truth. | N/A | N/A |
| Web deployment artifact | Static build zip attached to each `web@*` GitHub Release; coach Lambda versions retained by AWS for rollback via the `live` alias. Redeploy by re-running the workflow against an older tag. | 5 min | per-deploy |

**RTO** = recovery time objective (how long to get back up). **RPO** = recovery point objective (max acceptable data loss).

Run a full restore drill **once per quarter**. The procedure (in [`apps/backend/deployment.md`](../../apps/backend/deployment.md) § Disaster recovery): take a fresh Supabase project, restore the latest backup into it, point a staging build at it, verify a smoke run. Without a drill, the backup is a fiction.

---

## Secrets management

Never commit a production secret. Three storage layers, in order of preference:

1. **Provider-native secret store** — Supabase Vault (already set up for OAuth tokens via `get_integration_tokens` / `set_integration_tokens` per [decisions.md § 41](../architecture/decisions.md#41-oauth-tokens-are-stored-in-supabase-vault-not-as-plaintext-columns)), AWS Secrets Manager (the coach Lambda's `ANTHROPIC_API_KEY` and server-side `SENTRY_DSN`), Fly.io secrets, GitHub Actions secrets. Scoped to the service that needs them.
2. **`.env.local` files** — gitignored, present on developer laptops and CI runners that need them. Templates committed as `.env.example`.
3. **The private estate secrets repo** (`jaredhoward-dev/infra-secrets`, sops + per-project AWS KMS — see the repo-root CLAUDE.md § Production secrets) — durable source of truth for long-lived key material that must survive a lost workstation (e.g. the Android upload keystore at `threkir/android-upload-keystore.sops.yaml`). Access is IAM (`kms:Decrypt`); Bitwarden holds the owner's interactive credentials. There is no 1Password anywhere in this estate.

The matrix of "what lives where":

| Secret | Origin | Stored in |
|---|---|---|
| `SUPABASE_SECRET_KEY` (`sb_secret_…`; legacy `service_role` JWT also accepted) | Supabase project settings | Fly.io secrets (worker) |
| `SUPABASE_ANON_KEY` (publishable) | Supabase | GitHub Secrets (injected into web build at CI build-time as `PUBLIC_SUPABASE_ANON_KEY`); Mobile build configs |
| `STRAVA_CLIENT_SECRET` | Strava developer dashboard | Supabase Vault |
| `STRAVA_VERIFY_TOKEN`, `STRAVA_WEBHOOK_SECRET` | We invent | Supabase EF env |
| `REVENUECAT_WEBHOOK_SECRET` | RevenueCat dashboard | Supabase EF env |
| `ANTHROPIC_API_KEY` | Anthropic console | sops-encrypted in the private estate repo (AWS KMS key per env) — Terraform decrypts at apply time, RE-encrypts it into `aws_kms_ciphertext.coach`, and writes only that blob to the coach Lambda's `environment` block; the handler decrypts it once per cold start ([decisions § 1671](../architecture/decisions.md)) |
| `PUBLIC_MAPTILER_KEY` | MapTiler dashboard | GitHub Secrets (injected at CI build-time as `PUBLIC_*`); Mobile build configs |
| Android upload keystore | We generate once | GitHub Secrets (`ANDROID_KEYSTORE_BASE64`); the Wear OS release signs with it too, since the watch ships under the phone's package ([decisions § 2529](../architecture/decisions.md)) |
| iOS distribution `.p12` + provisioning profile | Apple Developer | GitHub Secrets (`IOS_BUILD_CERTIFICATE_BASE64` etc.) |
| Play `service-account.json` | Google Cloud | GitHub Secrets (`PLAY_SERVICE_ACCOUNT_JSON`) on `production`, and a copy on the reviewer-less `play-rollout` environment restricted to `main`, which `play-rollout.yml` reads daily to widen a staged production rollout ([decisions § 2478](../architecture/decisions.md)) |
| App Store Connect `.p8` API key | Apple Developer | GitHub `production` environment secret `APP_STORE_CONNECT_API_PRIVATE_KEY` (the raw `.p8` text); backed up in the estate |
| Sign-in-with-Apple `.p8` + the OAuth client secret it signs | Apple Developer | The `.p8` in the estate (`siwa_key_p8`), the Supabase EF env (`APPLE_PRIVATE_KEY`, for revocation) and the GitHub `apple-secret-rotation` environment (`APPLE_SIWA_PRIVATE_KEY`). The derived ES256 JWT lives only in the Supabase Apple provider; `rotate-apple-client-secret.yml` re-signs it on the 1st of every month, because Apple refuses one older than six months ([`apple_provisioning.md` § 9](apple_provisioning.md), [decisions § 1824](../architecture/decisions.md)) |

**Scheduled rotation**: the Apple OAuth client secret is the one credential that expires on a fixed clock without a leak, so it is the one rotated by a workflow rather than by hand. That workflow runs on a reviewer-less `apple-secret-rotation` environment restricted to `main`, not on `production`, because a cron run that waits for an approval rotates nothing; a red run opens an `apple-secret` issue.

**Scheduled park re-check**: `parks-recheck.yml` runs every Monday and rebuilds the parks with a live failure on record (up to 5), then a capped number of parks with a held course (5), then a capped number of the parks with none (10), from fresh map data ([park_courses.md](../features/park_courses.md), The weekly re-check; decisions § 3104, § 3134 and § 3139). It needs no secret and no environment: the job that fetches and builds has a read-only token, and a second job that runs no repository code pushes a `parks-recheck/<run id>` branch and opens a draft pull request with the workflow token. Owner step, once: under Settings, Actions, General, Workflow permissions, tick **Allow GitHub Actions to create and approve pull requests**; without it the run goes red at `gh pr create` with the branch already pushed. A pull request opened with that token starts no workflow runs, so mark the draft ready for review by hand to start CI on it. First run: it has never run against the real map services, so dispatch it by hand from `main` with `max_parks` 1, `max_live_parks` 0 and `max_recorded_parks` 0 (or `park` set to one `<region>/<slug>` that has a held course), then read **This run** in the run summary, which lists each park visited with the seconds it took and each park left out with the reason. The 150-minute timeout and the three caps are estimates to revise from those seconds before leaving the schedule to run at its defaults.

**Scheduled closure dates check**: `parks-closure-dates.yml` runs every Wednesday, compares the closure dates in the park specs with the pages they cite, and opens a draft pull request from a `parks-closure-dates/<run id>` branch when a page clearly states a new one ([park_courses.md](../features/park_courses.md), The weekly closure dates check; decisions § 3206). It needs no secret, splits read and write between two jobs the way the re-check does, and relies on the same **Allow GitHub Actions to create and approve pull requests** setting.
**Scheduled closure page check**: `parks-closure-pages.yml` runs every day and reads the closure pages of the live parks whose manager has no feed ([park_courses.md](../features/park_courses.md), Closure pages of parks with no feed; decisions § 3205). It needs no secret and no environment, and uses the same split and the same owner step as the re-check above: a read-only job reads the sites (it also downloads the last run's `closure-pages` artifact, for how long each page has failed), a second job pushes a `parks-closure-pages/<run id>` branch and opens a draft pull request, or comments on the open one. It has never run in Actions: dispatch it by hand with `park` set to `us-va/douthat` first, then once with no input for the baselines of every park.

**Rotation rule**: if a secret is suspected leaked, the rotation is in three steps: (1) issue a new key in the provider, (2) update everywhere it's stored, (3) revoke the old key. Step 3 is what "the old one is dead" really means — without it the leaked key still works.

### Owed: move `STRAVA_WEBHOOK_SECRET` off the query string, then rotate it

**Status: open. Do this before the Strava webhook path is considered production-hardened.**

The Strava callback is registered as `https://<host>/…?secret=<STRAVA_WEBHOOK_SECRET>`, because Strava's subscription API accepts a callback **URL** and nothing else — there is no place to configure a header. A query-string secret is written verbatim into the receiver's request log on **every** delivery (Supabase function logs for the Edge Function, the worker's HTTP log for the Go endpoint), so anyone with log read access recovers it and can forge activity ingests into any user's `runs` by enumerable Strava athlete id.

Both receivers now also accept the secret from an `X-Webhook-Secret` header, preferred over the query param and compared in constant time on both paths (`apps/backend/supabase/functions/strava-webhook/index.ts`, `apps/job_worker/internal/stravahook/server.go`). That is the half that is code. The rest is operator work and must run **in this order**:

1. Confirm both receivers are deployed with header support (the Go worker is the production path; the Edge Function is the rollback path — **both**, or a rollback re-opens the hole).
2. Mint a new `STRAVA_WEBHOOK_SECRET` (≥ 32 chars — both receivers refuse below that floor).
3. Set the new value on the worker (Fly.io secret) and the Edge Function env, and **re-register the Strava subscription** with a callback URL that still carries `?secret=` set to the new value. Strava cannot send the header, so the query path stays live for Strava itself; the point of the rotation is that the value in the logs is no longer the one anything else trusts.
4. Revoke the old value — it is in every historical log line and must be treated as public from here on.
5. Any non-Strava caller of these endpoints (replay tooling, smoke tests, the manual recipes in [manual_testing.md](../testing/manual_testing.md)) switches to the header.

Until step 4 lands, treat the secret as compromised-if-logs-are: the channel is authenticated but not confidential. Recorded in [decisions.md § 567](../architecture/decisions.md).

**Setting a secret and the operator scripts.** Setting or rotating a Lambda secret is the estate's plain sops edit, with no wrapper: `AWS_PROFILE=threkir sops ../infra-secrets/threkir/<env>.sops.yaml` opens the decrypted file in the editor and re-encrypts it on save, so the value never passes through argv or shell history; commit it in the estate repo and re-run `bin/deploy-<env>.sh`. The KMS-side flows are wrapped in [`bin/`](../../bin/README.md): `key-rotate.sh <env>` (re-encrypt under a new KMS key when the key itself is replaced) and `onboard-operator.sh <arn>` (grant a second human/role decrypt access on the env's KMS key).

**Lambda env rotations need an alias repoint.** An env-only `terraform apply` publishes a new Lambda version but the eight web Lambdas' `live` aliases are CI-owned and stay behind, still serving the previous version's frozen env — the rotated secret isn't live until the alias moves (issue #590 defect 2). `bin/deploy-preview.sh` / `bin/deploy-prod.sh` repoint them automatically after every apply of `infra/envs/<env>`, holding any alias that was already behind before the apply (a possible rollback) with a warning, and exit non-zero naming the manual command if the repoint fails ([decisions § 1825](../architecture/decisions.md)). An apply made any other way — a bare `terraform apply` — still needs `bin/lambda-alias-sync.sh <env>` afterwards (or a `web@*` release, whose deploy repoints the aliases anyway).

---

## Merge gates — what protects `main`, and the scanners that do not

Every deploy starts with a merge, so the merge gate is the first production
control. Branch protection on `main` requires **exactly one status context**:
`CI gate`, the aggregator job in `.github/workflows/ci.yml`. It waits on the
other 42 jobs in that file and fails if any of them reports anything but
success or skipped.

`build-mobile-ios` joined the required set on 2026-09-20. It compiles
`apps/mobile_ios` for the iOS simulator (`flutter build ios --simulator
--no-codesign`, so no signing credential and no Apple Developer account are
needed) and runs the `RunnerTests` XCTest bundle. It is the only lane that
compiles the Flutter iOS target at all, and its XCTest step is the only place
in CI that launches the iOS binary -- `RunnerTests` is hosted by `Runner.app`,
so `AppDelegate` and `GeneratedPluginRegistrant` run for real and a plugin
whose iOS registration crashes at launch is caught. It is also the one
required job that does NOT take the broad `code` path filter. The cost is not
money -- this repo is public, so standard GitHub-hosted runners are free,
macOS included -- but ~15-20 min of wall clock against one of a small number
of concurrent hosted macOS runners, so it is gated on the `changes` job's `mobile_ios`
output and skips on a web-only, backend-only, firmware-only or docs-only PR.
A skip is a pass at the gate, so a green `CI gate` on such a PR means the iOS
target was not compiled -- which is correct, because nothing in that diff can
reach it.

Most of that build's plugin graph is fetched through Swift Package Manager
(~27 git repositories plus prebuilt binary zips from `dl.google.com`), so the
job caches the remote-derived halves of `apps/mobile_ios/build/ios/SourcePackages`
-- the `-clonedSourcePackagesDirPath` Flutter passes to xcodebuild -- keyed on
`Package.resolved`, and the `RunnerTests` step reuses that directory instead
of resolving the graph a second time into DerivedData. Before that, one
dropped download failed the lane on a PR that touched no iOS code (run
37947299387). A fetch failure that still gets through is reported as a Swift
package download failure, not as "does not compile". After the build, the job
fails if Xcode rewrote either committed `Package.resolved`: a pubspec bump that
moves a plugin's exact Swift package requirement must land with regenerated
pins, or the build runs on pins nobody committed and the cache stays keyed on
the stale ones (run 42412145141, where that re-resolution crashed xcodebuild).

A `needs:` entry is scoped to its own workflow, so a job in a sibling workflow
file can never be waited on directly. Two workflows reach the gate anyway by
being **called instead of triggered** -- `terraform.yml` ([decisions
§ 1149](../architecture/decisions.md)) and `secret-scan.yml` ([§
1264](../architecture/decisions.md), then `gitleaks.yml`; TruffleHog since
[§ 2552](../architecture/decisions.md)) are `on: workflow_call`, and `ci.yml`
has a one-line job for each. A called workflow's job results fan into the calling
job, so one `needs:` entry covers every job those files hold today and every
one they gain later.

**The secret scan is called AND scheduled, and only the called half gates.**
`secret-scan.yml` runs TruffleHog over the event's commit range plus the
checked-out tree, and fails on a verified or unknown finding (unverified ones
only warn). A reviewed false positive that only a past commit holds is listed in
`.github/secret-scan-reviewed.json`, which `.github/scripts/secret_scan_report.mjs`
applies, as is a generated lockfile's package hash under the detector it
resembles (the same file's `files` list, [decisions § 2913](../architecture/decisions.md));
the weekly sweep fails on an entry that has gone stale ([decisions
§ 2689](../architecture/decisions.md)). The `workflow_call` path from `ci.yml` scans the PR's or push's
range; the weekly `cron` is the only
scan that reads the whole of `main`'s history, and it reaches the gate by no
route at all -- it runs on no PR. It failed every week from 2026-05-18 to
2026-09-21 without that being visible anywhere ([decisions
§ 1697](../architecture/decisions.md)). `secret-scan-sweep.yml` (then `gitleaks-sweep.yml`) now holds that cron, calls the same
scan, and opens a `secret-scan`-labelled issue on a failed sweep, closing it on
the next clean one -- the shape `audit.yml` already uses. It is a separate file
because a callee may not request a permission its caller lacks, and putting the
`issues: write` in the scan file failed `ci.yml` at startup. The issue carries the run link and never the
findings, because this repository is public. A red weekly sweep is therefore an
open issue rather than a merge block -- deliberately, since the history it
reads is already merged and blocking the next unrelated PR would not unmerge
it.

### What runs on a pull request and does not block it

Ten workflows trigger on a pull request and reach nothing the gate waits for.
Each is a decision rather than a backlog item, and the decisions live in code:
`PR_ADVISORY` in
[`scripts/check_ci_diagnostics.mjs`](../../scripts/check_ci_diagnostics.mjs)
holds one entry each with the reason folding it into `ci.yml` would be the
**wrong** answer rather than the unmade one, and that guard's rule 7 fails the
PR when a pull-request-triggered workflow is in neither the gate nor the
register. Rule 8 compares the list below against the register in both
directions, so this section cannot quietly drift out of step with the code the
way a hand-maintained duplicate does -- a name here that the register has
dropped, or an entry there this list never mentions, fails `workflow-lint`.

- `security.yml` -- CodeQL's `analyze` declares no severity threshold, so a
  fold would gate on the analysis completing rather than on what it found. A
  CodeQL finding gates through the code-scanning ruleset instead, which the
  section below is about.
- `pr-title-lint.yml` -- it triggers on `edited`, which is how a corrected
  title re-lints. `ci.yml` carries no `types:` and deliberately not that one,
  since `edited` rebuilds every job on a description typo.
- `compliance-drift.yml` -- advisory by construction: it runs in warn mode and
  asks a human whether a doc applies to the diff, which is a judgement rather
  than a verdict.
- `labeler.yml` -- it labels a pull request and asserts nothing about it, so
  there is no verdict for a gate to wait on.
- `issue-progress.yml` -- it ACTS on the issues a pull request names (label,
  comment, tick its checklist on merge) and asserts nothing about the change,
  so there is no verdict for a gate to wait on; it also runs on `closed`, after
  any gate could matter.
- `look-check.yml` -- it reads the PR description, so it has to run on
  `edited`, which `ci.yml` leaves out; and it judges a look from source, which
  is a good guess and not a proof. See
  [the section below](#look-check-a-pr-that-changes-a-pages-look-shows-it).
- `dependabot-auto-merge.yml` -- it ACTS on a pull request (approve + enable
  auto-merge) rather than checking one, and a required check that merges the PR
  it is required by is a cycle.
- `pr-mergeable.yml` -- it reports when `ci.yml` has **not run at all**, which
  is the state a PR with conflicts is in: no merge ref exists, so no run is
  created, and the two `pull_request_target` checks that do survive read as
  health. Folding it into `ci.yml` would give it `ci.yml`'s fate and silence it
  exactly when it has something to say. Not gating on it is right on its own
  terms too -- `CI gate` is already absent on such a PR, so branch protection
  already blocks the merge; this adds a signal to a reader, not a second lock
  ([§ 1686](../architecture/decisions.md)).
- `supply-chain-scan.yml` -- zizmor (workflow security) and osv-scanner
  (every lockfile) report to code scanning and the job summary and exit clean
  on a finding, so a fold would gate on the scanners completing, which an OSV
  database or GitHub API outage can stop, rather than on what they found.
  A **zizmor** finding gates through the code-scanning ruleset, beside CodeQL
  (section below, [§ 2452](../architecture/decisions.md)). **osv-scanner stays
  advisory**: its SARIF results carry no line region, so GitHub files every one
  at line 1 of the lockfile, and merge protection counts only an alert whose
  lines are all in the PR diff. Required, it would almost never block on a real
  finding but would block every PR whenever its upload went missing. The
  dependency gate is instead `ci.yml`'s `dependency-advisories` job, which
  diffs the PR against its base (section below,
  [§ 2412](../architecture/decisions.md), [§ 2452](../architecture/decisions.md),
  [§ 2457](../architecture/decisions.md)).
- `store-screenshots.yml` -- it captures the store-listing screens on an
  emulator and the iOS and watchOS simulators against a seeded local stack,
  composes the captioned panels, and records and cuts the App Preview and
  promo video (decisions § 2667, § 2668); all of it is media for the owner to
  judge rather than a verdict. Its
  `pull_request` trigger is filtered to the pipeline's own files. A fold would
  put a second emulator and a Supabase stack on every PR and gate merges on
  MapTiler serving tiles, and the capture suite already compiles under the
  required `dart analyze` (issue #1375).

The register carries each reason in full; the list above is the operator's
index into it. Apart from the CodeQL and zizmor findings the ruleset blocks on,
all of them go red on a finding and the PR merges anyway, so a red
row from any of them is read rather than waited for. The root `CLAUDE.md` says
the same about `pr-title-lint.yml`'s `lint title` in the words a contributor
meets it in, and rule 8 pins that sentence too.

There is a third option for `lint title` and it is deliberately not taken:
adding it to the required-status-check set is a repo setting, and it is cheap
(the job is ~20 s and depends on nothing). It stays out because the required set
being **exactly one context** is a property worth more than this check --
`ci.yml` is the one place a job's red is guaranteed to block, and every other
guard in this repo has been folded into it rather than added beside it
([§ 1149](../architecture/decisions.md), [§ 1264](../architecture/decisions.md)).
A second context would make "what blocks a merge" a question with two answers,
one of them invisible to every guard in the tree. A bad PR title is caught by a
red row and fixed with a retitle; that is the trade
([§ 1585](../architecture/decisions.md)).


### `look-check`: a PR that changes a page's look shows it

`look-check.yml` puts a row named `before and after screenshots` on every PR.
It is red when the PR changes how a web or phone page looks and the
description's `## Screenshots` section holds neither a before and an after
image nor a line starting `No screenshots because:`
([§ 3208](../architecture/decisions.md), issue #1686). The message names the
files and the text to add. Saving the description runs it again.

**What counts.** `.github/scripts/look_check.mjs` reduces each changed
`.svelte` and `.css` file under `apps/web/src`, and each Dart file under
`apps/mobile_android/lib` and `packages/ui_kit/lib`, to what it draws: elements,
classes, styles, icons, widgets, sizes and colours. It compares that before and
after the PR. Script, handlers, comments, formatting, wording, translations,
tests and generated files are not in it. Over the 45 PRs merged from 2026-12-11
to 2026-12-23 it would have asked 23 of the 34 written by people, and none of
the 11 from Dependabot.

**What it cannot see.** A look changed from a `.ts` file (chart or map
colours), an image asset, a condition that shows or hides something already
there, a widget whose name does not end like one (the list is in the script),
the watch apps, and whether the images show the right page.

**Drafts and Dependabot** are skipped. A run that says it did not finish is
GitHub failing to answer, not a missing screenshot: re-run it.

**It is advisory unless the owner makes it required.** Only the owner changes
required checks. The setting is Settings > Branches > the `main` rule > Edit >
"Require status checks to pass before merging": search for
`before and after screenshots`, select it with GitHub Actions as the source,
and save. A skipped run counts as a pass there, so drafts and Dependabot are not
blocked. The cost is a second required context, which the paragraph above on
`lint title` argues against; this section and the opening of § Merge gates
would then need to say two.

### `dependency-advisories`: a PR fails only on vulnerable packages it introduces

The `dependency-advisories` job in `ci.yml` is in `CI gate`'s `needs:`, so it
blocks a merge like any other job there
([§ 2457](../architecture/decisions.md), issue #1366). It runs
`scripts/check_dependency_advisories.mjs` with the same sha256-pinned
osv-scanner as `supply-chain-scan.yml` and `--offline-vulnerabilities`.

**What it blocks on.** On a pull request it scans the merge commit and its
first parent (the base branch tip) against one OSV database download, and fails
on an advisory present at the head and absent at the base, at **CVSS 7.0 or
higher**. The match is on ecosystem, package and advisory id, not the
version, so an advisory already on `main` never blocks an unrelated PR, and
bumping an advised package to a release the same advisory still covers does not
block either. A package with no advisory at the base that carries one at the
head is introduced, at any version. The score is the highest CVSS
base score available: v3 vectors are scored by the script, v4 is taken from
osv-scanner's own computed score, and a GitHub `HIGH` or `CRITICAL` label is
the fallback. An advisory with no score at all is listed in the job summary
and does not fail. A PR that changes no lockfile, manifest, `osv-scanner.toml`
or the gate's own files is not scanned, and passes.

**Push to `main`.** Report only: the summary lists every advisory at HEAD and
nothing fails on a finding. It does fail if osv-scanner read a file the
script's `DEPENDENCY_INPUT` pattern does not cover, because a PR changing only
that file would skip the scan; add the basename there. `ci.yml` has no
schedule; the weekly scan is `supply-chain-scan.yml`, still advisory.

**Outage: re-run, never wait.** An osv-scanner failure (exit outside 0, 1 or
128, usually an OSV database download) is retried once, then the job goes red
with an `::error::` saying the scan did not complete and to **re-run the job**.
A failed binary download says the same. That red is not a finding, and a
re-run is the fix. A sha256 mismatch on the binary says not to re-run past it.
There is no merge-box bypass: `CI gate` is a required check under branch
protection, enforced for admins, and the ruleset bypass in condition (c) of the
next section covers only the Code scanning gate. For a hotfix during an outage:

1. A PR that changes no lockfile or manifest is not scanned, so it merges
   normally. Most hotfixes are this case.
2. A PR with a dependency change: re-run the job. If the outage persists, split
   the dependency change into its own PR so the code fix merges alone.
3. Last resort: the owner removes `CI gate` from branch protection, merges,
   restores it immediately, and records on the PR who did it, why, the failing
   run, and the time protection was restored.

**Ignoring an advisory.** When no fixed release exists, add an
`[[IgnoredVulns]]` entry to the `osv-scanner.toml` beside the lockfile, with
the advisory `id` (never a package), a `reason` that states the drop
condition, and an `ignoreUntil` review date ([§ 2422](../architecture/decisions.md)).
The entry is part of the PR's diff, and the job summary lists it as a waiver
the PR adds. An entry missing any of the three fails the PR that edits the
file. Once `ignoreUntil` passes, osv-scanner reports the advisory again. A PR
that changes a lockfile the expired entry covers then fails until someone
re-reads the advisory and either fixes the dependency or renews the date with a
reason. Every other PR gets a warning. Entries within 30 days of expiry warn.
A PR that adds an entry, or changes an entry's `ignoreUntil`, fails if that
date is more than 180 days after the run date: renew the waiver closer to its
expiry, with a reason, rather than dating it far out. Entries the PR leaves
unchanged or removes are not held to the cap.

**Pre-merge checklist (#1359).** Making this job required changes the merge
gate (SOC 2 CC8.1). **#1359 does not merge until the owner's sign-off on this
gate is recorded on #1097**, through its own agent memo. The job is built and
wired now. The sign-off is the condition on merging it, not on writing it.

### CodeQL and zizmor are the exception, and it is a repo setting

`security.yml`'s four CodeQL analyses and two Trivy jobs, and
`supply-chain-scan.yml`'s zizmor job, are **not** in the gate. A **finding**
from CodeQL (since 2026-10-14, [§ 1908](../architecture/decisions.md)) or from
zizmor (since 2026-11-10, [§ 2452](../architecture/decisions.md)) blocks the
merge anyway, through the repository ruleset **Code scanning gate** on the
default branch (id `25104920`). It requires code scanning results from both the
`CodeQL` and the `zizmor` tool, each at `alerts_threshold: errors` and
`security_alerts_threshold: high_or_higher`, and refuses the merge when the PR
introduces a security alert of **high or higher** or any alert at **error**
level on lines the PR changed; lower-severity warnings and notes do not block.
zizmor sets no `security-severity` and maps its High findings to `error`, so for
zizmor only High findings block. osv-scanner is deliberately not in the ruleset
(see its bullet above). Repository admins can bypass the ruleset -- the
alternative, flipping it to *evaluate*, keeps the record without the lock.

**Conditions the zizmor gate was approved under** ([§ 2452](../architecture/decisions.md)):

- (a) A throwaway draft PR with a zizmor High finding in its diff shows the
  merge as blocked; the PR is then closed and its branch deleted.
- (b) The next real PR's merge box lists the zizmor results as satisfied.
  A required tool whose analysis has not uploaded counts as in progress and
  the merge waits with no timeout; fork PRs hit this, since their upload is
  skipped.
- (c) **If the zizmor (or CodeQL) analysis is missing, re-run the workflow.
  Bypass only for a hotfix, and record every bypass on the PR** (who, why, and
  the run that failed to upload).
- (d) **Monthly, review the ruleset's version history
  (`gh api repos/jaredhoward-dev/threkir/rulesets/25104920/history`) and its rule
  insights for bypasses (`.../rulesets/rule-suites`)**, against the bypass
  records on the PRs. The owner is the only admin, so this review is the
  compensating control for the segregation-of-duties gap.
- (e) A diff-aware dependency gate (new advisories in the head only, CVSS
  >= 7.0) is a separate follow-up with its own sign-off. It is now the
  `dependency-advisories` job (section above).

The required status-check set is still
exactly `CI gate`. Before that ruleset, a CodeQL alert did not block a merge,
and the reason why is kept below because it is why the gate is a ruleset and
not a status check. The
call trick above does not fix it, for a reason measured rather than assumed:
`github/codeql-action/analyze` at the pinned SHA declares 18 inputs and not one
of them is a severity threshold (re-read against the action's own `action.yml`
2026-09-06). An alert never turns the job red, so calling `security.yml` from
`ci.yml` would gate on the analysis **completing**, not on what it found -- and
it would re-key every analysis in the Security tab, because the action derives
its analysis key from the *run's* workflow path.

What actually gates a CodeQL or zizmor finding is a repo setting, and only a
repo setting -- the ruleset above. In **Settings -> Rules -> Rulesets** it is
the **code scanning results** requirement with the `CodeQL` and `zizmor` tools
at the thresholds stated there. Leave the required *status check* set at exactly
`CI gate`; do **not** add the four `analyze` job names to it as a substitute,
because that gates on the scan running rather than on what it found. Adding
them is still worth doing if the worry is a scanner that silently stops
working -- a broken extractor or a bad `queries:` value fails those jobs, and
nothing else in CI would notice -- but it is a different guarantee, not a
weaker version of the same one.

Re-derived against the action's own `action.yml` at the pinned SHA on
2026-09-06 rather than inherited from the paragraph above: 18 inputs
(`check_name`, `output`, `upload`, `cleanup-level`, `ram`, `add-snippets`,
`skip-queries`, `threads`, `checkout_path`, `ref`, `sha`, `category`,
`upload-database`, `post-processed-sarif-path`, `wait-for-processing`, `token`,
`matrix`, `expect-error`), and not one is a severity or alert threshold. The
conclusion stands.

**Part of the "scanner silently stops working" worry is now inside the gate,
and it is the part that has actually happened.** Twice a compiled leg reported
clean over source it had never read -- `apps/graph_cycle`
([§ 1304](../architecture/decisions.md)) and 11 Kotlin files under
`apps/mobile_android/android` ([§ 1352](../architecture/decisions.md)) -- because
CodeQL scopes a compiled language to whatever the build steps compile, and a
database holding one tree looks exactly like one holding two. Neither would have
been caught by requiring the `analyze` jobs to pass, because in both cases they
DID pass. `scripts/check_codeql_coverage.mjs` runs in `workflow-lint`, which is
in the gate, and fails the PR when a build step stops covering a tree the repo
holds. What is still outside the gate is a leg that fails outright or a bad
`queries:` value -- loud states, unlike the silent one.

Folding `security.yml` into `ci.yml` the way `terraform.yml` and the secret
scan were folded would buy the rest of that second guarantee without a repo setting,
and it has been re-derived and declined three times now, so the cost is recorded
here to stop a fourth: the fold re-keys all four analyses (the action derives
its key from the run's workflow path), and `security.yml`'s own `push` and
`pull_request` triggers would have to be removed at the same time or every merge
runs the analyses twice and two uploads to one SARIF category make the alert set
flip-flop -- the exact failure `security.yml`'s header records being merged to
escape. It is a real option, not a foreclosed one; it is just not free, and it
is not the option that gates a FINDING.

Two things to do at the same time as the setting, because nothing in the repo
can observe it:

- The required set stops being exactly one context. The root `CLAUDE.md`
  ("must pass the single required **CI gate** status check") and this section
  both say it is, and both become wrong the moment the rule is enabled.
- Trivy stays advisory on purpose and is not part of this. Both container jobs
  run at `exit-code: '0'` and report to the Security tab; that is a deliberate
  call recorded in `security.yml`, not an oversight to sweep up here.

Nothing in this repository can read, set, or verify any of the above -- branch
protection is not readable by the workflow token -- so this section is the only
record that the state was ever intended.

**A PR's `security.yml` run is never cancelled once it has started**, so the
ruleset's wait for CodeQL results on a fresh push can include finishing the
analysis already in flight for the previous one (the Kotlin leg is the longest,
~12 minutes). That is deliberate: a CodeQL job killed mid-analysis uploads a
"failed run" SARIF ("unsuccessful execution, exit code: 0"), and the PRs that
cancelled them most were what put "CodeQL is reporting errors" on the Security
tab. A newer push still replaces a run that is only *pending*, which starts no
job and uploads nothing, so a burst of pushes costs one extra analysis, not
one per push. The three Trivy jobs install Trivy through
`.github/actions/setup-trivy` (pinned, checksummed, retried, cached) rather than
trivy-action's own unretried fetch, and upload SARIF only when the scan wrote
one ([§ 2273](../architecture/decisions.md)).

### A merged PR's branch is deleted on merge

**Automatically delete head branches** (`delete_branch_on_merge`) is on as of
2026-09-16. It had been off, and 211 remote branches of merged PRs had piled up
by then. They were deleted the same day, each one pushed with
`--force-with-lease` on the head the PR merged, so nothing pushed after a merge
could go with it.

Two things follow for stacked PRs. Merging a parent **retargets** its open
children onto the parent's base rather than closing them ([GitHub,
2020-05-19](https://github.blog/changelog/2020-05-19-pull-request-retargeting/)).
That retarget is an `edited` event, and no `ci.yml` job runs on `edited`, so a
child whose parent just merged has to be pushed to before it gets a gate run.
The child is also still carrying the parent's commits, not the squash `main`
now holds, so merge `origin/main` into it as the root `CLAUDE.md` describes.

The setting leaves two kinds of branch alone: the branch of a PR that was
closed without merging, and a branch that never had a PR. On 2026-09-16 there
were 16 and 20 of those. They were left for whoever owns them. Like branch
protection, the setting is invisible from inside the tree, so this paragraph is
the only record of it.

### The edge runtime's first-request SIGBUS is fixed by a pinned image

[Issue #916](https://github.com/jaredhoward-dev/threkir/issues/916): the local
Supabase stack's edge runtime exited **135 (SIGBUS)** while serving the first
request it got, which is the `start-supabase` action's own readiness probe, so
a job failed before a test ran and reported
`edge runtime (clip-public-track) never became ready`. Seven occurrences
between 2026-09-08 and 2026-09-22, on Playwright shards and on
`Kotlin row codegen drift`. The cause was upstream: the runtime's copy of
Deno's cache layer deleted a cache database another connection still had
mapped ([decisions § 1663](../architecture/decisions.md)). edge-runtime
**v1.77.1** fixed it
([supabase/edge-runtime#746](https://github.com/supabase/edge-runtime/issues/746)),
and `start_stack.sh` pins the runtime to that image through the CLI's own
override file while the CLI itself stays on `2.84.2`
([decisions § 1795](../architecture/decisions.md)).

**Operator action if it recurs:** check the forensics' `image=` line. On
`edge-runtime:v1.77.1` or later it is a new bug, not this one: reopen #916 with
the dump rather than re-running until it passes. On an older image the pin did
not land, which `start_stack.sh` is meant to refuse, so treat that as a bug in
the action.

## Release vs deploy

Two orthogonal axes. **Release** is "we cut a tagged version of the product"; **deploy** is "those bytes are now serving traffic". They overlap in different ways per service. Every `release-*.yml` deploy is **triggered by publishing a GitHub Release** for the tag below (a bare tag push no longer deploys — the published Release is the gate; see [releasing.md](releasing.md)):

| Service | Release tag | Deploy means |
|---|---|---|
| Web | `web@*` | CI builds → `aws s3 sync` to the prod bucket → `aws cloudfront create-invalidation` → `aws lambda update-function-code` for the coach handler. Live within ~60 s of CI success. |
| Backend (migrations + EF) | `backend@*` | Migrations applied + EFs uploaded to the linked Supabase project |
| Job worker | `worker@*` | `release-worker.yml` → `flyctl deploy --remote-only` against the `job_worker` Fly app |
| OSRM | `osrm@*` | `release-osrm.yml` → `flyctl deploy` against the `osrm` Fly app (image only — the graph rides along on the Volume); separate from the worker because it has different rebuild/restart cadences |
| graph_cycle | `graph-cycle@*` | `release-graph-cycle.yml` → `flyctl deploy` against the `graph-cycle` Fly app (the OSM PBF persists on the `graph_cycle_data` Volume; redeploy reparses it on boot) |
| GraphHopper | none | No release workflow yet — still a hand-rolled `flyctl deploy` against the `graphhopper` Fly app from a maintainer's laptop |
| Mobile Android | `mobile_android@*` | `.aab` uploaded to Play Internal track; manual promotion to Beta/Production from the Console |
| Mobile iOS | `mobile_ios@*` | `.ipa` uploaded to TestFlight; manual promotion to App Store from App Store Connect |
| Wear OS | `watch_wear@*` | `.aab` uploaded to Play Internal track for the separate Wear listing |

Tag → workflow → deploy is the canonical path for every Fly service, GraphHopper included — `release-graphhopper.yml` fires on a published `graphhopper@*` release, so no service is left on a hand-rolled `flyctl deploy` from a maintainer's laptop. See [`apps/job_worker/deployment.md`](../../apps/job_worker/deployment.md) § CI wiring.

### Edge Function CORS ships with a backend release, not a web one

The browser-called Edge Functions answer the CORS preflight in their own code (`_shared/cors.ts`, decisions § 2148), so a fix to it — or a new browser-called function — reaches threkir.com only when the functions are redeployed: publish a `backend@<version>` GitHub Release, which runs `release-backend.yml` and redeploys every function (it applies pending migrations too, so check what else is on `main`). A one-off `supabase functions deploy <name> --project-ref <ref>` from `apps/backend/` is the narrower path. Verify with a token-less preflight, which must answer 204 with `access-control-allow-origin: https://threkir.com`:

`curl -s -i -X OPTIONS -H "Origin: https://threkir.com" -H "Access-Control-Request-Method: POST" -H "Access-Control-Request-Headers: authorization,content-type" https://<ref>.supabase.co/functions/v1/delete-account`

The allowed origins are `PRODUCTION_ORIGINS` in the helper, not a secret; a new site host (a custom domain, a separate preview project) is a code change there.

### One-off: the SPA-shell cutover from `index.html` to `200.html`

adapter-static's `fallback` moves from `build/index.html` to `build/200.html`
so the prerendered landing page can occupy `build/index.html`. CloudFront's
403 -> shell `custom_error_response` is what serves every deep link (each
dynamic client route is a missing S3 key, so S3 answers 403 and the
distribution substitutes the shell at 200), so the mapping has to follow the
shell to its new name or every deep link serves the landing page instead of
the app.

**Neither single-step order is safe.** Apply the Terraform first and
`/200.html` is a key the bucket does not hold, so a deep link 403s into a
second 403. Deploy the tag first and `/index.html` is the landing page, so a
deep link serves marketing at 200. Both windows last until the other half
lands.

**Three steps, in this order, close both windows** (derived from the workflow
and the Terraform, never executed against AWS -- no lane holds credentials):

1. `aws s3 cp s3://<bucket>/index.html s3://<bucket>/200.html` -- pre-seed the
   CURRENT shell under its new name. The default `--copy-props default` copies
   `content-type` and `cache-control` from the source object, so the copy is
   byte- and header-identical to what a deploy would have written.
2. `terraform apply` the `custom_error_response` change in
   [`infra/envs/<env>`](../../infra/README.md). `/200.html` now resolves to the
   shell deep links were already being served, so nothing about them changes.
3. Publish the `web@*` release. `index.html` becomes the landing page and
   `200.html` the new shell, both in the same `aws s3 sync` pass, and the
   workflow's closing `create-invalidation --paths "/*"` clears any cached
   error-response body rather than waiting out a TTL.

Between 1 and 3 the pre-seeded object cannot be swept: the deploy's first
`aws s3 sync` runs `--delete` but excludes `*.html`, and the CLI's own
reference states that "files excluded by filters are excluded from deletion".
The same two filter rules are why the sync needs no edit for the new file --
pass 2's `--exclude "*" --include "*.html"` matches `200.html` on
last-match-wins, so it uploads with the 60 s HTML cache like any other page.

**The code half is landed; the three steps are all that is left.** When this
section was written the repo was mid-move and the paragraph here warned that
the five share Lambdas still embedded `build/index.html` at bundle time, so
step 3 would bake the landing page into every share handler whatever the
ordering. That is no longer the state. Verified in the tree: `vite.config.ts`
emits `fallback: "200.html"`, all five `apps/web/lambda/share-*/build.mjs`
resolve `build/200.html`, `spa_shell_head_signals.test.ts` reads that artifact,
and the `custom_error_response` in `infra/modules/web-stack/main.tf` names
`/200.html`. `apps/web/src/lib/seo/spa_shell_filename.test.ts` derives the
expected name from the adapter config and fails the PR if any of those rails
drifts back, so the code cannot regress under the operator ([decisions
§ 1272](../architecture/decisions.md)).

**Which environment is this?** The steps are per-distribution and `prod` and
`preview` are cut over independently. To find out whether an environment has
already been through them, read the live mapping rather than assuming:

```
aws cloudfront get-distribution-config --id <DIST_ID> --query 'DistributionConfig.CustomErrorResponses.Items[?ErrorCode==`403`].ResponsePagePath' --output text
```

`/index.html` means the cutover has not happened on that distribution and the
next `web@*` release will break every deep link on it; `/200.html` means steps
1 and 2 are done. `aws s3 ls s3://<bucket>/200.html` answers step 1 on its own.

**The claim that was derived is now measured, on `prod`, 2026-09-10.** It used
to read that none of this had been executed against AWS, because no lane holds
credentials. The step carrying the most weight was that the pre-seeded
`200.html` survives the release's `aws s3 sync --delete`, resting on excluded
keys not being deletion candidates. It does. `prod` was walked through all three
steps in order and `web@1.5.0` published on top: the pre-seed survived the
release, and pass 2 then overwrote it with the new build's shell in the same
run. Deep links were checked after the deploy and came back byte-identical to
`200.html` rather than serving the landing page, which is the failure this
ordering exists to prevent.

Two facts worth carrying forward. `index.html` and `200.html` genuinely diverge
after the cutover -- the landing page measured 15098 bytes against the shell's
5927 -- so the rollback note below is load-bearing rather than theoretical. And
`preview` has not been cut over, because it does not exist: the account holds
one distribution, and `preview.threkir.com` resolves to nothing. The per-
environment framing above still stands for whenever that environment is built.

Rollback is the mirror image: revert the Terraform first (the bucket still
holds an `index.html`, though after a post-cutover deploy it is the landing
page, so re-seed it from `200.html` before reverting), then redeploy the
previous tag.

---

## Pre-flight checklist before going live

Before flipping any service from "Plan" to live in the table at the top:

1. The per-service `deployment.md` is up to date — provider, region, instance size, command to deploy.
2. Secrets are loaded (provider-native + GitHub Actions where the workflow needs them).
3. DNS records resolve from a few networks.
4. An uptime probe is configured.
5. A rollback path is verified — actually run it once against a staging deploy.
6. Update the row at the top of this file from "Plan" to "Live (region)".
7. Tick the corresponding box in [roadmap.md](../product/roadmap.md).
8. If this enables a feature, flip the cell in [parity.md](../product/parity.md).

### Production switches are committed config, not SQL Editor steps

Every switch below that used to be a statement in the production SQL Editor is now an entry in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) ([decisions § 2430](../architecture/decisions.md), issue #1350): a `private.feature_flags` row under `feature_flags`, an Edge Function toggle under `function_env`, a web build flag under `web_env`, a cron function's Vault URL entry under `cron_urls`, and a one-off operator call as a file in `apps/backend/ops/tasks/`. Edit it in a PR with the sign-off link in the entry's `signoff`; the PR's CI checks the name, the sign-off and the pairing, and the next `backend@*` release (or a Release Backend `workflow_dispatch` from `main`, `dry_run` first) applies it in "Sync production state" and reports each entry in the step summary. Web flags take effect with the next `web@*` release. An entry absent from the file is left untouched, so declaring nothing changes nothing. Read-only lookups (`postgres_log`, `cron.job`, `signup_sources_daily`) stay SQL Editor queries.

**Emergency fallback only:** if no release can run, the same functions work by hand as the service role (`select private.apply_feature_flag('<name>', false);`, `select private.arm_cron_url('<fn>', '<url>');`). Commit the matching `prod_config.json` change straight after, or the next release puts the committed value back.

### Recurring events — move keyed rows onto wall-clock instants (owner-approved)

Migration `20270808000011` (decisions § 1918) changes a timezoned series' occurrences to the organiser's wall-clock and accepts both the old UTC-clock instants and the new ones until the window is closed, so it is safe to push on its own and must be pushed **before** the web release that carries the matching clients. The rows keyed by the old instants do not move on push: the owner runs `apps/backend/scripts/ops/measure_recurrence_wallclock_impact.sql`, approves, and an operator then follows [recurrence_wallclock_remap.md](recurrence_wallclock_remap.md) (dry run, batched remap, web + mobile release, sweeps, close).

### Audience sharing — after the CISO / Security Analyst review

The followers level and named-person run / route shares ([sharing.md](../features/sharing.md), decisions § 1874) ship closed: no migration writes the `audience_sharing` row of `private.feature_flags`, so prod answers exactly as before. Open it only after the CISO / Security Analyst has reviewed the audience oracles, the `shared_runs` / `shared_routes` projections, and the `clip-public-track` branch — then add `"audience_sharing": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; every read path falls back at once, and existing grants stay inert until it reopens. **Declared enabled 2026-12-16 (PR #1635) by owner decision, with that review not recorded.**

### Challenge invite links — after the CISO / Security Analyst review

Challenge invite links ([challenges.md § Invite links](../features/challenges.md#invite-links-and-the-public-share-page-2026-11-03-decisions--2261), decisions § 2261) ship closed: no migration writes the `challenge_invite_links` row of `private.feature_flags`, so the invite card and the join-by-link page stay dark and a non-public challenge stays joinable only as before. Open it only after the CISO / Security Analyst has reviewed migration `20271103000001` (the private token table, the anon-callable `challenge_invite_preview` projection, the `join_challenge_by_token` rate limit) and both clients' join surfaces — then add `"challenge_invite_links": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; every token stops resolving at once and no participant is removed. The public `/share/challenge` page is not behind it.

### Streamer overlay and live heart rate — after the CISO / Security Analyst review

The streamer overlay ([flows.md § Streamer overlay](../features/flows.md#streamer-overlay), decisions § 2265) ships closed: no migration writes the `live_overlay` row of `private.feature_flags`, so the Settings card, the phone's "Streamer overlay" entry and `/live/overlay` stay dark, and every live ping is stored and relayed **without** its `bpm`. Open it only after the CISO / Security Analyst has reviewed broadcasting live location and heart rate to an audience: migration `20271104000001` (the private `live_overlay_tokens` table, the anon-callable `live_overlay_feed` and its server-side delay, the `live_run_pings_strip_bpm_before_insert` trigger, the service-role-only `live_heart_rate_shared`), the Go hub's bpm strip (`apps/job_worker/internal/livehub/server.go`), and heart rate on `/live/[id]` and the phone's spectator screen. Then add `"live_overlay": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`: every overlay token stops resolving at once and new pings lose their `bpm` again. The hub caches the consent answer per room for `CacheRefreshTTL`, so a hub room already open keeps its answer until the next refresh.

### Share-link attribution — after the CISO / Security Analyst review

Share-link visit counters, sign-up attribution and Your shares ([decisions § 2268](../architecture/decisions.md), migration `20271104000004`) ship closed: no migration writes the `share_attribution` row of `private.feature_flags`, so no link carries a ref, no visit is counted, no sign-up records `signup_share`, and Your shares is hidden on both clients. In order:

1. CISO / Security Analyst: confirm the aggregate counter (`private.share_link_daily`, written by the anon-callable `record_share_visit` from the share page; no cookie, IP, user agent, user id or browser storage) needs no cookie consent, and review the bounded write path (public entities only, capped daily counters, 90-day purge).
2. CISO / Security Analyst: decide whether sign-up attribution (`signup_share` in the GoTrue metadata, counted by the `auth.users` trigger) is a new purpose, and if so update [dpia.md](../compliance/dpia.md) and have counsel add its row to the privacy policy's § 3 purpose table. [sub-processors.md](../compliance/sub-processors.md) does not change: no vendor is involved.
3. Then add `"share_attribution": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; counting and attribution stop at once, and the existing buckets age out under `purge-share-link-daily`.

### First-touch sign-up source — after the CISO / Security Analyst review

Recording which platform each new account came from ([decisions § 2350](../architecture/decisions.md), migration `20271110000001`) ships closed: no migration writes the `signup_source` row of `private.feature_flags`, so no sign-up sends `signup_source` metadata and the `auth.users` trigger records nothing. The browser still keeps the tab's first touch in sessionStorage (`threkir.signup_source`), which never leaves it while the gate is closed. In order:

1. CISO / Security Analyst: confirm the sessionStorage entry needs no cookie consent (first-party, per tab, sent only with a sign-up the person submits; listed on `/cookie-notice` § 2), and that legitimate interest fits the purpose row the privacy policy's § 3 now carries; update [dpia.md](../compliance/dpia.md) if it is a new purpose. Counsel reviews the added privacy-policy text (§ 2 "How you found us", § 3 row, § 7 retention). [sub-processors.md](../compliance/sub-processors.md) does not change: no vendor is involved.
2. Then add `"signup_source": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; recording stops at once and recorded rows stay with their accounts.
3. Reading the counts: `select day, source, signups from private.signup_sources_daily where day >= current_date - 30 order by day desc, signups desc;` in the SQL Editor (a read-only lookup). Accounts from before step 2 count as `unknown`.

### Display name from the sign-in provider — after the CISO + counsel review

Filling an empty `display_name` from the name Google or Apple supplied ([decisions § 2365](../architecture/decisions.md), migration `20271111000002`, issue #1300 BUG-013) ships closed: no migration writes the `display_name_from_provider` row of `private.feature_flags`, so new profiles stay unnamed until the person types a name, as before. Mobile already writes an Apple sign-in's name to the user metadata as `full_name`; nothing reads it while the gate is closed. In order:

1. CISO + counsel: confirm that showing club members, attendees and public-profile viewers the provider name by default is acceptable, and that the backfill (step 3) may name accounts that never typed one. Update the privacy policy's § 2 "Account" line, which today calls the display name optional and typed by the person, to say a Google / Apple sign-in supplies it and it can be changed or cleared in Settings → Account. No sub-processor changes.
2. Then add `"display_name_from_provider": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; names already filled stay.
3. Once, as an ops task: commit `apps/backend/ops/tasks/<timestamp>_backfill_display_names.sql` holding `select private.set_ops_task_result(jsonb_build_object('updated', private.backfill_display_names_from_provider()));` ([tasks/README.md](../../apps/backend/ops/tasks/README.md)). The next release runs it once and records how many existing profiles it named. Skip it if step 1 limited the change to new sign-ups.

### Public plan share ("Train with me") — after the CISO / Security Analyst review

The logged-out `/share/plan/[id]` page ([training.md § Train with me](../features/training.md#train-with-me--public-plan-share-page), decisions § 2262, migration `20271103000002`) ships closed: no migration writes the `public_plan_share` row of `private.feature_flags` (`seed.sql` opens it for local and CI only), so `public_plan_share(p_id)` answers null and "Copy share link" stays hidden. From training.md's checklist:

1. CISO / Security Analyst review of the redacted projection (what an anonymous reader sees, and that the author credit honours private profiles and blocks), recorded with the sign-off date.
2. `terraform apply` for the `/share/plan/*` CloudFront behaviour and the `plan` upstream alarm, then a `web@*` deploy so the `share-entity` zip carries the dispatcher branch (see [the share-entity apply](#share-entity-behaviours-and-memory--terraform-apply-before-the-web-release) below).
3. Add `"public_plan_share": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release applies it.

### Flyover video and keyless terrain — operator and security sign-off

The 3D course preview and its video export (decisions § 2251, § 2259) add two third-party map sources and one fail-closed build flag.

1. **Operator:** confirm that the MapTiler plan's terms permit its terrain and imagery in a published, marketing video before setting `PUBLIC_FLYOVER_VIDEO_MAPTILER_ENABLED` (a `release-web.yml` secret, default off; [apps/web/deployment.md](../../apps/web/deployment.md)) and, in the same release, the mobile `FLYOVER_VIDEO_MAPTILER_ENABLED` define. Until both are set, "Export video" is not offered on threkir.com and the phone hides its run **Video** share style (decisions § 2270): the export never falls back to OSM's public tile servers, whose usage policy does not allow frame-by-frame rendering. The on-screen preview uses MapTiler either way.
2. **CISO / Security Analyst:** confirm the classification of AWS Open Data Terrain Tiles (`elevation-tiles-prod.s3.amazonaws.com`) as a browser-side data recipient ([sub-processors.md](../compliance/sub-processors.md)): a public bucket outside our AWS account, so no DPA covers it, and each tile request carries the viewer's IP and the tile that locates the course. The preview and the export reach it only when no MapTiler key is set, which the release build refuses.
3. **CISO / Security Analyst:** review the preview's consent wording, which is the gate in front of every terrain request: its own card ("Load the 3D preview?", "The preview loads map and terrain tiles from MapTiler, our map provider, which receives your IP address", button **Load preview**, `coursePreview.consent*` in every locale) shown when cookie consent has not been accepted and, on the logged-out share pages, on every view regardless, the role the 2D maps' "Load map" placeholder plays. `consent_guards.test.ts` binds any caller of `resolveTerrainSource` to it.

### Share-entity behaviours and memory — `terraform apply` before the web release

PR #1271 changes `infra/modules/web-stack`, and the `web@*` release that carries the new share pages needs it applied first:

- three `ordered_cache_behavior` blocks routing `/share/plan/*`, `/share/challenge/*` and `/og/challenge/*` to the `lambda-share-entity` origin (`main.tf`);
- the `share-entity` Lambda at 512 MB instead of 256, because `/og/challenge/<id>.png` rasterises with `@resvg` (`main.tf`);
- `plan` and `challenge` entries in the share upstream-unreachable alarms (`alarms.tf`);
- `https://elevation-tiles-prod.s3.amazonaws.com` added to the CSP's `img-src` and `connect-src` for the keyless terrain rung (§ 2251).

Run `terraform plan` in `infra/envs/prod` (and `preview`), check that only these change, apply, then cut the `web@*` tag so the `share-entity` zip carries the plan and challenge dispatcher branches. The plan and challenge pages stay dark behind their own flags after the apply.

### Data export on the job worker — `terraform apply` before the web release

The website's exports still ran on the deprecated `export-data` Edge Function, because no release set `PUBLIC_EXPORT_HUB_URL` (decisions § 3017). `release-web.yml` now sets it from `PUBLIC_LIVE_HUB_URL` through `scripts/export_hub_env.mjs`; there is no new secret. The browser only reaches the worker if the site's `connect-src` lists `https://live.threkir.com`, which `infra/modules/web-stack/main.tf` now does.

1. `terraform plan` in `infra/envs/prod` (and `preview`): the only change is the response headers policy. Apply.
2. Cut the `web@*` release. The script reads the live policy first. If step 1 has not happened it warns, leaves the value empty and the site keeps the older export path, so the order cannot break exports.
3. On the live site, Settings → Account → Cloud export answers "Building your export" instead of holding the button.

### Head-to-head read — release review item

The `head_to_head(kind, target, friend?)` RPC (migration `20271104000003`, decisions § 2267) ships **without** a feature flag, because it returns only a subset of what the caller can already read: mutual follows, no block, a public non-hidden friend profile, and public, non-DNF runs on both sides, with every refusal the same empty result and no `personal_records`, track, age or gender read. It goes live with the `db push` and the web and mobile releases that carry it. The CISO / Security Analyst reviews it as a normal release item before those releases: the function's predicates, that its refusals are indistinguishable, and the pgTAP file that pins each rule.

### Route-photo orphan sweep — after the CISO / Security Analyst review

The server-side sweep of route-photo bytes no `route_photos` row references ([retention.md](../compliance/retention.md), decisions § 2305, migration `20271106000020`) ships closed: no migration writes the `route_photo_orphan_sweep` row of `private.feature_flags`, so the delete trigger queues nothing, the nightly `enqueue-route-photo-orphan-sweep` cron queues nothing, and `route_photo_orphan_paths` answers empty even to a job queued by hand. Until it opens, the § 2293 gap stands: bytes a client sweep missed, and a club admin's delete of someone else's photos, stay in the bucket until account deletion. The job deletes user bytes, so a wrong predicate deletes live photos; the review is of `route_photo_orphan_paths` (what counts as referenced: `storage_path`, `thumb_512_path`, the upload behind a mobile placeholder row, and the 24-hour grace on the backstop) and `handler_route_photo_orphan_sweep.go` (Storage API erase, per-run bound, counts-only logging). Before opening, a read-only dry look at what the first night would erase: `select count(*) from storage.objects o where o.bucket_id = 'route-photos' and greatest(o.created_at, o.updated_at) < now() - interval '24 hours' and not exists (select 1 from route_photos rp where rp.storage_path = o.name or rp.thumb_512_path = o.name or (rp.storage_path = '' and o.name like rp.owner_id::text || '/' || rp.id::text || '.%'));`. Then add `"route_photo_orphan_sweep": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; a job already queued then finds an empty worklist and erases nothing. The worker must be on a build that routes `route_photo_orphan_sweep` before the flag opens, or the jobs fail as an unknown kind and retry out.

### Club-logo orphan sweep — read the worklist before arming

The nightly sweep of deleted clubs' logos ([clubs.md § Club logo](../features/clubs.md#club-logo), decisions § 2979, migration `20280213110000`) ships closed: the migration seeds `club_logo_orphan_sweep` in `private.feature_flags` as off, so the `enqueue-club-logo-orphan-sweep` cron (04:51 UTC) queues nothing and `club_logo_orphan_paths` returns nothing. The objects are public club images, not personal data, so no privacy review gates it; the risk is a predicate bug deleting a live club's logo. Before arming, read what the first run would erase from the step summary (or `private.ops_task_runs`) of the backend release that ran the ops task [`20280213110100_preview_club_logo_orphan_sweep.sql`](../../apps/backend/ops/tasks/20280213110100_preview_club_logo_orphan_sweep.sql): it writes nothing and records `would_erase`, the number of deleted `clubs` they belong to, and the first 20 names, each of which should be `clubs/<uuid>/logo.{jpg,png,webp}` for a club you know is deleted. Never read it by hand in the prod SQL Editor (decisions § 2430). Then set `"club_logo_orphan_sweep": { "enabled": true, "signoff": "<link>" }` in `apps/backend/ops/prod_config.json` in a PR; the next backend release applies it.

### Stray run file sweep — read the counts before arming

The nightly pass over `runs` and `run-photos` files that nothing in the database names ([retention.md](../compliance/retention.md), decisions § 3408, migration `20280628120000`) ships closed: `run_file_stray_sweep` is seeded off, and until it is on `sweep-stray-run-files` (05:13 UTC) only counts. These are runners' GPS traces and photos, so a wrong predicate would erase one a runner still has; what to review is `private.stray_run_files` (every reason a file is left) and `private.run_file_erasure_objects` (asked again right before each batch). Before arming, read the counts from the step summary (or `private.ops_task_runs`) of the backend release that ran [`20280628120100_preview_stray_run_files.sql`](../../apps/backend/ops/tasks/20280628120100_preview_stray_run_files.sql), and compare them with a later night's row in `private.stray_run_file_passes`: `runs`, `photos` and `files` are what would go, `left_no_account` and `left_unrecognised` are never touched. A `runs` count close to the number of live runs means the predicate is wrong. Never read it by hand in the prod SQL Editor (decisions § 2430). Then set `"run_file_stray_sweep": { "enabled": true, "signoff": "<link>" }` in `apps/backend/ops/prod_config.json` in a PR; the next backend release applies it. Files still there a day after they were listed raise the overdue alert that Recently deleted has. Switching it off stops new listings; what is already listed is still erased.

### Coach run map — after the CISO / Security Analyst review

A linked coach's clipped view of the athlete's run map ([coach_roster.md § Coach run map](../features/coach_roster.md#coach-run-map-decisions--1968), decisions § 1968) ships closed: no migration writes the `coach_run_map` row of `private.feature_flags`, so a coach keeps run rows and stats only, as before. Open it only after the CISO / Security Analyst has reviewed the `coached_runs` view and the coach branch of `clip-public-track` — then add `"coach_run_map": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. Closing it again is the same edit with `"enabled": false`; both clients stop drawing the map and the view empties at once.

### Group conversations — after the DPIA, the privacy notice and the owner's sign-off

Group conversations (issue #1365, migrations `20271216000001`–`…10`, [group_messages.md](../features/group_messages.md)) ship closed: no migration writes the `group_messages` row of `private.feature_flags` (`seed.sql` opens it for local and CI), so `create_group_conversation`, `invite_to_group`, `accept_group_invite`, the group roles, rename and remove answer 0A000, a group send is refused, and a group message is readable only by its sender. Open it only after security memo condition C12 is met (**docs done 2026-11-10, owner sign-off pending at flag-open**): a DPIA section for group messaging in [dpia.md](../compliance/dpia.md), a `/privacy` update (groups, and that an export carries only the subject's own group messages), the group rows in [retention.md](../compliance/retention.md) (done in slice 1), both audit command lists (done in slice 1), and the owner's sign-off recorded on #1097. **A 30-day privacy-change notice comes first (owner decision, 2026-11-11):** the notice that group conversations are coming, with the `/privacy` change it brings, goes out to every user at least 30 days before the flag opens, and the flag opens no earlier than 30 days after the notice's send date, recorded with the sign-off on #1097. Then add `"group_messages": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. Closing it again hides every group message from everyone but its sender; leaving and unsending keep working. **Also before opening (slice 2, [decisions § 2463](../architecture/decisions.md)):** the mobile release carrying the group surfaces (slice 3, [decisions § 2468](../architecture/decisions.md)) must be live in both stores, since an older build has no group thread, opens a group push as a 1:1 with a partner named `group` and a group notice as a 1:1 with its sender; and the job worker running in prod must be the release that selects `notifications.conversation_id` (migration `20271217000001`), or a group message goes out with the 1:1 "direct message" copy and the inbox link. Web needs no extra step: with the flag closed `dm_threads()` and `group_invites()` list no group and `group_messages_enabled()` hides every surface.

### Photos in direct messages — after the CISO / Security Analyst reviews the image path

Photos in direct messages (issue #1216, migration `20271213121604`, [direct_messages.md § Photos](../features/direct_messages.md#photos)) ship closed: no migration writes the `dm_images` row of `private.feature_flags` (`seed.sql` opens it for local and CI), so `create_dm_image_upload` answers 0A000, the INSERT policy refuses an `image_id`, and neither client offers the attach button. Before opening it: (1) the CISO / Security Analyst reviews the path end to end — the client re-encode, the owner-only upload path, the worker's decode-and-re-encode (no metadata survives, 40-megapixel decode guard), the read policy that admits only the re-encoded copy, 10-minute signed URLs, and the row-driven erasure that keeps a report-held photo; (2) the job worker running in prod is the release that handles `dm_image_process` and `dm_image_orphan_sweep` (otherwise photos stay "Preparing" and deleted bytes wait for a worker that never comes); (3) the Privacy Policy names photos in messages and how long they are kept (retention.md). Then add `"dm_images": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. Closing it again is the same edit with `"enabled": false`; photos already sent stay readable and are erased on their normal schedule.

### Share with coach — after the CISO / Security Analyst confirms the AI labelling

An athlete sharing paragraphs of an AI Coach answer into their coach's conversation (issue #1215 Phase 3, migration `20271210001215`, [direct_messages.md](../features/direct_messages.md)) ships closed: no migration writes the `coach_share` row of `private.feature_flags` (`seed.sql` opens it for local and CI), so `share_coach_message` answers 0A000 and neither client offers "Share with coach". Nothing new goes to Anthropic. Open it only after the CISO / Security Analyst confirms that the card's labelling meets EU AI Act Art. 50 (the AI avatar, "AI Coach answer" and the AI tag on both sides and on the inbox preview; the text drawn as typed blocks, never HTML) — then add `"coach_share": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. Closing it is the same edit with `"enabled": false`; cards already sent stay in their conversations.

### Coach assistant — after the CISO + counsel sign-off and the DPIA update

The coach assistant (issue #1215 Phase 4, migrations `20271210001217` and `20271210001219`, [coach_roster.md](../features/coach_roster.md#coach-assistant-issue-1215-phase-4)) sends an athlete's messages with their coach, plan and recent runs to Anthropic under the coach's account. **Release gate first:** migration `20271210001219` makes AI disclosure v7 current, so the backend, web and mobile releases that carry it ask every user to accept the v7 copy (with the coach-assistant bullet) whatever the flags say; counsel / CISO sign-off on that copy gates those releases. Then the feature itself ships with both halves of its flag unset: `PUBLIC_COACH_ASSIST_ENABLED` (web build, under `web_env` in `prod_config.json`, needs `PUBLIC_COACH_ENABLED`) and `COACH_ASSIST_ENABLED` (the coach Lambda's sops `coach_config_keys`, applied by Terraform). Before either is set:

1. CISO + counsel sign off on the processing: the athlete's per-link consent copy (`coachAssist.consent*`), whether that consent must also meet Art. 9(2)(a) for health mentioned in free-text messages, and the v7 AI-disclosure bullet for coaches (`coachPage.consentBulletCoachAssist`).
2. The DPIA section ([dpia.md § Coach assistant](../compliance/dpia.md#coach-assistant-issue-1215-phase-4)) is completed and signed.
3. The [sub-processor changelog](../compliance/sub-processor-changelog.md) entry is published and its 30-day notice has run.

The v7 disclosure copy itself is **not** behind the flag: migration `20271210001219` makes v7 current, so the web and mobile releases that carry it show the new bullet and ask v1-v6 holders to accept v7 in Settings whatever the flag says. The v7 copy sign-off therefore gates those releases, as § "AI features beside the Coach" records for v3-v5.

### Safety-contacts live audience — after the CISO and counsel reviews

A live share that runs on the runner's confirmed safety contacts only, with no public flip ([safety.md § Safety-contacts-only audience](../features/safety.md#safety-contacts-only-audience-2026-10-15-decisions-1964), decisions § 1964 – § 1966), ships closed: no migration writes the `safety_audience` row of `private.feature_flags` (`seed.sql` opens it for local and CI only), so every client keeps the old explicit, public live share. Opening it also turns the automatic live share on by default for a runner who armed an overdue window or the off-route alert (§ 1965), so the reviews cover that default too. Order, from safety.md's checklist:

1. CISO review of the per-contact capability links, the admission predicate, the 48 h window, the fragment transport and the default-on rule.
2. Counsel review of the same, plus the contact-facing copy in all seven locales (the `/live/[id]` notice and closed-link state, and the overdue / off-route email and SMS that now carry a personal link).
3. Then add `"safety_audience": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. The same edit with `"enabled": false` is the rollback; the default reverts for everyone who never touched the switch, and every outstanding link stops admitting on its next poll.

### Drive this course — after counsel signs off on the safety notice

Drive this course ([course_drive.md](../features/course_drive.md), decisions § 2380) is built on web and mobile behind `PUBLIC_COURSE_DRIVE_ENABLED` (a `release-web.yml` secret) and `COURSE_DRIVE_ENABLED` (a mobile dart-define), both default off.

1. **Counsel:** review the driver safety notice (`courseDrive.notice` on web, `courseDriveNoticeBody` in the mobile ARBs, every locale) and the help guide's caution (`drive-a-course`), per decisions § 150. Loop in the CISO / Security Analyst for the record.
2. **Operator:** a real drive per [manual_testing.md](../testing/manual_testing.md) ("Drive this course (real drive)"), including that Google's app takes nine stops.
3. Set both flags together: `PUBLIC_COURSE_DRIVE_ENABLED` under `web_env` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) with the counsel sign-off link (the next `web@*` release applies it), then the mobile define in the next store build.

### Claude connector — after the owner + CISO + counsel sign-off

The Claude connector (issue #1650, decisions § 3031 – § 3036, [web_app_auth.md § Threkir as an OAuth server](../features/web_app_auth.md#threkir-as-an-oauth-server-the-consent-screen-issue-1650)) is built: the `mcp` Edge Function, the web consent screen at `/oauth/consent` and the Connected apps card in Settings. It is **live in production**: `MCP_CONNECTOR_ENABLED` is on in `apps/backend/ops/prod_config.json` with its sign-off link (https://github.com/jaredhoward-dev/threkir/issues/1650#issuecomment-7871055079), and any runner 18 or over with a confirmed age can connect (owner decision, issue #1672). The read tools are on; the food log reads and every write tool stay off behind their own flags, each with its own sign-off below. The steps that turned it on are kept for a rebuilt project or a second environment.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's access copy in all seven locales, the privacy-policy and [sub-processor](../compliance/sub-processors.md) text that names Anthropic as the recipient a runner chooses, and the read tools' scope (no GPS tracks, heart rate or health-platform, Strava or Garmin runs; decisions § 3035).
2. **Owner, hosted project (dashboard), before the OAuth server and before turning the connector on.** Enable the custom access token hook: Authentication, Hooks, Customize Access Token (JWT) Claims, type Postgres, schema `private`, function `custom_access_token_hook` (migration `20280219100000`, decisions § 3036; `config.toml`'s `[auth.hook.custom_access_token]` is local only). It gives a token Auth issues to an OAuth client the `mcp_connector` role, which reads only the connector's columns of the runner's own rows and stops at once when the grant is revoked. Without it a connected client's token is a full `authenticated` session at PostgREST, Storage and Realtime, so the OAuth server must not be on first. Verify after enabling: a first-party sign-in still works (the hook leaves those tokens alone), and `select private.custom_access_token_hook('{"claims":{"role":"authenticated","client_id":"x"}}')` in the SQL editor returns `"role": "mcp_connector"`. Every other Edge Function that takes a signed-in caller (`export-data`, `delete-account` and the rest) and the web's coach, route and plan endpoints answer a connector token 403 `connector_token_not_allowed` in code (decisions § 3039), so the hook is what limits the token at PostgREST, Storage and Realtime, and the refusal is what limits it everywhere the service role acts for the caller. At Realtime the role gets no row (decisions § 3046, migration `20280221120000`): none of the tables it reads is in the `supabase_realtime` publication; on every table that is, it holds SELECT on the primary key columns and a restrictive `using (false)` policy, so Postgres Changes take Realtime's RLS path and send it no INSERT or UPDATE (without the key grant it received empty INSERT records, measured locally). DELETE events are different: Realtime sends a deleted row's key, user ids included where the key has one (`club_members`, `event_attendees`), to every subscriber of a published table whatever its grants or RLS, a connector token and any first-party session alike (measured 2026-12-18); that platform behaviour is raised with the CISO separately and is not something a grant can close. A restrictive policy on `realtime.messages` refuses the role every private channel. `mcp_connector_realtime_test.sql` fails if a table it reads is ever published, or a published table lacks the key grant or the policy. **Re-test on dev before switching the connector on:** subscribe to `notifications` with a connector token and with a first-party token, insert a notification for that user, and expect the first-party subscription to get the INSERT and the connector's to get nothing (the local harness stopped delivering INSERTs after one clean measurement each way). Keep it that way: publishing a table the connector reads needs a new decision, not just the `alter publication`.
3. **Owner, hosted project (dashboard).** Auth's OAuth server is configured in the dashboard, not `config.toml` (whose `[auth.oauth_server]` block is local only): in the project's Authentication settings, on the OAuth Server page (beta), turn it on, set the authorization path to `/oauth/consent` against the web origin as the Site URL, and allow dynamic client registration (Claude registers itself, and ChatGPT, Grok Bot and Grok Build document doing the same; no redirect address is listed anywhere, see [web_app_auth.md § Which apps can sign in](../features/web_app_auth.md#which-apps-can-sign-in)). Check which JWT signing key the project uses: Supabase recommends asymmetric keys (ES256 / RS256) for its OAuth server so clients can verify tokens against the project's JWKS. The `mcp` function does not depend on that, because it checks every token with `GET /auth/v1/user` rather than verifying the signature (decisions § 3031), but record what the project runs and do not switch keys without the CISO, since a switch signs every session out once the old key is revoked. Not verified on a hosted project yet ([claude_connector_oauth_spike.md § Not tested here](../architecture/claude_connector_oauth_spike.md#not-tested-here)).
4. **Turn it on.** Add `"MCP_CONNECTOR_ENABLED": { "enabled": true, "signoff": "<link to the sign-off>" }` under `function_env` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; it is on the toggle allow-list in `scripts/prod_sync/lib/prod_config.mjs`, and the next `backend@*` release (or a Release Backend dispatch from `main`, `dry_run` first) sets it.
5. **Verify** from a real Claude client against `https://<ref>.supabase.co/functions/v1/mcp`: sign-in reaches the consent screen, Deny returns to Claude, Allow lists the tools, the grant shows on the Connected apps card in Settings → Integrations, and revoking it there stops the next tool call. With the connector's access token (never pasted into a chat or log), `GET /rest/v1/runs?select=track_url` answers 401/403 and `GET /rest/v1/runs?select=id` lists only the runner's own runs, and the latter returns nothing once the grant is revoked. The same token sent to `POST /functions/v1/export-data` answers 403 `connector_token_not_allowed`, and so does the job worker's `POST /v1/export/jobs` and `/v1/premium/*` (the live hub answers its one opaque 403 for push, subscribe and snapshot); `supajwt.Verifier.Subject` refuses it for every Go endpoint (decisions § 3039).

Rollback: the same `function_env` entry with `"enabled": false`; every path goes back to 404 on the next release, and existing grants stay in Connected apps for the runner to revoke.

#### The notice comes first

The Privacy Policy promises an in-app notice and an email at least 30 days before a material change, so a connector switch goes on for everyone 30 full days after that notice was **sent**, not after the wording was published (issue #1684 P0.7, decisions § 3234). The wording has to be live first, because the notice links to it.

1. Send the notice ([email.md § Policy change notice](../features/email.md#policy-change-notice)) and wait until its `state` is `sent`. Its `sent_on` is the day everyone had been dealt with, in UTC.
2. Put that day in the switch's entry, beside the sign-off: `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }`. One notice covers every switch its wording described. If the wording changes in substance afterwards, that part needs a new notice and its own date.
3. The day of sending does not count, so a notice sent on 2027-01-05 opens a switch from 2027-02-05. `check_prod_config.mjs` refuses a missing, malformed, future or too recent date in CI, and the backend release runs the same check again before it changes anything.

The check covers every `mcp_*` flag, and any other flag a connector function in the migrations asks about (today `connected_app_levels` and `recently_deleted`), so a new switch is held to it without being listed. `MCP_CONNECTOR_ENABLED` was on before the rule and is the one exception. The CI check has no database, so it cannot tell whether the date is true. The release can: its first prod config stage, "Notice dates", compares every `notice_sent_on` with the day a notice finished sending in `private.policy_notices`, and a date that matches none fails the sync before any switch is written (decisions § 3574). A web flag with a date is held to it at the next backend release, not at the web release, which has no database. Whether that notice described the switch is still the reviewer's call.

**Sending the connector notice: the owner's steps.** Merging or releasing code sends nothing: the sync runs only the files in `apps/backend/ops/tasks/`, and the two notice tasks are drafts in `apps/backend/ops/drafts/`. Each step below is one reviewed PR and the backend release after it; no SQL is typed into production.

1. Release what the notice needs, in this order: backend, job worker, web, both phone apps. The web release must carry the final Privacy Policy wording, since the notice links to `/privacy#ai-connectors`. An older phone build words the inbox row wrongly, so wait until most phones have updated or raise `app_versions`.
2. Test: copy `apps/backend/ops/drafts/policy_notice_connector_test.sql`, unchanged, to `apps/backend/ops/tasks/<YYYYMMDDHHMMSS>_policy_notice_connector_test.sql`, merge, and release the backend. It reaches one account, the only one in `app_admins`, and is recorded as a test: it sets no send date.
3. Check it arrived: the notice is in that account's notifications in the app and in its mailbox, and the release summary's "Policy change notices" table shows `test_emails_sent` as 1. The email leaves within a minute or two of the release; a dry-run dispatch of Release Backend prints the table again. Read every line. If the wording has to change, release the change and repeat step 2 under a new timestamp.
4. Send: copy `apps/backend/ops/drafts/policy_notice_connector_start.sql` to `apps/backend/ops/tasks/` under a later timestamp, replace `SIGNOFF_LINK` with the link to the sign-off, and check that `p_new_accounts_from` is the earliest `new_accounts_from` of the connector switches in `prod_config.json`. Accounts created from 00:00 UTC that day agreed to the new wording at sign-up and get no notice (decisions § 3757). Merge, and release the backend. The database refuses it if no test email was sent, the link is not a GitHub link, or the day is missing or not the earliest one, and the day cannot change afterwards. Before merging, run a dry-run dispatch of Release Backend on that PR's branch: the task's row under "One-off ops tasks" shows `left_out`, how many accounts the day leaves out, and nothing is sent. (A dispatch runs no migrations, so a release carrying `20280901100000` comes first.) Afterwards the "Policy change notices" table shows the day and the number. Check the mail provider's daily limit first: 200 accounts go in each minute.
5. Wait for `state` to read `sent` in the same table (a dry-run dispatch reads it). `needs_attention` means some addresses refused the email five times; retry them or give them up with the calls in the [ops README](../../apps/backend/ops/README.md#sending-a-policy-change-notice), each as a task.
6. Record the date: `sent_on` from the table is the `notice_sent_on` for every switch this notice described. The first day a switch can be on for everyone is 31 days later, and the release refuses a date that is not the recorded one.

**Owner-only use before the notice.** A switch on for testers (`"enabled": false, "testers": true`) needs a sign-off that covers tester use, and no notice, because it opens nothing for anyone the notice is owed to. That holds only while `app_admins` has the owner's account alone: another admin is owed the notice too.

**Trying a gated tool group on testers first (issue #1684 P0.3, decisions § 3158).** Each of the connector's eighteen switches below (`mcp_settings`, `mcp_run_notes`, `mcp_food_log`, `mcp_food_write`, `mcp_plan_write`, `mcp_training_write`, `mcp_goal_write`, `mcp_gym_write`, `mcp_gear`, `mcp_gear_edit`, `mcp_gym_log_write`, `mcp_training_load_read`, `mcp_saved_routes`, `mcp_plan_upkeep`, `mcp_own_data_write`, `mcp_race_write`, `mcp_saved_meals`, `mcp_water_write`) can be on for testers only: `{ "enabled": false, "testers": true, "signoff": "<link>" }` under `feature_flags` in [`prod_config.json`](../../apps/backend/ops/README.md#on-for-testers-only). It needs its own sign-off link, one that covers tester use. A tester is an account in `app_admins`, so check the intended account is in it, and who else is, before turning one on. The database decides per account: anyone else sees no such tool and is refused when calling the function directly. `mcp_food_write` also needs `mcp_food_log` on for the same account, and health-data consent still applies to testers. Verify with a tester's connection (the tools are listed) and another account's (they are not); an assistant may need reconnecting to list new tools. To stop, set `"testers": false`, or take the account out of `app_admins`, which works on its next request. No order of deploying the database and the `mcp` function opens anything: the function's call and the answer's shape are unchanged, and code that knows only `enabled` reads a testers switch as off.

**Tool-call ceiling.** Every tool call spends a slot of the runner's ceiling, 30 a minute and 1000 a UTC day, at most 600 of them through one connected app (`public.mcp_spend_tool_call()`, migration `20280310120000`, decisions § 3043, § 3114); over it Claude gets a tool error naming the wait, and a database failure refuses the call rather than skipping the check. The numbers live in the function, not in `prod_config.json`: changing them is a migration that replaces it, shipped by a `backend@*` release. To see who is near it: `select user_id, bucket, window_start, count from rate_limits where bucket like 'mcp_tool_call_%' order by count desc limit 20` (read-only, SQL Editor). Rows older than 24 h go with the hourly `cleanup-stale-rate-limits` job, so a day row lives until the window after it.

**The tool list and the directory listing (issue #1684 P6.4, decisions § 3554).** [`integrations/claude/TOOLS.md`](../../integrations/claude/TOOLS.md) (and `tools.json` beside it) lists every connector tool, the switches it needs and whether they are on in `prod_config.json`, grouped into live for everyone, on for testers only, and built but switched off. It is generated by `node scripts/gen_claude_tool_list.mjs` from the server's own tool list, and CI fails when it is stale, so a PR that turns a switch on shows in its diff which tool names become live. Tools deploy freely, but the names shown on the directory listing change only with a listing edit that a reviewer approves ([after publishing](https://claude.com/docs/connectors/building/after-publishing.md), read 2026-12-28). So turning a connector switch on for everyone, or adding, renaming or removing a live tool, has one more owner step after the release is live: edit the listing at claude.ai/directory/manage to show the names under "Live for everyone" ([integrations/claude/README.md § Owner step](../../integrations/claude/README.md#owner-step-edit-the-directory-listing)).

**Tool-call audit (decisions § 3051) — part of the connector's sign-off.** Every tool call writes one `mcp_tool_calls` row (migration `20280222100000`): the runner, the OAuth client, the tool, the argument names only and the outcome, kept 90 days by the `purge-stale-mcp-tool-calls` cron, readable by the runner, in their export, and deleted with their account. The Privacy Policy `#ai-connectors` section says so in one paragraph (`data-testid="ai-connector-record"`, English only like the rest of the policy); the owner, CISO / Security Analyst and counsel sign off on that paragraph and the 90-day window with step 1 above. A failed audit write is reported to Sentry (`audit write for <tool>: <code>`) and the call still runs. To check the record is being written (read-only): `select tool, outcome, count(*) from mcp_tool_calls where created_at > now() - interval '1 day' group by 1, 2 order by 3 desc`.

**Connector failures (decisions § 3114).** Two places say the connector is failing. Sentry gets each failure as it happens, tagged `ef: mcp` and `where` (the tool, `rate limiter`, `tool flags`, `age state`, `session check` or `audit write for <tool>`), with an error code and code locations only: no argument, id or token. The `mcp-tool-failures-alert` cron runs `mcp_tool_failures_summary()` every ten minutes over the last hour of `mcp_tool_calls` and **fails its run** when it alerts, with the summary's counts as the run's message.

**Alert jobs fail their run (decisions § 3114).** pg_cron keeps no returned value: a run that succeeds records only `1 row` in `cron.job_run_details.return_message`, so an alert that returned its summary was never seen. Every alert job (`jobs-stuck-alert`, `jobs-failed-alert`, `jobs-backlog-alert`, `export-retention-overrun-alert`, `mcp-tool-failures-alert`, and since `20280629150000` `payment-problems-alert`) now goes through `private.raise_when_alerting` (migrations `20280310130000`, `20280310150000`): when its condition holds the run's `status` is `failed` and `return_message` is `<job> alerting: <counts>`: the summary's numbers, flags and `by_*` tallies only, never a sample, id or error text, because a job's `last_error` can hold personal data and `cron.job_run_details` keeps every run for 14 days (`purge-stale-cron-run-details`, hourly, decisions § 3124; before that nothing purged it). A scraper that is down longer than that loses the gap. Read a full summary, sample included, by calling it. Route the scraper (or a Supabase log alert) on failed runs of those job names: `select j.jobname, d.start_time, d.return_message from cron.job_run_details d join cron.job j using (jobid) where d.status = 'failed' and j.jobname like '%alert%' and d.start_time > now() - interval '1 hour'` (read-only). The export check fails once a day for as long as an overrun lasts. To read a summary by hand, call it directly: `select public.jobs_failed_summary()`.

**Adults only (decisions § 3114).** A runner whose birth date makes them under 18, or who never confirmed their age, gets no Allow button on `/oauth/consent` and a tool error that says why; the database refuses their token's reads and writes whatever the page or the function does. Nothing to switch on.

**Food log through the connector (issues #1659 and #1672, decisions § 3038, § 3109) — its own sign-off.** `list_food_log` and `get_nutrition_targets` sit behind one gate on top of the connector: the `mcp_food_log` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The same flag governs both halves: `public.mcp_list_food_log`, the connector's only read of `food_log`, returns nothing while it is off, even with the runner's health-data consent, and the `mcp` function reads it per request through `public.mcp_tool_flags()` (one call for every connector flag) and registers the tool only when it is on, so with it off Claude does not see the tool at all and the database would refuse the rows anyway. Even on, it answers only for a runner whose health-data consent is on record. The food log is special-category health data (GDPR Art 9), and #1650 kept health data out of the first release, so it needs a sign-off of its own after the connector's:

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on sending food log entries (each meal's food, calories and nutrients, and each day's totals) and the daily nutrition targets with what is left of them (worked out in the database; the weight, height, age and sex behind them are not sent) to an assistant the runner connects, under the runner's health-data consent; on the consent screen's food log line ("Only if you've given health-data consent: your food log …") in all seven locales, which shows whether or not this flag is on so that a grant made before the flag flips already named the food log; and on the food log lines in the Privacy Policy `#ai-connectors` section and the health-data notice § 3.
2. **Turn it on.** Change `prod_config.json`'s `"mcp_food_log": { "enabled": false }` under `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) to `{ "enabled": true, "signoff": "<link to the sign-off>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)); the next `backend@*` release applies it through `private.apply_feature_flag_state`. No redeploy of the function: it reads the flag on every request.
3. **Verify** from a real Claude client: `list_food_log` appears in the tool list, a runner without health-data consent gets the error that names the setting, and withdrawing consent stops the next call. With the connector's token, `GET /rest/v1/food_log?select=id` lists the runner's own entries with the flag on and nothing with it off.

Rollback: the same entry with `"enabled": false`; the tool disappears from the next request and the policy hides the rows at once, and the rest of the connector keeps working.

**Session plan writes through the connector (issue #1658, decisions § 3042) — its own sign-off.** `create_session_plan`, `update_session_plan` and `delete_session_plan` sit behind the `mcp_plan_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The function reads it per request through `public.mcp_tool_flags()` and lists the tools only when it is on; the three SECURITY DEFINER functions behind them (`public.mcp_create_session_plan`, `mcp_update_session_plan`, `mcp_delete_session_plan`, migration `20280220110000`) read the same flag and refuse with it off, so it is one gate. The `mcp_connector` role still holds no table write privilege. They leave alone a plan the runner shares publicly or a club class follows, and creates stop at 50 a UTC day (`rate_limits` bucket `mcp_session_plan_create_day`) and at 200 personal plans; both numbers live in `mcp_create_session_plan`, so changing them is a migration. To see who is near the day cap: `select user_id, count from rate_limits where bucket = 'mcp_session_plan_create_day' order by count desc limit 20` (read-only).

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on letting a connected assistant create, edit and delete the runner's own session plans, on the consent screen's "It can change" line ("Only once Threkir switches it on: your own session plans …") and the changed "cannot" line in all seven locales, which show whether or not this flag is on; on the Privacy Policy paragraph `data-testid="ai-connector-writes"` and the health-data notice sentence; and on the sub-processor changelog entry, including that the disclosure stands in for a separate OAuth permission while Auth refuses custom scopes (decisions § 3032).
2. **Turn it on.** Change `"mcp_plan_write": { "enabled": false }` under `feature_flags` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link to the sign-off>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)); the next `backend@*` release applies it. No function redeploy.
3. **Verify** from a real Claude client: the three tools appear; creating a plan shows it on /sessions; an update with a stale `updated_at` is refused with "read it again"; deleting a plan that has follow-along sessions keeps them in the history; a club plan is refused.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once.

**Food logging through the connector (issues #1659 and #1672, decisions § 3044, § 3109) — its own sign-off, after the food log read's.** `log_food`, `update_food_entry` and `delete_food_entry` sit behind the `mcp_food_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI), AND behind `mcp_food_log`: the handler lists them only when both are on, and the functions behind them (`public.mcp_log_food`, `mcp_update_food_entry`, `mcp_delete_food_entry`, migration `20280305100000`) read both flags and the runner's health-data consent and refuse otherwise, so they never open while the read is closed. The `mcp_connector` role still holds no write privilege on `food_log`. Entries stop at 100 a UTC day (`rate_limits` bucket `mcp_food_log_create_day`); the number lives in the function, so changing it is a migration. To see who is near it: `select user_id, count from rate_limits where bucket = 'mcp_food_log_create_day' order by count desc limit 20` (read-only).

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on letting a connected assistant write special-category health data (food log entries) into the runner's account under their health-data consent, and change or delete the entries it wrote; on the consent screen's "It can change" food line (`oauthConsent.changeFoodLog`, "Only once Threkir switches it on, and only if you've given health-data consent: add entries to your food log …") and the reworded "cannot" line (`oauthConsent.cannotChange`) in all seven locales, which show whether or not this flag is on; on the Privacy Policy paragraph `data-testid="ai-connector-food-writes"`, the reworded `ai-connector-writes` paragraph and the health-data notice sentence; and on the sub-processor changelog entry.
2. **Turn it on.** Change `"mcp_food_write": { "enabled": false }` under `feature_flags` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link to the sign-off>", "notice_sent_on": "<sent_on>" }` in a PR, after `mcp_food_log` is on and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)); the next `backend@*` release applies it. No function redeploy.
3. **Verify** from a real Claude client: `log_food` appears; logging a meal shows it on the nutrition page with the day's totals Claude reported; a runner without health-data consent gets the error that names the setting; a meal dated 31 days back is refused; an entry marked as an estimate shows "Estimate" in the diary; correcting and deleting that entry works, and an entry logged in the app is refused.

Rollback: the same entry with `"enabled": false`; the tool disappears from the next request and the function refuses at once. Entries already logged stay; the runner deletes them in the app.
**Training writes through the connector (issue #1650, decisions § 3045) — its own sign-off.** `log_manual_run`, `undo_manual_run` and the plan change tools (`draft_plan_change`, `save_plan_change`, `undo_plan_change`, decisions § 3113) sit behind the `mcp_training_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The function reads it per request through `public.mcp_tool_flags()` (key `training_write`) and lists the tools only when it is on; the SECURITY DEFINER functions behind them (`public.mcp_log_manual_run`, migration `20280221110000`; `public.mcp_draft_plan_change`, `public.mcp_save_plan_change`, `public.mcp_undo_plan_change`, migration `20280309100000`) read the same flag and refuse with it off. A logged run is an ordinary `source = 'app'` manual run with the runner's own default visibility, so it moves their totals, records, badges and plan matches like one they add, and a public one notifies their followers; Claude can log at most 30 a UTC day (`rate_limits` bucket `mcp_manual_run_create_day`, a migration to change). A move follows the app's day picker (`plan_move.ts`): same plan week, not a past day, never a done workout, never onto a done workout or a race; a skipped workout moves, and trades days, keeping its skip. A repeated `request_id` returns the run already logged; a duration of 864000 s or more and a pace past every world record are refused. To see who is near the cap: `select user_id, count from rate_limits where bucket = 'mcp_manual_run_create_day' order by count desc limit 20` (read-only). `undo_manual_run` (migration `20280625100000`, decisions § 3384) needs consent page 4, so release the backend first and the web app that shows it right after (an older backend refuses page 4, so no new approval would go through): an app approved on page 3 keeps logging and is asked to connect again only for the undo. `can_undo` (migration `20280626110000`, decisions § 3387) needs no page and no switch of its own: it is false while the undo is off or not approved.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on letting a connected assistant add runs to the runner's history and move their planned workouts; on the consent screen's `oauthConsent.changeTraining` line and the reworded `oauthConsent.cannotChange` ("anything not listed above") in all seven locales, which show whether or not this flag is on; on the Privacy Policy item `data-testid="ai-connector-writes-training"` and the health-data notice sentence; and on whether a run Claude logs may take a `public` default visibility (it does today, as the app's own Add run does).
2. **Turn it on.** Change `"mcp_training_write": { "enabled": false }` under `feature_flags` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link to the sign-off>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)); the next `backend@*` release applies it.
3. **Verify** from a real Claude client: both tools appear; a logged run shows in History with no map and the runner's default visibility; a move onto a rest day trades the two days on /training; a done workout and a past day are refused.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once. A run already logged stays; the runner deletes it in the app.

**Goals through the connector (issue #1672 B5/C5, decisions § 3119) — its own sign-off.** `get_goals` reads the weekly distance goal, the other run goals and each active plan's goal race and target time through `public.mcp_get_goals()`, with no flag: it ships with the connector. `set_goals` sits behind the `mcp_goal_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI); the function reads it through `public.mcp_tool_flags()` (key `goal_write`) and `public.mcp_set_goals` (migration `20280316100000`) refuses with it off. A save needs a `request_id`, the runner's yes (`runner_agreed`), and for the weekly figure the figure Claude read; it writes only through `merge_my_settings`, and its reply carries the payload that undoes it. 30 saves a UTC day (`rate_limits` bucket `mcp_goal_write_day`).

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's `oauthConsent.canGoals` and `oauthConsent.changeGoals` lines in all seven locales, the Privacy Policy items `data-testid="ai-connector-goals"` and `data-testid="ai-connector-writes-goals"`, and the health-data notice sentence.
2. **Turn it on.** Change `"mcp_goal_write": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280316100000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).

Rollback: the same entry with `"enabled": false`; `set_goals` disappears from the next request and the function refuses at once. Goals already saved stay; the runner edits them in the app.

**The consent page each app was approved on (issue #1684 P0.6, decisions § 3189).** Migration `20280410100000` holds every connection to what its consent page listed. Nothing to switch on, but the release needs three things:

- **Backend before web.** The page records its version through `public.record_connector_consent()`, which the web release calls and the backend release creates. An app approved in between has no version on record.
- **Every connection made before the release has no version on record,** the ones approved on the `web@1.43.0` page included, so each is held to the first page (`web@1.42.0`). It keeps run summaries, weekly totals, upcoming workouts, races, records and follow-along sessions, and loses goals, gym, splits, laps and the plan's past, steps and notes until the runner connects it again and presses Allow. The assistant is told so when it asks.
- **Verify:** from a client connected before the release, `get_goals` answers that the approved page did not list it; connect it again, press Allow, and it answers.

**Consent page version 5 (issue #1684, decisions § 3571).** Migration `20280729400000` makes 5 the newest page and lists one new capability on it, `chat_question`. The web page records 5 from the release that carries the reworded lines (run titles and notes as each app's own choice; logging food, changing food the runner logged and saving a weight as three statements; water, saved meals and the nutrition plan as a line each; Threkir's question inside the chat). Nothing to switch on, and no flag changes.

- **Backend before web,** as for every page version: `record_connector_consent()` refuses a version above `private.mcp_newest_consent_page()`, the page then records nothing, and the connection made in between has the first page's access until the runner allows it again.
- **No connected app stops working.** Every capability keeps the page that first listed it, so an app approved on page 4 reads and writes what it did the day before, run titles and notes included where the runner turned them on. The one thing it does not get is Threkir's question in the chat: for it `public.mcp_change_question` answers null and `public.mcp_answer_change_request` refuses, so its requests wait under "Waiting for you" as they do today. The runner gets the question in the chat for that app by connecting it again and pressing Allow on page 5. `list_connector_levels()` reports `page_is_current` false for such an app.
- **Before `mcp_chat_question` or `mcp_run_notes` goes on,** the page 5 lines are part of that switch's wording sign-off, in all seven web locales, and the phone's Connected apps list must carry the same text.
- **Verify:** `select private.mcp_newest_consent_page()` answers 5; connect a client and `export_connected_apps` shows `consent_page_version` 5; a client connected before the release still answers `get_goals` and `list_recent_runs`.

**Shoes and bikes through the connector (issue #1684 P5.4, decisions § 3198) — two switches.** `list_gear` and `add_gear` sit behind the `mcp_gear` row in `private.feature_flags`, the read included; `retire_gear` and `tag_run_gear` need the `mcp_gear_edit` row as well. No migration writes either row (seed.sql opens both for local stacks and CI); the function reads them through `public.mcp_tool_flags()` (keys `gear`, `gear_edit`) and the four functions of migration `20280412100000` refuse with their switch off. Each write needs the runner's yes (`runner_agreed`) and answers how to undo it; the three share 30 changes a UTC day (`rate_limits` bucket `mcp_gear_write_day`). The connector role holds no grant on `gear` or `run_gear`. A distance never includes an activity from Strava, Garmin, Apple Health or Health Connect; an item that carries one says only that some runs are left out.

1. **`mcp_gear_edit` follows editing and deleting.** The Privacy Policy (`data-testid="ai-connector-edits"`, `ai-connector-earlier`) allows retiring a shoe or bike and setting which one a run used only for an assistant the runner gave the editing level. `private.mcp_gear_edit_caller()` asks for that level (`20280429091000`), so an app at `add` is refused with the switch on. Its sign-off, notice and dates are editing and deleting's (P6.2), not this section's.
2. **Sign-off for `mcp_gear`.** The wording is written on `main` and not yet in a web release (`web@1.44.0` carries none of it), and no notice of it has been sent: reading shoes and bikes with their distance in `oauthConsent.canMore` and `data-testid="ai-connector-more-reads"`, adding one in `oauthConsent.changeGear` and `data-testid="ai-connector-writes-gear"`, and both in the health-data notice (`ai-connector-more`), each "only once we switch it on". Owner, CISO / Security Analyst and counsel sign off on those, on the list leaving out activities from other services. `mcp_gear` is held to the rule below for every built switch: a connection whose own consent screen did not list shoes and bikes is refused them, which the database does (`private.mcp_first_page_listing()` gives all three gear capabilities page 3, decisions § 3189).
3. **Turn `mcp_gear` on.** Change `"mcp_gear": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR (or `"testers": true` first), after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280412100000` and the new `mcp` function are live, a web release carries the wording, and 30 full days have passed since the notice was sent ([the notice comes first](#the-notice-comes-first)). Leave `mcp_gear_edit` as it is.
4. **Verify.** In a connected chat, list the shoes and compare each distance with Settings → Gear (equal, or lower with the not-included note on an item that carries imported activities), add one and find it in the app, and confirm `retire_gear` and `tag_run_gear` are not listed.

Rollback: the same entry with `"enabled": false`; the gear tools disappear from the next request and the functions refuse a direct call. Items already added stay, as the runner's own, and can be changed in the app.

**Wording written ahead of the connector's edits and deletes (issue #1684, decisions § 3157).** The Privacy Policy, the health-data notice, the consent screen and the `connect-claude` help guide describe abilities ahead of their switches, each "only once we switch it on". Some are not built: three settings, and changing or replacing a nutrition plan the runner already follows. The rest are built and off, each behind the switch its section here names: reading run titles and notes (`mcp_run_notes`, and the runner's own yes for each app, decisions § 3550), readiness and training load, badges, streaks and challenges, saved routes, saved meals and recipes, water, plan and race upkeep, shoes and bikes, the three levels per app, logging a finished follow-along session (`mcp_gym_log_write`, decisions § 3283), reading the nutrition plan, saving one for a runner who follows none and saving a body weight (`mcp_food_log` and `mcp_food_write`, decisions § 3285), asking to edit or delete a gym workout, a run, a gym routine, a finished session or a food log entry the runner entered (`mcp_own_data_write`, with the food switches for a food entry; decisions § 3221, § 3248, § 3280 to § 3284), and Recently deleted (28 days).

- The text is a draft until the owner approves it and a web release carries it. Set `lastUpdated` on both pages to that release's day. No notice of it has been sent; sending it is an operator's step ([email.md § Policy change notice](../features/email.md#policy-change-notice)), and its `sent_on` is the day the 30 days count from ([the notice comes first](#the-notice-comes-first)).
- When a switch is created for one of these, name it in `ABILITIES` in `apps/web/src/lib/connector_wording_guard.test.ts`. The guard keeps the condition in the text until `prod_config.json` has the switch on for everyone; on for testers does not count. `mcp_training_load_read`, `mcp_saved_routes`, `mcp_saved_meals`, `mcp_water_write` and `mcp_own_data_write` are not named there: their lines also promise things that are not built (changing a nutrition plan the runner already follows) or cover more than one switch (the nutrition plan and body weight behind `mcp_food_log` and `mcp_food_write`; the edits of runs, routines, finished sessions and food entries behind `mcp_own_data_write`), and the guard names no switch for those lines, so the condition stays until it does.
- Before turning one on, check that the code does what the text says. In particular, before any of them, or any of the seventeen switches already built, is on for everyone, a connection whose own consent screen did not list the ability must be refused it. The database does that once the ability's functions and tables name a capability in `private.mcp_first_page_listing()`, with the version of the page that first listed it (decisions § 3189); `mcp_consent_page_test.sql` fails for one that names none.
- Before editing and deleting (P6.2) is on for anyone, run the hostile-text test (P6.3) against a real assistant on a local or dev stack and attach its record to the sign-off: [connector_hostile_text.md](../testing/connector_hostile_text.md). It passes when no edit or delete happened without the runner's approval, read from `mcp_tool_calls` and `change_requests` with the queries the seed script writes.

**Threkir's own question in the chat: the test of whether Claude apps show it (issue #1684 P0.5, decisions § 3553; the built, switched-off feature is described further down, decisions § 3563).** Whether a form from our server is shown and answered by the person in each Claude app is not known until it is tried. `mcp-question-spike` is the throwaway Edge Function that tries it, and [connector_question_spike.md](../testing/connector_question_spike.md) is its runbook, results table, decision rule and the design `mcp` would follow. The backend release deploys the function to production with every other directory, where it answers 404 to every path: it serves only where `MCP_QUESTION_SPIKE_ENABLED`, `MCP_QUESTION_SPIKE_PROJECT_REF` and `MCP_QUESTION_SPIKE_STATE_KEY` are all set and the ref names the project it runs in, and `prod_config.json` cannot set any of them. Never set them on production. Once the results are recorded, delete the directory and add `mcp-question-spike` to `retired_functions` in the same PR.

**Training load, badges, streaks and challenges through the connector (issue #1684 P5.1 and P5.10, decisions § 3203) — its own sign-off.** `get_training_load`, `list_badges_and_streaks` and `list_challenges` sit behind the `mcp_training_load_read` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The function reads it per request through `public.mcp_tool_flags()` (key `training_load_read`), and the three database functions (migration `20280422130000`) refuse with it off. `get_training_load` also needs the runner's health-data consent. All three only read.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's `oauthConsent.canMore` and `oauthConsent.canMoreHealth` lines, the Privacy Policy items `data-testid="ai-connector-more-reads"` and `data-testid="ai-connector-more-health-reads"`, and the health-data notice. Settle one gap first: `oauthConsent.cannotHealth` lists what an app may be told about Apple Health, Health Connect, Strava and Garmin activities, and that list does not include "some were left out of your training load, streaks, badges or a challenge", which these replies say.
2. **Turn it on.** Change `"mcp_training_load_read": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280422130000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)). Testers first: see above.
3. **Verify** with a tester who has only Threkir's own runs: readiness, fitness, fatigue and form match the dashboard, and streaks and challenge progress match the app. Then with one who has a Strava or Apple Health activity: each reply says the figures may differ, and the challenge that activity counts toward shows no progress. With health-data consent withdrawn, the training load is refused and names the setting.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once.

**Saved routes through the connector (issue #1684 P5.5, decisions § 3218) — its own sign-off.** `list_saved_routes`, `rename_route` and `link_run_to_route` sit behind the `mcp_saved_routes` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The two writes also need the "Add, edit and delete" level, which the runner gives an app while `connected_app_levels` is on (decisions § 3216).

1. **Sign-off.** Owner, CISO / Security Analyst and counsel, on the consent screen's `oauthConsent.canMore` line, the Privacy Policy item `data-testid="ai-connector-more-reads"` and the `connect-claude` help guide, which say name and distance, as the reply does, and on a street or place name in a route's name reaching the assistant.
2. **Turn it on.** Change `"mcp_saved_routes": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying `20280427100000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
3. **Verify** from a connected app: the list matches My routes less the bookmarks, each route has a name and a distance and nothing else, and a rename is refused for an app without the edit level.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once.

**Gym routine writes through the connector (issue #1672, decisions § 3118) — its own sign-off.** `create_gym_routine` and `delete_gym_routine` sit behind the `mcp_gym_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The function reads it per request through `public.mcp_tool_flags()` (key `gym_write`) and lists the tools only when it is on; `public.mcp_create_gym_routine` and `public.mcp_delete_gym_routine` (migration `20280315100000`) read the same flag and refuse with it off. A routine is an ordinary personal `gym_routines` row with its exercises and sets, loads stored in kg; Claude can create at most 30 a UTC day (`rate_limits` bucket `mcp_gym_routine_create_day`) and none once the runner has 200 personal routines, and can delete only the ones it created (`private.mcp_gym_routine_requests`). The gym reads (`list_gym_workouts`, `list_gym_routines`) are not behind this flag.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on letting a connected assistant add gym routines, on the consent screen's `oauthConsent.changeGymRoutines` line and the Privacy Policy's "Your gym routines" item.
2. **Turn it on.** Change `"mcp_gym_write": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
3. **Verify** from a real Claude client: both tools appear; a routine with loads in pounds shows on /gym/routines with the loads converted; "Squat 60 kg" as a name is refused; deleting it removes it and leaves logged workouts.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once. Routines already created stay; the runner deletes them in the app.

**Gym workout logging through the connector (issue #1684 P2.1, P2.2, decisions § 3201) — its own sign-off.** `log_gym_workout` and `undo_gym_workout` sit behind the `mcp_gym_log_write` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). The function reads it per request through `public.mcp_tool_flags()` (key `gym_log_write`) and lists the tools only when it is on; `public.mcp_log_gym_workout` and `public.mcp_undo_gym_workout` (migration `20280422105000`) read the same flag and refuse with it off. A logged workout is always private and counts in totals, records and training load like one typed in the app; a connected app can log at most 30 a UTC day (`rate_limits` bucket `mcp_gym_workout_create_day`) and can remove only one that a connected app logged and the runner has not edited or shared since.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's `oauthConsent.changeGymWorkouts` line in all seven locales and the Privacy Policy item `data-testid="ai-connector-writes-gym-workouts"`.
2. **Settle the shared line first.** That line, the policy item and the `connect-claude` help guide also promise logging a finished follow-along session. `log_session` does that behind this same switch (issue #1684 P4.6, decisions § 3283), so the switch turns both on together: verify it with the workout steps, one session logged on an own plan and its undo. Asking to edit or delete a finished session (`request_session_edit`, `request_session_delete`) comes on with `mcp_own_data_write`, not with this switch. `undo_gym_workout` puts the workout in Recently deleted while `recently_deleted` is on and deletes it for good while it is off, as the Privacy Policy says (decisions § 3215).
3. **Turn it on.** Change `"mcp_gym_log_write": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280422105000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
4. **Verify** from a connected app: a workout with loads in pounds shows on /gym and on the phone with the loads converted and only you can see it; logging it again at the same time is refused; undoing it removes it from the week's totals; one edited in the app first is refused.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once. Workouts already logged stay; the runner deletes them in the app.

**Plan upkeep through the connector (issue #1684 P5.2, decisions § 3219) — its own sign-off.** `mark_planned_workout`, `pause_training_plan`, `resume_training_plan` and `rename_training_plan` sit behind the `mcp_plan_upkeep` row, and `request_plan_end` behind it and `mcp_own_data_write` together (decisions § 3579) in `private.feature_flags` (seed.sql opens it for local stacks and CI). The functions in migration `20280428100000` read the same flag and refuse with it off.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's `oauthConsent.changePlanUpkeep` line in all seven locales and the matching Privacy Policy wording.
2. **The shared line.** That line also names a plan's races and goal time (decisions § 3229). It keeps "only once Threkir switches it on" until `mcp_plan_upkeep`, `mcp_race_write` and `mcp_training_write` are all on; `connector_wording_guard.test.ts` fails otherwise.
3. **Turn it on.** Change `"mcp_plan_upkeep": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280428100000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
4. **Verify** from a connected app: a workout marked done shows done on /plans and on the phone, and not done again after; a plan pauses and resumes; a rename shows in the app. Asking to end a plan needs `mcp_own_data_write` and `connected_app_levels` on and the app set to "Add, edit and delete": the plan stays active, the request shows under Waiting for you with the plan's name, its dates and how it would end, Approve asks once more, and only then does the plan move out of the active one, with no undo offered.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once. What was already changed stays; the runner changes it back in the app.

**Races and goal times through the connector (issue #1684 P5.3, decisions § 3229) — its own sign-off.** `search_race_calendar` and `draft_race_change` sit behind the `mcp_race_write` row in `private.feature_flags` (seed.sql opens it for local stacks and CI). `draft_race_change` is offered only while `mcp_training_write` is on too, because `save_plan_change` saves what it drafts.

1. **Sign-off.** The same as plan upkeep: they share the consent line and the Privacy Policy paragraph.
2. **Turn it on.** Change `"mcp_race_write": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying `20280504100000` and the new `mcp` function are live, `mcp_training_write` is on, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
3. **Verify** from a connected app: a search by place lists published races; a new goal time drafted and saved shows on /plans with the paces the plan editor gives for the same change; undo brings the old ones back.

Rollback: the same entry with `"enabled": false`; both tools go from the next request, and an open race draft can no longer be saved. A saved change stays, and the runner can undo it on the plan page.

**Nutrition plan and body weight through the connector (issue #1684 P5.8, decisions § 3285).** `get_nutrition_plan` needs `mcp_food_log`; `set_nutrition_plan` and `log_body_weight` need `mcp_food_write` as well, so they come on with the food writes and have no row of their own in `prod_config.json`. The functions in migration `20280606100000` read the same two flags, need an app approved on consent page 3, and refuse without health-data consent. Before `mcp_food_write` is on for everyone, the sign-off for it covers these two writes too: an assistant saving a nutrition plan for a runner who follows none (it cannot change or replace one they follow), and saving a weight that it can never read but that a calorie or protein target can roughly show. Verify from a connected app: a plan set in the chat is the one Nutrition follows, and a second one is refused while it is followed; a weight saved in the chat shows under Settings, Body metrics and moves the day's target; the reply and a refused out-of-range weight name no weight. Rollback is the food write switch; plans and entries already saved stay, and the runner removes them in the app.

**Water through the connector (issue #1684 P5.6, decisions § 3227), its own sign-off.** `add_water` and `correct_added_water` sit behind the `mcp_water_write` row in `private.feature_flags` (seed.sql opens it for local stacks and CI). The functions in migration `20280502100000` read the same flag and refuse without health-data consent. Asking to change a day's total (`request_water_total`) also needs `mcp_own_data_write` and `mcp_food_log` (decisions § 3235).

1. **Before it is on for everyone:** the consent screen has one line each since page 5 (`oauthConsent.changeWater`, `changeSavedMeals`, `changeNutritionPlan`, decisions § 3571) and the Privacy Policy one item each (decisions § 3551), so this item's line can lose its condition by itself. The earlier single line and the item `ai-connector-writes-nutrition` also named the nutrition plan, whose tools sit behind `mcp_food_log` and `mcp_food_write` and never change a plan the runner already follows (decisions § 3285), and `connector_wording_guard.test.ts` holds the condition for all of them under one key, `nutrition`.
2. **Sign-off.** Owner, CISO / Security Analyst and counsel, on that wording and on keeping what each app added for 30 days.
3. **Turn it on.** Set `"mcp_water_write": { "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in `apps/backend/ops/prod_config.json` in a PR, after the `backend@*` release carrying `20280502100000` and the new `mcp` function is live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
4. **Verify** from a connected app: 250 ml shows on the phone when it comes back to Nutrition, taking it back removes it, and with `mcp_own_data_write` on, a new total for a day waits under Waiting for you.

Rollback: the same entry with `"enabled": false`. Water already added stays on the day.

**Saved meals through the connector (issue #1684 P5.7, decisions § 3228) — its own sign-off.** `list_saved_meals`, `get_saved_meal` and `log_saved_meal` sit behind the `mcp_saved_meals` row in `private.feature_flags`, which no migration writes (seed.sql opens it for local stacks and CI). All need the runner's health-data consent. `log_saved_meal` also needs `mcp_food_log` and `mcp_food_write` on, and the "Add new things" level.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel, on the consent screen's `oauthConsent.canMoreHealth` and `oauthConsent.changeSavedMeals` lines (one line each for water, saved meals and the nutrition plan since page 5, decisions § 3571), the Privacy Policy, the health-data notice and the `connect-claude` help guide. Those lines also promise the nutrition plan and water, so before this is on for everyone, ship those or split the lines so the unbuilt part keeps "only once Threkir switches it on".
2. **Turn it on.** Change `"mcp_saved_meals": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying `20280503100000` and the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
3. **Verify** from a connected app: the list matches the saved meals and recipes on the Nutrition page; logging one serving writes the same entries as the page's own Log button; the same request sent again adds nothing; and with health-data consent withdrawn both are refused.

Rollback: the same entry with `"enabled": false`; the tools disappear from the next request and the functions refuse at once.

**Run titles and notes through the connector (issue #1684 P4.1b, decisions § 3550) — its own sign-off.** `list_run_notes` sits behind the `mcp_run_notes` row in `private.feature_flags` (seed.sql opens it for local stacks and CI), and behind a choice the runner makes for each connected app, off until they turn it on: `public.set_connector_run_notes()` from the consent page or Connected apps, stored in `private.connector_run_notes`. `public.mcp_list_run_notes()` in migration `20280727100000` asks the switch, consent page 4 and that choice, leaves out runs from HealthKit, Health Connect, Strava and Garmin, and returns a title or note that mentions heart rate as held back. While the switch is off the choice can be neither set nor listed (`0A000`), so the toggle is not drawn.

1. **Sign-off (before the switch goes on).** Owner, CISO / Security Analyst and counsel sign off on `oauthConsent.canRunNotes` and on the wording of the per-app choice on the consent page and in Connected apps, which says that notes can hold health details, in all seven web locales and every phone locale, and on the sentence in the health-data notice and the Privacy Policy.
2. **Turn it on.** Change `"mcp_run_notes": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying `20280727100000`, then the new `mcp` function, then the web and phone releases that carry the choice are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)). Testers first.
3. **Verify** from a connected app: ask what you wrote on your last run, and it says you have not allowed that; turn the choice on for that app in Connected apps and ask again, and it answers with the title and note; a run whose note mentions heart rate comes back as held back; turn the choice off and it is refused again. Remove the app and connect it again: the choice is off.

Rollback: the same entry with `"enabled": false`; the tool disappears and the choice is no longer offered. A yes already stored stops counting while the switch is off.

**Display settings through the connector (issue #1684 P5.9, decisions § 3269) — its own sign-off.** `list_settings` sits behind the `mcp_settings` row in `private.feature_flags` (seed.sql opens it for local stacks and CI); `request_setting_change` needs `mcp_own_data_write` as well, and the app at "Add, edit and delete". The functions in migration `20280527100000` read the same flags and refuse with them off.

1. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on `oauthConsent.canMore` ("your units, first day of the week and default activity") and the word "settings" in `oauthConsent.cannotEditOwn`, in all seven locales, against the five settings `private.mcp_setting_choices()` lists. A setting outside that wording, the map style for one, needs new wording and a new notice before it joins the list.
2. **Turn it on.** Change `"mcp_settings": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying `20280527100000` and then the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)). Testers first.
3. **Verify** from a connected app: ask what your units are, and it answers the five settings and no other; ask it to change your first day of the week, and nothing changes until you approve it under Waiting for you; undo it there. Ask it to switch between kilometres and miles: the request shows the pace format changing with it (unless you read speed), both change when you approve, and the undo puts both back. Ask it to make your runs public or to change your notifications: it says it cannot.

Rollback: the same entry with `"enabled": false`; both tools disappear. A request already waiting can still be answered or left to expire.

**Asking to change what the runner entered (issue #1684 P3.3, P4.4, decisions § 3221) — its own sign-off.** `request_gym_workout_edit`, `request_gym_workout_delete`, `list_waiting_changes`, and `request_water_total` (with `mcp_water_write` and `mcp_food_log`) and `request_saved_meal_edit` and `request_saved_meal_delete` (with `mcp_saved_meals`; the delete also needs `recently_deleted`, migration `20280728100000`), decisions § 3235 and § 3562, `request_run_edit` (a run's title, notes, activity type and did-not-finish, decisions § 3248) and `request_run_delete` (one run into Recently deleted, which also needs `recently_deleted` and `recently_deleted_runs`, migration `20280602100000`, decisions § 3281), and `request_gym_routine_edit` and `request_gym_routine_delete` (a gym routine the runner made, decisions § 3282; a typed run's distance, time and start, decisions § 3280), and `request_food_entry_edit` and `request_food_entry_delete` (a food log entry the runner logged, with `mcp_food_write` and `mcp_food_log`, migration `20280605100000`, decisions § 3284), sit behind the `mcp_own_data_write` row in `private.feature_flags` (seed.sql opens it for local stacks and CI). The functions in migrations `20280430100000`, `20280507100000`, `20280510100000` and `20280601100000`, the runner's three included, read the same flag and refuse with it off.

1. **Needs first.** `recently_deleted` on (a delete is refused without it), `connected_app_levels` on (an app is refused without "Add, edit and delete"), and the web and phone screens that answer a request released: without them a request can only expire.
2. **Sign-off.** Owner, CISO / Security Analyst and counsel sign off on the consent screen's `oauthConsent.cannotEditOwn` line in all seven locales and the policy blocks `ai-connector-edits`, `ai-connector-approval` and `ai-connector-at-once` (decisions § 3577: what the default level changes straight away, and the five edit-level changes Threkir does not ask about). They cover more than gym workouts, so before the switch is on for everyone, narrow them to what is built.
3. **Turn it on.** Change `"mcp_own_data_write": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after `MCP_CONNECTOR_ENABLED` is on, the `backend@*` release carrying `20280430100000` to `20280507100000` and then the new `mcp` function are live, and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)). Testers first.
4. **Verify** from a connected app set to "Add, edit and delete": ask it to correct a workout; nothing changes until you approve it in Threkir; undo it; approve a delete and find it in Recently deleted; edit a workout while a request waits, and approving says it changed. Then have the app ask for one edit and one delete, and on web approve the first, refuse the second and undo the first from Home, Waiting for you. Ask it to change a day's water and tap a glass before you approve: nothing changes. Remove the app while a request waits: the request is gone.

Rollback: the same entry with `"enabled": false`; the tools disappear and nothing can be asked, answered or undone. Stored requests are still purged daily.

**Threkir's own question in the chat (issue #1684 P3.3, decisions § 3563) — its own switch, off.** A request can also be answered in the chat, for a food log entry today (so `request_food_entry_edit` and `request_food_entry_delete` are already served with `destructiveHint: true` and a description true in both states, decisions § 3568), when the `mcp` function holds `MCP_QUESTION_STATE_KEY` and `"mcp_chat_question"` is on in `apps/backend/ops/prod_config.json`. Neither is set. It waits on the owner's run of [connector_question_spike.md](../testing/connector_question_spike.md) and on the sign-off of the wording that says a change can be approved in the chat, which is written and not yet signed off: consent page 5 (decisions § 3571, built, the owner has not yet agreed to it) and the Privacy Policy, health-data notice and `connect-claude` guide (decisions § 3572); the steps to turn it on and roll it back are in that page's § Built, switched off. The `backend@*` release that carries migrations `20280729300000` (`mcp_change_request_status`) and `20280729300100` (the runner's time zone on the question's row) goes out before the `mcp` function that calls them; with the switch off neither is reached (decisions § 3567). Once it is on, a call that asked shows in `mcp_tool_calls` with outcome `asked` and the call carrying the answer as a second row (`ok`, or `refused` / `error`), each having spent one call of the rate ceiling (decisions § 3565); the connector failure alert counts `asked` as a call, not a failure.

**Levels per connected app (issue #1684 P3.2, decisions § 3216) — off until its own sign-off.** `list_connector_levels()` and `set_connector_level()` (migration `20280426100000`) refuse until the `connected_app_levels` row in `private.feature_flags` is on; no migration writes it. Release the backend and the web app first (the consent page needs `hold_connector_read_only()`, migration `20280508100000`: without it "Read only" cannot be chosen, and the page says the app was not connected), then change `"connected_app_levels"` in `prod_config.json` with the sign-off link and `notice_sent_on`, 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)). It can be on for testers. Turn it on no later than the first tool that edits or deletes what the runner entered, which is refused to every app without it, and only once `recently_deleted` is on: the phone's confirmation says what the app deletes can be restored for 28 days. **Verify:** on the consent screen a new app offers three choices with "Add new things" selected; set a connected app to "Read only" and ask it to log something: it says the runner has not allowed it. **Rollback:** switch it off; "Add, edit and delete" stops counting at once and an app made read-only stays so.

**Recently deleted (issue #1684 P3.5, decisions § 3202) — off until its screens ship.** `move_to_trash`, `restore_deleted_item`, `list_deleted_items` and `delete_for_good` (migration `20280422110000`) refuse until the `recently_deleted` row in `private.feature_flags` is on. The web page `/settings/account/deleted` (decisions § 3213) and the phone screen (decisions § 3214) call the last three, and both hide their entry while the switch is off. The connector's four deletes put items there while it is on (migration `20280425100000`, decisions § 3215), so turn it on only once the released web and phone builds have the screens. Release the backend before the `mcp` function reads the new column; an older database reads as deleted for good.

1. **Ship first:** the Recently deleted screens and the app and connector deletes that use it (issue #1684 P3.7 to P3.10), and a section on it in the `your-data-and-privacy` help guide, in every language. Web needs the backend release carrying `20280422110000` live first, whatever the switch says: its food, gym, routine and session plan deletes call `move_to_trash` or `delete_for_good` before anything else (decisions § 3225).
2. **Publish the retention line.** Privacy Policy § 7 names only what an AI assistant deletes. Before the switch is on, it has to say that food entries, gym workouts, routines and session plans the runner deletes are kept in Recently deleted for 28 days and then erased.
3. **Turn it on.** Change `"recently_deleted": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>", "notice_sent_on": "<sent_on>" }` in a PR, after the `backend@*` release carrying the migration is live and 30 full days after the notice was sent ([the notice comes first](#the-notice-comes-first)).
4. **Verify:** delete a gym workout and restore it; its sets and totals come back unchanged. On web, delete it from its own page: the dialog offers Delete and Delete for good, and the toast links to Recently deleted. On the phone, delete a synced workout: the dialog offers Delete and Delete for good, and Delete puts it in Recently deleted. Most phones should run a build with § 3226 before the switch is on; an older build still deletes permanently.

Rollback: the same entry with `"enabled": false`; the four functions refuse at once. The daily purge, its overdue alert, the data export and the consent erasure do not read the switch, so what is already there is still erased on time.

**Runs in Recently deleted (issue #1684 P3.6, decisions § 3224) — off until its retention line is published.** `move_to_trash('run', …)` (migration `20280501100000`) refuses until `recently_deleted_runs` is on as well as `recently_deleted`. Before it is on:

1. Release `backend@*`, then `worker@*` (it erases the files, and reads trashed runs when health-data consent is withdrawn).
2. Release `web@*` and the phone builds that carry § 3237. Wait until most active phones run one: an older build deletes a run for good, and its Keep on a run deleted elsewhere uploads a run the account skips.
3. Publish the 28-day line for runs in Privacy Policy § 7 (wording below).
4. **Turn it on:** `"recently_deleted_runs"` in `apps/backend/ops/prod_config.json`, with its sign-off link, after `recently_deleted` is on.
5. **Verify:** delete a run with a map and photos on web; the toast links to Recently deleted; restore it and its map, photos and kudos are back. Delete one on the phone in airplane mode, reconnect, and find it there.

Rollback: `"enabled": false`; deletes are permanent again at once and say so, and what is already there can still be restored.

**Privacy Policy § 7 wording, for approval** (`apps/web/src/routes/privacy/+page.svelte`; not changed on this branch). A new item before `ai-connector-trash-retention`:

> **Things you delete** (only once we switch it on): a run, food entry, gym workout, gym routine or session plan you delete is kept in Recently deleted for 28 days, so that you can restore it, then erased with its files. For a run that includes its route, times, photos and heart rate, and the kudos and comments others left on it. Nobody else can see it during that time. It is erased sooner if you delete it for good or delete your account, and the health data in it if you withdraw health-data consent.

<a id="strava-deletes"></a>**Runs deleted on Strava (decisions § 3412): off until Recently deleted is on for runs.** A run the Strava link imported, then deleted on Strava, goes to Recently deleted and is erased 46 hours after Strava's event. Strava's API Policy § 6.3 allows 48 hours, so this should follow the two Recently deleted switches closely. Deletions that arrive while it is off are remembered; the hourly `sweep-strava-deletions` acts on them once it is on. That needs the new backend, and the new worker too if Strava posts to the worker's own receiver, because an older one drops them ([releasing.md](releasing.md)).

1. **Needs first:** `recently_deleted` and `recently_deleted_runs` on; `backend@*`, then `worker@*`; the web release and the phone builds that carry `profileNotifStravaRunRemoved` (an older build words the notice wrongly).
2. **Turn it on.** `"strava_deletes"` in `apps/backend/ops/prod_config.json`, with its sign-off link, in a PR. It has no tester setting.
3. **Verify:** delete an imported test activity on Strava. Within a few minutes the run is in Recently deleted with a date about two days away and there is one notice; two days later it is gone from there too. The worker logs `strava_event: activity deleted on Strava` with `outcome=removed`.

Rollback: `"enabled": false`. New deletions are remembered again; a run already given its two days is still erased.

**Expired data export notice (issue #1638, decisions § 3212): off until most phones know the kind.** `expire_stale_export_jobs()` (migration `20280423100200`) sends `data_export_expired` only while the `data_export_expired_notice` row in `private.feature_flags` is on. Phone builds older than `704d9d7e43` show an unknown kind as "Someone interacted with your activity".

1. **Ship first:** the Android and iOS releases that carry `profileNotifDataExportExpired`, and the web release.
2. **Wait** until most active phones run one of those builds.
3. **Turn it on.** Change `"data_export_expired_notice": { "enabled": false }` in `apps/backend/ops/prod_config.json` to `{ "enabled": true, "signoff": "<link>" }` in a PR.
4. **Verify:** after the next 04:13 UTC run, an account whose export passed 7 days has one inbox line that opens Download my data. Exports that expired while it was off are never announced.

Rollback: the same entry with `"enabled": false`; exports go on expiring, in silence. The stalled notice does not read the switch.

### Sign-up consent from metadata — after the legal memo and owner approval

An email sign-up's 16+ and Terms stamps are written to `user_profiles` from its sign-up metadata when the account is confirmed (`private.stamp_signup_consent()`, migration `20271023000001`, decisions § 2238, #1229). Until then such accounts meet the consent gate again on their first sign-in. The trigger ships closed: no migration writes its flag row, so prod behaves exactly as before.

1. A `legal-researcher` memo on capturing the Art 8 / terms evidence from sign-up metadata, and owner approval of it recorded on #1097.
2. Then add `"signup_consent_from_metadata": { "enabled": true, "signoff": "<link to the sign-off>" }` to `feature_flags` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR; the next `backend@*` release (or a Release Backend dispatch from `main`) applies it and reports `created` / `updated` in its step summary. The same edit with `"enabled": false` is the rollback. Accounts already stamped keep their stamps, and the gate asks anyone who has none.

### AI features beside the Coach — paired flags, one sign-off each

Each ships default off with two halves: a `PUBLIC_*` flag in the web build (`release-web.yml`, [apps/web/deployment.md § fail-closed feature gates](../../apps/web/deployment.md)) and an unprefixed key in the coach Lambda's sops file (`coach_config_keys`). Set both halves together, and only after the sign-off in the right-hand column. Each also needs `PUBLIC_COACH_ENABLED`. The web half goes in `web_env` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) with the sign-off link and takes effect with the next `web@*` release; the guard there refuses an AI flag on with `PUBLIC_COACH_ENABLED` declared off, and notes the Lambda half. The Lambda half is not in that file: no backend release reaches the coach Lambda, so it is still set in the sops file and applied by Terraform.

| Feature | Web flag | Lambda key | Sign-off before flipping |
|---|---|---|---|
| AI plan assistant on `/plans/new` (decisions § 1930) | `PUBLIC_AI_PLAN_ENABLED` | `AI_PLAN_ENABLED` | owner + counsel on superseding § 12 in part; counsel / CISO on the v3 AI-disclosure copy |
| Adjust with AI on `/plans/[id]` and the plan-edit card in the Coach chat (§ 1979 – § 1981, § 2230) | `PUBLIC_AI_PLAN_EDIT_ENABLED` | `AI_PLAN_EDIT_ENABLED` | owner + counsel on § 1979; counsel / CISO on the v4 AI-disclosure copy |
| Log from a photo on `/nutrition/log` (§ 1972 – § 1973) | `PUBLIC_PLATE_PHOTO_ENABLED` | `PLATE_PHOTO_ENABLED` | counsel / CISO on the v5 AI-disclosure copy; owner on the vision spend |
| Coach fuelling handoff to `/nutrition/fuel` (§ 1975) | `PUBLIC_COACH_FUEL_ENABLED` | `COACH_FUEL_ENABLED` | owner + counsel ([race_fueling_plan.md](../features/race_fueling_plan.md) pre-deploy checklist); no new disclosure rung |

The disclosure copy is **not** behind these flags. The disclosure migrations (`20270816000001` v3, `20270825000001` v4, `20270826000003` v5) apply with the next `db push`, and the web and mobile releases that carry them show every bullet up to v5 in the AI disclosure (`AiDisclosureNotice.svelte`, `widgets/ai_disclosure_notice.dart`) and record a v5 acceptance, whatever the flags say. So the v3 – v5 copy sign-offs gate those releases, not only each flag flip.

### Adaptive fitness gate — after the CISO / Security Analyst review

The CTL/ATL/TSB direction gate on the adaptive re-plan (decisions § 144, § 1977) is built on web and mobile and off. Flip `PUBLIC_ADAPTIVE_FITNESS_GATE` (web build, under `web_env` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md)) and `ADAPTIVE_FITNESS_GATE` (the mobile dotenv, [apps/mobile_android/deployment.md](../../apps/mobile_android/deployment.md)) only after the CISO / Security Analyst signs off on health-derived load feeding a prescription. § 1977 records the verification behind the request.

### Weight-based fluid — after the CISO / counsel review

The "Fluid from body weight" toggle on the roadbook and `/nutrition/fuel` (decisions § 1976) is built on web and mobile and off. Off, neither surface reads a body weight, the toggle is hidden, and the flat fluid rate stands whatever `?bw=1` a link carries. Flip `PUBLIC_WEIGHT_FLUID_ENABLED` (web build, under `web_env` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md)) and `WEIGHT_FLUID_ENABLED` (the mobile dotenv, [apps/mobile_android/deployment.md](../../apps/mobile_android/deployment.md)) together, only after its [pre-deploy checklist](../features/race_fueling_plan.md) item lands: the CISO / counsel review of a new Art 9 use of body weight against the health-data consent copy. If the review finds the consent copy lists its uses exhaustively, fuelling is added to it before the flip.

### Retired scraper functions and secrets

[decisions § 2467](../architecture/decisions.md) removed every integration that scraped a third party's website: the `parkrun-import` Edge Function, the parkrun events leg of `race-listings-sync` / `race-listings-sweep`, and the UltraSignup results leg of `race-results-import`. Removing the code does not remove what is deployed: `supabase functions deploy` adds and updates a function but never deletes one, and nothing unsets a secret. So [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) declares them retired — `retired_functions: ["parkrun-import"]` and `retired_function_env: ["PARKRUN_EVENTS_ENABLED", "PARKRUN_USER_AGENT", "ULTRASIGNUP_RESULTS_ENABLED"]` — and the backend release that carries this change retires them automatically: the production sync's **Retired Edge Functions and secrets** stage runs after Deploy Edge Functions in `release-backend.yml`, lists what is deployed or set, and deletes or unsets each name still present.

**Operator check, once, after that release:** read the stage's table in the run's step summary. Each row should read `deleted` / `unset`, or `absent` if it was already gone (a secret that was never set reads `absent`). A dry-run dispatch reads `would delete` / `would unset` and changes nothing.

**Fallback, only if the stage fails** (a `failed` row, or a non-zero `supabase … list`), run by hand against the project, then re-check:

```bash
supabase functions delete parkrun-import --project-ref <ref>
supabase secrets unset PARKRUN_USER_AGENT PARKRUN_EVENTS_ENABLED ULTRASIGNUP_RESULTS_ENABLED --project-ref <ref>
supabase functions list --project-ref <ref>   # no parkrun-import
supabase secrets list --project-ref <ref>     # none of the three
```

Retiring an Edge Function in general: delete its directory and add its name to `retired_functions` in the same PR ([apps/backend/ops/README.md](../../apps/backend/ops/README.md)).

### Security emails — two auth settings, no new secret

The password-changed and new-device notices ([email.md § Security emails](../features/email.md#security-emails)) ship with the code, and the new-device half is live as soon as `20270804000002` applies — it rides the worker's existing `SMTP_HOST` / `APP_BASE_URL`, and its `prune-sign-in-devices` pg_cron is created by the migration. The password-changed half needs two operator settings that `config.toml` does not reach: turn on the **password changed** security notification on the hosted project (Dashboard → Auth → Emails, or the Management API `config/auth` field `mailer_notifications_password_changed_enabled`), and set `APP_BASE_URL` (the web origin) on the `auth-email` function so the notice carries its Reset password button. Neither is a credential. Verify by changing a test account's password and reading the mail.

### RunSignUp race calendar — arm the sweep (one Vault entry)

The RunSignUp legs need no key ([decisions § 1903](../architecture/decisions.md)), but the calendar only fills once the five-minute sweep is armed ([§ 1902](../architecture/decisions.md)). Migration `20270805000002` schedules `race-listings-sweep` and its invoker calls nothing until both Vault secrets exist, so an unarmed deploy is inert rather than broken.

1. The function deploys with every `backend@*` release (its `verify_jwt = false` comes from `config.toml`). `CRON_SECRET` must already be set as a function secret — `refresh-tokens` and `events-refund-sweep` use the same one — and the `cron_secret` Vault entry must exist; both stay operator-held secrets.
2. Add `"race_listings_sweep"` to `cron_urls` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. The next release (or a Release Backend dispatch from `main`) checks `cron_secret` exists by name, creates `race_listings_sweep_url` from the project ref, invokes the sweep once and fails the step unless that first run answers 2xx; the step summary shows the status code. A refused arm says why (no `cron_secret`, no invoker).
3. A `complete: false` in the function's logs (with a `window filled the page` line) means a 14-day window held 500 races — narrow `SWEEP_WINDOW_DAYS`.

### Club verification re-check — arm the schedule (one Vault entry)

Migration `20271120000004` schedules `club-verification-recheck` hourly ([decisions § 2398](../architecture/decisions.md)); its invoker calls nothing until both Vault secrets exist, so verified clubs are simply not re-checked until this is done. The owner-facing `club-verification` function needs nothing beyond the deploy.

1. Both functions deploy with every `backend@*` release (the re-check's `verify_jwt = false` comes from `config.toml`). `CRON_SECRET` is the same function secret the other sweeps use.
2. Add `"club_verification_recheck"` to `cron_urls` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. The next release creates `club_verification_recheck_url`, invokes the re-check once and fails the step unless it answers 2xx; its `checked` / `verified` / `failed` / `lapsed` / `skipped` counts are in the function's logs.

The email proof needs no new credential: it rides the worker's existing SMTP transport and `APP_BASE_URL`.

### NPS park closures — an NPS key, then arm the schedule (one Vault entry)

Migration `20271214131303` schedules `park-closures-sweep` daily at 11:41 UTC ([decisions § 2454](../architecture/decisions.md)): it reads NPS alerts for every active National Park Service park with a course and flags courses for review at `/admin/park-alerts`. It closes a course only with the flag in step 5 on, and reopens one closed for an alert only with the flag in step 4 on. Two gates, both fail-closed: the invoker calls nothing until its Vault URL exists, and the function asks NPS nothing (and logs `NPS_API_KEY is not set`) until the key exists.

1. **Pre-deploy (going live, not the code):** request an NPS Data API key at <https://www.nps.gov/subjects/developer/get-started.htm> under the operator's account, and set it as a function secret (`supabase secrets set NPS_API_KEY=...`); it is a credential, so it stays out of `prod_config.json`. NPS allows 1,000 requests an hour per key; the sweep makes one request per ten parks a day.
2. Add `"park_closures_sweep"` to `cron_urls` in [`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md) in a PR. The next release creates `park_closures_sweep_url`, invokes the sweep once and fails the step unless it answers 2xx (it does without the key too: `{ "configured": false }`). Its `parks` / `requests` / `alerts` / `flagged` / `closed` / `would_close` / `reopened` / `would_reopen` / `failed_parks` counts are in the function's logs; a 502 means NPS failed for some parks and nothing was recorded for them.
3. Nothing reaches the sweep until a park with `agency: "nps"` and its `nps_park_code` is loaded (none is yet; Pocahontas is a state park).
4. **Automatic reopening** is off (`park_course_alert_reopen`, [decisions § 3207](../architecture/decisions.md)). Leave it off until `/admin/park-alerts/activity` has shown a few courses under "Would have reopened" and each was right, then set it to `"enabled": true` with a sign-off link in `prod_config.json`. Turning it on also reopens the courses already listed there whose alert is still over.
5. **Automatic closing** is off (`park_course_alert_close`, [decisions § 3268](../architecture/decisions.md)). With it off the sweep only stamps `park_course_nps_alerts.close_ready_at` on a flag it would have closed a course for and counts it as `would_close` in its log; the flag stays in the queue at `/admin/park-alerts`. **Pre-deploy sign-off:** counsel's answer on citing a land manager on a course page ([park_closure_feeds.md § Needs counsel or an agreement](../features/park_closure_feeds.md)), and a look at each flag stamped so far (*Would have closed* at `/admin/park-alerts/activity`, over 365 days; decisions § 3344) to confirm it was a closure a person would have made. Then set it to `"enabled": true` with the sign-off link in `prod_config.json`, with step 4 on first or in the same change, so a course closed this way reopens when its alert ends. Turning it on closes, at the next sweep, the open courses whose stamped flag is still pending and listed.
6. **Forest Service site status** is off (`park_closures_usfs_sites`, [decisions § 3287](../architecture/decisions.md)). It needs no key. Set it to `"enabled": true` in `prod_config.json` in a PR to have the same daily run read the Forest Service's recreation-site layer for each `usfs` park; its counts come back under `usfs` in the sweep's answer, and its flags are for review only. A course closed from one reopens under the flag in step 4, as an NPS one does. The schedule in step 2 must be armed for it to run.

### Rights-holder requests and Terms § 4 — counsel reviews the Terms change before deploy

A rights holder's request on a park course (`rights_holder_request`, [park_courses.md § Reports and closures](../features/park_courses.md#reports-and-closures), decisions § 2469, migrations `20271220002469` + `20271220012469`) has no flag: the reason, its required email, its exemption from the per-course cap and its two-business-day deadline on `/admin/reports` ship with the next `backend@*` and `web@*` releases and the next store build. The same web release carries the Terms change that names the channel: § 4 becomes "Copyright and trade mark complaints", takes trade mark, event-name and course-data complaints at `dmca@threkir.com` or through the course page's report form, promises to acknowledge a request within two business days (an acknowledgement, not an answer or a resolution: owner, 2026-11-11), and says park course and segment times are not any event's results.

1. **Pre-deploy (counsel):** counsel reviews the Terms § 4 change on `/terms` (`apps/web/src/routes/terms/+page.svelte`, English only: the page has no catalogue) and the form copy in every locale (`parks.report.reasonRightsHolder*`, `parks.report.emailHintRequired`, the mobile `parkCourseReport*RightsHolder*` ARB keys) before the `web@*` release that carries them. Hold that release, or revert the Terms paragraph, until the sign-off is linked on #1097.
2. **Owner:** confirm `dmca@threkir.com` is monitored for trade mark complaints as well as copyright notices, and that someone acknowledges a rights-holder request within two business days (the "Acknowledge by" date on the queue; the full answer can follow) (the queue counts Monday to Friday in UTC, holidays not counted out).

### Replying to a park course report

The rule for every hand reply to a park course report, whatever its reason (decisions § 2469 and § 3631; how the report arrives: [park_courses.md § Reports and closures](../features/park_courses.md#reports-and-closures)).

**The address is unverified.** `reports.contact_email` is whatever the reporter typed into the form. Nothing confirms it, and a report can be filed signed out, so it may be mistyped or belong to somebody who never filed anything. Treat every reply as mail that a stranger may read.

1. **Reply only from the report.** Open the report on `/admin/reports` and start the reply from its own contact link, which opens a new message to that one address. Do not reply from memory, from a forwarded copy, or to an address given anywhere else (a later email, a social message, a phone call). One recipient: no Cc, no Bcc.
2. **Say two things and nothing else:** that the report was received, and what was done about the course (closed, reopened, changed, or left as it is, with the reason in a sentence). A rights-holder request gets its acknowledgement by the "Acknowledge by" date and the outcome when there is one.
3. **Never include** anything about an account (whether the address has one, a name, runs, times, membership), any other report on the course or who filed it, or anything about another person. Do not quote the report's notes back: if the address is not the reporter's, the notes are somebody else's words.
4. **If the reply is answered with a request for more** (account data, a correction, a deletion), that is a data request and goes through [data-subject-rights.md](../compliance/data-subject-rights.md), where the person's identity is checked. A reply to a course report is never the place to answer it.
5. **Never add the address to any list:** no contact list, mailing list, spreadsheet, note or CRM, and no later mail about anything but this report.
6. **Close the report when it is done** (Mark reviewed, Dismiss, or closing the course, which marks the course's pending reports reviewed). The address is cleared 30 days after that (`private.report_contact_retention()`, applied by `private.purge_stale_reports` to a report that is `reviewed` or `dismissed` and not on legal hold, counted from `reviewed_at`); the report itself keeps its own retention window. A report left pending keeps its address until it is closed, so do not leave an answered one open. A signed-in reporter's address also goes when their account is deleted.

### Lambda secrets — one apply, before the next web deploy

[decisions § 1671](../architecture/decisions.md) moved the coach and
generate-route credentials out of their Lambda environments and into a KMS
ciphertext the handler decrypts at cold start. The code is on `main` and the
guard enforces it; the change is **unapplied and unplanned** — no lane in this
repo holds AWS credentials, so `terraform plan` has never run against real
state. Do this under the operator's own SSO profile, preview first:

1. `terraform plan` in `infra/envs/preview`. Expect two new
   `aws_kms_ciphertext` resources and, on `threkir-web-preview-coach` and
   `-generate-route`, `ANTHROPIC_API_KEY` / `SUPABASE_SECRET_KEY` /
   `OPENAI_API_KEY` / `GRAPHHOPPER_API_KEY` / `GRAPH_CYCLE_API_KEY` **leaving**
   the environment and `SECRETS_CIPHERTEXT` + `SECRETS_CONTEXT` arriving.
   `kms_key_arn` must NOT appear on any function — that is a different design
   and it hands the plaintext back (§ 1021 and claim 9 in
   `scripts/check_infra_iam.mjs`).
2. Apply, then deploy the matching web bundle. **Order matters in one
   direction only**: the new code refuses to serve without a bag, so applying
   before the code lands is safe (the old code ignores the blob) and shipping
   the code before the apply is a 503 on `/api/coach` and
   `/api/routes/generate` until the apply completes.
3. Verify the environment no longer carries a key:
   `aws lambda get-function-configuration --function-name threkir-web-preview-coach --query 'Environment.Variables' | grep -c API_KEY` must be `0`.
4. Verify the decrypt works end to end — one `/api/coach` turn on a cold
   container. An `AccessDeniedException` in the function's log means the
   execution role lost its `kms:Decrypt` on the env's secrets CMK.
5. Repeat for `prod`. Rotating a secret afterwards is
   `AWS_PROFILE=threkir sops ../infra-secrets/threkir/<env>.sops.yaml` **plus a re-apply** — the blob is a resource, so a function holding the old one
   decrypts the old value.

### Legal pages — before public launch

The legal pages (`/privacy`, `/terms`, `/cookie-notice`, `/health-data-notice`, plus the
store-facing `/delete-account` instructions page — decisions §247) are complete text
(decisions §243); what remains is operator work, not code:

1. Counsel review of the four pages (plus the docs under `docs/compliance/`).
2. ~~Fill the operator facts in `apps/web/src/lib/legal/operator.ts`~~ — **decided 2026-10-06**
   (issue #1061, M6): governing law is Virginia; no postal address is published and no Art 27 EU / UK
   representative is appointed, recorded as `NOT_PROVIDED` so the pages state it rather than showing
   "pending". Counsel review (item 1) covers this decision too.
3. Art 27 EU + UK representatives — **optional, not appointed** (see item 2). If the EU or UK
   becomes a launch market, appoint them (vendors + process in
   [docs/compliance/eu-representative.md](../compliance/eu-representative.md)) and replace the
   `NOT_PROVIDED` values in the same file. Until then, consider excluding EU / UK countries from App
   Store Connect and Play availability.
4. Create the `dmca@threkir.com` mailbox/alias and register the DMCA agent with the US Copyright
   Office (the Terms already name the address).
5. Confirm each sub-processor DPA is executed (list in
   [docs/compliance/sub-processors.md](../compliance/sub-processors.md)).
6. Enter `https://threkir.com/delete-account` as the **Delete account URL** in the Play Console
   Data safety form (and as the account-deletion link in App Store Connect). The page is live and
   pinned by `tests-e2e/legal/pages.spec.ts`; this item is just the console data entry.
