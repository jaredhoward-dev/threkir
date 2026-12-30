# Sub-processor changelog

The list of processors that handle personal data on behalf of Threkir
evolves as we add features. Per GDPR Art 28(2), the data subject has
the right to object to a new sub-processor before it goes live. This
public changelog is the disclosure mechanism — every addition,
replacement, or material region change to a sub-processor must land
here at least **30 days before activation** in production.

If you object to a planned change you can:

1. Email `privacy@threkir.com` ([live](mailto:privacy@threkir.com))
   before the activation date listed below — we will pause the rollout
   while we discuss your case.
2. Delete your account via Settings → Account → Delete account (in the
   mobile app: the You tab → Account → Delete account) before
   the activation date if no acceptable accommodation can be reached.

The current canonical sub-processor list lives at
[`sub-processors.md`](sub-processors.md). This file is the **history**;
the other file is the **snapshot**.

---

## 2026-05-26 — Initial publication

Baseline list as of 2026-05-26 — this is the snapshot any user who
created an account before today has tacitly accepted. Future entries
will diff against this baseline.

- **Supabase** — Postgres + Auth + Storage. Hosting region documented
  in [`sub-processors.md`](sub-processors.md). DPA:
  <https://supabase.com/legal/dpa>.
- **AWS** — S3 + CloudFront + Lambda + Route 53 (web hosting) +
  CloudWatch (logs). DPA: <https://aws.amazon.com/agreement/>.
- **Fly.io** — Go job worker + OSRM map-matching. Map-match jobs see
  GPS tracks transit. DPA: <https://fly.io/legal/dpa/>.
- **Anthropic** — primary AI Coach provider. DPA:
  <https://www.anthropic.com/legal/dpa>.
- **OpenAI** — fallback AI Coach provider when `COACH_PROVIDER=openai`.
  DPA: <https://openai.com/policies/data-processing-addendum>.
- **MapTiler** — base-map tiles + place search. IP + viewport per tile
  fetch. DPA: <https://www.maptiler.com/data-protection/>.
- **Open-Meteo** — elevation API for route building. Swiss controller
  (EU adequacy). Terms: <https://open-meteo.com/en/terms>.
- **Sentry** — error monitoring (US default). Consent-gated on the
  web; opt-out toggle in Settings (see roadmap). DPA:
  <https://sentry.io/legal/dpa/>.
- **RevenueCat** — subscription receipt validation. Forwards Stripe /
  App Store / Play receipts. DPA:
  <https://www.revenuecat.com/dpa/>.
- **Stripe / Apple IAP / Google Play Billing** — payment processors
  (downstream of RevenueCat). Stripe DPA:
  <https://stripe.com/legal/dpa>.
- **Strava / parkrun / Garmin Connect** — third-party integrations
  invoked only when the user explicitly connects them. OAuth scope is
  read-only for activity history.
- **Health Connect (Android) / HealthKit (iOS)** — on-device system
  services. Data lives on the device; we read only when the user opts
  in to the importer surface.
- **Google / Apple Sign-In** — federated identity providers (OAuth
  callback only; no data is shared with Google / Apple beyond what
  their respective sign-in flows require).
- **Supabase Auth email provider** — transactional emails (sign-up
  confirmations, password resets). Provider identity + region pinned
  in [`sub-processors.md`](sub-processors.md).

---

## 2026-06-09 — GraphHopper (self-hosted routing engine) — added (no new sub-processor)

