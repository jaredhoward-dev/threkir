# Run app — data integrations

A reference for every external data source the app connects to, how each integration works, what data it provides, and the implementation approach.

---

**Contents:** [Overview](#overview) · [Which integrations a deployment offers](#which-integrations-a-deployment-offers) · [Onboarding entry point](#onboarding-entry-point) · [Apple HealthKit](#apple-healthkit) · [Android Health Connect](#android-health-connect) · [Strava](#strava) · [parkrun barcode](#parkrun-barcode) · [Garmin Connect](#garmin-connect) · [Race results (RunSignUp, ChronoTrack, paste)](#race-results-runsignup-chronotrack-paste) · [Treadmills (BLE FTMS)](#treadmills-ble-ftms) · [The `health` Flutter package](#the-health-flutter-package) · [Deduplication strategy](#deduplication-strategy)

> The Treadmills (BLE FTMS) integration has **shipped on mobile**, including the live run-screen treadmill-mode toggle. The watch (Wear OS / watchOS) BLE plumbing is the remaining follow-up.

## Overview

| Source | Type | Auth | Data | Phase |
|---|---|---|---|---|
| Apple HealthKit | On-device SDK | System permission | All iOS workouts from any app | Phase 1 |
| Android Health Connect | On-device SDK | System permission | All Android workouts from any app (read) + writes finished runs back (opt-in) | Phase 1 |
| Strava | Official REST API | OAuth 2.0 + webhook | Activities, routes, GPS streams | Phase 3 |
| Garmin Connect | Official developer program | OAuth 2.0 + webhook | .FIT files, HR, training data | Phase 3 |
| RunSignUp | Official REST API (public) | Bib number (public); no key | Race results by bib, upcoming races by state | Phase 3 |
| ChronoTrack | Official REST API (ChronoTrack Live) | Partner credentials (`CHRONOTRACK_*`), fail-closed | Race results by bib | Phase 3 |
| Race results (any other timing platform) | Manual paste | None | Finishing time, place, age group as the runner types them | Phase 3 |

**No integration scrapes a third party's website** ([decisions § 2467](../architecture/decisions.md), 2026-11-10). Every source above is an official API, an on-device SDK, a file the runner exports themselves, or the runner's own typing. The parkrun results import, the parkrun upcoming-events feed and the UltraSignup results import were removed for that reason — see [Removed: scraped integrations](#removed-scraped-integrations).

---

## Heart rate from an import needs health-data consent

Every import path keeps an activity's heart rate only when the runner has health-data consent ([decisions § 2514](../architecture/decisions.md)). The `runs_health_hr_gate` trigger strips the heart-rate keys from any row written without it, the service-role importers included. What the database cannot see is stripped before it is stored: the Strava webhook and import Edge Function and the Go `strava_event` handler drop the heart-rate stream (they ask `public.health_data_consented`), web `saveRun` strips per-point bpm and the fix-less series, and the mobile import screen strips the runs before the local save. The phone's Strava archive import does the same for the series of a file with no positions; when consent cannot be read it stays on the phone, and is sent on a yes and deleted on a no from the same account. Withdrawing consent on the phone deletes it at once. Web's Strava and Garmin imports and the mobile import screen say how many activities came in without heart rate and link to the consent screen; the rest of each activity is imported. Garmin's HR zone seeding into settings is unchanged.

## Which integrations a deployment offers

Every integration surface renders through one gate, so a deployment offers only what it can actually honour. The rules are the `integration_visibility` parity pair (`apps/web/src/lib/integrations/integration_visibility.ts` ↔ `apps/mobile_android/lib/integration_visibility.dart`); the catalogue that feeds them is web's `integrations/availability.ts` and mobile's `_connectSpecs` + `raceImportProviders`. Rationale in [decisions.md § 1621](../architecture/decisions.md).

A provider declares **how** its availability is decided, and the kind is a fact about the provider rather than about one deployment:

| Gate | Decided by | Providers |
|---|---|---|
| `env` | A build-time public env var | Strava (`PUBLIC_STRAVA_CLIENT_ID` on web, `STRAVA_CLIENT_ID` in dotenv on mobile) |
| `probe` | An Edge Function probe, fail-closed | RunSignUp / ChronoTrack (`race-results-import`) |
| `always` | Nothing — the work is entirely client-side | The Strava + Garmin bulk importers (web), the BLE strap / treadmill / watch relay (mobile) |
| `unsupported` | Cannot work on this client at all | Apple HealthKit **on web** — an on-device iOS framework with no web binding |
| `unbuilt` | No leg exists on any deployment | Garmin Connect OAuth — blocked on Garmin's developer programme |

The resolved answer is `true` / `false` / **not yet** (a probe in flight), and the three are distinct: a pending gate hides like a refused one, but carries no explainer, because there is nothing true to say until the probe lands. Web resolves every gate before the loading skeleton clears, so a card never renders and then vanishes.

Two rules sit on top:

- **A connected row is always visible, whatever its gate says.** A row outlives the configuration that created it, and the placeholder Garmin / HealthKit rows the old ungated cards wrote are on real accounts. Hiding one would leave no surface to disconnect it from.
- **Stranded is narrower than not-actionable.** The Strava env var gates starting a *new* grant (it builds the OAuth redirect); syncing an existing one runs on the Edge Function's own credentials and still works, so a connected Strava keeps **Sync now** on a deployment with no client ID. Only `unsupported` / `unbuilt` rows get the "this can't sync here" note.

**Every card and tile also carries an `(i)`** explaining what the provider is and how to use it — `InfoTip.svelte` on web, `widgets/info_tip.dart` on mobile ([decisions.md § 1622](../architecture/decisions.md)). The copy is per-platform where the instruction differs.

**Adding a provider** means adding a catalogue entry with its gate, a `*Info` string in all seven locales on each platform it ships to, and — for a `probe` gate — the probe itself. A provider with no gate is not a thing the catalogue can express.

---

## Onboarding entry point

The setup wizard on both clients ends with a skippable **"Bring your running history"** step (between `track` and `done`) so a new account can fill its dashboard, PRs and badges on day one ([decisions § 2224](../architecture/decisions.md)). It runs no import of its own: every row opens an import surface this document already describes, so its gates, permission sheets and failure reports apply unchanged.

| Client | Row | Opens | Gate |
|---|---|---|---|
| Web | Strava | `/settings/integrations` (archive upload first, then the OAuth card where one is offered) | `always` — the archive upload needs nothing |
| Web | Garmin | `/settings/integrations` (bulk `.fit` / `.zip` upload) | `always` |
| Android | Health Connect | `ImportScreen` | the OS permission sheet, inside the screen |
| iOS | Apple Health | `ImportScreen` | the OS permission sheet, inside the screen |
| Mobile | Strava | `ImportScreen` (archive upload) | none |

The lists live in `settings/onboarding.ts` (`ONBOARDING_IMPORT_SOURCES`) and `onboarding.dart` (`setupWizardImportSources`). Web shows no health platform (no web binding); mobile shows no Garmin row (no mobile Garmin importer — Garmin reaches a phone through the health platform). Web saves the wizard and navigates, because its layout gate would bounce an un-onboarded account back to `/onboarding`; mobile pushes the screen over the wizard route and returns to the same step.

---

## Apple HealthKit

### What it gives you

Every workout stored on iPhone or Apple Watch — regardless of which app recorded it. This includes runs from Apple Fitness, Nike Run Club, Strava, Garmin Connect mobile, and your own app. A single integration covers the entire iOS fitness ecosystem.

### How it works

HealthKit is an on-device framework. There is no server involved and no OAuth flow. The user grants permission on first launch; you then query the local HealthKit store.

```dart
// packages/core_models — shared HealthKit read logic via health package
import 'package:health/health.dart';

final health = HealthFactory();

// Request permission on first launch
final granted = await health.requestAuthorization([
  HealthDataType.WORKOUT,
  HealthDataType.HEART_RATE,
]);

// Query all running workouts in the past year
final data = await health.getHealthDataFromTypes(
  startTime: DateTime.now().subtract(const Duration(days: 365)),
  endTime: DateTime.now(),
  types: [HealthDataType.WORKOUT],
);

final runs = data
    .where((d) => d.value is WorkoutHealthValue)
    .where((d) {
      final v = d.value as WorkoutHealthValue;
      return v.workoutActivityType == HealthWorkoutActivityType.RUNNING;
    })
    .map((d) => Run.fromHealthKit(d))
    .toList();
```

### Deduplication

Runs recorded by your own app will also appear in HealthKit (because you write them there). Deduplicate using `external_id = healthkit:{uuid}` stored on the `runs` table. On import, skip any run where this `external_id` already exists.

### Platform notes

- iOS only. Android uses Health Connect (separate SDK, same `health` package).
- User can revoke permission at any time in iOS Settings → Privacy → Health.
- Background delivery (push on new workout) is available via `HKObserverQuery` but optional — polling on app open is sufficient for Phase 1.

---

## Android Health Connect

### What it gives you

The Android equivalent of HealthKit. Replaced Google Fit (which is deprecated as of 2024). Aggregates workouts from Strava, Nike Run Club, Samsung Health, Garmin Connect, and any other app that writes to Health Connect.

### How it works

Same `health` Flutter package as HealthKit — the package abstracts the platform difference behind a single Dart API.

```dart
// Identical call to HealthKit — package handles the platform switch
final data = await health.getHealthDataFromTypes(
  startTime: DateTime.now().subtract(const Duration(days: 365)),
  endTime: DateTime.now(),
  types: [HealthDataType.WORKOUT],
);
```

### What an imported workout carries

A session's **summary** (start, duration, distance, type) always imports. Three things ride alongside it, each conditional and each degrading to absence rather than to a wrong value:

- **The GPS route** (`READ_EXERCISE_ROUTES`, #664). An `ExerciseSessionRecord` may carry an `ExerciseRoute`, but reading one written by *another* app needs that grant on top of the session read, and Health Connect withholds it from a background read even when it is held. The plugin renders the refusal as a `WORKOUT_ROUTE` point with **zero locations** and emits nothing at all for a session that genuinely has no route — so an empty point means "there is a route here you may not read", which is the only state worth offering the grant for. `HealthConnectImporter.fetchRoutes` separates the two into `tracks` + `withheldSessionIds`, and carries `readFailure` so a read that *threw* is not reported as a source holding no routes. The grant is asked for only on an explicit tap (never chained onto the import's own permission sheet), via the `HealthRoutePermissionBridge` method channel — the `health` plugin maps route *reads* onto the session read permission alone, so the grant is otherwise unreachable from outside the Health Connect app. Granting it later runs `runsWithBackfilledTracks` over the already-imported runs, because a Health Connect re-import is suppressed by `isCrossSourceDuplicate` and would never reach them.
- **The step count** (`READ_STEPS`, #664). Health Connect has no per-session step field: the plugin builds a workout's `totalSteps` by summing every `StepsRecord` overlapping the session window, whoever wrote it. Without the grant that sub-read yields nothing and the field is always null. `stepsForWorkout` screens what arrives — `cycle` is excluded (the phone counts pocket jostle, and run-detail divides whatever is stored by moving time and calls the result spm), and a count implying a cadence past 300 spm is a foreign record summed into the window rather than a step count. It writes `metadata.steps` and **no** `cadence_spm`: steps is the fact, and the existing `steps / moving_time_minutes` fallback shared by `run_detail_screen.dart` and web's `avgCadence` is the single place that derives a cadence from it.
- **Average heart rate**, meaned over the session window from `HEART_RATE` samples, clamped to 30–230 bpm.
- **How it was recorded** (issue #1455, decisions § 2623). `HealthConnectImporter.importProvenanceFor` turns the plugin's `recordingMethod` into `metadata.import_provenance`: manual entry is `manual`, actively or automatically recorded is `recorded`, unknown writes nothing, and a `RUNNING_TREADMILL` session that wasn't typed in is `trainer`. The same code runs on iOS, where the plugin reports `manual` for a workout with `HKMetadataKeyWasUserEntered = true` and `automatic` for every other one. Park course boards skip `manual` and `trainer` runs ([park_courses.md](park_courses.md) § Seasons and boards).

**Laps are not reachable.** `ExerciseSessionRecord` carries `laps` and `segments`, but the `health` package surfaces them only on the **write** path (`HealthDataWriter.kt` preserves them across an update); there is no read binding and no `HealthDataType` for them, so an imported multi-lap session flattens to one interval. Closing that needs a lap read of our own alongside `HealthRoutePermissionBridge`, or an upstream change — filed, not built.

### Write-back (persona #36)

Read is not the only direction — Threkir also **writes finished runs back** to Health Connect so they flow on to Google Fit / Samsung Health / Fitbit / anything that reads it. `lib/health_connect_exporter.dart#writeRun` maps `metadata.activity_type` → `HealthWorkoutActivityType` and calls `health.writeWorkoutData` (an `ExerciseSessionRecord` + a `DistanceRecord`), plus best-effort heart rate (per-point chest-strap BPM from the track, else a single `metadata.avg_bpm` sample; selection in the pure `heartRateSamplesForRun`), needing the `WRITE_EXERCISE` + `WRITE_DISTANCE` + `WRITE_HEART_RATE` permissions (added to `AndroidManifest.xml` + `res/xml/health_permissions.xml`). The HR write is wrapped separately so a missing grant can't roll back the workout write. It's **opt-in per device**: off by default, toggled from Settings → Integrations (which requests the write grant and only flips the local `Preferences.writeToHealthConnect` flag if granted). When on, `run_screen` fires a best-effort, fire-and-forget `writeRun` after the local save (Android-only, never blocks the finish flow). The flag is local-only (Health Connect is an on-device capability, not a roaming account pref) and the write path is gated on `Platform.isAndroid`, so iOS/HealthKit is unaffected (HealthKit write would need separate entitlements — deferred).

### Platform notes

- Health Connect comes pre-installed on Android 14+. On Android 9–13, users must install it from the Play Store. Show a prompt if the package is not found.
- Samsung Health writes to Health Connect on Galaxy devices running One UI 6+.
- Garmin Connect writes to Health Connect when the Garmin Connect app is installed.

---

## Strava

### What it gives you

All activities the user has recorded on Strava — including those synced from Garmin, Apple Watch, and other devices. GPS streams, HR data, splits, and segment efforts.

The linked-account path (connect, first sync, new activities, disconnect from either side, reconnect) is walked step by step, each step with its code and its test, in [strava_connected_account.md](strava_connected_account.md) ([decisions § 3242](../architecture/decisions.md)).

### Auth flow (web, shipped)

Strava uses standard OAuth 2.0. Access tokens expire every 6 hours; refresh tokens are long-lived. Hourly token rotation has migrated to the Go worker (`kind='token_refresh'` in `apps/job_worker/internal/handler_token_refresh.go`, enqueued by the pg_cron schedule in migration `20260821_001_token_refresh_cron.sql`); the scheduled `refresh-tokens` Edge Function stays deployed as a rollback path until the operator cutover completes. `strava-import` (still an Edge Function) also does an on-demand refresh when a `sync` action finds the stored token inside its expiry window. A refused refresh ends the link only when Strava's answer names the refresh token (`errors[].resource` is `RefreshToken`, or the OAuth `invalid_grant`); one about our own client id or secret, or one that names nothing, keeps the link and is logged as an error (`_shared/strava_refresh_refusal.ts` and the worker's `strava_refresh_refusal.go`, both held to `fixtures/strava_refresh_refusals.json`, decisions § 3357). The sweep leaves such a link alone for a day (`integrations.refresh_refused_at`, cleared whenever tokens are stored), while the runner's own Sync tries at once; and it ends or backs off a link only while the link still holds the refused refresh token, so losing a race to another refresh changes nothing; when the refusal lands before the winner has stored its pair, that store makes the link live again (§ 3366). A Sync, the club list and a webhook event read the stored pair again when Strava refuses the refresh token by name, and carry on with a newer one. The refusal can arrive before the winner has stored its pair, so the Edge Functions read twice more over two seconds, and the worker retries a first attempt instead of acknowledging the event (`refreshStravaToken`, the worker's `stravaTokenStoredSince`, decisions § 3380). After repairing our credentials, `update integrations set refresh_refused_at = null where provider = 'strava'` puts every link back in the next sweep. Everything that refreshes a token, the worker included, tries the save of the new pair four times and reports a failure if none lands, because Strava has already replaced the old one (decisions § 3767).

```
1. User clicks "Connect" next to Strava on /settings/integrations
2. Browser redirected to:
     https://www.strava.com/oauth/authorize
       ?client_id={PUBLIC_STRAVA_CLIENT_ID}
       &response_type=code
       &redirect_uri={origin}/settings/integrations
       &approval_prompt=auto
       &scope=activity:read_all,read
3. User approves on Strava
4. Strava redirects back to /settings/integrations?code=...&scope=...
5. Web calls `supabase.functions.invoke('strava-import', { action: 'connect', code, scope })`
6. Edge Function exchanges code for tokens, stores in `integrations`,
   and triggers an immediate 90-day backfill
7. Subsequent "Sync now" button on the integrations card calls
   `invoke('strava-import', { action: 'sync', lookbackDays })`
```

Web env vars:
- `PUBLIC_STRAVA_CLIENT_ID` — public client ID baked into the OAuth URL.
- `STRAVA_CLIENT_ID` / `STRAVA_CLIENT_SECRET` — Edge Function only.

### Auth flow (mobile, shipped)

Native in-app OAuth via `flutter_web_auth_2` — Chrome Custom Tabs on Android, `ASWebAuthenticationSession` on iOS. The mobile flow ends up at the same `strava-import` Edge Function as web; only the OAuth round-trip differs. The user never leaves the app and never sees a browser tab.

```
1. User taps Strava tile in Settings → Integrations.
2. `_connectStrava` (settings_integrations_screen.dart) builds the same /oauth/authorize
   URL via `stravaAuthUrl(redirectUri)` in `lib/strava.dart`. Redirect URI
   uses the `threkir://strava-callback` custom scheme.
3. `WebAuth.authenticate(url)` opens Chrome Custom Tabs (Android) or
   ASWebAuthenticationSession (iOS); user approves on Strava.
4. The custom-scheme redirect lands back in the app; the session closes
   and returns the callback URL.
5. `parseStravaCallback` extracts code + scope; `ApiClient.completeStravaOAuth`
   POSTs to `strava-import` with `action: 'connect'` — same code-for-token
   exchange + 90-day backfill as web.
6. "Sync now" tile calls `ApiClient.syncStrava` (`action: 'sync'`).
   "Disconnect" calls `ApiClient.disconnectIntegration('strava')`
   (`action: 'disconnect'`), the same call web makes.
```

The three ways a sign-in ends without a connection are each worded: a denial on Strava (`error=access_denied`) and a closed browser sheet (`PlatformException` with code `CANCELED`) both say the sign-in was cancelled, a `state` that is missing or not this attempt's is refused before the code is sent, and a failed exchange goes through `stravaConnectErrorMessage`. The `state` lives in the attempt itself, so it is good for that one attempt. Pinned by `settings_integrations_strava_connect_test.dart` (decisions § 3348).

### What a refused connect may say

Every refusal `connect` answers is a stable `{ error: '<code>' }` from `STRAVA_CONNECT_ERROR_CODES` (`strava-import/connect_errors.ts`). The missing-`activity:read_all` refusal used to be an English sentence in a text/plain body. Both clients map a code to a reason through the `stravaConnectError` parity pair (`strava_sync_result.ts` ↔ `strava_sync_result.dart`): `not_configured`, `missing_scope`, `already_linked` (`strava_already_linked`: the Strava account is linked to another account here), `code_rejected`, `signed_out`, `reconnect`, `unavailable`, or `generic`. Each reason is worded from the catalogue: web throws an `AppError` (`stravaConnectAppError`), and mobile's `ApiClient.completeStravaOAuth` throws a `StravaConnectFailure` that `stravaConnectErrorMessage` renders. A `generic` code is rethrown as the transport raised it, so a dropped connection still reads as offline. The code itself and the OAuth callback's `error` parameter are logged and never shown. Backward compatibility: mobile builds before `497c1b42e` show a failed connect as `Strava sign-in failed: <exception>`, and the exception's text prints the decoded body, so they showed the old sentence verbatim. The missing-scope refusal therefore answers `{ error: 'missing_scope', message: '<the old sentence>' }` (`LEGACY_CONNECT_MESSAGES`) and those builds keep the sentence inside their banner; current clients read `error` only. Web builds of the same age read `error` only, falling back to `connect_failed` when there is none, so they showed a code before and after. **Deploy order:** the function can ship before or after the clients, because both bodies are readable by both generations; drop `message` only once the minimum supported mobile build includes `497c1b42e` (`connect_errors.test.ts` names the condition). Pinned by `connect_errors.test.ts` (Deno), `strava_connect_error.test.ts`, `strava_connect_call_test.dart` and `strava_connect_error_message_test.dart`. A sync that meets a Strava outage answers `503 strava_unavailable`, which the pair reads as `unavailable`; web words it as `settingsIntegrations.stravaErrUnavailable` and the phone as `integrationsStravaErrUnavailable` (Strava could not be reached, the connection is fine, try again later; decisions § 3340). The web callback itself (the state check, a denial on Strava, the body it posts, how each answer is read) is `completeStravaCallback` in `strava_oauth_callback.ts`, which takes the stored state, the session and the function call as arguments so `strava_oauth_callback.test.ts` can run it; the function's exchange with Strava is `exchangeStravaCode` in `strava-import/connect_exchange.ts`, tested with a fake `fetch` (decisions § 3345). With `STRAVA_CLIENT_ID` or `STRAVA_CLIENT_SECRET` unset, a connect answers `503 strava_not_configured` before the code is spent, and so do a sync and `strava-clubs` once the stored token has expired (`_shared/strava_client.ts`, decisions § 3349).

A `sync` Strava refuses because it no longer accepts the stored grant answers `401 { error: 'refresh_failed', reconnect_required: true }`. The same mapping reads it as `reconnect`, and both clients word it as "Strava no longer accepts this connection. Disconnect Strava, then connect it again." (`settingsIntegrations.stravaErrReconnect` / `integrationsStravaErrReconnect`) inside their sync-failed line, rather than the generic "Something went wrong". Web gets it through `stravaRefusal` (sync and disconnect); mobile's `ApiClient.syncStrava` throws `StravaConnectFailure` like the connect call. Pinned by `strava_connect_error.test.ts`, `strava_connect_call_test.dart`, and `strava-sync-refusal.spec.ts`.

Disconnect goes through the function on both clients. When the link or its stored tokens cannot be read it changes nothing and answers `stamp_failed`, so a retry still has the token to revoke with (decisions § 3767). Mobile's `ApiClient.disconnectIntegration('strava')` posts `{ action: 'disconnect' }` to `strava-import`, as web's `disconnectIntegration` does, so the grant is revoked at Strava, and one SQL call (`disconnect_integration`, decisions § 3397) drops the Vault tokens and stamps the kept row `disconnected_at`, unless the link was connected again since the call began; the phone no longer deletes the row itself. What the answer lets a client claim is read by the `strava_disconnect` parity pair (`strava_disconnect.ts` ↔ core_models `strava_disconnect.dart`, decisions § 3348). A `200` whose `strava_deauth` is `ok` or `skipped` is a plain "Strava disconnected."; `failed`, or an answer that does not say, opens a dialog on both clients saying Threkir may still be listed in the runner's Strava account, with the address (`strava.com/settings/apps`) and a button that opens it. The dialog outlives the screen: web's root layout draws it from `strava_grant_notice.svelte.ts` and the phone shows it on the root navigator, so a runner who left before Strava answered still sees it, unless the account changed. A run started meanwhile holds the phone's dialog until its summary is closed (`runSessionBusy`, decisions § 3371); the same failure path waits the same way, so a disconnect that fails after the phone's screen is closed is said in a banner wherever the runner is. Closing the tab or the app first no longer loses the notice: `strava-import` stamps `integrations.revoke_unconfirmed_at` when Strava did not confirm, both Integrations pages open the dialog when they find it, and closing the dialog, connecting again or removing the app at Strava (its deauthorization event) clears it (decisions § 3380). A `500 stamp_failed` (`vault_cleanup_failed` from an older function) left the link in place, or found a newer one, and is worded "Strava is still connected here. Try disconnecting again." (`settingsIntegrations.stravaErrDisconnectUnfinished` / `integrationsStravaErrDisconnectUnfinished`; the phone's `ApiClient` throws `StravaDisconnectUnfinished`). A refusal the function codes throws `StravaConnectFailure` and the tile words it inside "Disconnect failed: {error}" (`integrationsDisconnectFailed`), any other failure through `friendlyError`; the tile stays connected. Every other provider stores no tokens and its row is still deleted. Pinned by `strava_disconnect.test.ts`, `strava_disconnect_test.dart`, `strava_disconnect_call_test.dart`, `settings_integrations_strava_disconnect_test.dart` and `strava-sync-refusal.spec.ts`.

### What a sync is allowed to claim

The backfill walks Strava's activity pages until it reaches the end of the lookback window, and has **seven** exits. Five of them leave activities in the window unfetched: Strava throttling us (429/503), an upstream error, a **transport failure** (`fetch` rejecting on DNS / TLS / a dropped connection, or `resp.json()` on an HTML error page from anything in front of Strava), a page body that is JSON but not an array, and the 20-page / 1000-activity safety cap. Only the throttle case ever carried a field — `rate_limited` — and neither client declared it, so all of them rendered as a finished sync ([decisions § 766](../architecture/decisions.md)). The transport pair was worse still: it escaped `backfill` entirely, was answered as a 500 `internal_error`, and **discarded every count the walk had earned** ([decisions § 768](../architecture/decisions.md)).

So `backfill` returns `complete` alongside the counts, raised only on the two end-of-window exits, and `last_sync_at` is stamped only when it is true — a truncated walk leaves the previous, true timestamp rather than claiming the tile just synced. Both clients grade the response through the `strava_sync_result` parity pair (`apps/web/src/lib/integrations/strava_sync_result.ts` ↔ `packages/core_models/lib/src/strava_sync_result.dart`) rather than casting it: only an explicit `complete: true` earns the success copy, and an unrecognised shape, an absent field or an embedded `error` reads as partial. The rate-limited case keeps its own sentence because it is the one cause a runner can act on (wait) rather than merely retry. How long to wait comes from Strava's own headers, see [Rate limits](#rate-limits).

### Resuming a truncated walk

`after=` used to be derived from `Date.now() - lookbackDays` on every call, with `integrations.sync_cursor` written by nothing, so a re-sync re-walked the same window from page 1 — and for the one runner the 20-page cap can reach, "sync again to finish" was an instruction that could never succeed. **A truncated walk now records the window still to walk on `integrations.sync_cursor`** and the next sync resumes it ([decisions § 768](../architecture/decisions.md)).

The cursor is `{"v":1,"from":<epoch s>,"after":<epoch s>,"before":<epoch s|null>}`, and each part is load-bearing:

- **`from`** is the oldest instant the JOB covers, not the oldest still to fetch. `after=` is recomputed from the clock on every call, so it is never equal to the one the previous walk used; a resume test against the frontier alone refuses every same-lookback re-sync there is. A stored cursor is honoured only when the caller's requested floor does not reach further back than `from` — a runner widening `lookbackDays` is asking a question the cursor's window does not answer, and the wider walk subsumes the cursor's remainder anyway.
- **`after` / `before`** bound the remainder. Which end moves depends on the walk direction, which is **measured off the page** rather than assumed: Strava returns the activity list oldest-first when `after` is set and newest-first otherwise. Oldest-first moves the floor up to the newest activity seen; newest-first moves the ceiling down to the oldest.
- A cursor that would not narrow the window is **not written** — a resume making no progress would loop a runner between two syncs forever. A truncation that got nowhere (throttled on page 1) therefore writes nothing, leaving a cursor it could not advance intact for the next attempt.
- A **finished** window clears the cursor and stamps `last_sync_at` in the same update; `connect` and `disconnect` clear it too, so a fresh grant never resumes a window measured against another athlete's list.

The response carries `resumable`, which is what lets a client say "syncing again picks up where it stopped" only when that is true. It is fail-closed like `complete` and never true alongside it.

### A track Strava has not given us yet

The activity list costs one request per 50 activities; each run's GPS track costs one more. When Strava throttled a track request the run stayed without one for good, under a sync that said `complete` ([decisions § 3018](../architecture/decisions.md)). Now:

- A run is inserted with `metadata.strava_track = 'owed'` before its track is asked for. `settle_strava_track` removes the key with the stored track, or sets `none` when Strava has no track (an indoor activity answers 404).
- On the first throttle the sync asks Strava for nothing more. The rest of the page it already has is still inserted, as owed; the walk stops and the next sync resumes after it.
- Every sync then asks again for owed tracks (`strava_tracks_owed`): marked runs first, then any Strava run with no track that nobody marked, which is how runs imported before this get theirs, archive imports included.
- `complete` is true only when the window was walked, nothing was throttled, the owed list could be read, and no marked run is owed a track. A failed read of the owed list answers `resumable`, not `complete`. The response also carries `tracks_owed` and `tracks_filled`.
- `skipped` counts the activities not added because the run is here or in Recently deleted; `skipped_deleted` says how many of them are in Recently deleted. Both clients take those out of "already present" and say on the Strava card that they were deleted and can be restored (decisions § 3495). `skipped` keeps the whole count, so an older client shows what it did before.
- The Strava card on web and phone says how many runs are still owed a map (`countStravaTracksOwed`: the runner's own runs marked `owed`, read on opening the screen, so it is still said after a reload; after a sync, the response's `tracks_owed`), until a sync fetches them.
- A sync stops itself after 110 seconds, because the platform kills it at 150 with no answer and no resume point.

### Activities an archive import saved as runs

The phone's archive import used to save every ride, swim and yoga session as a run. `private.hold_misfiled_strava_activities(p_apply default false, p_limit default 500)` (migration `20280217150000`, capped by `20280520100000`, made one statement by `20280528100000`, [decisions § 3018](../architecture/decisions.md) and § 3241) finds them by the sport Strava gave (`metadata.strava_activity_type`), leaving out runs the link imported (`20280726100000`, decisions § 3532), and moves each whole into `private.held_strava_activities`, out of every total, best, badge count and board. `private.restore_held_strava_activities(p_user_id, p_kind)` puts them back under the same ids. A ride is not retyped to `cycle`, because weekly and lifetime distance, streaks, load and goals add up every row. An activity with a photo, comment, kudos or anything else a person added stays where it is, and so does a sport the classifier does not know; both are counted. The ops task `20280217150000` only counts. A live call moves at most `p_limit` activities, whole runners first, and reports `held` and `remaining`; it is called again while `remaining` is above zero. Each activity is moved in one statement (migration `20280528100000`, [decisions § 3274](../architecture/decisions.md)): the copy into `private.held_strava_activities` is read from the delete itself, so a run its owner deleted first, or one that stopped being misfiled, is neither held nor counted, and a restore cannot bring back a run its owner deleted. Such a run stays in that call's `remaining`; the next call counts again. The live run is a separate task after the owner has read the numbers. What is held is still the runner's data, so both export paths write it as `held_strava_activities.json`, read through the service-only `export_held_strava_activities(p_user_id)` (migration `20280224100200`) because the API does not serve the private schema. A phone that imported a held activity removes its own copy at its next membership reconcile (`dropHeldStravaCopies` in `missing_run_pull.dart`, [decisions § 3080](../architecture/decisions.md)): a synced Strava copy the server no longer lists as owned, whose stored row is an archive import of a sport left out, is deleted on the phone only. Until then, if the runner edits that copy, the phone's push of it is skipped by `runs_a_skip_held_activity` (migration `20280224100300`) rather than undoing the hold, and only `restore_held_strava_activities` may put a held id back.

Runs stored before the indoor rule ([decisions § 3149](../architecture/decisions.md)) are marked by a second repair, `private.mark_stored_strava_runs_indoor(p_apply default false, p_limit default 500)` (migration `20280421100000`, decisions § 3197). It adds `metadata.indoor` to a stored Strava run whose row still says why: `metadata.strava_activity_type` is a virtual run in any of Strava's languages (`private.strava_virtual_run`, the same twelve names as `stravaActivityIndoor`), or `metadata.import_provenance` is `trainer`, which the linked-account importers wrote from Strava's `trainer` flag. It also drops the run's `metadata.distance_map_matched_m` and `distance_map_matched_track_version`, which the road-distance job never writes for an indoor run and would otherwise only clear at the run's next match (migration `20280520100000`, decisions § 3241); a stored Strava run already marked indoor that still carries the pair loses it too (`indoor_with_road_distance` in the count, `road_distances_cleared` in a live result). Nothing else in the row changes and no best, total or badge moves, because none is keyed on `indoor`; what changes is the fitness estimate, which leaves indoor runs out. A run whose `indoor` key already holds another answer is left and counted, and so is a row with neither a type nor a provenance. Two cases leave no trace to find: an archive run whose own file said treadmill under a plain "Run" type, since the file is not kept (importing the archive again is the only way to read it), and a trainer run whose provenance says `flagged` or `manual`, which take precedence over `trainer`. A call writes at most `p_limit` runs and reports `remaining`, which counts the runs still to mark and the marked ones still to clear; a marked run is what an import today stores, so another call finds nothing. The ops task `20280421100000` only counts. The live run is a separate task after the owner has read the numbers. For a runner without health consent the write moves the run's heart rate keys to `private.withheld_run_hr`, as any server write to the row does.

### Who can see an imported run

A run takes the runner's default audience, capped by who can see the activity on Strava (`audienceWithinStrava` ↔ the worker's `AudienceWithinStrava`): Only Me is private here whatever the default, and Followers is at most followers. Without a `visibility` field, `private: false` counts as followers, and neither field as private. The import also records who could see the activity on Strava, as `metadata.strava_audience` (`everyone`, `followers` or `only_me`, [metadata.md](../backend/metadata.md)). A sync fills it in for a run already held that has none (an import from before the key, or an archive import), from the activity list it is already walking and at no Strava request (`recordStravaAudienceAtSync`, [decisions § 3149](../architecture/decisions.md)), so the run's first update event is judged against a recorded audience and does not cap it outright. Two cases are left unrecorded on purpose: a list entry that does not state its audience (`private: false` with no `visibility`), because recording Followers for an Everyone activity would hide its next narrowing, and a run open to more people here than on Strava, which the sync counts and whose first update still caps it. The sync never changes who can see a run and never replaces a recorded audience.

When Strava reports any update to an activity whose run is already here, the webhook reads the activity again. It narrows the run only when the activity's audience on Strava has become narrower than the one recorded, and it never widens it ([decisions § 3130](../architecture/decisions.md)). So a runner whose activity is Followers on Strava and who makes the run public here keeps it public when they rename the activity on Strava; moving the activity from Everyone to Followers, or to Only Me, still narrows the run.

The update is acted on whatever its `updates` object carries. Strava's webhook documentation gives `updates.private` two values, `"true"` (Only You) and `"false"` (Followers Only or Everyone), so a move from Everyone to Followers cannot be told from the event and is only visible on the activity itself. Both receivers follow the same steps (`narrowRunOnStravaUpdate` and `audienceAfterStravaUpdate` in `_shared/strava.ts` ↔ `handleStravaEvent` and `AudienceAfterStravaUpdate` in the worker):

- No run held for the activity: nothing happens. A run nobody else can see here: nothing can be narrowed, so no Strava request is made, and because that update goes unread the recorded audience is removed.
- Otherwise one `GET /activities/{id}`, then the comparison:
  - Strava's audience is narrower than the one recorded: the run is capped as at import (never widened) and the new audience recorded.
  - It is the same or wider: the run is left alone and the audience recorded. A title or sport change costs the one request and, when the audience is unchanged, writes nothing.
  - Nothing is recorded (a run imported before the key existed, an archive import, or a run whose last update went unread): the run is capped to Strava's audience outright, as every update did before the key, and the audience is recorded. A runner who had published such a run here on purpose has it narrowed once, and their next choice here then holds.
  - The response has `private: false` and no `visibility`: that cannot tell Everyone from Followers, so against a recorded audience it is not a narrowing and the run is left alone (a recorded Only Me becomes Followers, the least it can now be). With nothing recorded it is read as Followers, as at import. A response with neither field is read as Only Me in every case.
- Every write is pinned to the run as it was read: the `PATCH` names the audience and the `updated_at` the read returned (`updated_at` is stamped by a trigger on every write), so a run the runner made more private here while Strava was answering is not set back, and the metadata bag, which is written whole, cannot lose a key written in between. A run that changed is read again and the rule recomputed, up to three times; after that the Edge Function leaves the event to its queued job and the worker retries it.
- Strava throttled the read (429) or failed (5xx, network): nothing is written. The Edge Function leaves the event to the `strava_event` job it queued before starting, and answers 200 ([decisions § 3171](../architecture/decisions.md)). The worker puts the job back with a wait that grows from one minute to six hours, never under 15 minutes after a throttle (Strava's read-limit window). Both receivers give the job 12 attempts, which span about 32 hours, so it outlasts a long outage and a spent daily limit. Every other failure that may pass, our own database's included, waits the same way.
- Strava refused the read outright (404, 401, any other 4xx): a retry cannot change that, so both receivers acknowledge the event, leave the run's audience as it is and remove the recorded audience. The exception is a refusal that follows a token refresh which failed for now (a 429, a 5xx, no answer from the token endpoint, a refusal of our own credentials, or credentials that are not set, with the grant still alive): the refusal may be the expired token's, so the event is retried through its job, for an update and for a new activity alike, and the recorded audience is kept (`fetchStravaActivityWithGrant`; `stravaRefreshFailureForNow` in the worker).
- No grant to read with (the runner disconnected): the event is acknowledged and the run stays as it is. A token read that failed is not that case: the Edge Function leaves the event to its queued job, for an update and for a new activity alike, and the worker retries it.

The documentation does not say whether Strava sends an update event at all for a move between Everyone and Followers. If it sends none, the run keeps its audience here until the next update event for that activity.

A run imported before this that is public here and private on Strava is counted by a sync (`wider_than_strava`), not changed: a sync does not record the audience either, so only the webhook's read does. The archive has no visibility column, so an archive import is always private and records no audience.

### Shoes

`gear_id` on a Strava activity names its shoe. The first run with a new shoe asks Strava for its name once; `link_strava_gear` then matches a pair the runner already entered under that name or adds it (retired if Strava says so) and links the run, unless the run already has a shoe. `gear.strava_gear_id` keeps the match. Runs already here without a shoe are linked as a sync passes them.

### Choosing how far back to sync

The Edge Function has always accepted `lookbackDays` up to 365, and until 2026-08-28 **no caller passed anything** — web's `syncStrava(lookbackDays = 90)` and `ApiClient.syncStrava` both defaulted and were both called bare. A runner who dismissed "sync complete" and came back four months later could not reach the missed activities from the app at all; the bulk export below was the only remaining path. Both clients now offer the window: web as a select beside **Sync now** on the connected Strava card, mobile as a **Sync older history…** item in the tile's menu opening a picker. The three windows (90 days / 6 months / a year) and the maximum live in the `strava_sync_result` parity pair, and a guard pins the maximum to the `400 invalid_lookback_days` bound the function itself enforces.

**The default stays at 90 deliberately.** Strava's per-user budget is 100 requests / 15 minutes and the walk spends one request per 50 activities, so raising the default would make every routine sync several times heavier for history the runner already has. Widening is an explicit act, taken once, to recover from a truncation left too long. Anything older than a year still needs the bulk export, and the note under the card says so.

A truncated sync is now a **state of the connection**, not a moment: both surfaces keep a note on the Strava card / tile until a walk reaches the end of the window. A toast or a top banner is said once and dismissed, and the window is measured from now, so the record of "there is more to fetch" has to outlive it.

This is separate from `ImportFailureLog` below, and deliberately so: that vocabulary describes **per-activity** failures inside a client-side archive walk, where every entry names an activity that was seen and refused. A truncated page walk has no such entry — the activities it did not fetch were never seen. The word `rate_limited` is shared; the record is not.

Operational pre-requisites:
- The `threkir://strava-callback` URI must be allow-listed in the Strava developer console **and** in `STRAVA_ALLOWED_REDIRECTS` on the Edge Function. The comparison is **whole-string**, not by origin — Strava's own callback-domain check is path-prefix loose, so any path under our domain would otherwise be exchangeable, and a custom scheme has no origin to compare anyway. An unset or empty allowlist **fails closed** (503 `strava_not_configured`); a claim outside it is 400 `invalid_redirect_uri`. Parse + comparison live in `apps/backend/supabase/functions/_shared/redirect_allowlist.ts`, shared with the three Stripe-events functions, and both branches are covered by `_shared/redirect_allowlist.test.ts` ([decisions § 750](../architecture/decisions.md)). Both `apps/backend/.env.development` and `.env.example` carry the mobile callback alongside the web one since 2026-08-28 — `.env.example` is what an operator copies to configure production, where a missing entry is not inert. A local mobile connect still needs the real `STRAVA_CLIENT_ID` that local dev leaves empty. `strava-import/wiring.test.ts` pins both files against `kStravaCallbackUri` in the Dart client, so moving the scheme moves the guard.
- Falls back to the web browser hand-off on builds where the client ID is unconfigured (matches the existing `url_launcher` path used before native OAuth shipped).
- `lib/strava.dart` mirrors `apps/web/src/lib/integrations/strava.ts` and is unit-tested (16 tests in `test/strava_test.dart` on URL building + callback parsing + configured-state checks).

### Bulk export (ZIP) import

Independent of OAuth, both clients import Strava's "Request your archive" download: a ZIP with an `activities.csv` index plus an `activities/` folder of per-run GPX / TCX / FIT files (modern exports gzip them: `.gpx.gz`, `.tcx.gz`, `.fit.gz`) and a `media/` folder. Web: `apps/web/src/lib/integrations/strava-zip.ts`, which holds the rules and reaches the account only through `StravaArchiveStore` (`strava_archive_store.ts`), so `strava_archive_import.test.ts` runs a whole import against an account in memory. Mobile: `apps/mobile_android/lib/strava_importer.dart`. The csv and the sport names are read by two TS↔Dart pairs, `strava_export_csv` and `strava_activity_kind` ([decisions § 3019](../architecture/decisions.md)).

**On the web** ([decisions § 3020](../architecture/decisions.md)):

- **What comes in.** Runs, walks and hikes: Strava's own distance, time and climb, average heart rate (with consent), title, description as the run's notes, up to ten photos, the GPS track, and the runner's own shoe when Strava's gear name matches one here (`strava_gear.ts`; a name that matches two pairs or none sets no shoe). A file recorded without GPS, such as a treadmill run, comes in without a map and with its heart rate, and so does a GPX or TCX holding a single position (the Garmin file import skips such a file when it has no lap totals; decisions § 3264, pinned by `strava_archive_xml_members.test.ts`); when the csv row has no distance, the file's own total is the run's on both clients, except that for a FIT with two or more positions and no clean distance stream the phone stores the sum of the hops between positions where web stores the session's total (see followups) (a FIT session's distance: `parseFitBuffer` on the web, `FitParser.parseActivity` on the phone; a TCX's laps: `tcxIndoorSummary` on the web, `RouteParser.tcxLapDistanceMetres` on the phone, a lap's own `DistanceMeters`, else the furthest Trackpoint distance in it). That heart rate is kept as a series beside the run, the same file from both clients ([decisions § 3174](../architecture/decisions.md)): the phone reads it from a FIT or TCX with no positions, keeps it on the phone until the run is on the server, and sends it only once health-data consent reads as given. **Which Strava runs are indoor.** One rule, `stravaActivityIndoor`, decides for every path a Strava activity arrives by (the archive on web and phone, the linked account's Edge Function and Go worker): the activity's own FIT file says so, Strava's `trainer` flag is set, or Strava names it a virtual run, in any of its languages or as the API's `VirtualRun` ([decisions § 3149](../architecture/decisions.md)). Each path passes the signals it has: the archive has the file and the name, the linked account has the flag and the name. A run so marked carries `metadata.indoor` and is kept out of the VDOT ceiling. The file signal is the first session's `sub_sport` names a treadmill, indoor or virtual session (`treadmill`, `indoor_running`, `indoor_walking`, `virtual_activity` and the other `indoor_*` values), the same test the Garmin import applies, read by `parseFitBuffer` on the web and `FitParser.parseActivity` on the phone. A file that merely has no positions is not marked, because it can be an outdoor run recorded with GPS off; a TCX or GPX carries no such field, and `activities.csv` has no trainer column the importers read, so those runs and rows with no file stay unmarked unless the row's `Activity Type` is a virtual run ([decisions § 3128](../architecture/decisions.md)). Runs imported before the rule covered the name and the flag are not repaired. Everything else is left out and counted by kind.
- **What is already here.** A run with the same Strava id, under `metadata.strava_id` or `external_id = strava:{id}`, is not added again. Neither is a run from any other source that starts within 180 seconds and 5 % of the distance (`isImportDuplicate`, as the Garmin importer uses). Two activities in one archive are never compared with each other. An import that cannot read every run already here refuses to start.
- **Running it again finishes it.** A run that is here without its map gets the map from the archive, whether the upload failed last time, the tab was closed, or the connected account was rate limited. Photos still owed are listed in `metadata.import_pending_photos` from the moment the run is saved and cleared as they land. Both are reported on the result as missing, not counted as a clean import.
- **Who can see it.** Only the runner. The archive does not say who could see an activity on Strava, so the runner's own default is not used, and the result says so.
- **Size.** No limit. The zip is read one member at a time from the file on disk; a 5 GB archive with its tracks past the 4 GB mark was read in Chromium in under a second.
- **A folder that was zipped again** is found one level down (`strava_archive_layout.ts`).
- **Member names written with backslashes** (some Windows tools write them when an unpacked export is zipped again) are read as the same paths: `openZip` (`core/zip_archive.ts`) lists and looks up every member with `/` as the only separator, so the KMZ, Garmin and backup-restore readers take such a zip too ([decisions § 3238](../architecture/decisions.md)). The phone's Strava reader does the same: `_memberName` in `strava_importer.dart` is the one place a member's name is read, for finding `activities.csv` (at the root or one folder down), for every track and for the photos, and a name that ends in a separator is a folder. The phone's other zip readers are not Strava's: the KMZ reader picks by `.kml` suffix, which either separator satisfies, and backup restore reads the app's own archive.
- **The result** (`StravaImportResult.svelte`) stays until dismissed: added, already here, left out by kind, dates covered, what is missing, what the archive's own files could not give (each run by name and date behind "Show these runs"), what failed, and a link to the runs. The import is held outside the page (`strava_import_session.svelte.ts`), so leaving the page neither stops it nor loses its result; closing the tab does stop it, which the browser asks about first.

**On the phone** (decisions § 3019). `strava_importer.dart` (`StravaArchive`) reads the zip from disk in its own isolate, a batch of at most twenty runs at a time, so neither the archive's size nor the years in it are limited. `StravaImportService`, one per run store, saves each batch and the row it ended at (`strava_import.json` in the app's support folder), carries on at the next launch after a kill (twice from the same row, then it stops and says so), and keeps the result until it is closed. Imported runs go to `LocalRunStore`'s import queue, which is not held in memory, and `drainImportQueue` uploads them sixteen at a time from the import, the sync cycle or the background sync. `ApiClient.saveImportedRuns` only inserts: an activity the server already holds is left as it is and the phone's copy is dropped. Kept per run: title, description as notes, moving time, distance, climb, cadence, average and maximum heart rate and the track's own (with health-data consent), and bests. Once a run is on the server, the import gives it its shoe (`matchStravaShoe` in `strava_gear.dart`, the web rule) and up to ten photos, EXIF and GPS stripped on the phone as a photo added by hand is ([decisions § 3081](../architecture/decisions.md)); the gear names and photo paths still to attach are saved with the position, so a killed app attaches them at the next launch. Said on the result as not imported: a photo past the tenth, a HEIC (the strip cannot clean it), one the archive lacks, one that fails to upload, and the photos of a run still waiting to upload when the import ends offline. Not kept: the private note. A zip of the unzipped folder is found one level down. Runs the account did not take because they are in Recently deleted are counted by whoever uploads the queue, the app or the background task, and the card says them and leaves them out of "added" (`run_notice_log.dart`, decisions § 3402).

What one row's file gives on the phone: GPX tracks that carry on from each other (the next starts within ten minutes and 100 m, same name and type, decisions § 3656) are one line, and the run takes the first such recording with a line (`RouteParser.recordingFromGpx`). Tracks further apart are not added, because the csv row may already count them. A TCX with several activities gives the first with a line; they are never joined. A run without a map whose file holds a track that does not fit its time or distance is not given it, and the result counts and names it (`TrackAttach.unfit`, `StravaImportService.unfitMaps`); one whose own map can be read, or could not be asked about, is not counted. A row with no distance is compared with another upload of the same run by the distance and time of its file (`_effortOf`), so the first copy takes what the second has.

**A row with an empty `Filename` is a manually entered or indoor activity** and imports from the csv alone, on both clients. **A `Filename` that names a file the archive does not hold, or a format no parser reads, fails the row into the `ImportFailureReport` on both clients** ([decisions § 676](../architecture/decisions.md)): the decision lives in `integrations/strava_track_member.ts` ↔ `_parseTrack` in `strava_importer.dart`. A track that will not decompress still brings the run on both clients, counted apart from the failures and from the maps a second pass can add (`unreadableMaps` on the web result, its "its file in the archive could not be read" line; `StravaArchiveBatch.unreadableMaps` and `StravaImportService.unreadableMaps` on the phone, saved with the position and shown on the phone's result card, decisions § 3270), because choosing the same file again cannot help it (decisions § 3196, § 3239). On the phone a gzip member cut short counts as one that will not decompress: `gzip.decode` returns what it has of a truncated stream without throwing, so `_gzipLengthHolds` compares the length the stream's last four bytes state with what came out, and a member that fails that check and then does not parse is listed in `unreadableMaps` rather than failing the row (one that still parses, such as a stream of several gzip members, is kept). A FIT with no session message (a watch that died mid-run) keeps the points the file recorded on both clients and nothing is reported; with fewer than two positions the run has no map, and only the web lists it as unreadable (decisions § 3239, § 3327).

**What each client keeps from a row** (read from `strava-zip.ts` and `strava_importer.dart`, 2026-12-23; `strava_archive_import.test.ts` runs a whole invented archive in the real column set through the web importer and pins the web column, decisions § 3196; `apps/mobile_android/test/strava_archive_audit_test.dart` runs the same archive through the phone's reader and pins the phone column, decisions § 3239). Both read the row through the `strava_export_csv` pair, so a column is either read by both or by neither.

| From the archive | Web | Phone |
|---|---|---|
| Activity Name | `runs.title`, empty when the row has none | `metadata.title`, absent when the row has none (the run shows its date) |
| Activity Description | `metadata.notes` | `metadata.notes` |
| Activity Private Note | not kept | not kept |
| Moving Time | `duration_s` (elapsed when the row has no moving time) | the same |
| Elapsed Time | not kept when there is a moving time | not kept |
| Distance (the metres block) | `distance_m`; the file's own total only when the row has none | the same |
| Elevation Gain | `elevation_m` | `metadata.elevation_m` |
| Average and Max Heart Rate | `metadata.avg_bpm`, `metadata.max_bpm`, with health-data consent | the same |
| Average Cadence | `metadata.cadence_spm`, doubled to both feet | the same |
| Activity Type | `activity_type` (run, walk, hike) and `metadata.strava_activity_type`; any other sport left out and counted | the same |
| Activity Gear | the runner's shoe of that name | the same, once the run is on the server |
| Media | up to ten photos | up to ten photos |
| The activity file's track | kept, with bests | kept, with bests |
| The file's heart rate, a run with a map | on the track's points | on the track's points |
| The file's heart rate, a run with no map | kept as a series, with consent | kept as a series beside the run, sent once consent reads as given (decisions § 3174) |
| A file that will not unpack | the run is kept; the result says its file could not be read | the run is kept and named in `unreadableMaps`; the result card counts them and lists each by name and date behind "Show these runs" (`widgets/strava_import_status.dart`), also after the app is reopened |
| A FIT with no session and two or more positions (the watch died before closing the file) | the run is kept with the points the file recorded, their heart rate and the watch's distances; nothing is reported (`parseFitActivity` in `garmin-fit.ts`; the Garmin import still skips such a file) | the same |
| A FIT with no session and fewer than two positions | the run is kept without a map, with the file's heart rate; the result says its file could not be read | the same (`unreadableMaps`, decisions § 3657) |
| A csv row with no distance | stored with the file's: a clean device distance stream, else the FIT session's total, else the length of the line. Compared with the runs already here by that distance too, once the file is read (`effortOfFile`, decisions § 3657) | the same |
| A file the archive does not hold, a corrupt FIT, an unreadable date | the row fails and is named (by its Strava id when it has no name); the rest import | the same |
| Who can see the run | only the runner | only the runner (`saveImportedRuns` sends no visibility) |
| A GPX or TCX cut off part-way | the row fails and is named, in every browser (decisions § 3373) | the same |
| A GPX or TCX with a raw `&`, an undeclared namespace prefix, or NUL padding or other text before or after its root element | read whole: `repairXml` (`xml_repair.ts`) puts the three right when the browser's parser refuses the file (decisions § 3392, § 3399). A second document after the first is still refused | the same; its parser takes all three as they stand, and refuses a second document |
| A GPX, TCX or KML that has a DOCTYPE and text after its root element | read whole: the DOCTYPE is dropped, so an entity it declares stays as written and nothing it names is fetched. A second DOCTYPE, or one after the root, is refused (decisions § 3417) | the same. A DOCTYPE that never closes is refused before the parser is given the file, because the parser takes seconds over a small one (`xml_doctype.dart`, decisions § 3421) |
| A GPX, TCX or FIT this app wrote, uploaded to Strava and now back in its archive | the file names the run: skipped when the account still has it (under its own id or a restored copy's), not added and counted as deleted when it is in Recently deleted. When Recently deleted cannot be read nothing is imported, to try again (decisions § 3417, § 3432) | the named id is kept with the run (`metadata.exported_run_id`), and the upload asks the account and Recently deleted about it before anything is sent |
| A file that names no run, for a run in Recently deleted | not added and counted as deleted when both started in the same second, or within 180 s with distances 5 % apart or less, under way at the same moment, and the account holds no such run (decisions § 3432, § 3469) | the same check on upload, for every import; a held-back run the runner retries goes up anyway |
| A map over the `runs` bucket's 25 MB (gzipped) | the run is saved without it and named under `tooLargeMaps`, on every pass; nothing over the limit is sent, and a 413 from Storage counts the same (`sendTrack` in `core/run_track_attach.ts`, decisions § 3388) | a run already on the account: the same (`TrackTooLargeException`). A new run waits on the phone with its map, named in the same list, until the runner opens it and saves it without the map (decisions § 1009) |
| A GPX whose recording goes on in another `<trk>` | its tracks are joined by the Garmin import's rule (`parseActivityFile` in `import.ts`, decisions § 3656) and the run gets the whole line. The row says there is one activity, so a track that is a recording of its own is neither joined nor added: the first recording with a line is the map | the same |
| A run already here without a map | given the archive's, with the bests read from it, whichever source brought the run, and also when it is matched by the Threkir id in its file or as another upload of the same run (decisions § 3507), a run this import has just added included (§ 3523); the result says how many, how many of those runs other people can see (`shownMaps`, public or followers-only: the map shows at once, with the privacy zones applied), how many to try again (`missingMaps`), which the archive cannot give (`unreadableMaps`), which are too large to store (`tooLargeMaps`) and which were refused because the file's track does not fit the run's start, time or distance (`unfitMaps`: counted once a run, for a run that has no map and got none from another file of the same import). A map attached meanwhile by another client keeps its file (`core/run_track_attach.ts`). Until then, a run whose map file is gone opens with "The map file for this run is missing" on both, no Retry and no distance recalculation (`map_lost`, decisions § 3764) | the same for a run on the server, when signed in and online (`fetchRunIdsWithoutTrack`, `attachImportedTrack`); a run whose copy on the phone holds a track is left alone, as sync sends that one (decisions § 3373), unless the track is held back, which nothing sends (§ 3657). It says how many other people can see too. A new run takes what its own row lacks from its other uploads in the archive before it is saved, so it is counted as added and not as given a map (`_withOtherUploads` in `strava_importer.dart`, decisions § 3523) |
| A run already here whose stored map is lost: its file is gone from Storage, or downloads whole and does not unpack or parse | the map is put back from the archive, with the bests the run lacks (`repairTrack`, decisions § 3657). Looked at when the folder's list lacks the file or states a size too small for one (`fetchStoredMapIds`), or when the map is opened for heart rate. A download that failed or was cut short is not a lost map, and a map that can be read is never replaced, except one that is short (the next row). A run from Strava, here and in the row above, must still have the start, time and distance the archive states, and the track itself must lie within them (`mapFitsRun`, `trackWithinRun`): a crop on Strava changes them, and an older archive holds what the crop took off. A run a sync gave Strava's own track (`strava_track: stored`) gets nothing back, as its figures never followed a crop (§ 3764). A Garmin file or bundle puts a lost map back too (`attachMap` in `garmin-zip.ts`): on a run from Garmin only while it has the file's start, time and distance (`mapMayBePutBack`), so one edited here is not repaired; on a run from Strava only when the track lies within the run's own figures; on any other run as it is | the same (`fetchDoubtfulMaps`, `attachImportedTrack`), always from the archive and never from the copy on the phone, which may be from before a crop. When a pulled Strava row's figures moved, the phone drops its own track if the account names a map, and otherwise keeps it to draw on this phone only: it is not uploaded, shared, exported or made a route (`track_held_back`). Once the archive's map is stored for such a run, the held track goes. Only for a run whose `external_id` is the archive's `strava:<id>`; web also repairs one it matched another way. A map in the folder is opened when the run has no heart rate, the row has it and consent is given |
| A Strava run already here whose map is only the first of the joined tracks in its GPX, as imports before decisions § 3686 stored it | the whole map replaces it, with the bests the run lacks or that are quicker in the whole run, written before the map so a failure leaves both for the next import (`mapMayBeCompleted`, `isSameTrack`, decisions § 3764). Only when the stored map is that first track point for point, place and time; the run is the archive's own `strava:<id>` and still has the archive's figures; the file did not change while it was read; and `strava_map_completion` answers `allowed`. It answers `unclear`, and the map stays, for a run from the Strava link (`import_provenance`), one a later sync gave Strava's own track (`strava_track: stored`), or one whose stored file is not the runner's own upload from when the run was added: any of those may be a crop. It answers `shared` for a run that is public, followers-only, shared with a named person, or whose runner has an active coach: the map stays and the run is named under `sharedMaps`. Only a GPX with more than one `<trk>` in its text is parsed for this. Counted with the maps given; one that fails is only logged, as the run has a map, and the next import tries again | the same (`mayBeShort` in `fetchDoubtfulMaps`, `attachImportedTrack`). The phone's own copy takes the whole track in the same pass when it was that first track too. Both ask `strava_map_completion` again right before the upload. A phone that holds the short copy of a run web completed marks it when it next pulls the run, which the stored file's trigger has stamped again, and reads the account's map the next time the run is opened (`track_outdated`, decisions § 3770) |
| Heart rate and a shoe a run already here lacks, whichever source brought it | given the archive's: the average and maximum when it has no average, the readings when it has none (its map is opened to know), and the shoe when it has no gear. The readings go first, so a run whose readings did not land still has no average and is tried again. Never without health-data consent, a withdrawal part-way counts as nothing given, and nothing the run has is replaced (`core/run_heart_rate.ts`, `fillRunHeartRate`, `setRunShoeWhereNone`, decisions § 3495). A run matched by the Threkir id in its file, or as another upload of the same run, is given the same; the other upload goes after every row, so the run's own row comes first, and it brings no photos (decisions § 3507). A run this import added is filled the same way (§ 3523). A map whose file is gone from Storage holds no heart rate back: missing for its owner, not in the folder's list and still named by the run (`storedTrackIsGone`); any other failure is one to try again. A corrupt one holds none back either (`storedTrackIsCorrupt`, § 3657), and is put back first when the file has a track. The result says how many were given each, and how many heart rates to try again (`missingHeartRate`) | the heart rate by the same rule for a run that has none (`_addedBy` in `api_client.dart`, decisions § 3448). The run's map is opened before readings are added beside it; one that cannot be read leaves them on the phone for a later try, and one whose file is gone or corrupt, by web's rule, does not (`attachImportedHrSeries`, `_storedMap`, decisions § 3507, § 3523, § 3657) |
| Photos a run already here still lacks | uploaded from the archive when the run says which it is owed (`metadata.import_pending_photos`). A failed upload is one to try again (`missingPhotos`); a file that can never be stored is given up, and one this archive lacks stays owed, both counted as not imported (`lostPhotos`) | the same, except for a new run that waits on the phone because its map is too large: its photos are counted apart (`photosHeldByMap`), and the result says to upload the run without its trace first and then choose the file again (decisions § 3399). The rest is the same, when signed in and online, asked after the runs waiting on the phone have gone up, so the pass that sends a run sends its photos; `photos` counts what web splits into `lostPhotos` and `droppedPhotos` |

The elapsed time and the private note are left behind on purpose: nothing here reads an elapsed time, and a private note has no field that stays private when the run is later shared.

**Six columns are mandatory**: the activity's id, date, type, file name, time and distance. A file without one is refused whole and names it, because a guess would put a wrong value on every run in the archive (decisions § 979 + § 1042). A blank cell stays lenient per row, except the date, which fails that row rather than filing it under today.

**A refusal of the WHOLE file is translated; a per-row failure keeps its diagnostic English.** The seven file-level refusals both web importers can raise — signed out, the runs already here not readable, a zip with no `activities.csv`, an `activities.csv` with no rows, the missing-column list, Garmin's "choose a .fit or a .zip", and a zip this app wrote (`threkir_download`, raised by `garmin-zip.ts` and `strava-zip.ts`) — travel as an `ImportRefusedError` carrying a reason IDENTIFIER plus its specifics as data (`integrations/import_refusal.ts`), and `i18n/import_refusal_message.ts` assembles the sentence from the catalogue at the render layer. Nothing else thrown is shown bare either: it is framed inside `settingsIntegrations.stravaZipImportFailed` / `garminImportFailed`'s `{error}` slot, the issue #345 shape. The per-row `detail` in the `ImportFailureReport` stays a raw log-safe string on purpose — it is a diagnostic pasted into a support thread, beside a `reason` that IS keyed ([decisions § 1058](../architecture/decisions.md)).

**Unit quirk (issue #380).** `activities.csv` carries two numeric blocks. The first block's `Distance` follows the athlete's display unit at export time, km or miles, with nothing in the file saying which. The second repeats it in metres. The reader takes the second, and the first only when a single `Distance` exists. `Elevation Gain` is always metres.

### How much a zip may unpack to

`openZip` (`core/zip_archive.ts`), the one zip reader on web, counts what comes out of a member as it inflates and throws `ZipTooLargeError` past a limit ([decisions § 3656](../architecture/decisions.md)):

- **One file: 320 MB** (`MAX_MEMBER_BYTES`). A Garmin TCX recorded every second for 112 hours is about 273 MB. A backup's members get 512 MB, because `runs.json` holds a whole history. A gzipped track is held to the same 320 MB wherever one is read: in an archive or a backup, and as a run's stored map (`util/gunzip.ts`). A stored map past it is not taken for a corrupt one, so no import writes over it. The limit is in `core/unpack_limit.ts`.
- **The whole archive: 64 times its own size, and never less than 1 GB** (`MAX_ARCHIVE_RATIO`, `MIN_ARCHIVE_BYTES`). Reading a member twice counts once. A `.gz` inside a Strava zip counts packed and unpacked (`zip.gunzipped`). A zip wrapped in the bundle is opened with `zip.nested`, which spends the same allowance.

Only the member that goes past a limit is lost. The Garmin import counts it as failed under its name with the reason "File too large"; the Strava archive import keeps the run its csv row describes and names it among the runs without a map. The rest still import. An `activities.csv` or a KMZ too large to read has nothing to fall back to, so the page says which limit it passed (`importZip.*`).

The phone holds one member to the same 320 MB, 512 MB in a backup, and a gzipped track to 320 MB (`readZipMember` in `zip_member.dart` for the Strava archive import, KMZ routes and the backup restore; `gunzip` in `core_models` for every track). A KMZ past it says so whether it was picked in the app or shared from another one. The `archive` package can only inflate a member whole, so the phone inflates the packed bytes itself. It has no limit for the whole archive, because it reads members one at a time and keeps none. A member marked as a symbolic link is left out of the listing (`openZipArchive` in `zip_member.dart`): the package's own `ZipDecoder` inflates one while it lists the zip, before any limit applies, so no other file in `lib` may use it (`zip_member_test.dart`). Neither Strava nor our backup writes links.

### Import failure reporting

Both web bulk importers (`strava-zip.ts`, `garmin-zip.ts`) carry a `failures: ImportFailureLog` alongside the `failed` counter. Each caught error is classified by the pure `apps/web/src/lib/integrations/import_failures.ts` into one of `network` / `auth` / `rate_limited` / `too_large` / `unparseable` / `rejected` / `unknown` and recorded with the activity name, its start (Strava, from the CSV cell), and a log-safe `code: message` detail — never the PostgREST `.details` / `.hint`, which echo row fragments (`core/supabase_error.ts`). The list is capped at 200 entries with the overflow counted in `truncated`, so a pathological archive can't turn the failure log itself into the OOM.

`ImportFailureReport.svelte` renders it under each import card on `/settings/integrations`: a reason tally, a per-activity list, and a CSV download (`<provider>-import-failures.csv`, English column headers so two reports merge). It outlives the progress bar; for Strava it sits inside the import's result and goes when that is dismissed. **Re-running the import is the retry** — both importers dedupe against what already landed, so nothing duplicates; what the runner was missing is the information to decide whether re-running is worth it.

**Mobile carries the same report.** `apps/mobile_android/lib/import_failures.dart` is the Dart twin (registered as the `import_failures` parity pair, 22 mirror tests each), and `widgets/import_failure_report.dart` renders it on the Import screen — reason chips, an expandable per-activity list, and a CSV handed to the OS share sheet rather than downloaded. All three mobile importers feed it **at the point they catch**: `strava_importer.dart` records the CSV row's activity name and parsed start rather than the archive path, `health_connect_importer.dart` records the workouts it previously dropped into a `debugPrint` with nothing on screen (plus a route read that failed outright, which is otherwise indistinguishable from a source holding no routes), and `csv_run_importer.dart` records each rejected row under its 1-based row number. The shared save loop in `import_screen.dart` appends its own local-save failures to the same log, so the runner reads one list.

One mobile-only disclosure has no web counterpart: web imports one activity at a time, so a push failure IS a per-item failure, whereas mobile saves locally then batch-pushes. That push reported nothing at all — it swallowed its throw, and `saveRunsBatch` signals a PARTIAL failure by returning the ids whose track upload failed rather than by throwing, so a half-landed batch read as a clean import too. Both push sites (the shared save loop and the route backfill) now count the returned set as well as the throw, and `importStatusCloudPushDeferred` carries the number: 3-of-400 pending is a different fact from 400-of-400. It stays a note rather than N `ImportFailureReport` entries, because those name an activity that did not import and exist to decide whether re-running is worth it — these runs DID import, are on the device, and `SyncService` retries them without one. The sidecar write that records the pushed runs as synced is its OWN try/catch, not part of that count: it runs after `saveRunsBatch` returned, so its failure cannot mean the runs are absent from the server — it only leaves this device re-reading them as unsynced on the next cold start, and the re-push upserts onto the same rows. Folding it into the push's catch reported the whole batch as deferred when every upload had succeeded, so it gets a `debugPrint` and no disclosure rather than a borrowed one.

A consequence for Garmin: `importFitFile` / `importRouteActivity` no longer return a `'failed'` disposition, they **throw**, so the loop's single catch is the one funnel where a failure gets a reason. A per-activity `.zip` wrapper still falls through to a later `.fit` member if an earlier one throws.

### Webhook (real-time sync)

Register once per app (not per user). Strava pushes a notification within seconds of a user creating, updating, or deleting an activity.

Webhook handling has migrated to the Go worker: `apps/job_worker/internal/stravahook/server.go` (POST `/v1/strava/webhook`) validates the URL secret + verify-token + freshness, enqueues a `kind='strava_event'` job, and only then dedupes via `webhook_events` (a duplicate takes its job back); the worker drains the job asynchronously (`internal/handler_strava_event.go`) — matching Strava's "ack within 2s" requirement, which the old synchronous Edge Function regularly missed on a cold activity-detail fetch. The deprecated Edge Function `apps/backend/supabase/functions/strava-webhook/index.ts` stays deployed as a rollback path until the operator repoints Strava's `push_subscriptions` URL. Both paths share the ingest helpers in `apps/backend/supabase/functions/_shared/strava.ts` / the Go equivalents and the `webhook_events` dedupe table. Sketch of the (Edge Function) flow — auth, retries, refresh, sport-type filtering elided; read the source for the full version:

```typescript
// 1. URL-secret guard (Strava doesn't sign POSTs)
const secret = new URL(req.url).searchParams.get('secret');
if (secret !== Deno.env.get('STRAVA_WEBHOOK_SECRET')) return new Response('forbidden', {status: 403});

const { object_type, object_id, aspect_type, owner_id } = await req.json();
if (object_type !== 'activity') return new Response('OK');           // ack non-run events
if (!['create', 'update', 'delete'].includes(aspect_type)) return new Response('OK');

// 2. Service-role client (the webhook isn't a user request).
// secretKey() from _shared/api_keys.ts resolves sb_secret_… with a
// legacy service_role fallback — never read the key env vars directly.
const supabase = createClient(Deno.env.get('SUPABASE_URL')!, secretKey());

// 3. Queue the event BEFORE anything can acknowledge it (event.ts, § 3171):
//    a `strava_event` job held for 10 minutes, then the dedupe row.
const jobId = await queueStravaEvent(supabase, event, JOB_HOLD_MS);
if (jobId === null) return Response.json({ error: 'queue_failed' }, { status: 500 });
if (await isDuplicate(supabase, event)) return takeBackJobAnd200();
if (aspect_type === 'delete') return leaveToQueuedJob();             // the worker removes runs (§ 3412)

// 4. Look up the LIVE link WITHOUT joining secrets — tokens live in Vault.
//    Zero, one or several rows (several predate the unique index, § 2622).
const owner = await resolveStravaAthleteOwner(supabase, String(owner_id));
if (owner.status === 'lookup_failed') return leaveToQueuedJob();       // transient: the worker retries
if (owner.status === 'none') return takeBackJobAnd200();              // unknown athlete: drop
const userId = owner.userId;                                          // 'many': the most recently updated link

// 5. Dedupe before refresh — repeated webhooks are common
if (await isAlreadyImported(supabase, userId, object_id)) return takeBackJobAnd200();

// 6. Fetch tokens from Vault; refresh if within 5 min of expiry
let { accessToken, expiresAt } = await getTokens(supabase, userId);
if (expiresAt - Date.now() < 5 * 60_000) ({accessToken} = await refreshStravaToken(supabase, userId));

// 7. Fetch + filter + ingest via the same code path as backfill
const activity = await fetchStravaActivity(accessToken, object_id);
if (!isRunOrWalkOrHike(activity.sport_type)) return takeBackJobAnd200();
await ingestActivity(supabase, userId, accessToken, activity);

// 8. Done. A throw, a throttle or an outage above brings the job forward instead.
return takeBackJobAnd200();
```

Important properties of the real implementation:

- **Nothing is acknowledged that could still be lost** ([decisions § 3171](../architecture/decisions.md)). Strava redelivers when it has no 200 within about two seconds, and the redelivery is acknowledged as a duplicate from the `webhook_events` row alone. So both receivers queue the event as a `strava_event` job first and reserve the row second. In the Go endpoint that is all: a duplicate takes its own job back, and a row that could not be written is no reason to refuse an event already queued. The Edge Function (`strava-webhook/event.ts`) also does the work itself, so it first queues the event as a `strava_event` job, held for ten minutes (longer than a function may run), and only then reserves the row. Finished work, and a refusal a retry cannot change, takes the job back. A throttle, a 5xx, a dropped connection, a failed database read or write, or a track Strava would not give yet brings the job forward and answers 200; a request killed part-way leaves it to come due by itself. The Go worker then does the event, with the checks that keep it from importing a run twice or widening one. In either receiver, an event that could not be queued is answered 500 with nothing reserved, so Strava's redelivery is worked. What can still end an event undone: 12 failed attempts over about 32 hours, or a worker that dies or loses the database in the middle of an attempt, which leaves the job `running`. The failed-jobs and stuck-jobs alerts show those. This needs the worker running with its Strava credentials; without them the event waits like in an outage, with an error in the worker's log, and fails once its attempts are spent. A run the runner deletes between attempts is not imported again: the job carries its id as `imported_run_id`.
- **Tokens live in Vault** (decisions §41). The integration row exposes `user_id` + `external_id` + `scope`; the actual `access_token` / `refresh_token` go through `get_integration_tokens` / `set_integration_tokens` SECURITY DEFINER RPCs.
- **One live account per Strava athlete** ([decisions § 2622](../architecture/decisions.md)). `integrations_live_external_id_uniq` is a partial unique index on `(provider, external_id)` over live rows (`disconnected_at is null`). `connect` looks up the athlete's live holders with the secret key before it writes and refuses `409 strava_already_linked` when another account holds it; the index's 23505 maps to the same code for two connects that race. A connect makes the link live in its last write, after the tokens are stored (`strava-import/connect_store.ts`, [decisions § 3179](../architecture/decisions.md)): a missing row is created with `disconnected_at` set, a live link to a different athlete is taken down first, the tokens go to Vault, and one update then sets the athlete and clears `disconnected_at`, provided the tokens are still there. Storing tokens takes the same row lock as a deauthorization, so the two wait for each other. A failure on the way leaves the link not connected, or the same athlete's link as it was; a refused athlete's tokens are dropped. `sync` answers `strava_not_connected` for a link that is not live. Rows duplicated before the index existed are left alone by the migration, which builds the index only when there are none. An operator retires them with `private.resolve_duplicate_athlete_links()` (dry run by default; `true` disconnects all but the most recently updated link per athlete with reason `duplicate_athlete`, drops their Vault tokens and builds the index); the Strava card then says to disconnect the other account first. Until then the webhook routes each event to that same most recent link and logs `strava_duplicate_athlete_link`.
- **Grants are revoked only when nobody else depends on them.** A Strava deauthorize ends the athlete's whole grant to this app, every token included. So the `missing_scope` refusal revokes the grant it was just issued only when no live integration holds the athlete. A reconnect revokes the previous grant only when it belonged to a different athlete that no other live link holds, after the new tokens are stored, refreshing an expired access token for that one call; a failure there is logged and never fails the reconnect. `strava_already_linked` revokes nothing: the grant is the other account's too. Disconnect and account deletion check the same way (`ownStravaGrantRevocable` in `_shared/strava_disconnect.ts`): with another live link on the athlete they skip the Strava revoke and still drop this account's tokens and link; Disconnect answers `strava_deauth: 'skipped'` and the deletion audit records `strava_deauth: 'skipped'`. A failed holder lookup revokes nothing and reports `failed`.
- **Strava's deliveries are never rate limited** ([decisions § 3179](../architecture/decisions.md)). They come from a few addresses, so both receivers compare the secret first and count only wrong guesses (60 an hour per address, `strava-webhook/gate.ts` and the Go `refuseUncredentialed`); no refusal reads the body, and in the Edge Function a count that cannot be kept refuses the caller with 503.
- **An activity is known by either key**: `external_id = 'strava:<id>'`, which every path writes and is all a phone archive import has, or `metadata.strava_id`, which is all an older web import has (`isAlreadyImported`). No unique index covers the older key, so a read that failed is never taken as "not imported": the webhook hands the event to the queue, and a sync whose history read failed imports nothing and reports itself unfinished.
- **Neither receiver is configured in production** (checked 2026-12-17 without credentials: the Go endpoint answers 404, which it does when its secrets are unset, and the Edge Function answers `503 webhook_not_configured`). Until one is, a connected account is read only when the runner connects or syncs.
- **A deletion or an edit on Strava reaches the run the link imported** ([decisions § 3412](../architecture/decisions.md)). Strava's [API Policy](https://www.strava.com/legal/api_policy) § 6.3 (read 2026-12-26) requires a deletion to be reflected within 48 hours. The worker asks Strava first, because a delete event also comes for an activity the runner only hid from us ([webhook docs](https://developers.strava.com/docs/webhooks/)); on a 404 the run goes to Recently deleted and is erased 46 hours after the event. When the link has ended and nobody can be asked, the event is followed if that link had `activity:read_all`, and a phone's own copy cannot put the run back ([decisions § 3425](../architecture/decisions.md)). A deletion also reaches runs the link imported before the account linked another Strava athlete, and marks a run already erased here, so a phone's copy stays out ([decisions § 3532](../architecture/decisions.md)). An edit replaces the name, type or figures only where the run still holds what Strava last said (`private.followed_strava_activities`); a run that became a ride there becomes a ride here, and one that became a swim keeps its type. Archive imports and runs recorded here are never touched.
- **Sport-type filter narrows to run / walk / hike.** A user's bike ride or swim is acknowledged but not ingested. The answer comes from the shared classifier (`_shared/strava_activity_kind.ts`, a byte copy of the web module, and the worker's `strava_activity_kind.go`), both held to `fixtures/strava_export_cases.json`.
- **An athlete deauthorization disconnects the integration.** When an athlete revokes our access from their Strava settings, Strava pushes `object_type: "athlete"`, `aspect_type: "update"`, `updates: { authorized: "false" }`, and its API terms require acting on it. Both receivers do: the Edge Function calls `disconnectDeauthorizedAthlete` (`_shared/strava_disconnect.ts`), and the Go endpoint enqueues a `strava_event` job whose handler does the same work. Both leave it to one SQL function, `disconnect_deauthorized_athlete` ([decisions § 3183](../architecture/decisions.md)), which locks the athlete's live link, compares when its tokens were stored with the event, and drops the Vault tokens and stamps the row in the same transaction, so a runner connecting again at that moment keeps the new link. The row is stamped `disconnected_at` with `disconnected_reason = 'athlete_deauthorized'` — the same end state as the user-initiated Disconnect (`disconnectStravaLocally`, reason `user_initiated`), minus the `/oauth/deauthorize` call, since the grant is already dead at Strava. The Strava card then says the connection ended, and when, until the runner connects again or dismisses it; so does a link ended for a dead grant (`invalid_grant`), but not one the runner ended ([decisions § 3397](../architecture/decisions.md)). The event is freshness-gated but not deduped (disconnecting is idempotent), and it never cuts a grant made after it: tokens stored more than two minutes after `event_time` are kept, and within two minutes either way the function changes nothing and the worker asks Strava by refreshing them; a refusal cuts the link only if no tokens were stored meanwhile. A worker that reaches a database without the function waits like in an outage. When the Edge Function's teardown fails, or is that close a call, it queues the same `strava_event` job. Either receiver answers 500 only when the job could not be queued; every other exit is a 200. The Go decoder now also declares `subscription_id` and `updates`, which Strava sends on every event and which its refuse-unknown-fields decoder used to answer with a 400.

### Your Strava clubs (web)

A connected runner sees their own Strava clubs on **My clubs** and can set each up on Threkir or link it to a club they run there (issue #1151 step 4, [decisions § 1959](../architecture/decisions.md); the surface is described in [clubs.md § Your Strava clubs](clubs.md#your-strava-clubs)). The `strava-clubs` Edge Function serves it, for the caller only:

- `{ action: 'list' }` calls `GET /athlete/clubs` (100 per page, at most 3 pages) with the caller's stored token, refreshed through `refreshStravaToken` when it is within 5 minutes of expiry, and answers `{ status: 'connected', clubs }` — Strava club id, name, city / state / country, sport type, member count, https profile image, whether Strava said the caller administers it, and the Threkir club linked to it when the caller can see that club. Not connected is `{ status: 'not_connected' }` and a refused refresh or a Strava 401 is `{ status: 'reconnect_required' }`, both 200s. A Strava 429 (`strava_rate_limited`), any other Strava failure (`strava_unavailable`) and unset credentials (`strava_not_configured`) are all a 503. Nothing is stored: Strava's terms allow showing an athlete their own clubs, not collecting them into a directory.
- `{ action: 'link', club_id, strava_club_id }` calls `GET /clubs/{id}` and proceeds only when the body says `membership: 'member'` with `admin` or `owner` true, then records the link through the service-role-only `set_club_strava_link` RPC.

Both endpoints are readable with the `read` scope, which the connect flow has always requested alongside `activity:read_all`, so no reconnect is needed. The web half is gated on `isStravaConfigured()` and is inert on a build without `PUBLIC_STRAVA_CLIENT_ID`. The phone has the same section, gated on `STRAVA_CLIENT_ID`.

### Key endpoints

| Endpoint | Method | Purpose |
|---|---|---|
| `/athlete/activities` | GET | Backfill historical activities (paginated) |
| `/activities/{id}` | GET | Full activity detail (splits, gear, HR) |
| `/activities/{id}/streams` | GET | Raw GPS track, altitude, HR timeseries |
| `/athlete/clubs` | GET | The caller's own clubs (`strava-clubs` `list`) |
| `/clubs/{id}` | GET | One club, with the caller's `membership` / `admin` / `owner` (`strava-clubs` `link`) |
| `/push_subscriptions` | POST | Register webhook endpoint |
| `/oauth/token` | POST | Exchange auth code or refresh token |

### Rate limits

- 200 requests per 15 minutes and 2,000 per day overall; 100 and 1,000 of those for reads, which is every call an import makes
- The short limit resets on the quarter hour, the daily one at midnight UTC ([Strava's rate-limit page](https://developers.strava.com/docs/rate-limits/), read 2026-12-26). A 429 documents no `Retry-After`, so `stravaLimitResetsAt` (`_shared/strava_rate_limit.ts`) reads which limit is spent from the `X-RateLimit-*` and `X-ReadRateLimit-*` headers. A throttled sync or connect answers `retry_after_s` beside `rate_limited`, and `strava-clubs` answers it beside `strava_rate_limited`; it is null when the headers do not say (a 503, a missing header). Both clients word it through `stravaRetryWait` (the `strava_sync_result` pair) as about N minutes or hours, and as "a while" when it is null or absent (decisions § 3349); the clubs list says it beside its Retry as a club link does (decisions § 3356).
- Per-app limits, not per-user — plan the backfill carefully (batch across users)
- Request a quota increase via Strava developer portal once you have active users

### Data mapping

**Provenance** (issue #1455, decisions § 2623). Strava's `flagged`, `manual` and `trainer` booleans become `metadata.import_provenance` (`flagged` > `manual` > `trainer`, all false is `recorded`, none present writes nothing): `stravaImportProvenance` in `_shared/strava.ts` for the `strava-import` backfill and the webhook Edge Function, and `StravaImportProvenance` in the Go worker's `strava_event` ingest. Park course boards count only `recorded` or unmarked runs. The same two writers mark a run `metadata.indoor` when `trainer` is true or the sport is `VirtualRun`, by the shared `stravaActivityIndoor` rule (decisions § 3149); provenance and `indoor` are separate keys, so a flagged treadmill run is `flagged` and indoor. Strava's webhook sends no event when an activity is flagged after import, so a later flag is not picked up; the Strava ZIP import does not read provenance yet.

```typescript
function toRun(activity: StravaActivity, stream: StravaStream, userId: string): Run {
  return {
    id: crypto.randomUUID(),
    user_id: userId,
    started_at: activity.start_date,
    duration_s: activity.elapsed_time,
    distance_m: activity.distance,
    track: decodePolyline(stream.latlng),   // Google encoded polyline → [{lat, lng}]
    source: 'strava',
    external_id: `strava:${activity.id}`,
  };
}
```

---

## parkrun barcode

A runner can carry their parkrun barcode in the app and show it at the finish funnel (issue #1148 steps 4-5). It needs no parkrun data, only the runner's own athlete number, which they type in themselves, so nothing is fetched from parkrun. It is the only parkrun feature left: the results import and the upcoming-events feed were removed ([Removed: scraped integrations](#removed-scraped-integrations)). Runs imported before the removal keep `source = 'parkrun'`, their source badge and filter, and their `runs.metadata` `event` / `position` / `age_grade` / `run_number` keys (legacy now, with no writer — [metadata.md](../backend/metadata.md)), and they still count toward PRs (#429).

- **Storage.** The number lives where it already did: `user_profiles.parkrun_number`, column-locked from every non-owner read (`20260707_001`; the owner reads it through `get_my_profile`). It is in the Art 20 export (`profile.json` + the backup's `user_profiles.json`) and goes with the row at Art 17 deletion (`user_profiles` cascades from `auth.users`). Both clients save it in canonical form through `normalizeParkrunAthleteNumber` (web `integrations/parkrun_barcode.ts` ↔ mobile `parkrun_barcode.dart`, a parity pair), which accepts `^A\d{1,12}$` after forgiving whitespace and a lowercase `a`. The web account field (`/settings/account`) and the mobile barcode screen's number dialog refuse anything else. The column enforces the same format since `20270818000001` / `…02` ([decisions § 1948](../architecture/decisions.md)): `private.normalize_parkrun_number` is the normaliser's SQL twin, a BEFORE trigger canonicalises any write it can (an older mobile build sending `a 123 456` still saves), and `user_profiles_parkrun_number_format_chk` (`^A[0-9]{1,12}$`) refuses the rest with 23514. Existing values were rewritten through the normaliser, NULL where it could not place them. A backup restore never writes the field: both clients strip it from the archived profile.
- **Symbology.** Code 128, carrying the number with its leading `A` (`A123456`). Verified against two independent third-party implementations rather than guessed: the [dfyb.run](https://github.com/sargant/dfyb.run) Apple Wallet pass generator emits `PKBarcodeFormatCode128` with the athlete id as the message, and the [parkrun barcode Connect IQ widget](https://github.com/xehpuk/parkrun-barcode-garmin-connect-iq) draws Code 128 set B (start symbol 104) over the id's bytes. parkrun publishes no specification. The encoder is in-repo (no barcode dependency existed in either tree, and the symbology is a 107-entry table plus a mod-103 checksum), always set B, and its tests pin reference module strings built from JsBarcode's independent `BARS` table. A 10-module quiet zone is drawn each side, per ISO/IEC 15417.
- **Surfaces.** Web: a card on `/settings/integrations` (`ParkrunBarcodeCard.svelte`, ungated) with a full-screen overlay. Mobile: `ParkrunBarcodeScreen`, reached from a tile on the integrations screen and, once the device holds a number, from a shortcut on the You tab. Both draw black on white in either theme, print the number under the bars, and label the code for screen readers.
- **Offline.** Mobile caches the number in `SharedPreferences` (`parkrun_barcode_cache.dart`), tagged with the account that wrote it, read back only for that account, refreshed whenever the screen reaches the server, and cleared at sign-out. A failed refresh keeps the cached code on screen with a note saying so.
- **Brightness.** The screen keeps the display awake (`wakelock_plus`, already a dependency) and raises it to full through `run_app/screen_brightness`, a small channel rather than a new plugin: Android overrides only the activity window (`ScreenBrightnessBridge.kt`), iOS saves and restores the device level (`AppDelegate.swift`), and the screen restores it whenever the app leaves the foreground. Web cannot set brightness, so the full-screen view asks the runner to.
- **Phone screens.** parkrun's support centre has an article titled "Can I bring my barcode on my smartphone or watch instead of printing it?", and the Connect IQ widget's README says digital barcodes are not endorsed by parkrun, though volunteers using the Virtual Volunteer app scan them. Both surfaces therefore say, neutrally, that phone barcodes are not officially supported and a printed copy is worth carrying.

## Removed: scraped integrations

Removed 2026-11-10 by owner decision ([decisions § 2467](../architecture/decisions.md)): **no integration may scrape a third party's website.** Each of these read pages or internal feeds the provider does not publish as an API, so each was removed outright rather than gated.

| Removed | What it did | Why it went |
|---|---|---|
| parkrun results import (`parkrun-import` Edge Function) | Scraped parkrun's public athlete results pages by athlete number into `source = 'parkrun'` runs. Surfaces: web Settings → Account "Pull latest parkrun results", the parkrun card / tile on both clients, the mobile import dialog, the onboarding "Bring your running history" parkrun row, `api_client.importParkrunResults` | No permission from parkrun, against its stated position on scraping and its registration terms; accepted any athlete number, so it could pull a third party's personal data; likely engaged Apple App Review guideline 5.2.2; and the landing page listed parkrun as if it were a partner |
| parkrun upcoming-events feed (`race-listings-sync` / `race-listings-sweep` parkrun leg, `parkrun.ts`) | Read parkrun's `events.json` into `race_listings` rows with `provider = 'parkrun'` | Built and never switched on (`PARKRUN_EVENTS_ENABLED` stayed unset pending permission parkrun never gave); same scraping position |
| UltraSignup results import (`race-results-import`'s `ultrasignup` provider) | Looked a runner up by name in UltraSignup's undocumented internal `service/events.svc/historybyname/{first}/{last}/` JSON feed (the one its own participant page uses), linked a person id, then imported per race | An undocumented internal feed queried by a person's name is a scrape, and it sent runners' names to UltraSignup from our egress IP |

What went with them: the `{probe}` gate and the `parkrun-import` / `parkrun-import:probe` / `race-results-import:lookup` rate-limit buckets; the `PARKRUN_USER_AGENT`, `PARKRUN_EVENTS_ENABLED` and `ULTRASIGNUP_RESULTS_ENABLED` secrets (the prod-sync `FUNCTION_ENV_ALLOW` list is now empty, and all three are in `retired_function_env`); web `UltraSignUpLinkPanel.svelte` and `ultrasignup_person.ts`, mobile `widgets/ultrasignup_link.dart`, `ApiClient.linkUltraSignUpPerson` and `ultrasignup_person.dart`; the `parkrun_regions` TS↔Dart pair; the `link-ultrasignup-results` help guide. Migration `20271216170001_retire_scraped_integrations.sql` (+ `…02_…_validate.sql`) deletes the `integrations` rows with provider `parkrun` (placeholders, no token) and `ultrasignup` (person id + name), deletes the `provider = 'parkrun'` `race_listings` rows, drops `integrations_ultrasignup_identity_chk`, and narrows `integrations_provider_check` to `strava` / `garmin` / `runsignup` and `race_listings_provider_check` to `runsignup` / `manual` / `chronotrack` / `raceresult` / `ultrasignup`. `integrations.external_first_name` / `external_last_name`, NULL everywhere after that and no longer exported, were dropped with their length and pair CHECKs by `20280805100000_integrations_drop_external_name.sql` once the job worker and web releases carrying this change were live.

**Kept, because none of it scrapes:** the Strava OAuth API; HealthKit / Health Connect; the Strava and Garmin bulk-file importers; RunSignUp results and listings (its documented public REST API, [runsignup.com/API/Methods](https://runsignup.com/API/Methods)); ChronoTrack (the credentialed ChronoTrack Live API); the UltraSignup **listings** leg of `race-listings-sync` (gated on a partner `ULTRASIGNUP_API_KEY` / `_SECRET`); manual paste; the parkrun barcode above. An `ultrasignup` race listing now offers manual paste only, like `manual` and `raceresult` listings.

Removing the code does not remove the deployed function: `prod_config.json` declares `parkrun-import` and the three secrets retired, and the backend release deletes / unsets them ([deployment.md § Retired scraper functions and secrets](../ops/deployment.md#retired-scraper-functions-and-secrets)).

## Garmin Connect

### What it gives you

Full .FIT files from every Garmin device sync — the richest data format in the running world (every sensor, every data field, cadence, ground contact time, vertical oscillation, power).

### Access requirements

Garmin Connect requires **business approval** before granting API access. This is not a self-service integration.

1. Apply at `developer.garmin.com/gc-developer-program`
2. Garmin reviews within 2 business days
3. On approval: access to evaluation environment
4. Integration call with Garmin team before production access

**Do not block roadmap on this.** For Phase 3 launch, route Garmin data through HealthKit/Health Connect — the Garmin Connect mobile app writes to both on iOS and Android. Full Garmin API integration is a post-launch enhancement.

### Auth flow (when approved)

OAuth 2.0, identical pattern to Strava.

```typescript
// Same Edge Function pattern as Strava
// OAuth callback → token exchange → store in integrations table → webhook registered
```

### Available APIs

| API | Purpose |
|---|---|
| Activity API | .FIT, GPX, TCX files per activity |
| Health API | Steps, HR, sleep, stress, HRV (all-day metrics) |
| Training API | Push workouts and plans to Garmin devices |
| Courses API | Push routes to Garmin devices for navigation |

### Interim approach (pre-approval)

Two paths today, both unblocked:

**Web — bulk FIT import.** `/settings/integrations` ships a "Bulk import from a Garmin export" card that accepts either a single `.fit` file (Garmin Connect → activity → "Export Original") or the full `.zip` from `Garmin → Account Management → Request Your Data`. Implementation in `apps/web/src/lib/integrations/garmin-zip.ts` + `garmin-fit.ts`; FIT decoding uses `fit-file-parser` and is dynamic-imported so the binary decoder is only fetched when a user picks a file. Dedupes within a single import on the FIT `file_id` message (`time_created-serial_number`) with a `started_at|distance_m` composite fallback for `.gpx` / `.tcx` originals inside the bundle. Those originals are read loose or inside a `.zip` in the bundle; every member of such a wrapper is imported, and each is counted as imported, skipped or failed under `wrapper.zip/member` (one level deep: a zip inside a wrapper is counted as failed, and so is a wrapper that is itself a Threkir download). The activity type comes from the GPX `<type>` or the TCX `Sport` through the FIT path's mapping (`activityTypeForNamedSport` in `garmin-fit.ts`): run, walk, hike or ride; a sport the app does not record is left out, and an unknown or missing one, `Other` among them, is a run. A file with no name gives the activity no title ([decisions § 3531](../architecture/decisions.md)). Every `<trk>` of a GPX and every `<Activity>` of a TCX is an activity of its own (`parseActivities` in `import.ts`), known by its own start and distance, and one that fails is named `file.gpx #2`. Consecutive tracks are joined into one run when the second starts within ten minutes and 100 m of where the first stopped and has the same name and sport; if the account already has one of the tracks and not the whole, the others come in as runs beside it (`heldInParts` in `garmin_dedupe.ts`; [decisions § 3656](../architecture/decisions.md) has the order it asks in, and what it does with a run in Recently deleted). What was not imported is counted as what it was: `skipped` is only what is already here, `otherSports` a sport the app does not record, `noActivity` a FIT file with no session (settings, health and course files) or a recording of one position. The card says both under the result. A treadmill `.tcx` with no positions becomes an indoor run (`metadata.indoor`) totalled from its laps (`tcxIndoorSummary` in `import.ts`: `<Id>` or the first lap's `StartTime`, summed `TotalTimeSeconds` and `DistanceMeters`, its heart rate as the sidecar), and a positionless `Biking` activity becomes an indoor ride the same way (#1638). A `file_id` missing **either** the `time_created` or the `serial_number` forms **no** dedupe key (a serial alone is the shared device id, not per-activity) — the run is imported rather than dropped against another malformed file sharing that serial (#397). Across imports, the FIT path also persists `runs.external_id = garmin:{file_id}` (via `garminExternalId`) so a later re-import — or a future Garmin OAuth path — is blocked by the per-user `external_id` unique index, not just the in-session set (#18). It additionally applies the [cross-provider near-duplicate guard](#cross-provider-near-duplicate-guard) so a run already imported under another source (e.g. auto-uploaded to Strava) is skipped, and computes [embedded best efforts](#embedded-best-efforts-on-import) from the FIT / GPX / TCX track. The importer also preserves `metadata.sub_sport` (trail / treadmill / track), `metadata.running_dynamics` (vertical oscillation / GCT / stride / power — both surfaced on run-detail), and one-time seeds `user_settings.prefs.hr_zones` from the FIT `hr_zone` messages (via `buildHrZonesFromFit`) **only when the user has no zones set and the settings could be read** — it never clobbers a configured set. A zip this app wrote is refused before any member is read: `ownDownloadFormat` (`apps/web/src/lib/integrations/own_download.ts`) reads `manifest.json` at the root (or one folder down, for a download unpacked and zipped again) and matches its `format` against `OWN_DOWNLOAD_FORMATS` (`run-app-backup`, `threkir-gpx`), and the import throws `ImportRefusedError('threkir_download')`, shown as `importRefusal.threkirDownload`, which points at Restore a copy on the same page. Without it the `.gpx` files in a GPX or Everything download were imported again as `source = 'garmin'` (#1638, decisions § 3266). Another program's `manifest.json` does not trip it. The Strava archive import gives the same refusal for such a zip instead of "not a Strava export". `own_download.test.ts` reads the worker, Edge Function and phone builders and fails when one writes a manifest format the list lacks. A GPX zip from before #1639 has no manifest and is not recognised. A `.tcx` or `.gpx` original with a single position is read as having no line: a TCX whose laps total a time or a distance comes in from them, and a file with one position and no lap totals is counted as having no activity (decisions § 3264). Only a file with no position and no laps fails as one with no track points. A run whose map did not reach the account is kept and named, apart from the failures: `missingMaps` for one to try again, `tooLargeMaps` for one over the bucket limit (`import_maps.ts`, shared with the Strava archive import and drawn by `ImportMapNotes.svelte`). A run already here is given the map it lacks and its embedded bests (`attachRunTrack`, counted in `filledMaps`), and the heart rate it lacks by the rule the Strava archive import uses, whichever source brought it: the run with the file's `garmin_id`, else the closest one it is a copy of (`heldRunOf`), or the one a file of ours names (`fillHeld`, decisions § 3399, § 3495, § 3507, `garmin_bundle_maps.test.ts`). A run an earlier file of the bundle added is filled from a later one the same way (decisions § 3523). A run that has a map keeps it, and the card says how many runs were given each, and how many of the maps other people can now see (`shownMaps`).

**A run in Recently deleted, met again as a file** (decisions § 3417, § 3432). A GPX or TCX this app writes for a run (web and phone run page, the "Everything" and GPX downloads) names it with `<threkir:run xmlns:threkir="https://threkir.com/xmlschemas/run/1">` and the run's id, in the track's `<extensions>` (TCX: the activity's `<Extensions>`). The import on web reads it (`exported_run_id.ts`): a run the account still has is skipped, and one in Recently deleted is not added and is counted under "not added, because you deleted it". Any other GPX or TCX names no run, so it is compared by start and distance (`isDeletedRun` in `garmin_dedupe.ts`, `isDeletedEffort` in `same_effort.dart`): the same second as a deleted run counts as that run, and so does a start within 180 s with a distance within 5 %, if the two were under way at the same moment: the rule for one run from two sources (decisions § 3469). A deleted false start does not cost the real run, because its distance differs, and a deleted lap does not cost the next one, which began after it ended. When the run that started first has no duration, start and distance decide, as they do on a database older than migration `20280708100000`. A database older than migration `20280702100000` gives no distance, and then only the same second counts. A run the account still holds is looked for first. If Recently deleted cannot be read, nothing is imported. A FIT is compared the same way. The one the phone writes (web writes none) names its run in the developer field `threkir_run_id` on the file creator message, which other readers skip. The phone has no import that makes a run of a loose GPX or TCX; its Strava archive import reads the same element (`RouteParser.exportedRunId`, `FitParser.parseActivity` for a FIT), and every import is compared by start and distance when it is uploaded.

**Mobile — HealthKit / Health Connect.** Garmin Connect mobile app syncs to HealthKit (iOS) and Health Connect (Android) automatically. Users who install Garmin Connect alongside your app will have their Garmin runs available via the HealthKit/Health Connect import with no extra work. The Health Connect import also reads the user's latest body-weight sample (`HealthConnectImporter.fetchLatestWeightKg`) and one-time seeds `user_settings.prefs.body_weight_kg` when the user hasn't set one and has given health-data consent (decisions § 2542) — so the calorie estimate uses a real weight instead of the 70 kg fallback (persona round-5 samsung-watch). It never overwrites an existing weight.

---

## Race results (RunSignUp, ChronoTrack, paste)

> **Status: shipped (2026-06-20, migration `20270214_001`, race_calendar.md).** The race calendar (`race_listings`) + the `race-results-import` / `race-listings-sync` Edge Functions + the auto-match-on-record seam are live on web (`/races`, run-detail) and mobile (`RacesScreen`, run-detail). **`race-listings-sync` stopped being a stub on 2026-09-02** ([decisions § 977](../architecture/decisions.md)): the provider fetch, per-provider row readers, batch reconciliation, service-role insert and differential update are written behind the unchanged fail-closed credential gate. **Since 2026-10-14 its RunSignUp leg is keyless and reads the real feed** ([§ RunSignUp listings](#runsignup-race-listings-public-no-key) below): `GET /Rest/races` is public, so the sync no longer 503s without `RUNSIGNUP_API_KEY`, and the reader is pinned against a recorded live payload. Its UltraSignup **listings** leg (a partner API gated on `ULTRASIGNUP_API_KEY` / `_SECRET`, not a scrape) is still unverified, so that reader stays optional-with-drop and the response reports `unusable` — a differently-shaped feed answers `synced: 0` on the first call instead of writing junk into the calendar. **Since 2026-10-14 the RunSignUp results leg is keyless too** ([§ RunSignUp](#runsignup) below, [decisions § 1903](../architecture/decisions.md)): it resolves the listing day's events, asks each for the runner's bib, and reads the real row shape; there is no 503 and no key to provision. **And the calendar is filled on a schedule** ([decisions § 1902](../architecture/decisions.md)): `race-listings-sweep` pulls one state over one 14-day window every five minutes, a full pass of the next 84 days every 25.5 hours, once its Vault secret is armed; synced races are placed on the map from their ZIP ([decisions § 1901](../architecture/decisions.md)). The **ChronoTrack leg is prod-gated, fail-closed** the same way: with `CHRONOTRACK_CLIENT_ID`/`CHRONOTRACK_USER_ID`/`CHRONOTRACK_PASSWORD` unset (the dev/CI default) the `chronotrack` import branch + the `provider:'chronotrack', probe:true` availability probe both return `503 provider_not_configured` and the Settings card shows the unavailable explainer — provisioning the three CTLive credentials is the only remaining go-live step. The **UltraSignup results leg was removed on 2026-11-10** ([decisions § 2467](../architecture/decisions.md)): it read UltraSignup's undocumented internal name-keyed feed, a scrape ([Removed: scraped integrations](#removed-scraped-integrations)). Since 2026-08-30 the legs are surfaced on mobile as well as web — the credential-gated providers carry a Settings tile and a reachable per-listing import on the phone, generated from the `raceImportProviders` catalogue in `race_service.dart` rather than branched on by name. **Manual paste** is the path for every timing platform without an official API: an `ultrasignup` / `manual` / `raceresult` listing offers paste alone. No scraper is built and none will be ([decisions § 2467](../architecture/decisions.md)). **Client-side corrections landed 2026-09-02** (one of them, the UltraSignup results tile's probe, went with that leg on 2026-11-10). RunSignUp is deliberately still probing the sync: `race-results-import` has no probe/import rate-limit split, so its 8/hour free bucket is shared with real imports and moving its probe there would exhaust a runner's ability to import after about two settings visits — filed, behind applying [§ 977](../architecture/decisions.md)'s split to that function. Separately, mobile's `isProviderConfigured` had been failing OPEN on anything but a 503 (a 429, any 5xx, a dropped connection, Supabase not yet initialised all read as *configured*) while web was already fail-closed; the phone now uses the same grading ([decisions § 1007](../architecture/decisions.md)).

**The importer reports how much it read, and both clients say so.** `race-results-import` bounds its result set at 2,000 finishers and says so with `complete`. Until 2026-09-02 nothing read the field, so a capped field and a whole one both presented as a successful import of everything that existed. `parseImportCompleteness` grades it, fail-closed in `parseStravaSyncResult`'s direction — an absent `complete` is PARTIAL, because the importer is one transport shipped from this repo alongside its callers ([decisions § 1014](../architecture/decisions.md)). The `502 upstream_results_truncated` refusal also has its own sentence now on both platforms rather than falling through to a generic import failure; it is not a failure a retry fixes, and the manual paste form beside it is the answer.

See [decisions.md § 168](../architecture/decisions.md#168-race-results-live-on-the-runs-row-sourcerace-a-public-race_listings-calendar-is-its-own-table-and-auto-match-on-record-is-an-inform-tier-layered-resilience-wrapped-post-save-check) + [§ 178](../architecture/decisions.md).

### RunSignUp

RunSignUp powers a large portion of US road races, and both endpoints the importer reads are public (measured 2026-10-14: HTTP 200 with no key). `race-results-import` reads them server-side with no credential; `RUNSIGNUP_API_KEY` / `_SECRET` are appended only when both are set and are never a gate, so the `{ provider: 'runsignup', probe: true }` probe answers `configured: true` on every deployment ([decisions § 1903](../architecture/decisions.md)).

```
GET https://runsignup.com/Rest/race/{race_id}?format=json
  → race.events[]: every edition's events (event_id, start_time "M/D/YYYY HH:MM", distance, event_type, volunteer)
GET https://runsignup.com/Rest/race/{race_id}/results/get-results
  ?format=json&event_id={EVENT_ID}&bib_num={BIB}&results_per_page=2000
  → individual_results_sets[].results[] + results_headers
```

- **`event_id` is required.** Without it the answer is `{"error":{"error_code":3,...}}` with **HTTP 200**, so every RunSignUp response is checked for that envelope (`runSignUpErrorOf`) and a refusal is a `502`, never an empty field. The import takes the listing day's in-person running events from the race (the edition whose `start_time` date is the listing's `race_date`), the listing's own distance first, at most eight, and asks each for the bib until one answers. The run is filed at the distance of the event that answered.
- **The row:** `bib` (a number), `place`, `chip_time` (often `""`, so the time falls back to `clock_time`), `clock_time`, both with hundredths — rounded **up** to a whole second, because `runs.duration_s` is an integer. There is no age-group field: a row holds a `division-<id>-placement` per division, named in the set's `results_headers`, and the age group is the one placed division whose name is an **age band** ([decisions § 1913](../architecture/decisions.md)): a range (`F 30-39`, `Male 20 to 29`, `Ages 18-24`), an open end (`Female 70 and Over`, `M75+`, `F14&UND`, `Under 18`), a sex letter fused to its bounds (`M2029`, `F0119`), or one age after the word "age" (`Boys age 10`), optionally under an event code (`5K_F30-39`). A digit is not enough: weight classes are banded by age themselves (`Clydesdale 40 and Over`, `F Athena Under 40`), and they, overall and masters awards (`M Top 3 Overall`, `Top 10 Female`, `M Masters (40+)`), teams (`2 Person Team`) and whole-field catch-alls (`M 1-99`) all place a runner *instead of* their age group, so none is one. None or two matching placements (two age schemes side by side, `M 20-24` beside `M2024`) leave it unset. Mapped onto the same owner-only `source='race'` run as every leg (`external_id=race:{name}:{date}:{bib}`). A re-import skips a result whose `external_id` is stored **or** whose bib is already filed under the same listing: the sweep rewrites a listing's name when RunSignUp does, and the id spells the name, so the id alone would file the race a second time after a rename. A bib-less paste of the same finish is matched by clock instead (above). A failed dedupe read refuses the import (`500`) rather than inserting blind ([decisions § 1911](../architecture/decisions.md)). Pinned against `race-results-import/fixtures/runsignup_{race,results}.json`, plus two recorded division sets for the age band (`runsignup_results_{clydesdale_bands,top3_weight_classes}.json`), recorded live with names and cities replaced.

**Scoping is required, and only a bib scopes (issue #360).** `get-results` returns the whole finisher field when unfiltered, and keyless it **ignores `user_id`** — a user-id-scoped request answered every finisher. So `runSignUpScopeGate` accepts a bib alone and rejects anything else `400 runsignup_bib_required` before any fetch; the bib narrows upstream (`bib_num`) and again over the mapped rows (`filterResultsByBib`), because the gate proves the request was scoped, not that the feed honoured it. In the `matchRunId` enrich path the leg additionally rejects `400 ambiguous_match` unless exactly one result maps. The web `/races` import modal + run-detail match banner and the mobile import sheet collect the bib for every `RaceImportScope.bib` provider.

#### RunSignUp race listings (public, no key)

`race-listings-sync` (on a caller's request) and `race-listings-sweep` (on the five-minute schedule, [decisions § 1902](../architecture/decisions.md)) read `GET https://runsignup.com/Rest/races?format=json&events=T&sort=date ASC&results_per_page=500` — the sync with `start_date=today` and an optional ZIP hint, the sweep with `country_code=US&state={ST}&start_date&end_date` for its slot's 14-day window — which answers without a key (measured 2026-10-14). Keyless, only the first page of 1,000 is served (`page=2` is refused with HTTP 200 and an error envelope, which both read as a `502`), which is why the sweep's windows are sized to fit one page. Any other body that is not `{"races": [...]}` — what an empty window answers — is a `502 runsignup upstream shape` rather than a window with no races, so a reshaped feed fails every run loudly instead of letting every sweep report success while the calendar stops filling. The request is bounded at `UPSTREAM_TIMEOUT_MS` (30 s, headers and body together): a feed that stalls answers `504`, one that cannot be reached `502` ([decisions § 1911](../architecture/decisions.md)). `RUNSIGNUP_API_KEY` / `_SECRET` are appended only when both are set; they are not a gate, so `{ provider: 'runsignup' }` probes answer `configured: true` on every deployment. One request per sync, up to `MAX_LISTING_ROWS` (500 races, ~2.9 MB with events), sorted by date so the cap trims the far future; `complete: false` says the cap was hit.

- **One listing per race** — `provider_race_id` is the RunSignUp `race_id` the results endpoint takes. `race_date` is `next_date` (falling back to `last_date`), already the race's local calendar day, so no timezone shift. `location_label` is `address.city, state, country_code`; `entry_url` is `url`; `results_url` is `external_results_url` when set.
- **Distance** is the longest in-person running event (`event_type` in `running_race` / `running_only` / `trail_race` / `ultra`, not a volunteer slot), parsed from the feed's spellings: `5K`, `3.1 Miles`, `100 Yards`, `5000m` (lower-case glued `m` is metres in this feed), plus named `Marathon` / `Half Marathon`. An unreadable distance stays null rather than guessed.
- **Excluded, and counted as `excluded`** (apart from `unusable`, which still means "the shape moved"): drafts, private races, and races whose events include no in-person running event — virtual-only challenges and walk-only events.
- **Region:** RunSignUp has no coordinate search — `lat`/`lng` are silently ignored — and its documented location filter is `zipcode` + `radius` (miles, US only). So the RunSignUp hint is `near: { postal_code, radius_m }`; a point-only hint answers `400 near_postal_code_required` and a non-US code `400 near_postal_code_not_us`, rather than becoming a national pull filed as local. The feed carries no coordinates, so a race is **placed from its ZIP** ([decisions § 1901](../architecture/decisions.md)): `address.zipcode` (a US five-digit ZIP, `+4` dropped) is looked up in `us_zcta_points`, the Census 2024 Gazetteer ZCTA internal points, once per batch for its distinct ZIPs, and written as the listing's `location_point`. A ZIP with no ZCTA, or a failed lookup, writes the listing without a point and counts it in the response's `unplaced`; a stored race gains its point the first time one is known, is re-placed when its ZIP moves to another ZCTA (within one city the label does not change, so the stored hex EWKB is decoded and compared), and loses it when the new address has no ZCTA or no US ZIP — a point at the old venue is a race on the map where it is not. A failed lookup never moves or clears one ([decisions § 1911](../architecture/decisions.md)). The centroid is ZIP-sized: right for "near me", coarse for auto-match on a large rural ZIP.

### ChronoTrack

ChronoTrack times many US majors and large road events and exposes the ChronoTrack Live (CTLive) REST API. The shipped importer calls the results endpoint server-side from `race-results-import/index.ts` behind the `provider:'chronotrack'` branch (credentials from the Edge-only `CHRONOTRACK_CLIENT_ID` / `CHRONOTRACK_USER_ID` / `CHRONOTRACK_PASSWORD` env), maps each finisher through `lib.ts` (`mapChronoTrackResult`, which delegates to the same `mapRunSignUpResult` shaping → an identical `source='race'` run with `external_id=race:{name}:{date}:{bib}` + the owner-only race metadata), and dedupes per-user on `external_id` exactly like the RunSignUp + paste paths. Until all three credentials are provisioned the leg is inert (`503 provider_not_configured`).

```
GET https://api.chronotrack.com/api/event/{event_id}/results
  ?format=json
  &client_id={CLIENT_ID}
  &user_id={USER_ID}      ← CTLive account
  &user_pass={PASSWORD}   ← CTLive account password
  &bib={BIB}              ← optional: filter to one finisher
```

Returns: bib, net (chip) time, gun time, overall rank, division (age-group) rank, division label — mapped onto the same race metadata keys the other providers write. The listing's `provider_race_id` carries the ChronoTrack `event_id`. CTLive results are nested under `event_results[]` (the extractor tolerates a top-level `results[]` too) and capped at `MAX_RESULTS_ROWS`.

### Other timing platforms: manual paste

Races timed on anything without an official API — UltraSignup results, RaceResult, FindMyMarathon, local timing systems — are imported by **manual paste**: the runner types or pastes their result (a usable time, and optionally bib and placings) into the form on the race listing or run page, and `race-results-import` with `provider: 'paste'` files it as the same `source='race'` run, deduped like the provider legs. No Edge Function fetches a result page or an internal feed for these platforms ([decisions § 2467](../architecture/decisions.md)); a new provider leg needs an official, documented API first.

### Data mapping for race runs

```typescript
{
  source: 'race',
  distance_m: raceDistanceMetres,    // from race metadata (5000, 10000, 21097, 42195)
  duration_s: chipTimeSeconds,
  metadata: {
    race_name: 'Richmond Half Marathon',
    race_date: '2025-09-21',
    bib: '1234',
    overall_place: 142,
    age_group_place: 12,
    age_group: 'M35-39',
    chip_time: '1:47:23',
    gun_time: '1:48:01',
  }
}
```

---

## Treadmills (BLE FTMS)

**Status:** **shipped on mobile** (Android + the byte-identical iOS twin; iOS unverified on Mac runtime per [decisions.md § 39](../architecture/decisions.md#39-mobile_android-and-mobile_ios-share-a-byte-for-byte-dart-codebase)), now including the **live run-screen treadmill-mode toggle** (`run_screen.dart` `_toggleTreadmillMode`, gated on a paired belt, L4 opt-in; the belt is the app-owned `BleTreadmill` singleton paired in Settings and read by the run screen, mirroring the HR strap — see [treadmill_live_mode.md](treadmill_live_mode.md)). Web is N/A: it's the canonical *feature* surface, not a recording surface ([decisions.md § 24](../architecture/decisions.md#24-web-is-the-canonical-feature-surface-mobile-and-watches-are-platform-additive)). Matches the `parity.md` Treadmill row and roadmap item 13.

### What it gives you

A real-time speed / distance stream from the treadmill itself, replacing the GPS-derived numbers that don't exist on a treadmill. The indoor fallback path is `pedometer × stride` distance (`distance_source = "pedometer"`, `indoor_estimated = true` — see [docs/backend/metadata.md](../backend/metadata.md) and [docs/features/run_recording.md § Layering](run_recording.md#layering) layer 14); a paired treadmill replaces that estimate with the authoritative belt distance.

### How it works

The Bluetooth SIG **Fitness Machine Service (FTMS, `0x1826`)** is the standardised GATT profile for cardio equipment. The Treadmill Data characteristic (`0x2ACD`) emits a notification every ~1 s carrying instantaneous speed (uint16, 0.01 km/h), instantaneous pace (uint16, 0.1 s/km), total distance (uint24, m), inclination (sint16, 0.1 %), elevation gain (uint16, 0.1 m), and optional cadence / HR / energy fields gated by the leading flags bitfield. There is also an FTMS Control Point (`0x2AD9`) for write-back commands (start, stop, set speed, set incline) — the read path is what shipped; control is a follow-up.

The mobile implementation mirrors the existing BLE chest-strap pattern in `apps/mobile_android/lib/ble_heart_rate.dart`:

1. **BLE backend:** `flutter_reactive_ble` — the same backend the HR reader uses (**not** `flutter_blue_plus`).
2. **Reader module:** `apps/mobile_android/lib/ble_treadmill.dart` exposes a `Stream<TreadmillSample>` (`BleTreadmill`). The pure `parseTreadmillData(raw)` function decodes the FTMS `0x2ACD` payload per its leading flags bitfield, and `statusStream` surfaces a `BleTreadmillStatus` (`disconnected` / `connecting` / `connected` / `reconnecting` / `connectFailed`) with backoff auto-reconnect after a working connection drops — mirroring the HR reader's reconnect contract. ~20 unit tests in `apps/mobile_android/test/ble_treadmill_test.dart`.
3. **Settings tile:** `TreadmillTile` in `apps/mobile_android/lib/screens/settings_integrations_screen.dart` (Settings → Integrations) runs an FTMS-filtered scan, lets the user pick a device, and pairs it. It takes the app-owned `BleTreadmill` **singleton** (constructed in `main.dart`, `connectCached` kicked at startup, threaded through `HomeScreen` → `YouScreen` → `SettingsScreen` → integrations, mirroring the HR strap) so the belt paired here is the same instance the run screen reads — no second GATT client. The paired belt's id + name persist to the reader's **own `SharedPreferences` keys** (`treadmill_device_id` / `treadmill_device_name`), **not** `user_device_settings.prefs` — pairing is an on-device capability that doesn't roam (same reasoning as the Health Connect write-back flag), so subsequent sessions auto-reconnect silently.
4. **Recorder seam:** `packages/run_recorder/lib/src/run_recorder.dart` exposes an additive opt-in seam — `setTreadmillSample(speedMps, {totalDistanceMetres})` flips the recorder into treadmill mode (belt distance overrides the GPS-accumulated headline distance), and `clearTreadmillMode()` reverts to the GPS path. Belt distance only influences a run while treadmill mode is on; the GPS L0/L1 + auto-pause path is untouched, paused belt-advance is excluded, and a dropped BLE link falls back to the L0 clock. On `stop()` the recorder writes `metadata['indoor_source'] = 'treadmill'` (and `metadata['distance_source'] = 'treadmill'`).
5. **Metadata flag:** `metadata.indoor_source = "treadmill"` sits alongside the existing `indoor_estimated` / `distance_source` keys; no new union. Registered in [docs/backend/metadata.md](../backend/metadata.md).
6. Map / off-route / privacy-zone surfaces are skipped automatically because the run carries no track points — the same code path indoor pedometer runs already use.
7. **Run-screen toggle:** `run_screen.dart` `_toggleTreadmillMode` renders a `SwitchListTile` over the recording view, gated on a paired belt (`pairedName()`). Turning it on subscribes the belt `stream` and pumps each sample into `setTreadmillSample`; turning it off cancels and calls `clearTreadmillMode`. It's an **L4 opt-in** — the subscription + recorder calls each carry their own try/catch + `debugPrint`, a fault shows a banner and reverts the toggle, and the L0 clock / L1 distance path is never disturbed. The belt's `statusStream` drives drop/reconnect disclosure banners (mirroring the HR strap), and `connectFailed` offers a one-tap reconnect. **The toggle's subtitle is switched on `BleTreadmillStatus`, not on whether a speed is known** (2026-08-21, [decisions § 704](../architecture/decisions.md)): `connected` is the only arm that can format a belt speed, and `reconnecting` / `connecting` / `disconnected` / `connectFailed` each state that the belt is not feeding — so a non-feeding belt stays disclosed after the transient banner expires, and no belt-derived figure can survive a drop. The toggle is off by default and never auto-engages, so a belt in range can't hijack an outdoor GPS run. **Hardware-in-the-loop verification against a real FTMS belt is still owed** — a device gate on the decode + reconnect behaviour of actual hardware, not on unwritten code. See [treadmill_live_mode.md](treadmill_live_mode.md).

**Still deferred:** the watch (Wear OS / watchOS) BLE plumbing — Wear OS has its own `BluetoothGatt` API and Apple Watch can pair FTMS via `CBCentralManager`; watch pairing is downstream of phone pairing, not a parallel item.

### The catch

FTMS coverage is roughly **60 % of the consumer treadmill market**. The big-brand exceptions all run proprietary protocols:

- **Peloton Tread** — proprietary, not BLE-advertised at all in Tread+; reverse-engineered libraries exist but break across firmware updates.
- **NordicTrack / iFit** — iFit-app-only, no public BLE service.
- **Echelon Stride** — proprietary characteristic UUIDs, partially reverse-engineered.
- **Older Life Fitness / Precor** — pre-FTMS, often expose nothing or a vendor-specific service.

Standards-compliant: most newer Sole, Horizon, Bowflex, Matrix, Reebok, Schwinn, plus most commercial gym fleets shipped post-~2020. A v1 that only promises FTMS will work for ~60 % of users and present a clear "we couldn't read this treadmill — your run will fall back to pedometer distance" banner for the rest. Per-vendor integrations are out of scope for v1; if the user base concentrates on a specific brand, treat that as a separate scoped follow-up.

### Schema impact

Minimal — and no migration was needed:

- Paired-belt identity lives in the reader's own on-device `SharedPreferences` keys (`treadmill_device_id` / `treadmill_device_name`), not the database — pairing doesn't roam.
- `runs.metadata.indoor_source: "treadmill"` — registered in [docs/backend/metadata.md](../backend/metadata.md). No CHECK constraint needed (metadata is unschemaed).

No new table; no narrow union to update; no codegen pass needed.

---

## Course export to a watch (GPX with course markers)

A route's course markers (aid stations, cutoffs, crew access, hazards) only
matter when the runner is on a watch mid-race with no phone. The
**GPX-with-course-markers** export bridges that: it emits the route line as a
`<trk>` **plus one `<wpt>` per marker**, so a Garmin/Coros/Suunto (and
eventually the `custom_watch`) surfaces "Aid 2 in 1.3 km" on the wrist. GPX is
imported by every device, so this is the universal first cut. (FIT *Course*
export with native `CoursePoint` records is the deferred v2 — see
[course_waypoint_export.md](course_waypoint_export.md).)

Each `<wpt>` carries the marker's `<name>`, its `<type>` (the raw
`RouteMarkerKind`), a Garmin-recognised `<sym>` where one maps
(`aid_station` → `Water Source`; `cutoff`/`hazard` → `Danger Area`;
`crew_access` → `Parking Area`; `note` → `Information`; `climb` → `Summit`;
`custom` → none), and a `<desc>` holding the cutoff time and the aid-station
services. Waypoints are emitted before the `<trk>` per the GPX 1.1 schema and
the exported markers are **privacy-clipped** (in-privacy-zone pins are
redacted, same as the on-screen pins).

Pure emitter: `apps/web/src/lib/routes/route_gpx.ts`
(`toRouteGpxWithMarkers`) ↔ `apps/mobile_android/lib/route_gpx.dart`
(`routeGpxFromRoute`, iOS twin), a TS↔Dart parity pair. Surfaces: the
**"GPX + markers"** download on `/routes/[id]` + `/routes/[id]/roadbook`
(web, shown only when the route has ≥1 marker) and the **"Share as GPX +
markers"** route-detail action on mobile. Distinct from the plain
[GPX route export](../product/features.md#gpx--kml-import) (line only, no waypoints),
which both still offer.

---

## The `health` Flutter package

The single most important integration library in the stack. One Dart package abstracts both Apple HealthKit (iOS) and Android Health Connect behind an identical API.

```yaml
# apps/mobile_android/pubspec.yaml
dependencies:
  health: ^13.0.0
```

### Permissions required

**iOS** — add to `Info.plist`:
```xml
<key>NSHealthShareUsageDescription</key>
<string>Read your running workouts to display them alongside your planned routes.</string>
<key>NSHealthUpdateUsageDescription</key>
<string>Save your runs to Apple Health.</string>
```

**Android** — add to `AndroidManifest.xml`:
```xml
<uses-permission android:name="android.permission.health.READ_EXERCISE"/>
<uses-permission android:name="android.permission.health.READ_DISTANCE"/>
<uses-permission android:name="android.permission.health.READ_HEART_RATE"/>
<uses-permission android:name="android.permission.health.WRITE_EXERCISE"/>
<uses-permission android:name="android.permission.health.WRITE_DISTANCE"/>
<uses-permission android:name="android.permission.health.WRITE_HEART_RATE"/>
```

---

## Deduplication strategy

Runs can arrive from multiple sources simultaneously (e.g. a Garmin run syncs via HealthKit AND via the Garmin Connect API). The `external_id` column on the `runs` table prevents duplicates.

| Source | `external_id` format |
|---|---|
| Recorded in app | `app:{uuid}` |
| Apple HealthKit | `healthkit:{hk-uuid}` |
| Android Health Connect | `healthconnect:{hc-uuid}` |
| Strava | `strava:{activity-id}` |
| Garmin Connect | `garmin:{activity-id}` |
| parkrun (legacy, no writer since 2026-11-10) | `parkrun:{event-name}:{date}` |
| Race results | `race:{race-name}:{date}:{bib}`; with no bib, `race:{race-name}:{date}::{finish}` |

All upserts use `ON CONFLICT (external_id) DO NOTHING` — the first-written record wins, subsequent duplicates are silently ignored.

**A race result with no bib is keyed on its finish** ([decisions § 1920](../architecture/decisions.md)). `{finish}` is `c` chip seconds, `g` gun seconds (rounded up, as `duration_s` is) and `p` overall place, each only when the result carries it — `race:Example 5K:2026-09-19::c1284p10`. Those are the readings `isSameFinish` compares ([§ 1912](../architecture/decisions.md)), so two bib-less results that share an id are always one finish, and two finishes under one listing (a 5K and a kids' mile, two runners on one account) get two ids and both file. The id is not the only dedupe: `race-results-import` also matches every result against the caller's runs under the listing with `isSameFinish`, which is what catches one finish read a fraction differently (`21:24` against `21:24.40`) and a bib-less run stored before § 1920 as `race:{name}:{date}:`. Those old ids are left as they are; nothing parses the shape.

### Same-source re-import: stable local id (mobile) (#361)

On mobile, the offline-first path splits dedupe across two layers, so the server `external_id` unique index alone is **not** enough. `LocalRunStore.save` dedupes by `Run.id`, and `ApiClient.saveRunsBatch` upserts on `(user_id, external_id)` while carrying the local `id` in the payload. If a re-import mints a fresh random `id` for an activity that already carries a stable `external_id`, two things break: the local store saves it as a *new* run (double-counting immediately), and the batch upsert runs `UPDATE runs SET id = <new> WHERE (user_id, external_id) = …` — rewriting the server row's primary key (orphaning the original, or throwing an uncaught FK violation that aborts the whole batch and wedges the sync queue).

Every mobile importer therefore derives the local `id` **deterministically from the account and the stable `external_id`**: `importedRunId(userId, externalId)` in `apps/mobile_android/lib/imported_run_id.dart`, which is `restoredCopyId`. Health Connect (`healthconnect:{uuid}`) and Strava ZIP (`strava:{id}`) route through it. A re-import then maps to the *same* local id, and the upsert's `SET id = <same>` leaves the primary key untouched. The account is part of it because an id is a primary key: under one shared by every account, the second person to import an activity was refused for good ([decisions § 3398](../architecture/decisions.md)).

Signed out there is no account, so the id is the shared `stableRunIdFromExternalId(externalId)` until `takeUpImports` gives the run the account's own, before its first upload. **Runs imported before § 3398 have the shared id too, and one that reached the account keeps it.** An unsent one is looked for on the account first: if it is there, the answer to its upload was lost and it stays as it is; if not, it takes the account's id. A re-import never relies on the ids matching: the phone compares external ids, starts and distances, the upload compares external ids with the account and Recently deleted, and the unique index on `(user_id, external_id)` has the last word. The background task uploads the import queue without changing ids, because the app may be asleep with the same runs in its list.

**An upload whose answer was lost settles itself.** The account then answers with the run's own id. An unedited copy is read back from the account, saved over the one here and marked synced; when the row cannot be read it stays, unsynced, for the next push. **A changed id is followed.** `adoptImports` notes the old id and the new one (`moved_ids/ids.json`, the newest 2000), so a page still open on the old id, or an app whose background task changed it, edits and deletes the right run, and `LocalRunStore.update` returns false when there was no run to write. **An import belongs to the account it began under:** Strava, Health Connect and CSV imports stop, and say so, when another account or none is signed in before the runs are saved; a Strava import carries on when the first account opens the app again ([decisions § 3415](../architecture/decisions.md)).

A CSV read signed in takes `restoredCopyId(userId, <the file's run id>)` instead, the id a backup of the same account gives the run in this one. The `id` in the server's `runs.csv` (the file inside the "Everything" download) is only compared with, never saved under: it may be another account's, or a run of this account the phone could not see. It stays in the local-only `metadata.exported_run_id` until the upload, which asks the account and Recently deleted about it before anything is sent; a run read signed out is given the account's own id then too (`LocalRunStore.adoptImports`) ([decisions § 3378](../architecture/decisions.md)). The CSV importer also reads that file's `is_dnf` column onto `metadata.is_dnf`. Pinned on the committed download by `apps/mobile_android/test/csv_everything_export_import_test.dart` ([decisions § 3240](../architecture/decisions.md)).

**Across the web and the phone the ids differ**, because a web import's row has a random one. The database therefore keeps the stored run when a write would change its id: `runs_a_keep_stored_id` (migration `20280217120000`, [decisions § 3018](../architecture/decisions.md)) returns the old row whole, so the phone's upsert succeeds, writes nothing, and no longer rewrites the primary key or retries a foreign key refusal for ever. It cannot merge a track uploaded under the phone's own id.

### What an import does not set off

`private.run_is_import(source, metadata)` (migration `20280217100000`) is true for a run whose source is another service or whose metadata has `imported_from`, or `restored_at` (a run a backup brought back, migration `20280422170000`). Such a run takes no default shoe (nor does any run older than seven days), sends no "finished" message to safety contacts, and, once it started over 24 hours ago, its matching, scoring, photo, climb and moving-time jobs go in the bulk lane behind everyone's ordinary work ([api_database.md § jobs](../backend/api_database.md#jobs)).

A write that holds only imports, at least one of them over seven days old, awards its badges without a notification, a push or an email: years of history climb every tier in turn, and each tier used to be announced. A restored run is not announced to followers however recent it is ([decisions § 3209](../architecture/decisions.md)).

### What each way in sets off

Audited 2026-12-23 against the code (issue #1638, [decisions § 3209](../architecture/decisions.md)). Read again on 2026-12-25, cell by cell, with one fix (D2). **Yes** is what should happen. A cell names a rule below the table, and the rule names its test. **Open** is a known gap.

| Way in | Who can see it | Followers told | Badges, records | Safety contacts, default shoe | Challenges, clubs | Park course boards | Same run by two sources | Same import twice, or resumed |
|---|---|---|---|---|---|---|---|---|
| Strava archive, web | Private (V1) | No (F1) | No (B1, B2) | No (S1) | Counted once (C1) | Only a course the runner picks (P1) | Skipped (D1) | Adds nothing (R1) |
| Strava archive, phone | Private (V2) | No (F1) | No (B1, B2) | No (S1) | Counted once (C1) | P1 | Skipped (D2, D3) | Adds nothing (R2) |
| Connected Strava, past activities | Default, never wider than on Strava (V3) | No, over a day old (F2) | No (B1, B2) | No (S1) | Counted once (C1) | P1 | Skipped (D4, D7) | Adds nothing (R3) |
| Connected Strava, new activity | V3 | Yes, once each (F2) | Announced (B3) | No (S1) | Counted once (C1) | P1 | Skipped (D5, D7) | Adds nothing (R3) |
| Garmin export, `.fit`, `.gpx`, `.tcx`, web | Private (V4) | No (F1) | No (B1, B2) | No (S1) | Counted once (C1) | P1 | Skipped (D1) | Adds only a missing map or heart rate (R1, [§ 3399](../architecture/decisions.md), [§ 3507](../architecture/decisions.md)) |
| Health Connect, HealthKit | Private (V2) | No (F1) | No (B1, B2) | No (S1) | Counted once (C1) | P1 | Skipped (D2, D3) | Adds nothing (R2) |
| CSV, phone | Private (V2) | No (F1) | No (B1, B2) | No (S1) | Counted once (C1) | P1 | Skipped (D2, D3) | Adds nothing (R2) |
| Backup restore, web | As it was (V5) | No (F3) | No (B1, B2) | No (S2) | Counted once (C1) | P1 | Skipped (D6) | Adds nothing (R4) |
| Backup restore, phone | As it was (V5); private when restored before signing in (V6) | No (F3) | No (B1, B2) | No (S2) | Counted once (C1) | P1 | Skipped (D6) | Adds nothing (R4) |

**Who can see it**

- V1: `strava-zip.ts` sends private whatever the runner's default (`strava_archive_import.test.ts`).
- V2: the phone's importers send no visibility, and a run without one is private (`save_imported_runs_test.dart`, `imports_quiet_private_once_test.sql`).
- V3: [§ Who can see an imported run](#who-can-see-an-imported-run) (`_shared/strava.test.ts`, `handler_strava_event_test.go`).
- V4: a Garmin file does not say who could see the activity on Garmin Connect, so all three savers in `garmin-zip.ts` send private. Until § 3209 they took the runner's default, and a public one published the whole history (`garmin_import_guard.test.ts`).
- V5: a restore keeps the visibility the runner chose for each run (`restore_accounts.test.ts`, `backup_accounts_test.dart`). On the phone, a run or route the account still holds keeps who can see it now, not what the file says ([decisions § 3211](../architecture/decisions.md)).
- V6: a run on the phone carries no visibility, so one restored there before signing in goes up private, or leaves the account's own row as it is. A route already on the phone keeps its setting (`backup_test.dart`).

**Followers told**

- F1: only a public run is announced, and these are private.
- F2: `notify_run_completed` tells each follower once, for a public run under 24 hours old (`imports_quiet_private_once_test.sql`).
- F3: a run with `restored_at` is never announced (same file; the stamp is in `restore_accounts.test.ts` and `backup_accounts_test.dart`).
- The following feed shows public runs of the last 14 days and groups badges into one row per person per day ([achievements.md](achievements.md)), so old runs reach neither.

**Badges and records**

- B1: badges are awarded, and announced only when the write holds a run `private.run_is_news` admits: one recorded here, or B3's. Before § 3690 an import under seven days old was announced too, so an archive read newest first announced last week's runs one by one (`imports_announce_no_records_test.sql`, `imports_quiet_private_once_test.sql`, and `imports_flood_test.sql` for 160 runs at once).
- B2: a personal record in an import, or over seven days old, is logged and not announced (`imports_announce_no_records_test.sql`, `personal_record_notifications_test.sql`). The phone also sends an import oldest first, so runs reach the server in the order they were run (`loadQueuedImports`, `_saveRuns`; `strava_import_service_test.dart`, `save_imported_runs_test.dart`).
- B3: a run from a linked Strava account is announced like one recorded here when it is under seven days old, no later Strava run is held, and either Strava sent its own notice of the activity (`webhook_events`, which the worker records again before a run it had to wait for) or the sync ended in the last seven days and the run started after it. A first sync, the walk after linking again and an activity added to Strava late are quiet (`imports_announce_no_records_test.sql`).

**Safety contacts, shoes, jobs**

- S1: `run_is_import` (`imports_side_effects_test.sql`, `jobs_import_backlog_test.sql`).
- S2: the same, by way of `restored_at` (`imports_quiet_private_once_test.sql`).

**Challenges, clubs and courses**

- C1: totals are recomputed from the runs held, so a run held once counts once (`imports_recompute_challenges_test.sql`).
- P1: an imported effort on a park course is `unclaimed` until the runner says they ran that course, so it earns no place and no course badge (`park_course_unclaimed_effort_test.sql`, [park_courses.md](park_courses.md)).

**The same run twice**

- D1: compared with every run on the account, whatever its source, and the import refuses to start when those runs cannot be read to the end. The Garmin importer used to carry on with a short list (`garmin_paged_identities.test.ts`, `garmin_import_guard.test.ts`).
- D2: compared with the runs on the phone (`cross_source_dedup_test.dart`). Health Connect and HealthKit hold what many apps wrote, so one read can return the same run twice, and on a first import the phone holds neither copy yet: `withoutAggregatorCopies` leaves one before anything is saved: the copy with a map when only one has it; when neither has one yet, the copy whose route Health Connect holds and has not released, since that is the one the route grant can fill; otherwise the first. The copy kept takes the step count and the average heart rate of the one left out when it has none: both are read per time window, not per app, and the two windows differ by a few seconds, so one copy can lack a figure the other has. The heart rate taken is subject to the same health-data consent check as any other, which runs after the copies are merged. The result says how many of the runs it added were there twice ("2 runs were in Health Connect twice and were added once."), counting only runs this import added, so importing again does not repeat it. Two rows are copies only when they are also under way at the same moment, so the repeats of a track session, each written as its own row, are all kept (same test file, and `import_screen_paths_test.dart` for the screen). A route that sits under a session that was left out still reaches the run that was kept. After the route grant, a released route whose session is not stored makes the phone read the workouts once more and give it to the stored run with no map that is the same run by the same rule (`isAggregatorCopy`: same store, under way together, same start and distance); and every import that reads a route first writes it onto a stored run with no map, the run's own session or another app's copy of it, before the copy is skipped as already here. Nothing is stored to make this work: the match is worked out again from the health store each time, so it needs no new column or metadata key and also repairs a run imported before this rule. A run that already has a map is never overwritten, and is no longer opened to find that out: the phone's run index says whether each run has a track (`LocalRunStore.tracklessRuns`), and a run whose index row predates that is opened once, as before.
- D3: `ApiClient.saveImportedRuns` also compares with the server, for a run another phone, the website or connected Strava added since the last sync (`save_imported_runs_near_test.dart`). An import whose upload was put off makes the same comparison in `saveRunsBatch`, which every later push uses (`save_runs_batch_imports_test.dart`): the account's copy is kept and the phone's gives way, unless the phone's has a trace, a route, a name, notes or an edit the account's lacks. That one stays on the phone, is not uploaded or retried, and its page asks the runner (`yield_to_stored_test.dart`). When the comparison cannot be made the run waits on the phone. A recorded run is never compared.
- D4, D5: [§ Cross-provider near-duplicate guard](#cross-provider-near-duplicate-guard) (`_shared/strava.test.ts`, `cross_provider_test.go`). When the worker cannot read the runs around a new activity it saves nothing and the job is retried on the Strava schedule ([decisions § 3212](../architecture/decisions.md)). A run recorded here and uploaded after its Strava copy arrived is kept on purpose: a recording is never refused.
- D6: a run the account already holds from another source is skipped (`restore_accounts.test.ts`, `backup_accounts_test.dart`). Before signing in, the phone compares with its own runs, and the upload makes the D3 comparison. Two runs that were both in the backup both come back.
- D7: a run that is on Strava under two ids (a watch and a phone each uploaded it) is added once. Against a run from Strava the start and distance are not enough: the two must also be under way at the same moment, so the repeats of a track session, each its own activity, are all added. A first sync compares each activity with the Strava runs the account held when it started and with the ones it has added so far (`isOtherStravaUpload` in `_shared/strava.ts`; `backfill_ingest.test.ts`), and the worker compares a new activity with the Strava runs that start within the window (`IsOtherStravaUpload` in `cross_provider.go`; `strava_other_upload_test.go`). Both replay `fixtures/strava_other_upload_cases.json`, whose boundaries are the archive importers' (`isOtherUpload` on web, `KnownEfforts.addFromSameSource` on the phone): a run that starts the second another ended is its own run, and a held run stored with no duration is under way with nothing that starts after it. The duration compared is the one stored as the run's, the moving time, else the elapsed time.
- R1: the provider's own id, then D1. R2: the id derived from `external_id`, and an insert that cannot replace a row (`save_imported_runs_test.dart`). R3: the unique index on `(user_id, external_id)` (`imports_quiet_private_once_test.sql`). R4: a run already here by id or `external_id` is skipped (`restore_accounts.test.ts`).

### Where an imported run counts

An imported run is a `runs` row whose `source` is `strava`, `garmin`, `healthkit` or `healthconnect`, or an `app` row whose metadata has `imported_from` (a CSV or other file); `parkrun` and `race` rows count the same way. No surface below filters on `source` except where the table says so, and each was read for a field an import may lack: a GPS track, heart rate, moving time, a shoe, a route ([decisions § 3195](../architecture/decisions.md)). The database rows are pinned by `imports_count_everywhere_test.sql`, which also runs the same import twice.

| Surface | Imported run | Decided in |
|---|---|---|
| Bests | Counted, every source. A run with no track has no best inside a longer run, only its whole-run time | `private.personal_record_candidates` ([derived_state.md § personal_records](../backend/derived_state.md#personal_records)) |
| Totals | Counted. Year and period summaries walk the whole history; the dashboard reads the last 730 days | `runs/recap.ts`, `core/weekly_mileage.ts`, `fetchRuns` in `core/data.ts` |
| Training load | Counted. A run with no heart rate carries a load from its distance; VDOT takes every import source and leaves out indoor runs | `training/training_load.ts`, `SOURCE_QUALIFIES` in `training/fitness.ts` and their Dart twins |
| Heatmap | A run with a stored track is drawn; one without is left out on purpose. Web and phone both draw the newest 250 tracks, and both ask the server for runs that have one (web `fetchRunsWithTrack`, one request for `track_url` alone; phone `getRunsWithTrack`, one request for `id` and `track_url`, the `id` being how it skips a run already on the device; both newest start first with `id` breaking a tie) so imports without GPS cannot use up the 250 | `fetchRunsWithTrack` in `core/data.ts` and `newestTrackPaths` in `routes/run_heatmap.ts` (read by `explore/personal_heat.ts`), `personal_heat.dart` |
| Streaks | Counted, every source | `run_streaks_for_user`, `runs/streaks.ts` |
| Shoes | Left out on purpose: an import takes no default shoe (§ What an import does not set off). A shoe the runner picks, or one Strava names (§ Shoes), carries the distance | `auto_tag_default_gear`, `link_strava_gear`, `gear_with_distance` |
| Routes | Counted when the run is linked to a route (`runs.route_id`). An import arrives unlinked, like any run not started from a route; its track, when it has one, is road-matched like any other | `routes_run_count_trigger`, `runs_enqueue_match_job` |
| Segments | An import with a track is scored and holds a board place when its source says a device recorded it or says nothing. Left out on purpose: `manual`, `trainer` and `flagged` imports ([decisions § 2623](../architecture/decisions.md)), and no import is in the verified tier ([decisions § 2639](../architecture/decisions.md)) | `runs_enqueue_segment_match`, `private.run_counts_on_boards`, `private.effort_is_verified` |
| Plans | Counted: any run write completes the planned workout of its local day | `private.match_runs_to_plan_workouts` |
| Badges | Counted, every source, awarded by the database on the import itself; an import also earns the badge of a joined challenge it reaches, however long ago that ended | `achievement_tiers_met`, `private.recompute_challenges_for_imports` |
| Coach | Counted: the newest runs and the weekly totals take every source. Left out on purpose from the Claude connector only, which cannot read `strava`, `garmin`, `healthkit` or `healthconnect` runs | `coach/context.ts`, `coach/connector_view.ts`, `EXCLUDED_RUN_SOURCES` in `functions/mcp/lib.ts` |

### Cross-provider near-duplicate guard

`external_id` (and the Strava `metadata.strava_id` / Garmin `garmin_id` keys) only dedupe **within one provider** — each source mints its own id namespace. They do **not** catch the same physical activity arriving under two providers: a Garmin watch that auto-uploads to Strava lands a `source='strava'` row (`strava:{id}`), and a later Garmin bulk-export ZIP import of the same run mints `garmin:{file_id}` — a different key, so the per-source dedupe never sees the Strava row and the run duplicates.

Every ingest path adds a start-time + distance near-duplicate guard **across all sources**: before inserting, it compares the candidate's start instant and total distance against the user's existing runs. A candidate is skipped when it starts within **180 s** of AND is within **5 %** distance of any existing run. The two must also have been under way at the same moment, so short laps from two sources are each kept; a run that does not say how long it lasted is judged by start and distance (`isStoredCopy` on web, in `core_models` and in `_shared/strava.ts`, `IsStoredCopy` in the worker, decisions § 3448, § 3463). The duration compared is the one stored on the run (`duration_s`); for a new Strava activity, its moving time, else its elapsed time. Starts are at most 180 s apart, so a run stored as longer than that is never affected, however long it was paused. A copy of a run stored as shorter, which began after that time had passed, is kept beside it. The phone's Health Connect, HealthKit and CSV imports ask the same before they save (`isCrossSourceDuplicate`, decisions § 3469), and so does the check against Recently deleted (`isDeletedRun` on web, `isDeletedEffort` in `core_models`; `deleted_run_cases` in the fixture). A run with no distance is never taken for a copy, on any of them, because its start alone does not say (decisions § 3433). `fixtures/strava_other_upload_cases.json` holds the case tables for this guard (`stored_copy_cases`) and for the Strava two-upload rule below, and all four runtimes replay both.

The algorithm is kept byte-identical across every runtime so no provider drifts:

- **Web** — `isStoredCopy` in `apps/web/src/lib/integrations/garmin_dedupe.ts` (Garmin and Strava file importers), which adds the under-way-together condition to `isCrossProviderDuplicate`; backup restore uses it too. The Strava archive importer (`strava-zip.ts`) also compares a row with the Strava runs already on the account and with the rows it has just added, by the rule the phone's archive importer uses: the same start and distance and under way at the same moment (`isOtherUpload` in `strava_other_upload.ts`, a registered parity pair with `cross_source_dedup.dart`). One run uploaded to Strava by a watch and by a phone is added once; repeats of a track session are each added (`strava_archive_import.test.ts`). A row with neither moving nor elapsed time is stored, on both, as lasting from the first point of its track to the last when both carry a time, else 0 (`storedDurationS`), and that stored figure is what a later upload of the run is compared with. Before, web told two Strava activities apart by id alone and added both uploads, and the phone compared start and distance alone and could drop a repeat.
- **Edge Function** — the same `isStoredCopy` in `apps/backend/supabase/functions/_shared/strava.ts` (the `strava-import` backfill / manual sync, and the `strava-webhook` import through `ingestActivity`), against the runs from another provider. Against a run from Strava under another id, `isOtherStravaUpload` beside it asks the same, except that a held run with no duration is under way with nothing that starts after it, and the sync adds each run it saves to the list it compares with.
- **Go worker** — `IsStoredCopy` in `apps/job_worker/internal/cross_provider.go`. This is the worker's Strava webhook path (`kind='strava_event'`): a dual-connected runner's Garmin-to-Strava auto-upload fires the webhook in real time, so the guard runs here on every ingest, querying only the runs within ±180 s of the candidate (a bounded index range, not the whole history). That read (`FetchRunsNear`) splits the runs from Strava from the rest, each with the duration it is stored with: `IsStoredCopy` answers for the rest and `IsOtherStravaUpload` for the ones from Strava, with the same boundaries as the Edge Function and the archive importers (`fixtures/strava_other_upload_cases.json`). A query that fails puts the job back in the queue; the run is never saved unchecked.
- **A run in Recently deleted** — a Strava activity that is the same effort is not added while the run is there, by the worker, the linked account's sync or the `strava-webhook` function ([decisions § 3484](../architecture/decisions.md)). `insert_strava_run` names the deleted runs near it and the caller compares them with `IsDeletedRun` / `isDeletedRun`, the rule the file imports use. Restored, the run is one the account holds and the activity is skipped as its copy. Deleted for good, or past its 28 days, it stops nothing: the next sync that reaches the activity adds it. A run that went because Strava deleted its activity stops nothing either, so an activity uploaded to Strava again is added. A sync counts a skip with the runs already here.
- **Two at the same moment** — a Strava activity is saved only through the database function `insert_strava_run`, by the worker, the linked account's sync and the `strava-webhook` function alike ([decisions § 3439](../architecture/decisions.md)). It takes a lock for the runner and refuses the insert while a run its caller has not compared starts in the window, naming it; the caller compares that one by the rule above and asks again. So of two uploads handled at once, or a Strava activity and another provider's copy saved just before it, one is kept. The rule itself is not in SQL. A file or health import on the web or the phone asks the same of `save_imported_runs` ([decisions § 3448](../architecture/decisions.md)), so a run Strava delivers while the import is running is kept once. Of several runs that could be it, it is the one that started closest, then the one closest in distance. The web gives that run the file's map if it has none, and from a Strava archive its photos, title and notes; a treadmill file's heart rate is not carried over. The phone parks its copy when that holds a trace, route, title, notes or effort the account's run does not have. Heart rate is no reason to park: with health-data consent an average is given to a run without one, and readings along the trace wait on the phone as a series for a run that names none.
- **Mobile** — `isCrossSourceDuplicate` in `apps/mobile_android/lib/cross_source_dedup.dart` (the Strava ZIP / Health Connect / CSV importers, applied in `import_screen.dart`'s save loop). The same rule, under way at the same moment included (`isStoredCopy` in `packages/core_models/lib/src/same_effort.dart`, which `ApiClient.saveImportedRuns` and `saveRunsBatch` also use against the server), plus two mobile-specific guards: it compares cross-source only (same-source re-imports are handled by the stable local id above — a re-import maps to the same `Run.id`, so the local store and the server `(user_id, external_id)` upsert both dedupe idempotently) and ignores a zero-distance existing run. The Strava archive importer (`KnownEfforts`, same file) compares a row with every run already here and with the rows it has just added. The two must be under way at the same moment, the rule `isAggregatorCopy` uses; against a run from another provider with no duration the start and distance decide (`isStoredCopy`, which backup restore uses too): one run uploaded to Strava by a watch and by a phone is added once, and the repeats of a track session, each its own activity, are all added (`strava_archive_audit_test.dart`, `strava_import_service_test.dart`). A run that is on the account and has not reached the phone is read with its duration and compared by `isStoredCopy`, a Strava one included.

The Strava backfill (`strava-import`) and the Garmin ZIP importer (`garmin-zip.ts`) fetch every existing run's `started_at` + `distance_m` once per import for this check — **paged** in 1000-row chunks (`collectRunIdentities`, mirroring the `fetchRuns` workaround) because PostgREST silently caps an unbounded SELECT at 1000 rows, which for the 1000+-run pros this guard protects would otherwise compare against an arbitrary slice and re-import duplicates anyway.

### Embedded best efforts on import

Every importer that carries a per-point track also computes per-canonical-distance embedded best efforts (`metadata.fastest_{5k,10k,half_marathon,marathon}_s`) from the imported activity's track/stream, matching the live recorder's `fastestWindowOf` algorithm (shared `computeEmbeddedBests` on web/EF; `enrichMetadataWithEmbeddedBests` in `apps/mobile_android/lib/embedded_bests.dart` on mobile — wired into the Strava ZIP importer, the only mobile importer that carries a track; CSV imports are trackless, so there is nothing to compute; a Health Connect import computes them whenever the route grant released a timestamped track, so a backfilled run and a first-time routed import are indistinguishable). Without them, a fast 5k/10k *inside* a long imported run misses every whole-run canonical bracket and never reaches `personal_records` / the dashboard PR card / the public profile. A track with no per-point timestamps (indoor / treadmill / a route file with no times) writes nothing — no fake bests. See [`docs/backend/metadata.md` § Personal-records hints](../backend/metadata.md).

---

*Last updated: 2026-07-02*