* **What changes**: distance-targeted route-loop generation (`/api/routes/generate`, decisions §575) is served by a **self-hosted GraphHopper `round_trip` engine** running on our existing **Fly.io** infrastructure — the sibling of the self-hosted OSRM map-matcher. **No new third-party sub-processor is introduced**: the only processor in the chain is Fly.io, already disclosed since the 2026-05-26 baseline. Logged here for a complete audit trail, not as an Art 28(2) addition requiring the 30-day objection window.
* **Why**: the in-browser radius-bisect loop heuristic overshot the target distance on lopsided road networks; GraphHopper's `round_trip` hits the requested distance per engine call.
* **Activation date**: n/a — no new sub-processor, so no objection window applies. The feature ships on the normal release cadence.
* **Data categories affected**: route start lat/lng + target distance. **No data egress** — `GRAPHHOPPER_URL` is a server-only env (never `PUBLIC_`), so the browser never reaches the engine and the coordinates stay inside our infra (same posture as the self-hosted OSRM map-matcher).
* **Region**: `lhr` (London) — same Fly.io primary region as OSRM + the Go worker.
* **DPA**: Covered by the existing Fly.io DPA (<https://fly.io/legal/dpa/>); GraphHopper itself processes nothing on our behalf — we self-host it.
* **Opt-out path**: n/a — server-side route building, no personal-data egress; when the engine is unconfigured/down the client falls back to the in-browser OSRM heuristic.

---

## 2026-06-10 — graph_cycle map sidecar (self-hosted routing engine) — added (no new sub-processor)

* **What changes**: the v3 graph-cycle loop generator (`/api/routes/generate`, decisions §575) is served by a **self-hosted Go map sidecar** (`apps/graph_cycle`) running on our existing **Fly.io** infrastructure — a sibling of the self-hosted OSRM map-matcher + the GraphHopper engine. It parses the same regional OSM PBF into an in-memory foot graph and searches it for clean loops; `handleGenerate` tries it ahead of GraphHopper `round_trip`. **No new third-party sub-processor is introduced**: the only processor in the chain is Fly.io, disclosed since the 2026-05-26 baseline. Logged for a complete audit trail, not as an Art 28(2) addition requiring the 30-day objection window.
* **Why**: geometric generators (the retired v2 polygon path + `round_trip`) can't trace the neighbourhood loop on irregular street grids; the sidecar searches the real foot graph and finds it (decisions §575 amendment).
* **Activation date**: n/a — no new sub-processor, so no objection window applies. Ships on the normal release cadence once deployed.
* **Data categories affected**: route start lat/lng + target distance. **No data egress** — `GRAPH_CYCLE_URL` is a server-only env (never `PUBLIC_`), so the browser never reaches the sidecar and the coordinates stay inside our infra (same posture as the self-hosted OSRM + GraphHopper engines).
* **Region**: `lhr` (London) — same Fly.io primary region as OSRM, GraphHopper, + the Go worker.
* **DPA**: Covered by the existing Fly.io DPA (<https://fly.io/legal/dpa/>); the sidecar is our own code self-hosted — it processes nothing on our behalf as a third party.
* **Opt-out path**: n/a — server-side route building, no personal-data egress; when the sidecar is unconfigured/down the handler falls back to GraphHopper round_trip, then the in-browser OSRM heuristic.

---

## 2026-10-15 — Anthropic — new data category (no new sub-processor)

* **What changes**: Pro runners who use the plate-photo logger send one photo of a meal per request to Anthropic, which proposes food-diary entries.
* **Why**: photo-of-plate food logging (issue #1168 item 9, decisions § 1972).
* **Activation date**: not before the counsel / CISO sign-off on the v5 AI-disclosure copy; the feature ships default-off behind `PUBLIC_PLATE_PHOTO_ENABLED` / `PLATE_PHOTO_ENABLED`.
* **Data categories affected**: meal photographs (location and camera metadata stripped on the device and the server first; never stored by Threkir).
* **Region**: us-east-1 (unchanged).
* **DPA**: <https://www.anthropic.com/legal/data-processing-addendum> (unchanged).
* **Opt-out path**: don't use the plate-photo logger; consent is AI disclosure v5, withdrawable in Settings → Account.

---

## 2026-10-21 — Anthropic — new data categories disclosed (no new sub-processor)

* **What changes**: the AI Coach's context now names, in a new consent version, two data categories it had already been sending without any disclosure: a summary of the runner's recent gym sessions, and (only with health-data consent) a 7-day nutrition summary. Runners who accepted an earlier AI disclosure stop sending both until they accept v6; their Coach keeps working on the rest. The disclosure also names units, the weekly distance goal and the Coach personality, which the Coach already received and keeps receiving under earlier acceptances. Raw resting / max HR are withheld below v6 too, and the display name is no longer sent to the Coach at all (decisions § 2229).
* **Why**: the consent copy did not describe what the Coach sends (issue #1217, decisions § 2218).
* **Activation date**: the deploy that carries v6, after the owner's sign-off on 2026-10-22 (no counsel retained; the memo above is the review). Until this change deploys, prod keeps sending both categories under v1-v5 acceptances, as it has since the multi-modal work; the deploy itself stops that for every runner below v6, so the sign-off is worth doing promptly.
* **Data categories affected**: gym-session summaries (date, session name, exercise and set counts, total volume); 7-day nutrition summary (days logged, average calories, protein, carbs, fat), Art. 9 health data gated on health-data consent.
* **Region**: us-east-1 (unchanged).
* **DPA**: <https://www.anthropic.com/legal/data-processing-addendum> (unchanged).
* **Opt-out path**: don't accept AI disclosure v6 (the Coach still works without these categories); withdraw AI consent or health-data consent in Settings → Account.
* **Assessment (2026-10-22)**: the pre-v6 sending is assessed as a lawful-basis and transparency gap, not a personal data breach: it was an intended disclosure to a contracted processor, with no security failure, so Art 33/34 is not triggered. Gym summaries were sent from 2026-06-03, the nutrition summary (with health-data consent) from 2026-06-03, and units, goal, personality, display name and resting / max HR from 2026-05-03. Anthropic deletes API inputs within 30 days. Record: the 2026-10-22 entry in [`assessments.md`](assessments.md); memo `reviews/legal-ai-disclosure-v6.md`.

---

## Template for future entries

```
## YYYY-MM-DD — <Provider name> — <added | removed | replaced | region-change>

* **What changes**: <one-line description>
* **Why**: <product / cost / compliance reason>
* **Activation date**: <YYYY-MM-DD, at least 30 days after this entry>
* **Data categories affected**: <run tracks / chat history / push tokens / ...>
* **Region**: <provider region>
* **DPA**: <URL>
* **Opt-out path**: <feature toggle / account deletion / "no opt-out — strictly necessary">
```

---

Last updated 2026-05-26. The audit trail of edits to this file is the
git history of `docs/compliance/sub-processor-changelog.md`. If you
need a notarised log of changes prior to a specific date, email
`privacy@threkir.com`.

---

## 2026-11-02 — MapTiler — new data category; AWS Open Data Terrain Tiles — conditional fallback (no new sub-processor in threkir.com production)

* **What changes**: the 3D course preview on routes, races and runs loads elevation tiles along the course it shows. With a MapTiler key configured (production) they come from MapTiler's `terrain-rgb-v2` tileset — the same provider, the same IP + tile-coordinate data as the basemap. With no key (self-hosted / local / keyless builds; the release build refuses to ship without one) they come from the AWS Open Data Terrain Tiles bucket `elevation-tiles-prod.s3.amazonaws.com`.
* **Why**: a free 3D fly-over of a course (issue #1270, decisions § 2251).
* **Activation date**: the release that ships the preview. No objection window applies to the MapTiler change (an existing sub-processor, an existing data category). The AWS Open Data rung is not reachable from threkir.com production; if a deploy is ever configured keyless, list it here 30 days before that deploy and get the CISO / Security Analyst classification first.
* **Data categories affected**: requester IP and the tile coordinates of the course on screen (which locate the course, not the viewer). No account id, no track upload — tiles are requested by coordinate only.
* **Region**: MapTiler EU + global edge (unchanged); AWS us-east-1 for the keyless rung.
* **DPA**: MapTiler unchanged. The AWS Open Data bucket is a public request outside our AWS account, so no DPA applies; see [`sub-processors.md`](sub-processors.md).
* **Opt-out path**: don't accept the cookie banner and don't tap "Load map" in the preview — like every map, it loads nothing before one of the two.

---

## 2026-11-04 — MapTiler / AWS Open Data Terrain Tiles — the 3D course preview reaches logged-out visitors (no new sub-processor, no new data category)

* **What changes**: "Preview in 3D" is also offered on the public route share page `/share/route/[id]` (issue #1282), so a visitor without an account can now cause the elevation-tile requests the 2026-11-02 entry describes. Same providers, same data (requester IP + the tile coordinates of the course on screen).
* **Gate**: stricter than the signed-in surfaces. The dialog always shows its "Load preview" card on this page, even when the cookie banner was accepted; nothing is requested before that tap. *Corrected 2026-11-04 (decisions § 2337):* this entry first said the page's 2D map already worked this way. It didn't: with the banner accepted, the 2D map skipped its "Load map" card and rendered blank. Since PR #1289, the 2D map on both share pages (`/share/run/[id]`, `/share/route/[id]`) also waits for its own "Load map" tap on every view, banner or no banner, and nothing is requested before that tap. The course it draws is the privacy-clipped line the page already shows (`clip_route_for_viewer`), and the page offers no video export.
* **Activation date**: the release that ships it. No objection window applies (existing sub-processors, existing data category). **CISO / Security Analyst to confirm before release**, since it extends a third-party request to an unauthenticated audience.
* **Opt-out path**: don't tap "Load preview" (or "Load map" for the 2D map).

## 2026-11-04 — Anthropic — every single-shot AI prompt is now listed field by field (no new sub-processor, no new data category)

* **What changes**: the Anthropic row in [`sub-processors.md`](sub-processors.md) listed the AI Coach payload in full but the other prompts only in part, or not at all. It now lists, field by field, what route-describe, route-request, plan-request, season-request, plan-edit and plate-photo send, read from each prompt's own builder (`AI_PROMPT_DISCLOSURES`, decisions § 2338), so a prompt that gains a field fails CI until the row names it. Three corrections to what was sent or listed:
  * **route-describe** sends a route's name only when the viewer owns the route or it is public. Before this release it sent the name of any route the viewer could open, including a club-mate's or a route shared with them. It also sends the viewer's distance unit and the name of their language, so the paragraph comes back in both. It does not send the route's distance band, which the previous wording listed. The route's coordinates stay on the server; only the shape derived from them is sent.
  * **route-request** no longer sends a typed or map-picked start point. The builder labelled such a start with its coordinates to four decimals, and that label went to Anthropic as the "place label", although the consent copy says "never your precise coordinates".
  * **plate-photo** also sends the optional note the runner adds to a meal photo, which the row did not list.
* **Gate**: unchanged. Each request is refused without the AI disclosure version its prompt requires, and every prompt falls back to the non-AI path when the model is not called.
* **Activation date**: the release that ships PR #1289. No objection window applies (existing sub-processor, existing features, and each change sends less or is now listed). **Security Analyst / CISO to confirm before release** that the consent bullets cover each listed field (route-AI disclosure v2 does not name the unit or the language, the plan bullets do not name the current date, the plan-edit bullet names dates, types and distances but not durations, phases, weekly distance or completion state, and the plate-photo bullet does not name the note), and to decide whether the start coordinates route-request sent before this release need any further action.
* **Opt-out path**: don't use the AI route, plan and plate-photo features; withdraw AI consent in Settings → Account.

## 2026-11-06 — MapTiler — DPA confirmed (no new sub-processor, no new data category)

* **What changes**: the register's MapTiler row linked MapTiler's privacy policy, not a DPA, and the 2026-11-04 legal review read that policy as making MapTiler an independent controller of its request logs. MapTiler Support has since sent its standard Data Processing Agreement (effective 2026-03-24), which forms part of the MapTiler Terms of Service by online acceptance. Under it MapTiler AG is our **processor** for the end-user IP addresses it receives with each tile request. Support also says MapTiler stores no end-user data, and that IPs are held at the CDN for about 20 minutes so the service can work. The privacy policy's statement that a DPA is held on file is now accurate for MapTiler.
* **Region**: MapTiler AG, Switzerland (EU adequacy). MapTiler's own sub-processors include Cloudflare (CDN, global / US) and Google Cloud (EU and US), both under the EU-US Data Privacy Framework or SCCs.
* **Activation date**: none; this records the existing relationship.
* **DPA**: MapTiler standard DPA, copy on file. A countersigned copy is available only on a paid plan, through sales@maptiler.com.
* **Opt-out path**: unchanged; see the MapTiler row in [`sub-processors.md`](sub-processors.md).

## 2026-11-10 — parkrun and UltraSignup — removed (no new sub-processor, two data flows end)

* **What changes**: the parkrun results import and the UltraSignup results import are removed, with the parkrun upcoming-events feed, because each scraped a third party's website ([decisions § 2467](../architecture/decisions.md)). From the release that carries this change, no request reaches parkrun with a runner's athlete number, and none reaches UltraSignup with a runner's name. The parkrun row is removed from [`sub-processors.md`](sub-processors.md); the UltraSignup results flow had no row there.
* **Data**: migration `20271216170001` deletes every `integrations` row with provider `parkrun` (placeholders with no token or identifier) or `ultrasignup` (the linked UltraSignup person id and the name it was found under). Runs a runner already imported stay in their account; they are the runner's own data. `user_profiles.parkrun_number` stays, for the on-device parkrun barcode, which contacts no one.
* **Activation date**: the backend release that carries the migration. No objection window applies: a removal adds no processor and sends less. The same release deletes the deployed `parkrun-import` function and unsets its secrets ([deployment.md § Retired scraper functions and secrets](../ops/deployment.md#retired-scraper-functions-and-secrets)).
* **Opt-out path**: none needed. The privacy page's copy about the two imports is removed in the same change; **CISO / counsel to confirm** the published Privacy Policy no longer describes either flow.

## Planned — Anthropic — new data category: the coach assistant (no new sub-processor)

* **What changes**: a coach can ask the AI for a draft message to an athlete they coach (issue #1215 Phase 4). With the athlete's own consent on that coaching link, the athlete's recent messages with the coach, their current plan with the next two weeks of workouts, and their 10 most recent activities go to Anthropic, with what the coach types. This is a third party's data processed at the coach's request, which no earlier entry covers. The field list is the coach-assist entry of the Anthropic row in [`sub-processors.md`](sub-processors.md).
* **Gate**: built and off. Both halves of the flag (`PUBLIC_COACH_ASSIST_ENABLED`, `COACH_ASSIST_ENABLED`) stay unset until the CISO + counsel sign-off and the DPIA section ([dpia.md](dpia.md#coach-assistant-issue-1215-phase-4)) are complete. Every call also needs the coach's AI disclosure v7 and the athlete's per-link consent.
* **Activation date**: not set. It is at least 30 days after this entry is published, per the notice period above.
* **Opt-out path**: athletes leave "Let {coach} use AI assistance" off on /coaching (the default) or turn it off; coaches don't use the assistant.

## AI assistants a runner connects (Claude connector) — a disclosure at the runner's direction (no new sub-processor)

* **What changes**: a runner can connect Threkir to Claude, or another assistant that speaks the Model Context Protocol, through the `mcp` Edge Function (issue #1650, decisions § 3031). After the runner approves the connection on Threkir's consent screen, the assistant can read run summaries (date, activity type, distance, duration, pace, elevation gain, DNF), weekly totals, the current training plan and its upcoming workouts (widened by the next entry), the races the runner trains for, personal records, and follow-along session plans and completed sessions. It never receives GPS tracks or coordinates, heart rate, run notes, Apple Health or Health Connect data, or payment data. Every read runs as the runner under RLS; the function holds no secret key.
* **Why it is not a sub-processor**: the runner, not Threkir, chooses to send this data, and the assistant's provider (Anthropic, for Claude) handles it under the runner's own agreement with that provider, not a DPA with us. Threkir answers only the assistant's requests on the runner's behalf. **CISO / counsel to confirm this classification**, and whether exercise data reaching the assistant needs anything beyond the consent screen (GDPR Art 9 and Washington's My Health My Data Act both treat some activity data as health data), before the connector is turned on.
* **Gate**: on. `MCP_CONNECTOR_ENABLED` is on in production after the owner + CISO + counsel sign-off (https://github.com/jaredhoward-dev/threkir/issues/1650#issuecomment-7871055079) on the consent screen and the Privacy Policy section (§ 5, "AI assistants you connect"). The food log reads and every write tool stay off behind their own flags, each with its own entry below.
* **Activation date**: live. Not a sub-processor, so the sub-processor notice period does not apply; the runner approves each connection on the consent screen, which names everything below, and gets an email when an app is connected.
* **Opt-out path**: don't connect an assistant; disconnect it under Settings → Integrations → Connected apps, which ends its access at once; deleting the account ends every connection.

## AI assistants a runner connects — plan notes and steps, past workouts, paused plans (no new sub-processor)

* **What changes**: `get_training_plan` also returns each planned workout's notes and structured steps, past workouts with whether they were done, skipped or missed, which of the runner's runs completed each, paused plans, and whether the runner, a coach or a template wrote the plan (issue #1672, decisions § 3105). Notes may be a coach's or a template author's words; no name or id of that person is sent.
* **Heart rate stays out**: the `target_hr_*` columns are not read, steps are rebuilt from known keys only, and a note or pace zone that mentions heart rate in any of the seven app languages is withheld whole, whatever the runner's health-data consent. A bare number with no heart-rate word ("stay under 150") cannot be told from any other figure and is sent: **CISO / counsel to confirm** that this is acceptable.
* **Excluded sources stay out**: a workout completed by an Apple Health, Health Connect, Strava or Garmin run says it was completed by an activity the assistant cannot read, with no id, date or distance.
* **Gate**: the owner approved reading notes and steps on 2026-12-20. The consent screen, the Privacy Policy and the Consumer Health Data notice name them in the same change. A runner who connected before it approved narrower wording: since migration `20280410100000` their app is refused notes, steps and everything else that wording did not list until they approve it again (decisions § 3189).
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — saved meals and recipes (no new sub-processor)

* **What changes** (issue #1684 P5.7, decisions § 3228): with `mcp_saved_meals` on, and only with health-data consent, a connected assistant reads the runner's own saved meals and recipes: name, usual meal, how many foods, servings, one serving's calories, protein, carbs and fat, and whether an amount is an estimate. While food logging is on as well, it can log one to the runner's food log, where the entry's food names reach it as `log_food`'s do. Opening one (`get_saved_meal`) also gives each food's name, amounts and quantity. With `mcp_own_data_write` on too, and at the edit level, it can ask to change one, which the runner approves or refuses in Threkir (decisions § 3235). It cannot make or delete a saved meal.
* **What stays out**: the list does not name the foods inside a saved meal, only opening one does, and a meal or food name that mentions heart rate is held back.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen, the Privacy Policy and the Consumer Health Data notice already name saved meals and recipes (decisions § 3157).
* **Activation date**: not set.
* **Opt-out path**: withdraw health-data consent, or disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — display settings (no new sub-processor)

* **What changes** (issue #1684 P5.9, decisions § 3269): with `mcp_settings` on, a connected assistant reads five display settings (distance unit, pace format, weight unit, first day of the week, default activity) and, for an app the runner lets edit, asks to change one. Nothing changes until the runner approves the request in Threkir, where they can also undo it.
* **Nothing else of the settings**: privacy, sharing, safety, notification, health, payment and account settings, and anything set per device, are neither read nor changed; the database refuses each by name. The weight unit is a unit, never a weight.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen already names "your units, first day of the week and default activity" (decisions § 3157); no wording was added.
* **Activation date**: not set.

## Planned — AI assistants a runner connects — saved routes (no new sub-processor)

* **What changes** (issue #1684 P5.5, decisions § 3218): with `mcp_saved_routes` on, a connected assistant reads the name and distance of the runner's own saved routes, and nothing else about them. Once the runner lets that app edit, which is not possible yet, it can also rename a route only the runner can see and link one of their runs to a route.
* **Never where a route is**: no line, start, coordinate, description, tag or map link is returned. A name holding coordinates, a map code or a link is held back, as is one that mentions heart rate. A place or street the runner put in a name is part of the name and does reach the assistant.
* **Excluded sources stay out**: a run from Apple Health, Health Connect, Strava or Garmin cannot be linked by an assistant.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen and the Privacy Policy already name saved routes, by name and distance (decisions § 3157).
* **Activation date**: not set.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — readiness, training load, badges, streaks and challenges (no new sub-processor)

* **What changes** (issue #1684 P5.1 and P5.10, decisions § 3203): with `mcp_training_load_read` on, a connected assistant reads the runner's readiness score and training load figures (only with health-data consent; never the heart rate behind them), their badges and streaks, and the challenges they joined with their own progress and place. A challenge's title and description may have been written by another runner; no other runner's name or progress is returned.
* **Excluded sources stay out**: Apple Health, Health Connect, Strava and Garmin activities are left out of the figures, and the reply says that some were, how many badges rest on them, and which challenge one counts toward.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen, the Privacy Policy and the Consumer Health Data notice already name these reads (decisions § 3157).
* **Activation date**: not set.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once; withdrawing health-data consent stops the readiness and training load reads alone.

## Planned — AI assistants a runner connects — shoes and bikes (no new sub-processor)

* **What changes** (issue #1684 P5.4, decisions § 3198): with the `mcp_gear` flag on, a connected assistant reads the runner's shoes and bikes (kind, name, brand, model, the date they got it, whether it is retired, the target distance, and the distance and run count each has covered) through `list_gear`, and, after the runner says yes in the chat, adds one (`add_gear`). The distance and run count never include an activity from Strava, Garmin, Apple Health or Health Connect, which a connected assistant does not receive; an item that carries one is marked as leaving some runs out, with no count and no distance. With a second flag, `mcp_gear_edit`, it can also retire an item or bring it back (`retire_gear`) and put one on or take it off one of the runner's own runs (`tag_run_gear`); each reply says how to undo it. It cannot delete an item, read or write its notes, or set the default for new runs. No health data is involved.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: all four are built and off. `mcp_gear` is off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off; the consent screen (`oauthConsent.canMore`, `oauthConsent.changeGear`), the Privacy Policy (`ai-connector-more-reads`, `ai-connector-writes-gear`) and the Consumer Health Data notice name the read and the add on `main`, each only once switched on; no web release carries that wording yet and no notice of it has been sent. `mcp_gear_edit` is off too: the Privacy Policy (`ai-connector-edits`) allows retiring and tagging only for an assistant the runner gave the editing level, which `private.mcp_gear_edit_caller()` checks.
* **Activation date**: not set. `mcp_gear` waits for a web release carrying the wording and 30 days from the notice of it; `mcp_gear_edit` follows editing and deleting (issue #1684 P6.2).
* **Opt-out path**: don't ask the assistant to change shoes or bikes; disconnect it under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — goals (no new sub-processor)

* **What changes** (issue #1672 B5 and C5, decisions § 3119): a connected assistant reads the runner's goals: the weekly distance goal, the other run goals (period, title, targets) and each active or paused plan's goal race and target time (`get_goals`). With the `mcp_goal_write` flag on, and after the runner says yes in the chat, it can set, change or remove the weekly distance goal and the other run goals (`set_goals`); each reply says how to undo it. It cannot change a plan's goal race or target time, or any other setting. No new data category leaves Threkir beyond the goals themselves, and nothing goes to a new recipient.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: the read ships with the connector; the write is built and off, `mcp_goal_write` is off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen (`oauthConsent.canGoals`, `oauthConsent.changeGoals`, all seven locales), the Privacy Policy and the Consumer Health Data notice name both.
* **Activation date**: not set. The policy change notice has to be sent, with the wording live, 30 full days before the flag is on for everyone ([email.md](../features/email.md#policy-change-notice), decisions § 3234).
* **Opt-out path**: don't ask the assistant to change goals; disconnect it under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — food corrections, nutrition targets, planned-workout changes (no new sub-processor)

* **What changes** (issue #1672, decisions § 3109 and § 3113): with the runner's health-data consent and the `mcp_food_log` flag, the assistant also reads the day's nutrition targets and what is left of them. They are worked out in the database; the weight, height, age and sex behind them are never sent, though the protein target follows the weight. With `mcp_food_write` it can change or delete the food log entries it added in the last 30 days, never the runner's own, and an entry the runner edits in the app stops being one it can change. With `mcp_training_write` it can move, edit, add, skip and bring back planned workouts through a draft, a check and an undo. Of the activities it never reads (Strava, Garmin, Apple Health, Health Connect) it now also learns the count for the day of a nutrition target and for the recent weeks a plan change is checked against, and that one overlaps a run it tries to log.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off behind the same flags; the consent screen and the Privacy Policy name each item before a runner approves.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — the water the runner logged (no new sub-processor)

* **What changes** (issue #1672 B8, decisions § 3121): water intake moves from the browser and the phone to the account (`public.water_intake`, one row per day), so the data export carries it as `water_intake.json` and account deletion removes it. With the runner's health-data consent and the `mcp_food_log` flag, `get_nutrition_targets` also returns the millilitres logged that day. No new data category reaches the assistant beyond that number.
* **Why it is not a sub-processor**: as for the entries above, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off behind `mcp_food_log`; the consent screen, the health-data notice and the Privacy Policy name it before a runner approves.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — gym log reads and gym routine writes (no new sub-processor)

* **What changes** (issue #1672, decisions § 3118): the assistant reads the runner's logged gym workouts, each with every set (exercise, set type, reps, load, RPE and time), and their own gym routines with exercises and planned sets (`list_gym_workouts`, `list_gym_routines`). With the `mcp_gym_write` flag it can create a gym routine, loads in their own fields, and delete a routine it created; it cannot edit or delete routines the runner made or change a logged workout.
* **Health data**: the gym tables hold no heart rate, and the AI Coach already sends gym summaries without health-data consent, so these reads are not behind that consent. A workout's metadata (where a follow-along check-in score lives) is never sent, and a title or note that mentions heart rate is withheld whole. **CISO / counsel to confirm** that loads, reps and RPE need no Art. 9 consent here, as they need none for the AI Coach.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: the reads ship with the connector. The writes are built and off: `mcp_gym_write` is off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off. The consent screen, the Privacy Policy and the Consumer Health Data notice name both before a runner approves.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — gym logging, edits, deletes and Recently deleted (no new sub-processor)

* **What changes** (issue #1684, decisions § 3157): nothing yet; all of it is off. Only these parts are built: logging a gym workout and removing one it logged (`log_gym_workout`, `undo_gym_workout`, decisions § 3201), removing a run it logged that is unchanged since (`undo_manual_run`, behind `mcp_training_write`, decisions § 3384), reading badges, streaks, challenges, readiness and training load (decisions § 3203), saved routes (decisions § 3218), asking the runner to approve an edit or delete of one gym workout they logged, a new water total for a day, or a change to a saved meal or recipe, which they answer in Threkir or, for a food log entry and only once `mcp_chat_question` is on, in Threkir's own question in the chat (`request_gym_workout_edit`, `request_gym_workout_delete`, `request_water_total`, `request_saved_meal_edit`, `list_waiting_changes`, decisions §§ 3221, 3235), asking the same way to change a run's title, notes, activity type or did-not-finish, to correct the distance, time or start of a run the runner typed in, or to delete a run (`request_run_edit`, `request_run_delete`, decisions §§ 3248, 3280, 3281), to edit or delete a gym routine the runner made (`request_gym_routine_edit`, `request_gym_routine_delete`, decisions § 3282), a finished follow-along session (`request_session_edit`, `request_session_delete`, decisions § 3283) or, with health-data consent, a food log entry the runner logged (`request_food_entry_edit`, `request_food_entry_delete`, decisions § 3284), logging a finished follow-along session from one of the runner's own session plans (`log_session`, decisions § 3283), reading and logging saved meals and recipes (decisions § 3228), marking planned workouts done or not done and pausing, resuming, renaming or ending a plan (decisions § 3219), adding, moving or removing a race and changing a goal time in a plan change the runner agrees to (`draft_race_change`, `draft_plan_change`, decisions § 3229), reading the nutrition plan, saving one for a runner who follows none (never changing one they follow) and saving a body weight the runner states, which no tool reads back and no reply repeats (`get_nutrition_plan`, `set_nutrition_plan`, `log_body_weight`, decisions § 3285; a set calorie or protein target can show roughly what the weight is), and adding water the runner says they drank and correcting what the app added (`add_water`, `correct_added_water`, decisions § 3227; what each app added is kept 30 days in `water_app_additions`, is in the data export and goes when health-data consent is withdrawn); shoes and bikes have their own entry above (decisions § 3198). The wording describes, each only once we switch it on: the titles and notes of the runner's runs reaching the assistant, less any that mention heart rate; shoes and bikes, saved routes (name and distance only), badges, streaks, challenges and three settings; with health-data consent, readiness and training load scores (not the heart rate behind them), saved meals, recipes and the nutrition plan; marking planned workouts done, pausing, resuming, renaming or ending a plan, and adding or changing a race; adding shoes and bikes and, with health-data consent, water, a saved meal or a nutrition plan; the assistant logging a gym workout, a finished follow-along session or, with health-data consent, a body weight the runner tells it (the weights on the account are not sent); a level per connected app (read only; add; add, edit and delete); and, at the last level only, editing and deleting the runs, gym workouts, routines, finished sessions and, with health-data consent, meals the runner entered, and changing their gear, saved routes, water, saved meals, nutrition plan and three settings, after Threkir itself asks. The scores, gear distances, badges, streaks and challenges leave out Strava, Garmin, Apple Health and Health Connect activities, as every connector figure does (decisions § 3035). What an assistant deletes goes to Recently deleted while that switch (`recently_deleted`, off) is on: built for food entries, gym workouts, routines and session plans (decisions § 3215). It is kept for up to 30 days, is in the data export, goes with the account, and its health data goes when health-data consent is withdrawn. Also built and off: asking to delete a saved meal or recipe, which the runner answers in Threkir (`request_saved_meal_delete`, decisions § 3562), and answering a food entry request in a form in the chat (decisions § 3563), which sends the entry's name and its before and after values to the assistant's client to show the runner.
* **Why it is not a sub-processor**: as for the entries above, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: gym workout logging and follow-along session logging are off behind `mcp_gym_log_write`, the nutrition plan read behind `mcp_food_log` and its save and the body weight save behind `mcp_food_write` as well, Recently deleted behind `recently_deleted`, plan upkeep behind `mcp_plan_upkeep`, race and goal-time changes behind `mcp_race_write`, saved routes behind `mcp_saved_routes`, saved meals behind `mcp_saved_meals`, water behind `mcp_water_write`, and the training load, badge and challenge reads behind `mcp_training_load_read`, all in `apps/backend/ops/prod_config.json`, and the runner's choice of how much each app may change is built and off behind `connected_app_levels` (decisions § 3216); of the edits and deletes it would allow, renaming a saved route and linking a run to one, behind `mcp_saved_routes`, and asking the runner to change a gym workout, a run, a gym routine, a finished session, a food log entry (with `mcp_food_write` and the food log), a day's water total (with `mcp_water_write` and the food log) or a saved meal or recipe (with `mcp_saved_meals`), all behind `mcp_own_data_write`, are built (shoes and bikes: `mcp_gear` and `mcp_gear_edit`, both off). The consent screen, the Privacy Policy and the Consumer Health Data notice carry draft wording. The question in the chat is off behind `mcp_chat_question` and an unset function key (decisions § 3563). The Privacy Policy, the Consumer Health Data notice and the `connect-claude` guide say a change is approved in the chat or in Threkir, the question in the chat only once it is switched on (decisions § 3572).
* **Activation date**: not set. No notice has been sent.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — whole training plans (no new sub-processor)

* **What changes** (issue #1672, decisions § 3115): with `mcp_training_write` on, the assistant can draft a whole training plan, from Threkir's own generator or written by itself, and discard it. The database grades it as it grades a single change and keeps it as a draft; the plan starts only when the runner starts it in the Threkir app, which can end a plan it overlaps once the runner agrees. Nothing new is read beyond the recent volume a plan change was already checked against.
* **Why it is not a sub-processor**: as for the entries below, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off behind the same flag; the consent screen and the Privacy Policy name it before a runner approves.
* **Opt-out path**: don't start the draft; disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — the assistant writes the runner's session plans (no new sub-processor)

* **What changes**: a connected assistant can create, edit and delete the runner's own personal session plans when the runner asks it to (issue #1658, decisions § 3042): `create_session_plan`, `update_session_plan`, `delete_session_plan`. No new data reaches the assistant (it already reads session plans); what changes is that it can now write them. It cannot touch club plans, plans shared with the runner, or anything else. Each write is a SECURITY DEFINER function that checks the grant's session, the flag, ownership and the plan's shape; the connector's database role still holds no table write privilege.
* **Why not a separate OAuth permission**: Supabase Auth refuses custom scopes today (decisions § 3032), so a grant cannot be narrowed to reads. The consent screen and the Privacy Policy section name the write access for every grant instead, and the server flag decides whether it exists. **CISO / counsel to confirm** that this disclosure stands in for a separate permission until Auth supports scopes.
* **Gate**: built and off. The `mcp_plan_write` row in `private.feature_flags` is off in `apps/backend/ops/prod_config.json` until the owner + CISO + counsel sign-off on the consent screen and Privacy Policy wording (docs/ops/deployment.md § Claude connector). Off, the tools are not listed and the functions refuse.
* **Activation date**: not set. The policy change notice has to be sent, with the wording live, 30 full days before the flag is on for everyone ([email.md](../features/email.md#policy-change-notice), decisions § 3234).
* **Opt-out path**: don't ask the assistant to change plans; disconnect it under Settings → Integrations → Connected apps, which ends its access at once.

## Planned — AI assistants a runner connects — moving time and splits (no new sub-processor)

* **What changes** (issue #1672 B7, decisions § 3123): `get_run` also gives a run's moving time, moving pace and its splits per kilometre and per mile (distance, pace and net climb of each), and `list_recent_runs` the moving pace. The job worker works them out from the stored GPS track by the run page's own rule; no track, position or heart rate reaches the assistant, and Strava, Garmin, Apple Health and Health Connect activities stay left out.
* **Why it is not a sub-processor**: as for the entries above, the runner directs the transfer to an assistant they chose. **CISO / counsel to confirm.**
* **Gate**: built and off behind `MCP_CONNECTOR_ENABLED`, as every connector read; the consent screen and the Privacy Policy name the new items before a runner approves.
* **Opt-out path**: disconnect the assistant under Settings → Integrations → Connected apps, which ends its access at once.
