# Manual testing guide

What to test, on which platform, and how. This guide covers the **shipped** features only — see [parity.md](../product/parity.md) for the full feature × platform matrix and [roadmap.md](../product/roadmap.md) for what's still pending.

For the unit / widget test suites that run automatically, see [testing.md](testing.md). This file is for hands-on verification — what you'd run before shipping a release, after a refactor, or when a bug report needs reproducing.

---

## Index

- [Setup once, before anything else](#setup-once-before-anything-else)
- [Platform-by-platform launch checklist](#platform-by-platform-launch-checklist)
- [iOS runtime verification](#ios-runtime-verification)
- [Auth and onboarding](#auth-and-onboarding)
- [Recording a run](#recording-a-run)
- [Run detail and history](#run-detail-and-history)
- [Routes — create, follow, share, star](#routes--create-follow-share-star)
- [Map matching (server-side snap)](#map-matching-server-side-snap)
- [Sync and offline](#sync-and-offline)
- [Watch ↔ phone handoff](#watch--phone-handoff)
- [Training plans and workout execution](#training-plans-and-workout-execution)
- [Coach (Claude / OpenAI-compatible)](#coach-claude--openai-compatible)
- [Clubs, events, and the social layer](#clubs-events-and-the-social-layer)
- [Notifications inbox](#notifications-inbox)
- [Segments](#segments)
- [Photos on runs](#photos-on-runs)
- [Live race spectator + race mode](#live-race-spectator--race-mode)
- [Imports — Strava, Garmin, Health Connect, HealthKit](#imports--strava-garmin-health-connect-healthkit)
- [Settings — preference pages](#settings--preference-pages)
- [Privacy zones](#privacy-zones)
- [Paywall and RevenueCat](#paywall-and-revenuecat)
- [Backup, restore, account deletion, GDPR export](#backup-restore-account-deletion-gdpr-export)
- [Navigation, lists and Today (#1374)](#navigation-lists-and-today-1374)
- [Editors and forms (mobile, #1374)](#editors-and-forms-mobile-1374)
- [Failed reads, failed writes and Back (#1374 round 2)](#failed-reads-failed-writes-and-back-1374-round-2)
- [Nutrition (mobile)](#nutrition-mobile)
- [Tablet / expanded-width layouts (mobile)](#tablet--expanded-width-layouts-mobile)
- [Cross-platform fixture contract](#cross-platform-fixture-contract)

---

## Setup once, before anything else

Local Supabase stack must be up before any client can do meaningful work.

```bash
# 1. Start Supabase
cd apps/backend && supabase start
# Note the env keys (the local stack uses Publishable + Secret keys, not anon/service_role)
supabase status -o env
```

The local stack ports: API `24321`, DB `24322`, Studio `24323`, Mailpit `24324`. The web dev server runs on `7777`, preview on `8888`. The seed user is **`runner@test.com` / `testtest`**, with 12 seeded runs and 5 routes (Melbourne-area; matches the OSRM dev region).

To review screens with a full, realistic dataset rather than the test fixture (boards with several runners on every real catalogue course, a busy feed and inbox, races, clubs, challenges, messages, six months of history), run `bin/seed-demo.sh` after `supabase db reset`. It adds rows on top of the seed, local stacks only; details in [apps/backend/local_testing.md § Demo data](../../apps/backend/local_testing.md#demo-data-optional).

For each app the canonical environment-setup guide is its own `local_testing.md`:

- [apps/backend/local_testing.md](../../apps/backend/local_testing.md)
- [apps/web/local_testing.md](../../apps/web/local_testing.md)
- [apps/mobile_android/local_testing.md](../../apps/mobile_android/local_testing.md) — also covers most of iOS (the iOS doc just defers to it for shared setup)
- [apps/mobile_ios/local_testing.md](../../apps/mobile_ios/local_testing.md) — Mac-specific bits only
- [apps/watch_wear/local_testing.md](../../apps/watch_wear/local_testing.md)
- [apps/watch_ios/local_testing.md](../../apps/watch_ios/local_testing.md)

---

## Platform-by-platform launch checklist

Smoke test that each surface can come up at all. Do this first when something feels broken — most "feature X is broken" bug reports collapse to "I never had a session in the first place".

### Web

```bash
cd apps/web && pnpm dev
# Open http://localhost:7777
```

**Pass:**
- Login page renders.
- Sign in as `runner@test.com` / `testtest` succeeds.
- Dashboard loads with at least one weekly mileage row populated from seed runs.
- Sidebar shows the unread-notifications bell + the user's display name.

If `pnpm dev` errors on a missing module, run `pnpm install` once. The repo is npm-canonical at the workspace root but `apps/web` itself still uses pnpm.

### Mobile (Flutter — Android / iOS twin)

```bash
cd apps/mobile_android && flutter run -d <device>
# or for iOS:
cd apps/mobile_ios && flutter run -d <iOS simulator or device>
```

**Pass:**
- Onboarding permission ask renders.
- Email/password sign-in succeeds against the local stack.
- Home screen lists the 12 seed runs.
- Tapping a run opens run detail with map + splits + elevation.

The two Flutter apps share `lib/` byte-for-byte ([decisions.md §39](../architecture/decisions.md#39-mobile_android-and-mobile_ios-share-a-byte-for-byte-dart-codebase)) — every behavioural test you do on one should produce the same result on the other unless platform-specific (Apple Sign-In on iOS, Google Sign-In on Android, Health Connect vs HealthKit).

### Wear OS

```bash
cd apps/watch_wear/android
./gradlew installDebug
```

**Pass:**
- App launches, shows pre-run screen.
- With `BYPASS_LOGIN=true` in `.env.local` it auto-signs in to the seed account.
- Tapping `Start` countdowns 3-2-1, then begins recording.
- Stopping queues a sync; if Supabase is reachable, the queued-count badge clears.

### Apple Watch

```bash
cd apps/watch_ios && open WatchApp.xcodeproj
# Select the Watch scheme + simulator, ⌘R
```

**Pass:**
- App launches in simulator.
- Pre-run screen renders.
- Start → countdown → recording. The Watch Connectivity bridge to the paired-phone Flutter app receives the run on stop (verify in `mobile_ios` logs: `WatchIngestBridge: received WCSessionFile`).

---

## iOS runtime verification

The launch check above is the whole of what this guide asks of iOS, and that is deliberate. [parity.md](../product/parity.md)'s iOS column is **derived from the Android column rather than observed**, so walking a recipe below on an iOS simulator does not convert a cell — and the matrix's own guard refuses a per-row iOS tick outright. Converting that column is a separate exercise with its own evidence rules: which verification rung a result may claim, what a simulator can and cannot reach, the traps that make a green simulator run weaker than it looks, and a log of what every attempt so far actually reached.

It lives in **[ios_verification.md](ios_verification.md)**. Read it before claiming any iOS result, and append to its results log rather than editing cells in the matrix.

---

## Auth and onboarding

| Surface | What to test | How |
|---|---|---|
| Web — email/password | New account + existing account, password reset email lands in Mailpit | `/login`, then check `http://localhost:24324`. |
| Web — Google OAuth | One-tap sign-in returns to the dashboard | `/login` → Continue with Google. Needs a real Google client id (won't work on stock seed). |
| Web — Apple OAuth | Same as Google | `/login` → Continue with Apple. Needs the Apple Services ID. |
| Mobile — Google Sign-In | One-tap exchanges ID token through `ApiClient.signInWithGoogleIdToken` | `sign_in_screen.dart`. Needs the Google client id baked into `dart_defines.json`. |
| Mobile — Apple Sign-In | Same shape, returns to home | iOS: needs the Apple Sign-In capability + Services ID configured. Android: works against any Apple ID; the button is rendered on both platforms ([decisions.md §39](../architecture/decisions.md#39-mobile_android-and-mobile_ios-share-a-byte-for-byte-dart-codebase)). |
| Mobile — email/password | Same | Same screen. Always works against local stack. |
| Wear OS — phone handoff | Phone signs in, watch picks up the session via the Wearable Data Layer | After signing in on the Android phone with the watch paired, force-stop the watch app and re-open — pre-run loads without the sign-in chip. |
| Wear OS — direct sign-in | Watch-only email/password for LTE watches with no paired phone | Press the **Sign in** chip on pre-run, type the seed creds. |
| Apple Watch — phone handoff | iPhone signs in, watch reads via WatchConnectivity `applicationContext` | Sign in on `mobile_ios`, then on the simulator launch the Watch app. |

**Onboarding gotchas:**
- Mobile permission ask must fire before any GPS feature works. If location permission is `whileInUse` only, recording and the live map work normally while the run screen is up, and the location-typed foreground service usually keeps fixes arriving off screen too — but Android may stop delivering, and the app records anyway. **Regression check:** start a run with "While using the app" — the map must show your position within a few seconds, not sit on "Waiting for GPS", and no permission banner may appear at the start. **Second check (the disclosure, #785):** mid-run, background the app for a minute somewhere with poor signal; on return, a top banner appears once explaining that the off-screen distance was not counted while the clock kept running. Coming back to a run that kept receiving fixes must stay silent.
- iOS needs `NSLocationAlwaysAndWhenInUseUsageDescription` in Info.plist (real device) for background recording — simulator works without it.
- Watch onboarding paths require the corresponding phone permission already granted, otherwise the bridge buffers payloads forever.

---

## Recording a run

The most-tested surface in the codebase. The recording state machine + filter chain lives in `packages/run_recorder/lib/src/run_recorder.dart`; see [run_recording.md](../features/run_recording.md) for the L0–L4 layering and what each layer guarantees. Manual coverage:

### Mobile (Android / iOS)

| Scenario | Steps | Pass criteria |
|---|---|---|
| Cold start, simple loop | Open app → Record → Start → walk a small loop → Stop → Save | Map renders the path; distance > 0; duration ticks at ~1 Hz; splits table populated; run lands on the home screen. |
| Auto-pause | Stop moving for 8 s mid-run | Status pip flips to `Paused`; resumes automatically when motion resumes; the paused gap is not counted in distance or moving time. |
| Manual pause | Tap pause → wait 30 s → resume | Same as auto-pause. Pause segments are gapped on the map polyline. |
| Lap mark | Tap Lap mid-run twice | Two laps appear in the splits table with correct deltas; `metadata.laps` is written to the run; the per-lap shape matches [metadata.md](../backend/metadata.md) (1-based `index`, cumulative-BEFORE `start_offset_s`, per-lap `distance_m` + `duration_s` deltas). |
| GPS lost mid-run | Disable location → wait 30 s → re-enable | "GPS lost" banner appears with the dropout count; resuming GPS clears it; track has a small gap, total distance excludes the no-fix interval. |
| Permission revoked mid-run | Background-pull location permission → return to app | "Location permission revoked" banner; recording continues against last-known until permission returns. |
| Precise location off (iOS) | Settings > Privacy & Security > Location Services > Threkir → turn off Precise Location → Record → Start | During the countdown the system's one-time full-accuracy prompt shows the `PreciseRunTracking` purpose string. Allow → no banner, the track draws. Decline → the run still starts and an 8 s top banner reads "Precise location is off…" with a Settings action that opens the app's settings page. |
| Precise location off (Android 12+) | App info → Permissions → Location → turn off "Use precise location" → Record → Start | The pre-run location dialog offers Precise again. Keep Approximate → the run still starts and the same 8 s banner with a Settings action shows. |
| Audio cues at split | Set split interval to 1 km in Settings → record a 2 km run | TTS announces "1 kilometre. Pace 5 minutes 30 seconds per kilometre" at the 1 km split. |
| Activity-type filter | Switch chip to Walk, record a slow 200 m | Run saves with the `activity_type='walk'` column set (web + mobile write the column post-Tier-2, not the jsonb key); the home filter chip surfaces it under Walk, not Run. |
| Off-route detection | Pick a route in pre-run, start on it, then run perpendicular to it | The next-turn pill turns red: an arrow back to the route and "N m back", with hysteresis at 40 m on, 20 m off; haptic on entry. Nothing is off route before the route is joined or after it is complete. |
| Heading-up map (#1589) | Record → Start → run or play a GPX route that heads south, then turns; stand still 30 s; tap the stack's top round button ("Heading up") twice; pan the map | After the second moving fix the map turns so the direction of travel is at the top and keeps turning with the route, over the same glide as the blue dot, never jittering while running straight; the runner dot, checkpoint and km/mi markers stay upright while the course line turns; standing still holds the last heading; the first tap flips to north-up (glyph changes, state heard as off) and the second back, and the choice survives killing the app; a pan latches follow off and the stack's round Re-centre brings the turn back. |
| Recording map control stack (phone, decisions § 2956) | Record → Start and watch the 3-2-1; then, recording, tap − twice and + once; drag the map, then Re-centre; follow a route with cutoff markers (or pair a treadmill, or line-time a race and cross its finish so Not finished? Resume shows), then tap Not finished? Resume; turn the text size up to the largest and look again | No map buttons show during the countdown (a tap anywhere there still cancels the start). Recording, the column on the map's right edge reads Heading up, Re-centre, +, −. A zoom button keeps the dot followed and the camera stays at the new zoom on every fix (it stops at a street-level maximum and a town-level minimum); a drag stops the follow until Re-centre, which comes back at the zoom you left. With the cutoff card, the treadmill toggle or the race-undo card over the stats panel, the whole column slides up to sit above the card and every button still answers a tap; when the card goes, the column slides back down to just above the stats panel. At the largest text the column is still clear of the cards. |
| Idle setup: one row of controls (#1226, #1662) | Open the idle Run page (the centre button, or Start on Today): tap the activity chip and pick Walk; tap the route chip and pick a route; tap the Options icon and arm a guided run, set a race strategy (Run only), tap Share live link; then on Today start today's workout from the hero and cancel its countdown | The page is one row (activity chip, route chip, Options icon), then the map. The activity chip opens a sheet of the five activities. The route chip reads "No route", or the route's name with an x; backing out of the picker keeps the route, "No route" or the x clears it, and the picker's first row is the Turn-by-turn cues switch while spoken cues are on. The Options icon shows a dot once anything in its sheet is set, and TalkBack reads what is set. In the sheet, Guided run and Race strategy name what is set and each has an x; the live row reads "Live link shared" and opens the re-share / stop sheet; Today's workout with Load shows only on a day the plan has one. "Workout loaded: <kind>" sits under the row and its x unloads it. No x asks to confirm. Finish the workout run, tap Done, record a second run: the second run's detail has no Workout section. |
| Idle Run page: the course row, Look around and a map that cannot load (#1631, decisions § 3668) | Stand within 100 m of a park course's start line and open the idle Run page with no route chosen. Tap the round button on the map, go back, then tap **Run it**. Then clear the route, turn on airplane mode, clear the app's cache and reopen the page | A row above the map reads the course's name and "Starts 55 m from you" with Run it; when it appears only the map gets shorter, and Start does not move. The round button opens the full-screen map. Run it follows the course and the row goes. With no tiles the map's place reads "The map couldn't load", "Recording still works without it." and Try again, the GPS chip still reports above it, and Start works. Choose a route or course while still offline: the map comes back with its line, your dot and the start box on a blank background, a tap opens it full screen, and the words and Try again are a row above it; clear the route and the message returns |
| Idle GPS status: every pre-run state says what is wrong and fixes it (mobile, decisions § 2520) | Open the idle Run page (Android emulator or phone): (1) Location off in quick settings; (2) Location on, the app's location permission set to Don't allow, then Ask every time / denied twice; (3) permission allowed, indoors or with the emulator's location not being sent; (4) send a location (emulator Extended controls > Location, or step outside); (5) with the tile server stopped (`bin/protomaps-dev.sh stop` on a local-tiles build, or airplane mode with no cached tiles), reopen the page; (6) Android: in the app's permissions turn Physical activity and Notifications off; (7) approximate location only | The area below the setup row is never blank. (1) "Location is off" with Turn on Location, which opens the phone's location settings; turning it on and coming back clears it within 5 s. (2) "Location access needed" with Allow location (the system prompt); after the second refusal "Location access is blocked" with Open settings (the app's page). Both say a run would record time only. (3) "Searching for GPS…" and the clear-sky hint, no spinner; with a cached place the map shows it as a hollow dot under a Searching chip. (4) The map centres on you and the chip reads "GPS ready · ±N m" (20 m or better) or "Weak GPS · ±N m"; TalkBack reads "GPS ready, accurate to within N m". Dragging over the map scrolls the page. (5) The map area reads "The map couldn't load. Recording still works without it." with Try again, and the GPS chip keeps reporting; Start still records. (6) Rows above the map say what each costs (steps, cadence and indoor distance; the live notification) with Allow, or Open settings once Android stops asking. Tapping Start also asks for Physical activity now. (7) The precise-location row with Open settings. Switching to another tab and back, or backgrounding the app, stops and restarts the location listening (no GPS icon in the status bar while away). |
| Workout execution | Start a `plans/[id]/workouts/[wid]` from the home Today card | Live workout band shows current step; Skip / Abandon work; finished metadata carries `plan_workout_id` + `workout_step_results` (see [workout_execution.md](../features/workout_execution.md)). |
| Crash recovery | Open run, get to ~1 km, force-kill the process, re-open. Repeat standing still for ~11 min (a few metres of jitter) | The app opens on the Run page with "Resume your run?" stating the distance in your unit and the elapsed time (`0.01 km, 11:02` for the stationary case); Resume continues the same run, Finish now saves it with `metadata.recovered_from_crash=true`, Discard drops it. A Start tapped and killed within seconds shows "Discarded an unfinished recording…" instead. |
| Per-cue voice toggles (#607) | You → Recording & voice → "Spoken cues": switch Splits off, leave Pace alerts on → record past a split with a target pace set | No split announcement; pace alert still speaks and includes the amount ("Speed up by 15 seconds per kilometre"). Toggles survive an app restart and sync to the device bag (`voice_cue_types`). |
| Per-cue voice toggles set from web (#607) | On web, Settings → Recording & voice (`/settings/recording`) → enable "Spoken split announcements" → under "Spoken cues" switch Off-route warning off. Then sign in on the phone (or sign out/in) and open You → Recording & voice | The phone's "Off-route warning" switch reads off, and no other cue changed. Web writes the UNIVERSAL bag (a browser is its own device row and never records) and the phone reads universal-then-device, so a phone-side override for the same cue still wins — see [decisions.md § 469](../architecture/decisions.md). |
| Cutoff catch-up cue (#607) | Follow a route whose markers carry cutoffs; simulate GPS slower than the cutoff demands | When the next-cutoff card turns tight/behind, TTS speaks "Next cutoff in X. You need M minutes S seconds per kilometre to make it" — immediately on a WORSENING status change (tight→behind; improvement flapping never bypasses), then at most every 2 min, and never while manually paused; once the limit has truly passed it says the limit has passed (no impossible pace, and never within 50 m of the cutoff where the pace projection is merely meaningless). |
| Marker target cue (#608) | On web, give a route marker a target time (or roadbook → "Save as marker targets") → follow the route past the marker | Crossing the marker speaks "{label}: {time} ahead of/behind plan" (or "on plan" within ±15 s), once per marker even with GPS jitter. Gated on the "Course marker targets" toggle. |
| Race strategy 10-10-10 (#609) | Pre-run → "Race strategy" → 10-10-10, distance prefilled from route, goal time set → record through a phase boundary | Phase chip shows "Phase 1/3 — Hold back · pace"; crossing 38.1 % of the distance speaks "Phase 2 of 3. Settle into your goal pace. Target …"; pace alerts use the phase target; saved run carries `metadata.pacing_strategy` per [metadata.md](../backend/metadata.md). |
| Pacing-strategy review (§ 1915) | Finish the 10-10-10 run above (or any run recorded under a strategy) → open it on the phone, then on web `/runs/[id]` | A *Pacing strategy* section under the workout review: preset · distance · goal, one row per phase (Hold back / Settle / Race with its distance range) showing target pace, actual moving pace and the gap in the preferred unit, plus a verdict pill. Switch the unit to miles and the paces + gaps follow. Stop a run well short of the distance and the last phase reads *not reached* with an "Ended at … of the planned …" note; a run with no goal time grades the plan's shape at the run's average pace. Same section on both platforms. |

**GPS simulation in the emulator:** Android Studio → emulator controls (`...` button) → Location → Routes → import a GPX or draw a path; play it back. iOS Simulator → Features → Location → Custom Location / Freeway Drive.

### Wear OS

| Scenario | Steps | Pass criteria |
|---|---|---|
| Standalone recording | Watch alone (no phone), Start → walk → Stop | Run records, queues to `LocalRunStore`, syncs when WiFi/cell is available. |
| 3-second countdown | Tap Start | Full-screen `CountdownOverlay` shows 3 → 2 → 1 (cancel by tapping anywhere). The recording service isn't live during the countdown. |
| Hold-to-stop | Tap stop briefly, then hold for 800 ms | Brief tap doesn't end the run; the 800 ms hold (with progress ring fill) does. Prevents accidental stops on long runs. |
| Lap haptic | Tap Lap mid-run | Haptic confirmation pulse fires; lap appears on PostRun summary. |
| Pace alert | Pre-run set Pace target to 5:30/km, run faster or slower than target | After ~50 m stabilisation, double-pulse haptic for "speed up", single-pulse for "slow down"; rate-limited to one alert per 30 s; TTS nudge accompanies. |
| Route follow + active-run tile | Pre-run pick a route → Start → swipe to the tile carousel | Active-run tile shows status pip (RUNNING/PAUSED), elapsed time as headline, distance + pace stat row. On the running screen a thin ring round the bezel fills in coral as the route is covered, and "km to go" sits beside the pace; no map is drawn behind the stats. |
| Round-screen fit (Play's Wear check) | On a round watch, at the default font size and at Settings > Display > Font size > largest: open the app, start a run, pause, stop | Pre-run: Activity, Pace and Route each show on one line, and at the default size all three sit whole above Start. Running: clock, time, distance, pace with what is left to go, heart rate; Pause, Lap and Stop in one row; nothing touches the bezel or another line. Summary: distance, time and pace, average bpm and kcal, steps, the sync state, and Done inside the screen. |
| Watch-face complication | Long-press the face → Customize → pick a short-text, a long-text and an icon slot → **Run stats** (thorn icon). Then idle → Start → Pause → Resume → Stop → discard; then record and keep a run, delete it on the web and open the watch app; then record and keep another; then sign out | Editor preview reads 26:15 / 5.00 km. Idle with nothing recorded: RUN / *Tap to start*. Recording: elapsed counts every second on its own, distance moves about once a minute. Paused: time frozen under PAUSED; resume continues without a jump. After a kept run: *Last* + its distance (miles for a miles runner), long slot *Last run* + distance + duration. Discard or sign-out: back to the start prompt. A kept run deleted on the web or phone: back to the start prompt once the watch app is opened or synced, and not before. Tap mid-run opens the running screen. Renders in ambient. No noticeable battery cost over an hour. Repeat on a Wear OS 6 watch and an older one (two update paths). |
| Connectivity drain | Stop Supabase → record a run → restart Supabase → wait | Run uploads via `RunViewModel.observeConnectivity` watching `system/NetworkWatcher.kt`'s offline → online edge. Queued-count badge clears without user action. |
| Location ask on a fresh install (Wear OS 4+) | Uninstall the app → install → open → Start | The system location dialog appears (the app requests fine + coarse together; a fine-only request shows nothing on Android 12+). |
| Approximate only (Wear OS) | In that dialog choose Approximate → Start | GO is blocked on a "Precise location off" screen naming the fix (choose Precise, or turn on Use precise location); granting Precise lets the run start. |
| Indoor mode (no GPS) | Toggle off Location on the watch → Start | Elapsed clock ticks regardless; distance stays 0; banner reads "No GPS — time only". Stopping produces a valid empty `[]` track that uploads + renders cleanly. |

### Apple Watch

| Scenario | Steps | Pass criteria |
|---|---|---|
| Standalone recording | Watch app → Start → walk → Stop | Run records via `HKWorkoutSession` + `CLLocationManager`; transfers to phone on stop via WatchConnectivity. |
| BPM stream | Wear the watch → record a run | `metadata.avg_bpm` is set on the run; track points carry per-point `bpm` (the recorder pulls `HKLiveWorkoutBuilder` HR samples). |
| Phone ingest | After Stop, open the iOS Flutter app | Run appears in the home list within a few seconds; `lib/watch_ingest_queue.dart` decoded the payload via the `run_app/watch_ingest` method channel and saved through `LocalRunStore.save`. |
| In-run mini-map | Start a run, swipe left off the stats page | Page two draws the track so far and a white position dot, auto-fitting as the run grows; an armed route draws as a lilac line with a start marker. Before the first fix it reads "Waiting for GPS" with no dot — never a dot at the centre of the map. Swiping back leaves the clock, distance and Pause/Stop exactly where they were. |
| Precise Location off | On the paired iPhone, Settings > Privacy & Security > Location Services > Threkir → turn off Precise Location; on the watch, Start | Once the run starts, the system's one-run full-accuracy sheet shows the `PreciseRunTracking` purpose string. Allow → no notice, distance accrues normally. Decline → the run keeps recording and the stats page shows "Precise Location is off" with where to turn it back on; the sheet does not come back mid-run. Turning Precise Location back on mid-run clears the notice. |

---

## Run detail and history

| Surface | What to test |
|---|---|
| Web `/history` | List paginates, source + activity-type filters narrow the list, the timeline ordering is descending. |
| Web `/runs/[id]` | Map renders the track (raw or matched — see [§ Map matching](#map-matching-server-side-snap)), elevation profile + splits + segments are populated, edit Title / Notes / Activity type round-trips through `data.ts:updateRun`. |
| Web `/runs/[id]` key stats | Open a run, then a ride (activity `cycle`), with the map pane at its default width: a run shows AVG PACE and no AVG SPEED, a ride AVG SPEED and no AVG PACE, and no tile value ends in `…` (a long one wraps between number and unit). The trash icon at the end of the owner toolbar is red before you hover it. |
| Web run share | Toggle `is_public` → copy link → open in incognito → page loads, track is privacy-clipped (see [§ Privacy zones](#privacy-zones)). |
| Web flyover video | On a run with a track, in a recent Chrome, Edge or Safari over https or localhost (WebCodecs needs a secure context): **Replay in 3D** → **Export video** → the progress reaches 100 %, **Share or save video** downloads (desktop) or opens the share sheet (phone) an `.mp4` that plays 1080x1920, flies the privacy-trimmed line, and shows the credits line, the whole-course overview with its slow turn, and the end card. On a two-core device (or with the flat-map fallback) the button is absent. With `PUBLIC_FLYOVER_VIDEO_MAPTILER_ENABLED` unset the tile requests go to OpenStreetMap and the AWS terrain bucket, never to MapTiler (decisions § 2259). |
| Web recap story | `/recap/<year>` → **Share as story** → a 1080x1920 PNG named `threkir-<year>-story.png`. |
| Mobile run detail | Same map + splits + elevation; share-as-GPX produces a valid file; delete confirms then removes the run from the list and Storage. |
| Mobile share Video / recap image | With `FLYOVER_VIDEO_MAPTILER_ENABLED=true` (unset hides the style, decisions § 2271): run share sheet on a run with a track → **Video** → **Open video export** opens `/runs/<id>?video=1` in the browser, which opens the 3D preview. Recap screen → share → Square / Story preview → **Share image** hands a PNG to the share sheet; **Share as text** keeps the old summary. |
| Mobile edit | Edit title + notes through the bottom sheet → reopens with values; offline edits sync when connectivity returns. |
| Personal records | Sign in → check `/dashboard` PB card on web or the home PB row on mobile. Importing a fast run should bump the relevant PB. |

---

## Routes — create, follow, share, star

| Scenario | Surface | Steps | Pass criteria |
|---|---|---|---|
| Browse my routes | Mobile + Web `/routes` | Default tab lists owned routes | Card per route with distance + thumbnail; tap opens detail. |
| Map thumbnails survive a map outage | Web `/routes`, `/runs` | Accept the cookie banner with `PUBLIC_MAPTILER_KEY` set, then block `api.maptiler.com` in DevTools (Network → Block request domain) and reload | Every card draws its route line on the plain background; no broken-image icon anywhere. Unblock and reload — the map thumbnails return. |
| Route detail states one climb | Web `/routes/[id]` for a route whose waypoints carry altitude (a saved run, a GPX import) | Compare the header's ELEVATION GAIN, the Elevation section's Gain tile and the figure under the chart | All three are the same number; Loss is present unless the route's stored climb is less than its profile's net rise. |
| Explore map (web) | Web `/explore` at phone width (≤ 640 px), then desktop; once signed in, once signed out | Open Filters: switch layers, pick a lens and a distance, turn Heat on and pick Where you've run (signed in) and Club pins; type a route name and a town in the search; tap a found route, Save it; open the list and change the sort; use zoom + / −; tap the round locate button and allow location, then zoom in and out; pan to empty ocean; open `/routes?tab=explore`, `/routes/heatmap`, `/runs/heatmap` and `/parks` | The search bar names the layers that are on; the badge counts lens, distance and surface only; the sheet lists routes anywhere and places, and a pick flies there with the route's card (Save toggles, Official shows on official routes); the list re-sorts and the URL keeps `sort=`; a full view reads "100+ in view"; Where you've run draws your own tracks (lines close in); the empty view names the closest route, park, race and segment with distances and offers Build a route here, which opens the builder at that view; locate moves the map to you and leaves a blue dot over a pale blue accuracy circle that grows and shrinks with the zoom, above the pins; each old URL lands on Explore with its layers. |
| Explore map (mobile) | Mobile, Fitness → Routes → Explore chip, on a phone with 3-button navigation, at 1.0x and at the largest font size; once with location refused for good in the OS | Read the search bar; open Filters and switch Park courses and Segments on, Routes off, then every layer off, then back; switch Races on, tap a race pin and its Zoom to it and Race page; set the Official lens with Races on; set a lens and a distance; tap a route pin, a park pin and a count bubble; press back with a card open; pan to empty ocean; tap the locate button from a zoomed-out view, zoom in two steps and tap it again; with Park courses on, pan so one park is in view and raise the sheet | The bar's second line names the layers that are on ("Routes · Park courses"), the Filters badge counts lens, distance and surface only; the sheet's peek counts what is in view and re-counts as layers change; every layer off says so in the sheet; a route pin's card has Run this route and Details (Save as its icon), a park pin's card has Open park, each layer switch shows its colour dot and a one-line note; a race pin is violet with a flag and its card has Race page and Zoom to it, the date, distance and place under the name, and the Official lens leaves only official organisers' races; a count bubble lists "Which park?" or zooms in; back closes the card and leaves you on the map; the empty view rises in the sheet naming the closest route, park, race and segment with distances and Build a route here; refused location is a note in the sheet with Open settings, nothing floats over the map (decisions § 2892); the locate button flies to where you are at a nearby zoom and draws a blue dot with an accuracy ring that stays, and tapped again from a closer view it keeps that zoom rather than zooming out; the raised list holds only the park in view, with Show all parks at its end opening the full list by state (decisions § 2894). |
| Done parks on the Explore map (mobile) | Mobile, as the Explore map row above, signed in as a runner with a collection tick; then once signed out and once in airplane mode after the parks load | With Park courses on: the ticked park's pin carries a check in its dot, its sheet row ends with a check and its card has a Done line, each read as "{park}, Done" or "Done" by the screen reader. Signed out, or when the ticks read fails, the pins, rows and card look as they did before and no error shows (decisions § 2939). | The tick on a park card in the full parks list and on the old Parks map's pins is not built yet. |
| Explore community routes on a map | Mobile, Fitness → Routes → Explore chip, on a phone with 3-button navigation, at 1.3x and at the largest font size | Pan the map; tap a pin; tap Run this route; tap two overlapping pins; tap List · N routes, change the sort, tap a card; pan to an empty area; tap Near me | The map fills the tab under the strip, with no control rows; the menu, Search and Filters float on its top edge. A pin opens a card whose name wraps in full with "Official course" under it, and Run this route, Details and Save; Run this route loads the route into the recorder without starting it. Overlapping pins ask "Which route?". The list page lists the routes in view with 76 dp shapes and whole names; a card brings you back to the map with that route open. An empty view says "No routes here" with Zoom out and the nearest route; Near me moves the map and makes Nearest first the list's order (decisions § 2611). |
| Explore routes opens near you | Mobile Routes → Explore and web `/explore`: (1) with location already allowed; (2) with location not allowed (mobile: Settings → Apps → Threkir → Location → Don't allow) on a phone that has recorded a run; (3) pan somewhere, leave the tab, come back after closing the app; (4) on a fresh install with location not allowed | (1) The map opens on you, never asking for permission. (2) Mobile opens on where your newest run started; web opens on the world. (3) It opens where you left it, then moves to you if location is allowed and you have not touched it. (4) The world, as before. Near me still asks for location the usual way (decisions § 2613). |
| Create a route | Web `/routes/new` | Click points on the map, save with a name | Route saves; OSRM-snapped polyline (web snaps through the `/api/routes/osrm` proxy per [decisions.md §198](../architecture/decisions.md) — separate from the server-side run-match OSRM) appears in the saved-routes list. |
| Create a route with the engine down | Web `/routes/new` | Point `OSRM_URL` at nothing (or block `/api/routes/osrm/*`), drop points, save | An amber notice at the top of the form column (not over the map) says the points are joined by straight lines; **Save, GPX and KML all stay enabled** and the route saves as drawn ([decisions.md §1613](../architecture/decisions.md)). Generate-by-distance still refuses — an unsnapped loop is not a generated route. |
| One bad routing answer keeps the rest of the route | Web `/routes/new` | Drop three points and let them snap. In DevTools, override the next `/api/routes/osrm/route/*` response with a body that is not a route (`{"code":"Ok","routes":[{}]}` or plain text), then drop a fourth point | The first two segments stay snapped to roads. Only the new segment is a direct line, and the amber notice says "Routed 2 of 3 segments" and that direct lines are used. The route is not cleared and Save stays available. Drop the override and move the last point: the segment snaps. decisions § 3639. |
| Routes heatmap insets | Mobile Routes → Explore → Popular routes, 3-button navigation at the largest font size, then landscape | Open the "N routes" pill, pick a route | Locate me sits above the pill or the selection card, both above the nav bar; at the largest font size Keep drops under View route instead of overflowing the card; in landscape the controls clear the side nav bar. |
| Explore controls (mobile) | Fitness → Routes → Explore on a phone, at 1.0x and at the largest font size; then with location refused for good in the OS | Look at the view chips; open Search and Filters; set a surface filter; tap Near me | The chips read My routes, Explore and Segments; Search opens a sheet that finds routes anywhere; a filter narrows the pins and the List count and badges the Filters button; refused location offers Open settings; nothing is cut at the largest size. |
| Club events layer on Explore (#1596, decisions § 2955) | Web `/explore` and mobile Explore routes | Open the map plain, then with `?show=events` on web (on the phone, Filters → layers → Club events); pan over a town with a public club that has a public event; tap its pin, then an event; open a club whose next event is weekly | Off by default: the plain map shows no event pins. Turned on, each club with an upcoming public event is one magenta pin at the club's point (never the meeting point), its card reads "N events · Next: …" and lists up to five, soonest first; each opens the event page. A weekly series shows its next occurrence; a series that has ended shows nothing. Web shows the time on the event's own clock, the phone on the reader's (a known difference). |
| Mobile tool maps' controls (#1558, decisions § 2954) | Mobile run heatmap, privacy-zone picker, route builder and a live spectator map | On each, tap + and −, try to rotate with two fingers; on the picker and the builder tap the round Locate above the pair, allowed and then with location refused in the OS; on the heatmap tap All my runs after zooming in; on the spectator map zoom, wait for a fix, then tap Re-centre | Each has the round zoom pair, the map stays north-up and + / − step one level. Locate draws the blue dot and moves there without zooming out from a closer view; refused, a note with Open settings shows under the map (picker) or over the mode row (builder) and no top banner. The heatmap has no Locate; All my runs frames every run again. On the spectator map a zoom keeps the follow at the new zoom and the next fix keeps it; a drag stops the follow until Re-centre, which goes back to the runner at the zoom the reader left. None of them has the search bar or the bottom sheet. |
| Route builder insets | Mobile route builder (Routes → Build), 3-button navigation, then rotated to landscape | Check the title, the search field, the mode row, the draw toggle, Locate me and the credit; search for a place and pick it; open the overflow → Route points | The bar reads Build a route, and the search field sits over the map's top edge with its results under it, scrolling above the keyboard. The draw toggle tops the control stack, which turns into one row in landscape, with no button under the search or the app bar. The mode row and the credit sit above the nav bar; in landscape they and the status pill stay clear of the side nav bar. The Route points sheet's last row is above the bar. |
| Quiet streets loop (#1646, decisions § 3255, § 3256) | Web `/routes/new` as a Pro user with `GRAPH_CYCLE_URL` set: Generate a route by distance → Quiet streets → name a busier street under it → Generate; press a crossing in the list and its lettered badge on the map, on each map style and with the keyboard; then move a point. With the assistant on, ask for "quiet streets", "quiet streets only", "quiet roads" and "avoid main roads". Phone: Routes → Build → overflow → Generate loop → quiet streets only, as Pro, as free, signed out, and in airplane mode; tap the map while it is working, and another time press Cancel generating, or Road, or pan the map; then name a busier street, tap a crossing in the list and its badge on the map, and try a distance the streets cannot loop | Web lists each busy-road crossing with its road and control, or says there is none; a line moves the map to its badge and a badge focuses its line (decisions § 3530); the assistant picks Quiet streets for the first two and Quiet roads for the last two, and says what the choice does; says which allowed streets were used, not found or not needed; when no quiet loop fits, names the rule and offers the shorter loop; moving a point removes the list. The phone draws the server's loop with the same list for Pro; free gets the on-device loop with a notice under the map that street-network loops are a Pro perk and a See Pro link that opens the Pro screen (decisions § 3341; only when the deploy has `PUBLIC_ROUTE_GEN_ENABLED` on); signed out gets the on-device loop with a banner that the preference could not be used; offline the earlier route stays and a banner says no loop could be generated; a pin tapped while it works stays, Cancel gives back the earlier route and its notice, Road stops it and says why, and a panned map stays put when the loop lands; a named street is reported as on web, a crossing's line moves the map to its badge, and a loop of the wrong length offers a longer one or a different start (decisions § 3414). Not yet run on a real map extract or a device. |
| Import a route file | Mobile + Web | Upload a GPX / KML / KMZ / GeoJSON | `gpx_parser` decodes it, route appears in the list, distance + waypoint count look right. |
| Import a GPX's points | Mobile + Web | Export a route with markers as GPX + markers, import the file | The markers come back with their kinds, cut-offs, services and notes. On the phone, offline, they are listed at once and can be edited after the route syncs. |
| Run a route in reverse | Mobile | Open a one-way route, turn on **Run it in reverse**, start | Start and finish swap on the map, arrows turn, the markers list reverses and drops elapsed cut-offs. The first spoken turn matches the reversed way. The saved run is linked to the route, whose page still opens in its own direction. |
| Follow a route | Mobile run pre-screen | Pick a saved route → Start | Live banner shows distance-to-go; off-route detection fires if you stray. |
| Star a route for the watch | Web `/routes/[id]` header or mobile route detail | Tap the star toggle | Watch route picker (Wear OS) shows the route at the top, ordered by `updated_at` desc, capped at 30. Un-starring removes it. See [decisions.md §44](../architecture/decisions.md#44-watch-route-picker-is-gated-by-an-owner-curated-is_starred-flag-not-recents-or-all-routes). |
| Public route share | Web | Toggle `is_public` on `/routes/[id]` → copy `/share/route/[id]` link → open in incognito | Page renders without auth; map shows a privacy-clipped trace if owner has zones. |
| Auto-link a recorded run | Any client that completes a recording near a saved route | Record a run that mostly overlaps a saved route | After the worker completes (see [§ Map matching](#map-matching-server-side-snap)), the run shows a "Suggested route" banner; accept links the run via `data.ts:linkRunToRoute`. |
| Route history | Web | Open a route's detail | "Past efforts" panel lists every prior run on this route with date + time. Sourced from `route_history.ts` (10 unit tests). |
| Drive this course (real drive) | Web `/routes/[id]` or `/races/[id]` + mobile route / race screen, `PUBLIC_COURSE_DRIVE_ENABLED` / `COURSE_DRIVE_ENABLED` set, a public course with aid-station, climb and cut-off markers ([course_drive.md](../features/course_drive.md)) | Web: open **Drive this course**, check the legs, the "can't follow" list against a stretch you know is a path, and print the notes. Phone, with a passenger driving: accept the notice once, tap **Start spoken notes**, open leg 1 in Google Maps, lock the phone and drive the course at 30–90 km/h with Maps' own voice on. Repeat once with Apple Maps and once with Waze. | Each note is heard once ahead (about 15 s) and once at it, over Maps' prompts without either being cut off (Android ducks both ways; iOS mixes and ducks); "Leg N done" at each leg end; a note stepped over in a GPS gap is said as "Just passed"; joining mid-course reads nothing behind you; the finish line or 10 minutes off course stops the notes and says so. Google's app accepts all nine stops of a leg (record the result: Google documents nine only for the URL). No run, PR, live session or challenge credit appears afterwards. |

---

## Map matching (server-side snap)

The Go worker at `apps/job_worker/` drains the `jobs` queue. Default matcher is the passthrough shim; set `OSRM_URL` to swap to OSRM. Full local recipe: [apps/job_worker/osrm/README.md § Smoke test](../../apps/job_worker/osrm/README.md#smoke-test) — `make smoke` is the one-line driver.

| Scenario | Steps | Pass criteria |
|---|---|---|
| End-to-end OSRM smoke | `cd apps/job_worker/osrm && make smoke` (with OSRM up + worker running with `OSRM_URL` set) | Inserts a Melbourne run; polls until `run_matched_tracks.status='matched'`; prints raw vs matched coords side-by-side. Coordinates differ — that's the snap. |
| Web display of matched track | Open `/runs/[id]` on web for a run whose match has finished | Corner pill says **Snapped to roads**; `RunMap.track` is the matched line, not the raw zig-zag. |
| Pending state | Open `/runs/[id]` immediately after creating a run | Pill says **Snap pending**; raw track renders. Refresh after the worker finishes (1–2 s) and the matched line takes over. |
| Failed / skipped | Insert a run with a track outside the OSRM region (e.g. London coords against the Victoria PBF) | `status='skipped'`; pill flips to absent; raw track keeps rendering. The run is preserved. |
| Re-match on engine bump | Bump `OSRMMatcher.AlgVersion` and force a re-match (`update run_matched_tracks set status='pending', algorithm_version=null where run_id='...'`) | Worker picks the row up via the trigger, produces a new matched blob, web reads the fresher line. |
| Owner Re-match button | Sign in as the run owner; open `/runs/[id]` for a `failed` or `skipped` match; click the **Re-match** chip in the corner pill | Toast "Re-snapping to roads…"; pill flips to **Snapping to roads…**; `jobs` table gains a new `map_match` row with this `run_id`; once the worker drains it the pill disappears (matched-state silence) and the matched line replaces the raw track. Calling twice in quick succession is a no-op (idempotent against `jobs_dedupe_map_match`). |
| Re-match permissions | Sign in as a different user, or load the page anonymously; open the same `/runs/[id]` if it's public | The Re-match chip is not rendered. Calling the RPC directly with a non-owner JWT returns 42501 ("not authorized"). |
| Mobile read path | Open run detail on mobile for a matched run | `_matchInfo` populated; `RunMap` shows the matched line; `_RouteSuggestBanner` surfaces if a candidate scored above the auto-link threshold. |

---

## Sync and offline

| Scenario | Steps | Pass criteria |
|---|---|---|
| Mobile offline → online | Stop Supabase, record + save 2 runs, restart Supabase, foreground the app | Both runs upload via `LocalRunStore` drain; counter on the home screen reaches zero; runs appear on web. |
| WorkManager periodic sync | Background the app for >15 min | `Workmanager.registerPeriodicTask` should drain the queue; check `adb shell dumpsys jobscheduler` for the scheduled job. iOS runs the same path through `BGTaskScheduler`. |
| Conflict (newer-wins) | Edit a run's title on mobile while offline; edit the same run on web | When mobile reconciles, `last_modified_at` decides the winner. Verify via `metadata.last_modified_at` on the row. |
| Bulk re-push | Mobile Settings → Resync all runs | All runs re-upload; existing rows should be a no-op, new local-only rows insert. |
| Watch ↔ phone | Record on Wear OS while phone is offline | Run queues on the watch; uploads when watch reconnects (independent of the phone). |
| Apple Watch ↔ phone | Record on Apple Watch with phone in airplane mode | `WatchIngestQueue` on iOS Flutter persists the payload to disk; replays after sign-in / connectivity returns. No runs lost across restarts. |

---

## Watch ↔ phone handoff

| Scenario | Surface | Steps | Pass |
|---|---|---|---|
| Wear OS session push | Wear OS + Android phone, paired | Sign in on phone → watch app reads `{access_token, refresh_token, user_id, base_url, anon_key, expires_at_ms}` from `/supabase_session` data layer | Watch pre-run shows the user's display name without the Sign-in chip. |
| Wear OS token refresh | Wear OS | Let the watch sit until the access token expires, then drain the queue | `RunViewModel.refreshIfExpired` exchanges the refresh token; `drainQueue` retries once on HTTP 401 by refreshing then re-pushing. Sync succeeds. |
| Apple Watch run ingest | Apple Watch + iOS Flutter | Record on the watch, stop, foreground iOS Flutter | Watch transfers a `WCSessionFile` (gzipped JSON track + metadata); `WatchIngestBridge.swift` posts to Dart via `run_app/watch_ingest`; `LocalRunStore.save` persists; run appears in the home list. |
| Pre-Flutter buffering | Apple Watch | Send a watch payload while the iOS Flutter app is force-stopped | `WatchIngestBridge` writes it to `Library/Application Support/watch_inbox`, hands it over when Dart signals `ready`, and deletes it once `WatchIngestQueue` has it on disk (decisions § 1801, § 3771). If iOS ends the app before then, the run still appears at the next open, once. |
| iOS WatchIngestQueue persistence | iOS Flutter | Receive a watch payload signed in but offline, force-quit the app, relaunch with connectivity | The run was on disk before the bridge let go of it; the relaunch's `SyncService` startup trigger drains it — no run lost (decisions § 1801). |

---

## Training plans and workout execution

See [training.md](../features/training.md) for the engine + week phasing logic, and [workout_execution.md](../features/workout_execution.md) for the live execution loop.

| Scenario | Steps | Pass criteria |
|---|---|---|
| Generate a plan | Web `/plans/new` → wizard | Plan creates with N weeks of phased volume; week grid editable; submit persists `training_plans` + `plan_weeks` + `plan_workouts`. |
| Edit a plan's meta | Web `/plans/[id]` → Edit-plan button | Owner-only `PlanMetaEditor` modal; non-owners get a 403 from RLS. |
| Adjust a plan | Web `/plans/[id]` as the owner → Adjust plan | One dialog lists Shift dates, Re-plan remaining weeks, Adaptive re-plan and Pause plan (Resume plan on a paused plan), each with a sentence on what it does and when to use it; none of them sits loose on the page. Shift and Pause open the confirm dialog and Cancel changes nothing; each re-plan either toasts "on track" or shows the preview under the adherence flags with focus on its heading, and Cancel returns focus to Adjust plan. |
| Shift into a queued plan | Web, two active plans back to back (A ends the day before B starts) → open A → Adjust plan → Shift dates by 7 | The confirm names B and its button reads "Also move B by 7 days". Apply moves A and B (and every workout in both) by 7 days and leaves the gap between them as it was; Cancel moves nothing. A shift of A that stops short of B asks the plain "Shift the whole plan?" with no mention of B. Shifting B back by 7 instead is refused with a toast naming A, and nothing moves. |
| Resume a paused plan over an active one | Web, pause plan P, then create a plan that overlaps P's dates → open P → Adjust plan → Resume plan → Apply | A toast says another active plan overlaps these dates and to pause, finish or end it earlier first; P stays paused and the other plan is untouched. Resuming P after the other plan ends (or after trimming it to end before P) works. |
| Adjust a plan (mobile) | Mobile Train → a plan you own → Adjust plan | One dialog lists Re-plan remaining weeks, Adaptive re-plan and Pause plan (Resume plan on a paused plan), each with a sentence on what it does and when to use it; no re-plan button sits loose on the screen. Each re-plan either banners "on track" or shows the preview in place, and its Apply changes is the only confirmation. Pause applies on the tap with a "Plan paused." banner and **no second dialog** — the plan then offers Resume. Resuming while another plan is active banners "You already have an active plan." Shift dates and the cycle adjust are web-only (decisions § 1653). |
| Queue a plan behind the current one | Web `/plans/new` (or mobile New plan) → a plan starting the day after your current plan ends | No overlap dialog; both plans are active; `/plans` badges the new one Upcoming; the dashboard / Home shows "Up next: …"; the day after the first plan ends the second becomes current. |
| Create over an active plan | Web or mobile: create, clone a club template, clone from the library, or start a starter plan whose dates overlap an active plan | The overlap dialog names the overlapping plan(s) and offers End early (only when they start before the new plan), Replace, Cancel; End early leaves the old plan ending the day before with its later workouts removed; a failed lookup creates nothing and says so. |
| Races inside a plan | Web WorkoutEditor (or mobile workout sheet) → set a workout's kind to Race, name it, priority B, goal time; or import a table with Race / Priority / Goal columns | "Races in this plan" lists every race with its priority; the countdown, race-week panel and plan header follow the next race; changing the kind away from Race clears the race fields. |
| Taper around a B race | Web `/plans/[id]` or mobile plan detail → Adjust plan → Taper around B/C races | Preview lists the eased days before and recovery days after each upcoming B/C race; Apply changes only those workouts; the A race and its taper are untouched. |
| Plan a season | Web `/plans/new` → Plan a season (or mobile New plan → Plan a season) → add three races: an A 10K about nine weeks out, a B 10K about sixteen weeks out, an A half about twenty weeks out → Confirm races and preview plans → Create 2 plans | The preview shows two plans (the second listing the B race), the recovery gap after the first A race, and nothing unplaced; Create opens the first plan; `/plans` shows both active, the second Upcoming and starting after the gap; the second plan's Races in this plan lists the B race on its date. With no A race, or two A races a few weeks apart, the preview refuses and names the races. With the assistant on, a failed Find my races leaves a blank race to fill in. |
| Import a plan on mobile | Mobile New plan → Import a plan → paste a table or JSON → Load → Create plan | Preview shows the date range, weeks, workouts and races; Create runs through the overlap prompt; a malformed table shows the parser's reason. |
| Publish a plan | Web `/plans/[id]` as the owner, scroll past the week-by-week plan | Share & publish section holds Publish as a club template (only with an admin club) and Public plan library; neither row appears between the header and the plan, and neither renders on a template. |
| Execute a workout | Mobile Today card → Start | Live workout band shows current step; Skip / Abandon callbacks work; finished run carries `plan_workout_id` + `workout_step_results` + `workout_adherence` per [metadata.md](../backend/metadata.md). |
| Workout review | Mobile run detail of a plan run | "Workout review" section renders one row per step; on / amber / off tones based on the 10 s tolerance; em-dash for null pace. |
| Auto-link to plan workout | Record a run on the same local day as a scheduled workout in the active plan, at 75% of its target or more (from web, phone or Wear OS) | The database matcher (trigger on `runs`, migration `20270901000001`) ties the run to the workout; the workout flips to completed. Save a second, closer run the same day: the workout moves to it. Relink by hand, then save a closer run: the hand link stays. A run started from the workout's own card links it at any distance. |
| Cross-day workout prompt | Log a run the day before a planned workout (nothing planned on the run's own day), at 75% of the workout's target or more; open the run's detail (web, then phone) | "Did you do <weekday>'s planned workout early?" with the workout's kind and target. "Link to plan" links it (the workout flips to done) and the prompt goes; "Not this one" shows the next candidate or hides, links nothing, and the question does not come back after a reload. |
| Clone from template | Web → `clone_plan_template` RPC via club-shared template | New plan owned by caller, dates shifted by `(new_start - template_start)`; `parent_template_id` points back at the source. See [decisions.md §35](../architecture/decisions.md). |
| Pace anchoring | Provide a `current_5k_seconds` on the wizard | Plan workouts use VDOT-derived paces; without 5k anchor, falls back to volume-only structure. |

---

## Coach (Claude / OpenAI-compatible)

The Coach endpoint at `/api/coach/+server.ts` is the only server-runtime web route — deployed as a standalone Node 24 Lambda Function URL fronted by CloudFront in production (see [decisions.md § 53](../architecture/decisions.md#53-web-app--domain-on-aws-s3--cloudfront--lambda--route-53-not-vercel-or-cloudflare-pages)). The rest of the site is `adapter-static`. Defaults to Claude (`ANTHROPIC_API_KEY`); set `COACH_PROVIDER=openai` + `OPENAI_BASE_URL` to point at a local Ollama or OpenAI-compatible proxy.

| Scenario | Steps | Pass |
|---|---|---|
| Send a message | Messages → the pinned AI Coach row (`/messages/coach`; `/coach` redirects there) → type a question | Streams a response; grounded-in context strip lists which runs/plans were sent. |
| A question that fails | Go offline, ask, then go back online and press Send again | The question is back in the composer after the failure, and shows once in the conversation after the second Send. |
| An answer that is cut | Turn the connection off while a reply is streaming | The question and what was written stay, with "The Coach's reply was cut off" and a button to try again; trying again adds no second question. |
| Plan switcher | `?plan=<id>` query param | Coach context is scoped to the picked plan only. |
| Runs window | Adjust the 10/20/50/100 selector | More history loaded into context; visible in the strip. |
| Coach row in Messages | Open Messages; tap the pin on the AI Coach row; reload; then Settings → Units & display (`/settings/display`) → AI Coach in Messages → Hidden | Pinned at the top with an AI tag by default; unpinned it sorts by its newest message and stays so after reload; hidden takes it out of the inbox. Without AI consent the row describes the Coach and quotes nothing. Mobile: Social → Messages (top bar), same row; the setting is You → Units & display → Messages → AI Coach in Messages. |
| Rate limit | Send >N requests as a free user (config in `check_rate_limit_tiered`) | 429 with Retry-After; pro users see a higher ceiling. |
| Pro-only paths | `/api/coach` calls `is_pro()` to gate paywalled features per [paywall.md](../features/paywall.md) | Free users hit the hard ceiling; pro users get the higher one. |

---

## Clubs, events, and the social layer

See [clubs.md](../features/clubs.md) for the deferred items.

| Scenario | Steps | Pass |
|---|---|---|
| Create a club | Web `/clubs/new` | Club created with visibility + join policy; creator becomes admin. |
| Delete a club | Web `/clubs/[slug]` as the owner | The hero shows New event and the Club actions menu (Edit club, the logo, Share club) but no delete; Delete club sits in the Danger zone after the tab content, asks in a confirm dialog, and Cancel keeps the club. An admin who is not the owner sees no Danger zone. |
| Delete a challenge | Web `/challenges/[id]` as the creator (or a club admin of a club challenge); mobile challenge detail as the creator | Web: the Join / Edit challenge row has no delete (Leave is in the More actions menu); Delete challenge sits in the Danger zone after the leaderboard and confirms. Mobile: no delete icon in the AppBar; the overflow menu's red Delete challenge item confirms. |
| Invite link | Club → Invite | Generate token; `/clubs/join/[token]` redeems via `join_club_by_token` RPC. Atomic — partial failures roll back. |
| Club feed | `/clubs/[slug]/feed` | Threaded posts; admins can pin / delete; per-event update threads. |
| Create event | `/clubs/[slug]/events/new` | One-off OR weekly/biweekly/monthly recurrence (see `recurrence_test.dart` — 8 tests pin the expansion). RSVP per-instance. |
| Event detail | `/clubs/[slug]/events/[id]` | RSVP toggles `event_attendees` row; updates list under the event; recurring events render the next instance with its own state. |
| Approve event result | Admin on `/clubs/[slug]/events/[id]` | `approve_event_result` RPC flips the row visibility (decisions.md mentions the role separation). |
| Finisher certificate | Web `/clubs/[slug]/events/[id]`; mobile event detail | On each finished + organiser-approved leaderboard row, a certificate action appears. Web downloads a PNG; mobile (`event_detail_screen.dart`) opens a card preview → "Save or share" hands the rendered PNG to the OS share sheet. Absent on DNF/DNS rows and on finished-but-unapproved rows. |
| Club-owned route | Admin on `/routes/[id]` → Transfer to club | `routes.club_id` set; non-members can't see the route in My routes but can see it under the club's Routes tab. |

---

## Notifications inbox

| Scenario | Steps | Pass |
|---|---|---|
| Bell badge | Web sidebar | Badge shows unread count; tapping opens the popover with recent items. |
| Full inbox | `/u/[me]?tab=notifications` | All / Unread tabs; per-row dismiss; bulk Mark-all-read. Only visible when `isSelf`. |
| Generation triggers | On another account: kudos, comment, follow `runner@test.com` | New rows appear under the bell; mark-as-read clears the unread badge. Triggers are SECURITY DEFINER (notify_run_kudos / notify_run_comment / notify_user_follow). See [decisions.md §38](../architecture/decisions.md#38-notifications-inbox-is-a-notifications-table-fed-by-security-definer-triggers). |
| Push subscription | `/settings/devices` → Enable push | Browser prompts for permission; subscription persists to `user_device_settings.prefs.push_subscription`. Triggering a notification fires a real push to that browser via `apps/web/static/sw.js`. |

---

## Segments

See [decisions.md §37](../architecture/decisions.md#37-segments-v1-are-slices-of-a-saved-route-not-arbitrary-geometry).

| Scenario | Steps | Pass |
|---|---|---|
| Segment leaderboard | Web `/routes/[id]` → Segments panel | `SegmentsPanel` renders the segment list with leaderboard. |
| Segment efforts on a run | Web `/runs/[id]` → run-segment-efforts strip | On a run linked to a route with segments: a row per segment the run covered, with its rank and time. The server times them (`segment-match`, [route_attempts.md](../features/route_attempts.md)); the page only reads. Opened before the server's pass, the list says "Checking segments…" and fills in by itself. A linked run with no track, or one the server could not judge on the route, says "This run hasn't been timed on this route's segments." With the network off on the phone, the list says it couldn't load, with **Retry**. |
| Manual segment creation | Owner on `/routes/[id]` | Define a segment by start/end on the route; new segment writes to `segments`, and the server times the runs already linked to that route on it. |

---

## Park courses, map first

See [park_courses.md § Map first](../features/park_courses.md#map-first-decisions--2612) and decisions § 2612. Run each row at the OS's largest text size as well as the default, on a phone (web at 390 px and at 320 px with 200 % zoom).

| Scenario | Steps | Pass |
|---|---|---|
| Parks on a map | Web `/parks`, or Races & courses (web or mobile) → **Map** in the Run any time heading, in both the All and the Courses view | A map with one marker per park ([decisions § 2663](../architecture/decisions.md), design B): a white pill chip with the park's name on one line, cut with "…" when long (never wrapping), and a green "{n} courses" tag ("1 course" for one), over a short stem and a green dot on the park's exact spot. Where parks crowd together, a round count bubble (the count in a blue disc; a screen reader, or a hover on web, names the place they share: "12 parks in California") stands for them, sitting on the park nearest their middle, never on empty ground and never on a far corner of its place; on a phone framed on the West Coast, California, Arizona, Colorado and Wyoming each keep their own bubble (issue #1556); tapping it zooms to exactly those parks, closer every time, until they part, and two parks on one spot list in the sheet instead. Zoomed all the way out at the largest text size, no marker sits where there are no parks. No intro paragraph; the (i) How park courses work opens it. A sheet over the bottom of the map says "N parks in view" and the place, lists the states with their counts (tap one: the map fits that state) or, inside one state, the parks (tap one: it opens), and changes as you pan and zoom. Tapping a park's chip opens the park. |
| A park near the edge | Pan until a park's dot is about 20 px/dp from the left, then the right edge of the map | Its chip slides in to stay whole about 8 px/dp inside the edge while its stem and dot stay on the spot; the stem still meets the chip's flat underside, not its rounded end. |
| A park near the right edge at 2x text | Set the browser to 200 % text (or 32 px root font) on web, the OS text size to 2x on the phone; pan a park with a long name near the right edge | The chip is taller, its name still one line with "…", and it stays inside the map with its stem meeting the underside near flat (not up the rounded end); no chip overlaps another, crowds merging where they would. |
| An off-screen park stays off screen | Pan until a park's dot is just past the left or right edge of the map, then further | Its chip slides in only part way, so it stays partly or wholly off screen rather than sitting at the edge with nothing under it; a park well off the map draws no chip. |
| Markers in dark mode | Switch the OS (or browser) to dark mode and open the parks map | The chips and the list sheet turn to the dark surface with light text, still readable. |
| Near me asks only on the tap (mobile, decisions § 3481) | Fresh install, location never answered: open Home, Social → Events and its Filters, Races & courses and its Filters, Collections, Explore, a park, the route builder; then tap Near me on Events and on Races, and Use my location on Home and Collections. Repeat with location refused, and with the device's location switched off | No screen or sheet raises the system prompt by opening. Each tap raises it once while it is unanswered. Refused: the list stays, the note says location is off for this app with Open settings. Switched off or no position: the note says so with Retry. |
| Near a place, on Events and Races & courses (decisions § 3493) | Social → Events, then Races & courses, on the phone and on web: open Filters, type a town and wait; type another and, on the phone, press the keyboard's search key; tap Near me (web: Use my location) and type a town before it answers; on web, block location for the site and try again there, on Home's Near you and on Collections | Both screens behave alike: the list narrows a moment after typing stops, or at once on the search key, and the chip names the last thing asked for. An active Near me reads "Near me", a place "Near {place}". Web says location is blocked for this site and how to allow it, not only that it failed. |
| Search and Near me | Type part of a park or course name; then tap Near me | The pins and the count narrow to the matches. Near me asks for location the usual way (once) and centres the map near you; refusing it says so and leaves the map. |
| A done park on the parks map, its sheet and the full list | Signed in as a runner with a collection tick (a timed effort on a course in a listed park), open the parks map, its sheet, then Full list; then once signed out | The ticked park's row ends with a check read as "Done" by TalkBack / VoiceOver, its pin's chip carries a check and is read "{park}, {n} courses, Done", and in the full list its card carries a check after the name and is read "{park}, Done, ..."; other parks carry none. Signed out, nothing is marked and nothing says a read failed (decisions § 2939, § 2945). |
| A done park on Races & courses (mobile) | Signed in as a runner with a collection tick, Races & courses, Courses or All view; then once signed out and once in airplane mode after the courses load | The ticked park's card under *Run any time* carries a check after its name, read "{park}, Done, ..."; the collections strip shows "{title} · n of m". Signed out: no check, the strip shows each collection's size as before. With the ticks read failing: no check, the strip shows titles alone, and no failure is shown (decisions § 2945). |
| The Courses view a page at a time | Races & courses (web or mobile), All view: tap **See all** in the Run any time heading; scroll to the foot and tap **Load 20 more** until it goes; open a park and come back; then search for a park near the end of the list, and clear the search | All lists eight parks. See all opens the Courses view on its first 20 parks, nearest first with a place or fix and closed parks last; each Load more adds up to 20 and names how many, and is gone once every park shows. Back from a park keeps every park revealed and the place in the list. The search finds the park however far down it sits; clearing it starts again at 20 (issue #1628, decisions § 2985). |
| Parks near a town or postcode (web) | Web `/collections`, signed in: in Parks near you type a town, pick a "Parks near ..." row; Clear; type a place on another continent; block the geocoder in DevTools and type again; pick a town, then press Use my location and refuse it | The picked town's parks list nearest first under "From {town}" with Clear; Clear empties it. A place with no park within 200 km is never offered. A blocked lookup says place search isn't available, with Retry. A refused locate shows why and keeps the town and its parks (decisions § 3514). Nothing survives a reload (decisions § 2940). |
| The list one tap away | Tap Full list (on web in the sheet, or drag the sheet's grip up; on the phone the list icon in the top bar), then go back (browser back on web, back on the phone) | The parks grouped by region, as cards with their course lines, count and distance range. Back returns to the map where it was. On web the URL gains `?view=list`; the list's Map button returns too. On a desktop width the sheet and the list sit beside the map. On the phone, dragging the sheet up shows every row of it. |
| A park, map first | Open a park | Its name once at the top, a map with each course in its own colour, then "N courses" and cards whose strip matches the course's line, each with the whole name (wrapping, never cut), distance · climb · surface, the fastest time this year and runners this month when there are any. On web the map is about two fifths of the screen and the cards follow under it; on the phone the map fills the page and the cards are in a sheet over its foot, peeking "N courses" and the hint. |
| Move the park map (phone) | On a park page drag the map, pinch it, tap + and −, then Whole course; tap Where I am, once with location refused in the OS; drag the map and wait for a slow network to bring the courses in | The map follows the finger and the pinch, never rotates; + and − step one level; Whole course brings every course back above the sheet. Where I am draws the blue dot with its ring and moves there without zooming out; refused, a note with Open settings appears at the top of the sheet and nothing floats over the map. Once you have moved the map, courses arriving later never move it. |
| Pick a course | Tap a card, or a course's line on the map (on the phone, its start marker too) | That line is drawn over the others faded (on the phone a narrow line over a dark edge), the map frames it alone (on the phone above the sheet, which rises to half the map), its start says "Start here", and a card gives the name, the stats, this season's fastest time, Run this course (phone), Directions to the start and Course details; on the phone the sheet holds that card alone. Directions opens the maps app at the course's start, or, for a course with a stored walk to its start (Cold Harbor 5K), reads "Get directions to the car park" (or "to the trail") and opens directions there, the same place the course page's button goes (decisions § 2937); Course details, or a second tap on the card, opens the course page; Close, or the phone's back, returns to every course, framed again. Run this course opens the recorder with the course loaded and does not start. |
| Where I am on a course map (web, #1584) | Open a course page on web, zoom in on the start with its Start tag, then tap + and − (the map zooms; there is no compass on this map and it stays north-up), then click **Show my location** (the round button under + and −, which shows busy until the browser answers) and allow it; click Whole course (the round button at the top of the same stack, there once the map has left the whole course); then block location for the site in the browser and click it again. On the park page click the round button under + and −, allowed and then blocked; on a phone-width window do the blocked click with a course picked | A blue dot with a white ring marks where you are, over a pale blue circle the size of the browser's accuracy that grows and shrinks with the zoom (none if the browser gives no accuracy), and the map moves there without zooming out (from a whole-course view it goes in to a nearby zoom); Whole course brings the course back and the dot stays. Blocked, a line under the map says location is blocked and how to allow it; nothing floats over the map and no dot is added. The park page does the same, with the blocked line above the map: with a course picked on a phone it is in view above the card, and it goes when you close or change the pick. |
| A course as a line to follow (phone) | Open a course page with checkpoints (Pocahontas' Beaver Lake Trail), then tap **Look around** on its map, pinch in on two checkpoints, and back out again | On the page the course is one narrow line with a dark edge, not a filled shape: where it doubles back both passes show. White arrows along it show the direction, "1 km" / "1 mi" pills (your unit) sit every unit without touching, and the checkpoints are small white dots, never numbers over the line. Look around (or a tap on the map) opens the course full screen with +, −, Where I am and Whole course over the map and Run this course / Directions under it. Zoomed in until two checkpoints are a thumb's width apart their numbers appear; they stay as you back out a little and turn back into dots half a zoom level later, without flickering. After a drag nothing moves the map until you tap Whole course. Back returns to the page as it was. |
| The walk to a course's start (#1584, decisions § 2928, § 2931, § 2932) | Open Cold Harbor 5K on the web course page, on its `/share/course/...` page signed out, and on the phone's course page; on the phone also tap **Look around** | Each shows a dashed line from where you arrive to the start under the solid course line, "Walk to the start" in the map key, one sentence under Getting there with the distance to walk, and a button reading "Get directions to the car park" (or "to the trail" where no car park is known) that opens directions there, not to the start line. The phone's full-screen map shows the same dashed line and its Directions button reads and goes the same. Back on the park page (web and phone), pick the same course: the card's directions button reads the same and opens the same place, not the start line. A course that starts at its trailhead, and a closed course, show none of it. |
| The course card and the map on a small phone (web, decisions § 2934) | On a 320 x 568 screen, at default text and again at 200%, open a park, pick a course from a card, from its line on the map, and from a `?course=` link | The page scrolls so the whole map sits above the floating card; the card never covers it, and its Directions, Course details and Close are reached by scrolling inside the card. |
| A saved copy with no signal (phone, #1584, decisions § 2951) | On the phone open a park, one of its courses and that course's Run this course with signal; turn on airplane mode, force-quit and reopen the app; open the same park and course again, then a park never opened; turn airplane mode off and tap Refresh | The park and course pages open from the saved copy under "Saved copy from {date}. No connection, so it may be out of date." with Refresh, and Run this course loads the course without signal. A park never opened says it could not load, never a saved copy. Refresh with signal back replaces the copy and the note goes. |
| A saved copy refreshes itself (phone, decisions § 2951) | With airplane mode on, open a saved park and pick one of its courses, and open a saved course page; turn airplane mode off and wait; repeat with airplane mode on, switch to another app, turn airplane mode off and come back; finally come back with airplane mode still on | When signal returns, both pages read again by themselves: the saved-copy note goes and the fresh courses show, with no Refresh tap. The course you picked stays picked if the fresh courses still have it (a course gone from the park is let go and the list shows). Coming back to the app does the same. Coming back with no signal says nothing and keeps the saved copy; only a Refresh tap says "Still no connection". |
| Save and forget a place on Collections (#1586 S7, decisions § 2953) | Locally only (seed opens `saved_place`; it is off in production, where none of this shows): web `/collections`, signed in, look up a town or press Use my location, then Save this place; reload; Forget saved place. On the phone, Collections, the same with its locate | Save shows "Place saved." and the list starts "From your saved place", kept after a reload, with the note that it is kept to about 1 km and only you see it. The saved row holds two decimals and nothing else (no name). Forget removes it and any `park_local` badge. With the flag off (`update private.feature_flags set enabled = false where name = 'saved_place'`) no save control shows on either platform. |
| About this park | Scroll to the end of a park and open About this park | The park's description, its Website link, and both notices (not affiliated with the park; a group run may need a permit). |
| A seasonal course (web + phone) | Seed a course with `status = 'seasonal'`, `season_reopens_on = '2027-05-15'`, a `status_note` and a one-off closure in `seasonal_closures` reopening that day (so the hourly `sync-park-course-seasons` keeps it seasonal); open its course page on web and on the phone with the device or browser set to a zone west of UTC (e.g. America/Los_Angeles), then east of it | Under the stats one line reads "Seasonal closure. Reopens May 15, 2027." (in the app's language), and the note is its own line below it, never run into the sentence; the date is May 15 in both zones, never May 14 ([decisions § 2660](../architecture/decisions.md)). An open course shows neither line. |
| Group run on a park course (web, #1627) | As a club organiser open `/clubs/[slug]/events/new`, keep the run type, type two or more letters in "Runs a park course", choose a course, leave Distance empty and save. Open the event page, the club page, the dashboard, the course page and the park page. Then edit the event and switch its type to Class. Repeat the event page check on a posted group run that names a course. | After the pick the course, its park, its length and the permit line show. The event page says "Runs <course>" with a link, the course distance, and "Course times from this run" listing going attendees' times for the occurrence on screen (a weekly run keeps this morning's times for a day). The club page rows and the dashboard card say "Runs <course>". The course and park pages list the run. A closed course shows its closed line. A Class or Social event has no picker, and switching to one drops the pick. |
| Map sheet over a system bar (web, #1631) | On a phone with a gesture or button bar, open Explore and a live tracker page and scroll the sheet to its end. | The sheet's last line and the park page's picked-course card clear the system bar; the control stack keeps its gap above the sheet. |

---

## Park course timing

See [park_courses.md](../features/park_courses.md) (the box rule, "Why no time", live timing) and decisions § 2589 and §§ 2595 to 2599. Do these on a staged course loaded locally (`bin/seed-demo.sh`) or a live one; nobody has walked these on a device yet.

| Scenario | Steps | Pass |
|---|---|---|
| Live start and finish (phone) | On a park course page tap "Run this course" (it opens the recorder with the course loaded and does not start), walk to the start, tap Start, leave the green start box going forward, run the course, enter the red finish box | The green and red boxes are on the map before Start and while recording. On Start, "Timing starts when you leave the start box." is spoken once when voice cues are on; no big card shows. The top chip reads "<distance> to the start" and shrinks as you walk in, then "In the start box", with "Timing starts when you leave the start box." as a smaller second line under both until timing starts; it wraps, not cut off, at the largest text size. No "Off route" banner or cue while walking to the start, however far the route line is, until you first reach the route line; straying off it after that shows the banner even before the start box. The chip then counts the course itself down, without the second line ("<distance> to go", starting near the course length, not including the walk-in), and disappears at the finish. "Timing started" (the big green card) with a short buzz on leaving the start box; "Finished! <time>" with a stronger buzz on entering the finish box; the time matches the board after upload. Voice cues follow the voice setting. With miles set, an "Off route" banner on an ordinary route reads yards or miles, not metres. |
| Finding the start before Start (phone) | Tap "Run this course", then stand away from the start (the car park) on the Run tab without pressing Start; then walk into the green box | Under the GPS chip the map says "353 yd to the start", frames your dot and the green start box together and joins them with a dashed line; in the box it says "In the start box" and the map goes back to your dot. Further than 5 km away the chip still gives the distance and the map stays on you. On a course with a stored walk (Cold Harbor 5K) the dashed line is the walk along the trail from where you arrive to the start, not a straight line from your dot, and the frame holds all of it; press Start at the car park and the walk is still on the recording map, the chip counts down to the start and no off-route or off-course warning shows on the way in (decisions § 2936; not yet walked on a device) |
| Nearby course, not chosen (phone, #1661) | Start a run at a course's start box without tapping Run this course, leave the box going forward, run the course or leave its line, cross its finish | A plain run throughout: no chip, no "Timing started", no boxes or checkpoints on the map, no voice, no buzz, no off-course or missed-checkpoint warning, no "Finished!"; the same offline. The run records normally and the server times it after upload. |
| Chosen course names itself (phone, #1661) | Course page → Run this course, Start, leave the start box | "Timing started: <course>" (card and voice); the top chip reads "<course> · 6.17 mi to go", the name giving way to an ellipsis at large text while the figure stays whole. |
| Off the course (phone) | During a timed course, walk more than 35 m off the line | One "You're off the course. Head back to checkpoint N." with a banner and a buzz; it clears once back within 25 m and doesn't repeat on GPS jitter. |
| Off the course on a surveyed course (phone, #1588 Slice 4, decisions § 2952) | Locally, turn `park_course_line_survey` on in `private.feature_flags` and give a course a survey with a station spread (e.g. 15 m along a wooded stretch); follow that course and walk 40 to 45 m off the line there, then the same distance off on a stretch with no survey station | Where the survey measured a spread the warning waits until about 35 m plus that spread (at most 15 m more), so 42 m off says nothing; on a stretch with no station it warns at 35 m as before. In airplane mode, or with the flag off, the warning is at 35 m everywhere and the run records as normal. |
| Checkpoints on the live map (phone) | Run a timed course past each checkpoint | Each checkpoint is a grey number until passed, then ticked; a screen reader says "Checkpoint 3, passed". |
| Stop short (phone) | Start a timed course and stop before the finish | Stopping is never blocked; the summary says "This won't count as a course time. Your run is still saved." and the run saves. |
| Why no time (web + mobile) | Owner opens run detail of a run that left a course's start box but got no time (stopped short, skipped a checkpoint, too far off, wrong way) | One card per course with one plain sentence naming the rule missed and a bar "<progress> of <total>" in the runner's unit (metres or yards under 1 km / 1 mi); nobody else sees it. |
| Course time pending (web + phone) | Record a run on a park course on the phone and finish in the red box; open the run right after saving, on the phone and on the web, as its owner | Until the time lands the run says "Your course time is not ready yet. It shows here once this run has uploaded and been checked."; on the phone the line gives way to the course time without reopening the screen (it reads again every 30 s for up to ten minutes); on the web it gives way once the page has checked the run. Another runner opening the same run sees no line (decisions § 2922). |
| Add to board (web, #1661) | Upload or record a run that covers a whole park course without choosing it (no route followed, no group run), wait for it to be scored, and open the run on the web as its owner. Reload once without pressing anything. Then press **Add to board**. Open the same run signed in as another runner (make it public first). As an admin, open the time on `/admin/reports` before adding it. | Under the course chips: "You also ran <course> in <time>" with an **Add to board** button and "Only you can see this time. It doesn't count for your best time, done parks or achievements until you add it to the board." The course has no chip, and the run's Segments list shows the course with "Not on the board", never a blank or unknown place. Reloading changes nothing. After the press the line goes and the course is a chip with its time and its month and year places; a time a check held shows as a chip with no place and the off-the-board card explains it. On a closed course the press leaves "This course is closed right now…" under the time. The other runner sees no line, no chip and no Segments row for the course. The admin panel says "Not added to a board by the runner" and offers no reason field and no exclude, hold or restore. |
| Timing never started (web + phone) | With a course loaded (Run this course), press Start away from the start box, run and stop without ever leaving the box going forward; open the run as its owner | "No course time for this run. The clock never started because you did not set off from inside the start box." The run is saved as usual and no attempt card shows. |
| Course time check failed (web) | Open the owner's run detail for a run with a pending course time while the catalogue request fails (block `global_segments_in_bbox` in DevTools) | "We could not check your course time. Try again." with Retry; Retry puts the pending line back and checks again. With the attempts request blocked instead, no line shows at all. For a run the server has already scored (`run_park_courses_scored` answers true) neither line shows, with the catalogue request blocked or not, and no Retry is needed; if the server scores it while the page is open the line goes within 30 s (decisions § 2933). |
| Where recording happens (web) | Open a park course page on the web, signed in | Directly under the "Start recording in the green box…" sentence: "To start recording, use the Threkir app on your phone or watch. Get the app:" with a Google Play and an App Store link that each open the store listing in a new tab (decisions § 2923). |
| Wrist (Wear OS) | Navigate one or more courses on the phone, then open the watch's route picker | Courses appear as "Course · 5.0 km"; running one gives "Timing started" / "Finished!" with a buzz, and the summary shows the best lap's time. |
| Wrist (Apple Watch) | Navigate a course on the phone with the watch paired | The course arms on the watch; leaving the start box and entering the finish box give the cues and haptics; the time matches the board. |

---

## Photos on runs

See [decisions.md §36](../architecture/decisions.md#36-photos-on-runs-own-table--storage-bucket-visibility-tracks-the-parent-run).

| Scenario | Steps | Pass |
|---|---|---|
| Add photo | Web run detail (owner) | Upload via `RunPhotos` widget; appears in the gallery. |
| Public run photos | View `/share/run/[id]` for a public run with photos | Gallery renders for anonymous viewers; non-public runs return 404 to non-owners. |
| Delete photo | Owner only | Button visible only when owner; delete removes the row and Storage object. |

---

## Live race spectator + race mode

| Scenario | Steps | Pass |
|---|---|---|
| Spectator (web) | Open `/live/event/[id]/[instance]` while a race is running | The map and board update every 6 to 7.5 seconds (every 15 to 19 once nobody has sent for 90 seconds) with each runner's position from `race_pings`. A ping that arrives late never moves a runner back, and a runner whose pings are removed (a new privacy zone, a deleted account) leaves or changes within about 35 seconds. Each on-course row shows an "Updated N ago" readout; a runner whose last ping ages past the stale window flips to a DELAYED badge + amber row (mirrors `/live/[id]` freshness — a lost-signal runner is never shown fresh). DNF/DNS result rows render a localized status label, not the raw DB enum. |
| Race mode start | Race director on `/clubs/[slug]/events/[id]` → Start race | `race_sessions.status` transitions `armed → running`; pings start flowing from connected watches. |
| Race mode finish | Director or auto-finalize | `running → finished`; `event_results` rows are created for finishers; `recompute_event_ranks` orders them. |
| Cleanup | Wait or trigger | `cleanup-stale-live-run-pings` cron purges `race_pings` older than the configured window. |
| Single-runner spectator insets (mobile) | Open a shared live link on a phone with 3-button navigation at the largest font size, then rotate to landscape | The status badge sits on the map's top-left, not crowding the title; the stats panel ends above the nav bar (scroll it if it is taller than the space), and in landscape its right edge clears the side nav bar (issue #1374 IK-5, IK-10). |
| Set up a Self-timed race (organiser) | Web, as a club owner or admin: `/clubs/[slug]` → New event, Group run, a route and distance; under How the race starts pick **Self-timed window**, set Window opens at / Opens on and a window length; Create event. Reopen it → Edit event → Start and finish lines; check each course shows a start and a finish line (From the route), drag or retype one and Save line | The editor shows the self-timed hints (lines required, latest app, auto-approve off by default), and saving an existing self-timed race whose course lacks a line is refused (a new one is created, then says which course needs one). Each line saves on its own and reads "Placed by an organiser"; Reset to route puts it back. The event page's race panel reads **Self-timed window** with Arm early before the server creates the session, then Opens / Open until with Delay start and Cancel (before) or Extend window and End window now (while open). Arm early with a course missing a start line shows the preflight with "Must fix:" and no Arm anyway. "How this works" in the lines section, the start-mode picker and the race panel opens `start-and-finish-lines` / `choose-how-your-race-starts`; a runner's panel opens `run-a-self-timed-race`. |
| Self-timed attempt (runner) | Another account, phone app: open the event while the window is open → Join and attempt (choose a course first on a multi-course race); Run tab → **This run is my attempt** → Start | The Run tab banner reads Self-timed with the close time; the button becomes "Attempt ready: tap Start" and a second tap takes it back. A run started without it never joins the race. The submitted result shows PENDING on the event page until the organiser approves it (auto-approve off), and the live page lists the runner under the self-timed board. |

### Field test: timing by the lines (#1307)

Not yet run. Needs a real park, a course whose start and finish lines are placed on the web event editor, an organiser account and one runner account on the phone and on a Wear OS watch (run each row on both; on the watch the undo is the paused screen's resume button and the distance to the start line sits under the race clock). Record each row's result here with the date, devices and OS versions.

| Scenario | Steps | Pass |
|---|---|---|
| 90° crossing | Arm a Host GO race, GO, run straight through the start line and later the finish line at right angles | Voice "Start line crossed, timing" and a haptic about 50 m past the start; the finish line cues and pauses the run behind Not finished? Resume; the result shows `start_detection = gate`, `finish_detection = gate`, and the server's gun time matches the organiser's stopwatch within a second or two. |
| 30° crossing | Same, crossing both lines at about 30° | Same as above. |
| Parallel path | Run past the finish line on a path about 20 m beside it, then on | No finish; a Stop afterwards opens Resume race / Finish race. |
| Loop with warm-up | A course whose start and finish lines coincide; jog a warm-up lap through both before GO, then race | No early finish: the warm-up crossings are before GO, and the race finishes only after the course's distance. |
| Lap course | A route drawn as one lap whose start and finish lines coincide, the course distance set to 3 laps; Arm (Host GO), GO, run 3 laps | `race_session_courses.finish_lap_count` is 3; no finish on laps 1 and 2; the finish line at the end of lap 3 cues and files (decisions § 2472). Stop after lap 2 and choose Finish race: a DNF. Run it again weaving the lap 2 pass 20 m wide of the line's end: no line finish at lap 3, but stopping on the line finishes. Repeat with a routeless course whose two organiser lines coincide: the same, the floor measured from the runner's laps. |
| Self-timed laps | A Self-timed window on the same 3-lap course; turn on This run is my attempt and run 3 laps | The start cues once, about 50 m past the line on lap 1; the later laps' start-line crossings change nothing; the finish files at the end of lap 3 with the chip time from lap 1's crossing. |
| Self-timed out-and-back | A Self-timed window on an out-and-back whose finish line sits 5 to 20 m beyond the start line on the way home | Coming home across the start line does not cancel the start; the finish line files the finish, timed from the outward start crossing. |
| On the start line at GO | Stand on or just past the start line when GO fires | No start cue (nobody crossed); the result's `start_at` is GO and `start_detection = gate`. |
| Phone in a pocket | Run the whole race with the screen off and the phone in a pocket | Cues heard and felt; the finish files; the run saves after 60 s. |
| Undo after a false finish | Trigger a finish (for example cross the finish line before the end on a course whose distance is set well short of the route), tap Not finished? Resume | The result disappears from the event's results; recording continues; Stop then Finish race files a manual finish. |
| Offline | Open the race once with signal, then turn on airplane mode before the start | Distance to the start line shows, the start and finish are detected and cued, and the result is queued and lands when signal returns. |
| Undo, then restart | After Not finished? Resume, kill the app (phone) or let the activity be recreated while the service records (Wear), reopen, run on and cross the finish line again after 90% of the course from the start | The undone crossing is not filed again; the later crossing finishes, timed from the original start-line crossing; the saved run carries `metadata.race_undone_finish_at`. |
| Clock offset across a restart | Start a race recording with signal, kill the app, turn on airplane mode, reopen and finish | The gun time still matches the stopwatch within a second or two (the offset is remembered for 24 h). |
| Web re-time | Within 24 h of the race finishing, open one of these runs on the web as its owner | **Re-time from my track** shows the track's result beside the current one; on a run whose finish was undone it refuses the undone finish; replacing a DNF or a hand finish files `gate` / `gate` and the board updates. Note how far the re-timed gun time sits from the live one (fix delivery latency, § 2462). |

(Live race recording on the watch is roadmap-pending in some cells; see [parity.md "Live race mode"](../product/parity.md).)

### Timing-line calibration (#1304 § 6)

Not yet run. Measures the error of the timing lines on the production fix feed, so the provisional constants (`halfWidthM`, `maxGapS`, `maxHopM`, `rejectGapS`, `startCommitM`, the with-start coverage threshold) can be replaced by measured ones ([decisions § 2453](../architecture/decisions.md)). Record the date, devices and OS versions, and the per-cell median and p95 |error|, missed and false counts, in a new decisions entry.

**Kit.** A debug build of the phone app (`flutter run` or a debug APK; the screen does not exist in a release build), a Wear OS watch with a debug build of the Wear app (`./gradlew installDebug` from `apps/watch_wear/android`; the entry does not exist in a release build) and `adb` connected to it, a line marked on the ground with two cones, a camera filming the line with an NTP-synced clock in frame (a second phone showing time.is, say) and signal for the clock measurement.

**The matrix (about 120 crossings).** Ten crossings per cell:

| Approach | Pace | Carry |
|---|---|---|
| 90° to the line | walk, run | phone in hand, phone in pocket, Wear |
| 30° to the line | walk, run | phone in hand, phone in pocket, Wear |

Plus passes along parallel paths 20 m and 40 m beside the line (none should cross it), and standing still on the line for a few minutes (no crossing at all). The phone scores the phone cells and the watch scores the Wear cells, each on its own fix feed, into the same CSV format.

**Per cell.**
1. Phone: Settings > Line calibration. Stand at the centre of the line and tap Centre at my position (or type the centre), type the bearing of travel through it and the half-width (15 m today). Tap Measure server clock (10 round trips); the offset's uncertainty is half the round trip shown with each result.
2. Pick the cell (approach, pace, carry) and tap Start capture.
3. Run tab: Start a recording (no race needed) and make the cell's ten crossings, then Stop. Each recording is kept apart, so several in one capture are fine.
4. Line calibration: Stop capture. From the video, write down each crossing's instant on the NTP clock (the frame where the runner's chest crosses the line) as `HH:MM:SS.fff` in the phone's zone, or as an ISO instant with its zone when the clock shows UTC or the session crosses midnight. Paste them one per line and tap Score this capture.
5. Read the line it adds: matched of true, missed, false, near misses, median error and |error| p50 / p95. Nothing matched while detections sit about an hour away means a time-zone slip in the typed instants, not a detector failure.

**Per Wear cell.** The same steps on the watch, wrist-worn:
1. Pre-run screen, scrolled to the end: **Line calibration (debug)**. Type the line centre (or **Centre at my position**, the watch's last known fix), the bearing of travel and the half-width, and tap **Measure server clock** (10 round trips; it needs signal, or type the offset).
2. Cycle **Approach** and **Pace** to the cell (carry is always `wear_wrist`) and tap **Start capture**, then **Close**.
3. Pre-run Start, make the cell's crossings, Stop. Each recording is kept apart.
4. Back in Line calibration: **Stop capture**, type the video-timed instants into **True crossing instants**, separated by commas (`HH:MM:SS.fff` in the watch's zone, or an ISO instant with its zone), and tap **Score this capture**. The line it adds reads as the phone's.
5. **Save CSV** writes `files/line_calibration.csv` in the app's private storage (each save replaces it with every capture scored this session). Take it off the watch with `adb exec-out run-as com.threkir.app cat files/line_calibration.csv > wear_calibration.csv`; it never leaves by sync or share.

**Export.** Share CSV (or Copy CSV) sends one row per crossing (outcome, error in ms, lateral offset from the line's centre, gapped, why a miss was missed) and one summary row per capture. It holds no position and no instant: nothing in it says where the session was.

### Replay regression: old circle vs new lines (#1304 § 6, step 2)

Checks that the lines do not miss finishes the old 30 m circle caught, on the owner's own stored tracks. Run locally only; real tracks must never be committed (this repository is public).

1. Download your own tracks: web Settings > Account > Download full backup, then unzip it into a directory outside the repo (for example `~/race-replay/`). Its `tracks/<run id>.json.gz` are what the replay reads.
2. Optional, for the races you actually ran: in the Supabase SQL editor of the project you own, run the query below with your user id and save the result as `cases.json` beside `tracks/`. Without it every track is replayed over a course laid over the track itself (a start line 20 m in, a finish line 50 m before the end).

   ```sql
   select coalesce(json_agg(json_build_object(
     'run_id', r.run_id, 'start_mode', s.start_mode, 'started_at', s.started_at,
     'distance_m', coalesce(f.distance_m, c.distance_m),
     'finish_lat', coalesce(f.finish_lat, c.finish_lat),
     'finish_lng', coalesce(f.finish_lng, c.finish_lng),
     'finish_line_self_cross', coalesce(f.finish_line_self_cross, c.finish_line_self_cross),
     'finish_lap_count', f.finish_lap_count,
     'start_gate_lat', coalesce(f.start_gate_lat, c.start_gate_lat),
     'start_gate_lng', coalesce(f.start_gate_lng, c.start_gate_lng),
     'start_gate_bearing_deg', coalesce(f.start_gate_bearing_deg, c.start_gate_bearing_deg),
     'start_gate_half_width_m', coalesce(f.start_gate_half_width_m, c.start_gate_half_width_m),
     'finish_gate_lat', coalesce(f.finish_gate_lat, c.finish_gate_lat),
     'finish_gate_lng', coalesce(f.finish_gate_lng, c.finish_gate_lng),
     'finish_gate_bearing_deg', coalesce(f.finish_gate_bearing_deg, c.finish_gate_bearing_deg),
     'finish_gate_half_width_m', coalesce(f.finish_gate_half_width_m, c.finish_gate_half_width_m))), '[]')
   from event_results r
   join event_courses c on c.id = r.course_id
   left join race_sessions s on s.event_id = r.event_id and s.instance_start = r.instance_start
   left join race_session_courses f on f.event_id = r.event_id
     and f.instance_start = r.instance_start and f.course_id = r.course_id
   where r.user_id = '<your user id>' and r.run_id is not null;
   ```

3. From `apps/mobile_android`: `RACE_REPLAY_DIR=~/race-replay RACE_REPLAY_OUT=~/race-replay/report.csv flutter test test/race_finish_replay_test.dart`. Set `RACE_REPLAY_SYNTH=0` to replay only the `cases.json` races.

It prints how many tracks it replayed, how many both detectors finished and how many the lines lost, and fails naming each lost run. `report.csv` has one row per track (`case,course,v1_finished,v2_finished,v2_detection,delta_s,regression`), with run ids and no coordinates; keep it with the tracks, outside the repo.

---

## Imports — Strava, Garmin, Health Connect, HealthKit

| Source | Surface | Steps | Pass |
|---|---|---|---|
| Strava ZIP (web) | `/settings/integrations` → Strava bulk import | Upload the export ZIP | Activities import; `metadata.strava_id` set for dedupe; tracks land in Storage. |
| Strava OAuth (Edge Function) | OAuth flow then `strava-import` EF | `{action: 'connect', code, scope}` after redirect, then `{action: 'sync'}` for backfill | Activities import; tokens land in Vault via `set_integration_tokens`; `metadata.title` + `metadata.elevation_m` populated when present (recently-fixed bug — these used to be written as columns that don't exist). |
| Strava connection not read (mobile) | Settings → Integrations in airplane mode on an account with Strava connected, then turn the network on and tap the Strava row | "Couldn't load this setting. Tap to retry.", never Connect; after the tap the row shows the last sync. |
| Strava disconnect not confirmed | web `/settings/integrations`, phone Settings → Integrations | Disconnect with `strava-import` answering `{ ok: true, strava_deauth: 'failed' }` | A dialog says Threkir may still be listed at Strava, and Open Strava opens `strava.com/settings/apps`; with `ok` or `skipped` only the "disconnected" message shows (decisions § 3348). On the phone, start a run before the answer arrives: the dialog waits until the run's summary is closed (decisions § 3371). Close the tab or the app before the answer: the dialog opens on the next visit to the page, on either platform, and not again once closed (decisions § 3380). |
| Strava throttle wait | same screens, Sync | Answer the sync with `rate_limited: true` and `retry_after_s: 420`, then again without the second field | "about 7 minutes", then "a while" (decisions § 3349). |
| Strava webhook | `strava-webhook` EF | Pass the secret as `X-Webhook-Secret: <STRAVA_WEBHOOK_SECRET>` — the query-string form still works (Strava can only be configured with a URL) but logs the secret on every call, so manual pokes should use the header. (a) send a `GET ?hub.mode=subscribe&hub.verify_token=<STRAVA_VERIFY_TOKEN>&hub.challenge=ping`; (b) send a `POST` event with `{object_type:'activity',aspect_type:'create',owner_id,object_id,event_time}` (`event_time` is now, in seconds) | (a) responds 200 with `{"hub.challenge":"ping"}`; (b) returns 200, or 500 `queue_failed` when the event could not be queued (200 `{queued:true}` means the Go worker finishes it), and an authed Run row appears for `owner_id` with `metadata.strava_id == object_id`. Replay the same POST → 200 `{skipped:'duplicate_event'}` and no duplicate (dedupe via the `webhook_events` row). Activity types other than run/walk/hike are silently ignored. |
| Garmin ZIP (web) | `/settings/integrations` → Garmin bulk | Upload either a single `.fit` or the Account Data `.zip` | Activities import via `garmin-zip.ts`; `metadata.garmin_id` set; inner GPX/TCX go through `parseActivities`, one run per `<trk>` or `<Activity>`. A swim or a settings FIT is counted under the result, not as already present. A `.zip` inside the bundle adds every activity it holds, and a ride in it arrives as a ride. With the network cut after the runs are read, the card says how many runs are here without their map; choosing the same file again adds them. |
| Health Connect (Android) | Settings → Import from Health Connect | Pick a date range | Workouts come in via `health_connect_importer.dart`; `metadata.health_connect_type` preserves the original enum. |
| HealthKit (iOS) | Settings → Import from HealthKit | Same | Same shape via the `health` package's HealthKit backend. |

---

## Settings — preference pages

The single `/settings/preferences` page was split by topic (issue #905, [decisions § 1640](../architecture/decisions.md)); where each key now lives is in [settings.md § Where each key is edited on web](../backend/settings.md#where-each-key-is-edited-on-web).

| Scenario | Steps | Pass |
|---|---|---|
| Nav | Web: open `/settings/account` | The side nav shows four sections — Profile (Account, Body metrics, Safety), Preferences (Units & display, Recording & voice, Training, Privacy & sharing, Notifications), Apps & data, Account & legal. There is no "Preferences" tab linking to `/settings/preferences`. |
| Landing page | Open `/settings/preferences` with no hash | A list of the six groups, each with a one-line summary; clicking one opens that page. Nothing on it is editable. |
| Old section links | Open `/settings/preferences#heart-rate-zones`, then `#weekly-mileage-goal`, then `#body-metrics` | Each replaces the URL with `/settings/training#heart-rate-zones`, `/settings/training#weekly-distance-goal` and `/settings/body#body-metrics`, and scrolls to that section once it has loaded. Browser Back does not return to the landing page. |
| Email footer | Trigger any notification email to Mailpit (`:24324`) | "Manage preferences" and the `List-Unsubscribe` header both point at `/settings/notifications`. An older email's `/settings/preferences` link still lands on the landing page. |
| Save + load failure | On any preference page change a select; then block `get_my_profile` in devtools and open Body metrics from the nav | The header shows Saving… then Saved. With the read blocked, an alert with Retry replaces the form (no defaults are shown), and Retry restores it once unblocked. |
| Every control explained | Walk the six pages | Every select, field and toggle group has one plain line under it, and a screen reader announces it as the control's description. Hints spell out HR, bpm, kg, lbs, km/h, mph, cm and AI. |
| How much detail (web) | `/settings/display` → "How much detail" reads Automatic on an account that never touched it; note what the hint says it picks today. Set it to Just the basics, open `/dashboard`; then set it to Everything and reload the dashboard | The hint names one of Just the basics / The usual / Everything, derived from the onboarding goal and the run count — not a fixed word. At Just the basics the dashboard shows a collapsed "Training load" section where the VO₂ max / CTL / ATL / TSB card and the Fitness, Fatigue & Form chart were; opening it and reloading finds it still open, closing it and reloading finds it closed. At Everything there is no collapsed section and the page looks exactly as it did before. Choosing Automatic again removes `disclosure_level` from `user_settings.prefs` rather than storing a fourth value. |
| Weekly distance goal (web) | `/settings/display` → Kilometres, then `/settings/training` → type 42.2 in "Weekly distance goal (km)" and tab away; reload | Field reads 42.2; `user_settings.prefs.weekly_mileage_goal_m` is 42200. Switch to Miles: the field reads 26.2 (mi). Focus and blur without typing: the stored value does not change. 600 shows "Enter a goal between 0.1 and 500 km." and nothing is saved. |
| Weekly distance goal (mobile) | You → Training → Weekly distance goal, with Use miles on and a 50000 m goal stored | Tile reads "31.1 mi / week"; the dialog pre-fills 31.1 with an "mi" suffix; Save without editing leaves 50000. The coach context chip reads "31.1 mi/wk". |

---

## Privacy zones

See [decisions.md §33](../architecture/decisions.md#33-privacy-zones-live-in-user_settings-clipping-is-client-side-nearby-leak-is-a-known-v1-gap).

| Scenario | Steps | Pass |
|---|---|---|
| Configure zones | Web `/settings/privacy` → Privacy zones | `PrivacyZonePicker` (MapLibre) lets you draw circular zones; persists to `user_settings.prefs.privacy_zones`. |
| Configure zones (mobile) | You → Preferences → Privacy & sharing → Privacy zones on a phone with 3-button navigation; tap the map to add a zone, then rotate to landscape. Tap Save. Then Clear all, then Save, and reopen the page: the list is empty. On a slow network, tap Save, add a zone while the button spins, and press Back. | Back during the save shows "Still saving. You can leave when it finishes." and the page stays; one "Privacy zones saved." shows after the last write, and both zones are there on reopening. From the first tap on the map until the save lands, a line under Save says "You have unsaved changes." With the network off part-way (a save the server refuses, not one the phone queues), the line turns to "Save failed: …" in the error colour and stays, with no banner, until Save is tapped again (decisions § 3637). Save is the filled button at the top of the panel under the map, not in the app bar; it is there with no zone drawn, and in view without scrolling upright and in landscape, with a zone drawn and with the location note showing. Locate me sits on the map above the panel and never covers Clear all (issue #1374 IK-3); the "N zones · Clear all" row ends above the nav bar. At the largest font size the radius label and value share a line over a full-width slider, and Clear all drops under the count. In landscape the controls clear the side nav bar. |
| Configure zones offline (mobile) | Same page in airplane mode: add a zone, tap Save. Wait ten seconds, leave and reopen the page. Then turn the network on and bring the app to the front again | No "Privacy zones saved." banner. A line under Save says the zones are saved on this phone only and that the earlier zones still apply until it syncs; it is still there after ten seconds and on reopening the page. Once the settings have synced the line goes. decisions § 3637. |
| Zones that were not read (mobile) | Sign in on a fresh install whose account has zones, turn the network off before the settings load, and open Privacy zones. Then turn the network on and tap **Retry** | "Couldn't load this section." with **Retry**; no map to draw on and no Save, because saving would replace the account's zones. Retry shows the zones. A phone that has read the settings once still edits zones offline. |
| Settings never read, then a change (web) | In a fresh browser profile, sign in with a stored privacy zone and an overdue window, block `user_settings` requests, hide a card on `/dashboard/progress`, and open `/settings/privacy` and `/settings/safety`. Then unblock and press **Retry** | Privacy says the preferences couldn't be loaded and the overdue card "Couldn't load this section.", each with **Retry** and nothing to save. Retry shows the stored zone and window, and adding a zone keeps the stored one. |
| Account pages from a link, signed out (mobile) | As a guest, open a help guide that links to Safety and tap the link | Sign-in opens first, as from the Settings row; after signing in, Safety opens. Backing out leaves you on the guide. |
| Safety settings not read (mobile) | Sign in on a fresh install, turn the network off before the settings load, and open Safety. Then turn the network on and tap **Retry** | Under the overdue heading "Couldn't load this section." with **Retry**; no window picker and no switch, so nothing reads as off. Retry shows the account's own choices. A phone that has read the settings once still changes them offline. |
| Starred routes not read (mobile) | Fitness → Routes in airplane mode, tap the star in the search row; then turn the network on and tap **Retry** | "Couldn't load your routes…" with **Retry** above whatever starred routes the phone holds, never "no routes match". |
| Privacy zones as a guest (mobile) | Signed out, Settings → Privacy & sharing → Privacy zones, then sign in | The sign-in page opens first; after signing in, the zones page opens with the account's zones. |
| Pro page on a slow connection (mobile) | As an account with Pro bought on the web, throttle the network and open Settings → Pro & support | "Loading…" and no plans until the account answers, then "You're on Pro". With no answer, "Couldn't check whether you have Pro." with **Retry**, still no plans. |
| Zones edited while signed out (mobile) | Open Privacy zones, add a zone, end the session from another device so the phone signs out, tap Save | The line under Save says the save failed because you need to be signed in; the zone stays on the map. |
| @mention search fails (mobile) | A run you can comment on, in airplane mode: type `@an` in the comment box. Then turn the network on and tap **Retry** | Under the box one line says "Couldn't search for people." with **Retry**; nothing is posted and the text stays. Retry offline leaves the line; online it is replaced by the people to mention. Deleting the `@` word removes the line. |
| Close a picked course far down a long park list (mobile, TalkBack) | TalkBack on, a park with more courses than fit the sheet: scroll to the last course card, activate it, then activate **Close** on the picked card | Focus lands on the picked card's heading, and after Close on the card picked from, which is back in view, not at the top of the list. |
| Owner view | Open `/runs/[id]` of a clipped run as the owner | Full track visible — owner is exempt. |
| Public viewer | Same run via `/share/run/[id]` in incognito | Track is clipped: leading + trailing in-zone points removed via the `clip_track_for_user` RPC, contiguous middle returned. Zones never leave the database. |
| Cap | Run with >50 000 points (synthetic) | RPC truncates to bound the dense-grid probe attack. |

---

## Paywall and RevenueCat

See [paywall.md](../features/paywall.md) for the full tier matrix and feature gates.

| Scenario | Steps | Pass |
|---|---|---|
| Pro check | Sign in as a free user; sign in as a pro user | `is_pro()` returns false / true accordingly; pro-gated features (Coach high ceiling, advanced exports) reflect the difference. |
| Upgrade flow (web) | Free user → `/settings/upgrade` → Get Pro | RevenueCat web SDK opens checkout; on success, `revenuecat-webhook` updates `user_profiles.subscription_tier='pro'` + `subscription_at`. |
| Manage subscription | Pro user on `/settings/upgrade` → Manage | Opens your own subscription page (RevenueCat's portal, or the store's) in a new tab. Needs `REVENUECAT_SECRET_API_KEY` in `apps/backend/.env.local`; a Pro account with no purchase behind it gets a toast instead. |
| Webhook signing | Send a `revenuecat-webhook` POST without the HMAC header | EF returns 401. |
| Idempotency | Replay the same `event.id` | Second call is a no-op; tier doesn't double-grant. |
| `BYPASS_PAYWALL` | Local dev only — set the env flag | Treats every user as Pro; never enable in prod. |

---

## Backup, restore, account deletion, GDPR export

| Scenario | Steps | Pass |
|---|---|---|
| Web full backup ZIP | `/settings/account` → Your data → Download my data → Other formats → Download full backup | Downloads a `run-app-backup` v1 ZIP with `runs.json` + `routes.json` + `profile.json` + `manifest.json` + per-run gzipped tracks. |
| Web restore | `/settings/account` → Your data → Import runs → Restore a copy | Round-trips the same ZIP; idempotent on `external_id`. |
| Web single-file export | Download my data → Other formats → Export runs JSON | Downloads `threkir-runs-{date}.json` (no tracks, `user_id` stripped). Identical row shape to the ZIP's `runs.json`. |
| GDPR export (Edge Function, CSV — the rollback rail; the Go worker's is queued, below) | `POST /functions/v1/export-data` with `{format:'csv'}` and a user JWT | Returns `{url, path, expires_in:600, count, format:'csv'}`. The signed URL downloads a single CSV with one row per run (columns: `id, started_at, concluded_at, distance_m, duration_s, source, activity_type, is_dnf, title, avg_bpm, hr_coverage, steps, elevation_m, elevation_gain_m, fastest_5k_s, fastest_10k_s, fastest_half_marathon_s, fastest_marathon_s, route_id, event_id, race_listing_id, external_id, is_public, followers_only, metadata, created_at, updated_at`). No run cap (the archive streams into Storage in 6 MiB chunks, decisions § 703); an export that runs past the 120 s budget reports `complete: false`. Rate-limit 2/h free, 8/h pro. |
| GDPR export (Edge Function, GPX zip) | Same EF with `{format:'gpx'}` | Same response shape; the signed URL downloads a `.zip` containing one `.gpx` per run plus a `manifest.json`. GPX 1.1 with `<ele>`, `<time>`, and `<gpxtpx:hr>` extensions when the source data carries them. |
| GDPR export (rate limit) | Hit the EF 3× as a free user within an hour | Third call returns 429 with `Retry-After`. |
| Download my data (web, Everything) | `/settings/account` → Your data → Download my data, with `PUBLIC_EXPORT_HUB_URL` set. **Everything** is already selected; press **Download** | The card under the choices says "Getting N runs ready" and "You can close Threkir. We'll tell you when it's ready."; Download is disabled while it builds. Close the tab and reopen the screen: the card comes back with no local state. When the worker finishes, the card offers **Save to my computer** (a real link, not a popup: the completion arrives on a timer, outside a user gesture), **Share** where the browser can share, the size, "Kept until" seven days after it was built, and What's inside with four lines. **Files for other running apps** opens three steps for Strava, 15 files at a time. Save is the only filled button. The link's 10-minute clock starts at the read that produced it, and the page re-reads at half that. decisions § 717, § 3082, § 3083. |
| Download my data (web, a list of runs) | Same screen → **A list of my runs** → **Download** | A `threkir-runs-{date}.csv` saves at once, not a zip, with the local date, time, distance and pace columns at the end. |
| Download my data (web, a failure stays) | Same screen, offline (DevTools → Network → Offline). With no download on screen: **A list of my runs** → **Download**. With a ready download on screen: the same, then **Make a new one**. Under **Other formats**: **Export All Runs (JSON)** and the full backup | With no download, the card says "Export failed: …" with **Try again** as the filled button. Beside a ready download the card keeps Save and a line under it says "Export failed: …" with its own outlined **Try again**. Under Other formats the line appears beside the buttons with **Try again** and the main card does not change. No error toast in any case. Go back online and press **Try again**: the same request repeats and the line goes. A screen reader announces each failure. decisions § 3626, § 3638. |
| Download my data (web, refused or failed) | Ask for Everything past the hourly limit (free: 2 an hour), or with the worker stopped mid-build | A refused request leaves a card that says why in words with **Try again**, the only filled button, and it is still there after the toast has gone. A build that failed says "Your download could not be made. Nothing in your account changed." with **Try again**. A ready download is never replaced by a refusal: Make a new one past the limit keeps the Save link. |
| Download my data (web, a list of runs fails) | Same screen, offline (DevTools → Network → Offline) → **A list of my runs** → **Download**; then back online → **Try again** | The same card a refused Everything leaves: it says why in words with **Try again**, the only filled button, no toast, and it is still there after ten seconds. Try again while still offline brings the card back; back online it saves the CSV and the card goes. With a download already ready, the ready card stays and the failure is a line under it; Download is the retry. |
| Download my data (web, gone) | Open the screen eight days after a download was built | "Your last download has gone. Downloads are kept for 7 days." with **Make a new one**; Download is the filled button again. |
| Download my data (mobile, refused, failed or gone) | You → Account → **Download my data** → **Download** past the hourly limit; then with the worker stopped mid-build; then eight days after a download was built | A refused request leaves a notice on the screen that says why, with **Try again** as the filled button, and it is still there after ten seconds. A failed or stalled build says so with **Try again**. A download that has gone says exports are deleted after 7 days, with **Make a new one**. Make a new one past the limit, beside a ready download, keeps Save to my phone and leaves the reason as a line under it, still there after ten seconds and gone at the next request. |
| Download my data (mobile, a list of runs fails) | Same screen, signed in and in airplane mode → **A list of my runs** → **Download**; then back online → **Try again** | No banner: a notice on the screen says the runs could not be read and nothing was exported, with **Try again** as the filled button, still there after ten seconds. Try again while offline brings it back; back online the share sheet opens with the CSV and the notice goes. With a download already ready, Save to my phone stays and the failure is a line under it; Download is the retry. decisions § 3636. |
| GDPR export (Go worker, queued — mobile) | You → Account → **Download my data** → **Everything** → **Download**, with `LIVE_HUB_URL` set | Banner: "Building your export. You can close the app". **Force-quit the app**, reopen, return to Settings → Account: the card is there — building or ready — because nothing about the job was persisted on the device and the status endpoint answers for your latest export. Tapping **Download and share** mints a fresh signed URL at the tap and opens the share sheet. decisions §724. |
| GDPR export (mobile, which archive did I get?) | You → Account → **Download my data** → **Other formats** → **Full backup** | A notice appears under the tile naming this as the on-device archive and saying it does NOT carry your account records. The two tiles are two different archives and must never substitute for one another — a failed Account export must surface its own failure, not quietly hand over this one. If the archive was made and only the share sheet failed, the row says the backup was made and offers **Try again**, which shares the same file, or makes it again if the phone has cleared it. |
| GDPR export (mobile, unsynced runs) | Record a run offline, then open You → Account | A standing notice on **Download my data** says how many runs have not synced and that the server-built archive cannot include them. It must not silently build the local archive instead. |
| GDPR export (Go worker, refused) | Ask for an export 3× within an hour as a free user | The third attempt leaves a notice on the screen naming the retry window (a line under the download when one is ready); the export state is otherwise unchanged and no on-device archive is produced. |
| Recently deleted (mobile) | With the `recently_deleted` flag on for your local account, move a gym workout to the trash (`select move_to_trash('gym_workout', '<id>')` as the runner), then You → Account → **Recently deleted** → **Restore** | The row says its kind, when it was deleted and "28 days left". After Restore the workout is in the Gym tab and in History without a relaunch, however old it is. **Delete for good** asks first. Turn the flag off and reopen Account: the row is gone. decisions § 3214. |
| Session player with the voice off (mobile) | Settings → Recording & voice: **Audio cues** off, **Vibration cues** on. Start a session plan with a hold done on each side, a rest and one more movement, on a real phone | Nothing is spoken. Three pulses at each start, two at a rest or when a movement ends, one to switch sides, and at the end one long then two (iPhone: four). The four can be told apart without looking. With Vibration cues off too, nothing is felt and the screen still says Hold, Switch sides and Rest. |
| Deletes that go to Recently deleted (web) | With the `recently_deleted` flag on (it is on every local stack), delete a gym workout, a gym routine and a session plan from their own pages, and a food entry on `/nutrition` | Each dialog offers **Delete** (restorable for 28 days) and **Delete for good**. After Delete a toast says the item can be restored and links to Recently deleted; Restore there brings it back under the same address. The food entry shows the undo bar first and the toast once the bar has gone. Turn the flag off and reload: one permanent Delete, and no mention of 28 days. decisions § 3225. |
| Waiting for you (mobile) | With the `mcp_own_data_write` flag on for your local account and an app connected at “Add, edit and delete”, have it ask to change one of your own gym workouts, then open Today | A quiet card says one change is waiting. It opens the request: who asks, the workout and its date, and only what differs, before against after, in your units. **Approve** changes the workout in the Gym tab and on Today without a relaunch, and the request moves to “Already changed” with **Undo**. Approve a delete and the workout leaves the phone; Undo brings it back. With `mcp_settings` on too, have the app ask for miles and **Approve**: go back and every distance reads in miles without a relaunch, and **Undo** puts kilometres back the same way. In airplane mode Approve says it needs a connection and nothing happens later. Turn the flag off and reopen Account: the row is gone. |
| Waiting for you (web) | With the `mcp_own_data_write` flag on for your local account and a connected app that may edit, ask the app to rename a gym workout you logged and to change one set, then open Home → the card with the number of waiting changes | The page names the app, the workout and its date, and shows only the name and that set, before and after, in your weight unit. **Refuse** leaves the workout alone. Ask again and **Approve**: it moves under Already changed with "Changed by" the app, and **Undo** puts it back. Edit the workout yourself before approving a third request: the page says nothing was changed. With `mcp_settings` on too, have the app ask for miles and **Approve**: open the dashboard or a run with no reload and distances read in miles; **Undo** puts kilometres back the same way. Turn the flag off and reload Home and Account: neither leads there. decisions § 3222. |
| A changed setting in a second tab (web) | Signed in, open Home in one tab and Settings → Units & display in another. Pick Miles | The first tab's distances read miles within a second or two, with no reload. Pick Kilometres and they go back. With the first tab in the background for a minute, change the unit again and return to it: it reads the new unit as it comes back. Signed out in the first tab, nothing changes there |
| Deletes go to Recently deleted (mobile) | With the `recently_deleted` flag on for your local account, open a synced gym workout → ⋮ → **Delete** | The dialog offers **Cancel**, **Delete for good** and **Delete**. Delete says you can restore it for 28 days, and it is in Recently deleted. Repeat in airplane mode: it leaves the phone at once and reaches Recently deleted when the phone is back online. A gym routine does the same. Delete a food entry: the Undo bar also has **Delete for good**, which asks first. With the flag off, each delete looks and works as it did before. **Saved meals and recipes:** on Today, ⋮ → Log food, delete a synced saved meal with the bin beside it: the dialog offers both outcomes there too (the form asks the flag itself), and after Delete and closing the form a banner says the meal is deleted and can be restored for 28 days. Restore it from Recently deleted and open the form again, on Today and on the Nutrition tab: it is listed without pulling to refresh. In airplane mode, or with the flag off, the delete asks the one plain question and promises nothing. **Switched in between:** delete a workout in airplane mode with the flag on, turn the flag off, then go back online: the workout returns to the list with a message that it was not deleted. decisions § 3226. |
| Runs in Recently deleted (web) | With `recently_deleted` and `recently_deleted_runs` on (both are on every local stack), delete a run with a map from its own page, then two runs with **Select** on `/runs` | Each dialog offers **Delete** and **Delete for good**. The toast links to Recently deleted, where each run shows its day. **Restore** brings it back under the same address with its map, photos, kudos and comments. Import a file that holds a deleted run: the result says it was not added and links to Recently deleted. Turn only `recently_deleted_runs` off and reload: one permanent Delete. decisions § 3237. |
| Runs in Recently deleted (mobile) | With both flags on for your local account, open a synced run → ⋮ → **Delete run**, then long-press runs in the list and delete several | The dialog offers **Cancel**, **Delete for good** and **Delete**; with a run that was never uploaded among several, it says that one can't be restored. In airplane mode the delete waits and reaches Recently deleted once back online. **Restore** puts the run back in the list without a relaunch. Edit a run in airplane mode, delete it on web, go online and tap **Keep this run**: it comes back with its map. decisions § 3237. |
| Account deletion | Web `/settings/account` → Delete account | `delete-account` EF runs admin delete (User JWT + service role); cascading FKs clear `runs`, `routes`, `clubs` membership, etc. |

---

## Navigation, lists and Today (#1374)

Round 1 of issue #1374 ([decisions § 2490-2494](../architecture/decisions.md)). Mobile rows run on the phone shell unless they say otherwise.

| Scenario | Steps | Pass |
|---|---|---|
| Routes: Mine and Explore (mobile) | Fitness → Routes. Type in Mine's search and set a sort in Filters. Use the Explore, Segments and My routes chips in turn | With no routes, Build and Import are in the ⋮ and no view has a FAB. My routes stays a list: each card has the route's shape on the left, its whole name, "Official course" under it when official, and its stats; select mode, Starred and the sync badges work as before. Explore is a map under the chips. Segments is a list of every segment under the same chips: the search finds "elysees" without its accents, Filters sorts and narrows by region and surface, a row opens the segment, and Map in the ⋮ opens the Explore map showing segments. Back on My routes the search text and the sort chip are as you left them. There is no Segments tab in the strip. |
| Routes: Mine and Explore (web) | `/routes` → Explore → Segments → Routes at desktop width, then at phone width; then open `/routes?tab=heatmap` (it lands on Explore with Routes, Races and Heat on) | Desktop: Explore is `/routes?tab=explore` with a Heatmap link at its head and the list beside the map; Segments is `/segments` and the strip still marks Routes. Phone width: one view menu replaces the two rows (over Mine's list, and on Explore's map). `?tab=heatmap` lands on `/routes/heatmap`. |
| Social tabs | Mobile Social; web `/social`, then `/social?tab=discover` | Both read `Feed · Clubs · Events · Challenges · People`. Web rewrites `?tab=discover` to `?tab=events` in place, so Back does not return to it. Turn the network off and switch tabs on mobile: each tab shows its error state with Retry, never its empty state. |
| Messages in Social (mobile) | Have another account send you a message; open Social | The Social nav item carries a dot and Social's top bar shows Messages with the unread count; You has no Messages row. Open the thread, go back: the dot and the count clear together. |
| New message (mobile) | Social → Messages → New message | The sheet lists people you follow and people who follow you, each marked (You follow each other / Follows you / You follow them); its search narrows the list; picking one opens that thread. With nobody either way it says who you can message. |
| `/runs` search (web) | `/runs` → Date range All → type part of an old run's name without its accents | Only matching runs remain, including one far past the first page; the clear button appears only while there is text, and clearing returns focus to the field and the full list. |
| `/races` Filters sheet (web) | `/races` → Filters | The page itself shows no filter hints; the sheet has one beside every control, traps focus, and Escape returns focus to Filters. A filter set there counts on the button and shows as a removable chip. |
| Today and Progress (mobile) | Open Home with a few runs, a goal and an active plan | Titled Today: the hero, the next race or event, the last run with today's lift and meals, a goals strip, one progress summary card (this week, this month, streak) and the Coach row, with no Trends divider. The toolbar is the title and an overflow (Add a run, Import runs). The summary card or the goals strip opens Progress (its own app bar): week lead, goals, totals with the recap, streak and the trend groups; a group folded or hidden there stays so. |
| Today and Progress (web) | `/dashboard` with a few runs and a weekly goal; click the summary card, then the back link; click the goals strip | Titled Today with the Add or import menu beside the title: the hero, plan and event cards, the last run, a goals strip and a summary card (this week, this month, streak), no week lead, totals or trend groups. The summary card opens `/dashboard/progress`, titled Progress, with the week lead, totals, goals and the five trend groups; its back link returns to Today. The goals strip lands on the goals section. |
| New message (web) | `/messages` → New message | The dialog lists people you follow and people who follow you, each marked with the relationship; the search narrows it; picking one opens that conversation. A failed read shows Retry, not "nobody to message". |
| Settings search (web) | Any settings page → type "heart" in the nav's search → click a result; then type "nut" → click Show Nutrition; repeat with the OS's reduce-motion setting on; then type nonsense | Heart rate zones is offered under Training and opens it, and the nav comes back. Show Nutrition opens Units & display with the URL ending `#setting-prefs-showNutrition`, the row scrolled to the middle of the screen, focused (a screen reader reads it) and tinted for about two seconds; with reduce motion the page jumps rather than scrolls and the tint holds still, then clears. Pasting that URL into a new tab lands on the row the same way. Nonsense says no settings match. |
| Plan unsaved guard (web) | `/plans/new?type=training` → type a name → Back to plans; then Create plan with the network throttled to offline-slow and click Back to plans while it says Creating | The first asks Discard changes? (Cancel keeps the name). During the create, leaving is refused with "Still saving" and the page stays. `/plans/season` asks the same once a race is typed. |
| Upsells (web) | As a free account: a route's Describe this route; the Coach after the daily cap | Each says why Pro would help, followed by a See Pro link that opens Pro & support. |
| Coach row (mobile) | On Today, with the AI coach off on this deploy or signed out; then live and signed in | Off: it reads "Coach" with "Guided runs, athletes and coaches" and opens the Coach screen, whose strip leads to Guided runs and Athletes & coaches. Live: "Ask your coach". |
| You's settings search (mobile) | You → type "nut" in Search settings → tap Show Nutrition; then "week"; then turn on TalkBack / VoiceOver and repeat; then the OS's Remove animations / Reduce motion; then type nonsense | Show Nutrition opens Units & display scrolled to the Show Nutrition row, tinted and fading over about two seconds, a little below the top and clear of the group label and the nav bar, at the largest font size too. "Week starts on" lands on its row the same way. With a screen reader on, the row's name is spoken as the page lands. With reduced motion the page jumps rather than scrolls and the tint holds still, then clears. The links elsewhere land on their rows too: Progress → "Change how much detail" (How much detail), a hidden card's "Manage cards" (Progress cards), Training load's "Set heart rate" and the run's "Set max HR" (Max HR), the plan wizard's "Add your date of birth" (Date of birth). Nonsense says no settings match. Signed out, You shows a sign-in card where the identity card was. |
| Centre button Start (mobile, phone) | From Today tap the centre button ("Run", or your default activity); on the idle Run page tap it again, then tap it during the 3-2-1; then use Today's quick Start. With location permission not yet granted, tap Start and tap the centre button again while the permission prompt is up | Off the Run page the button never says Start, and a tap only opens the idle Run page. There the button reads "Start" and the page has no START circle; the tap starts the 3-2-1 and the button reads "Cancel"; Cancel returns to idle. While the permission / battery prompts stand before the countdown it reads "Starting" and a second tap does nothing. Today's Start starts the countdown in one tap. On a tablet (rail) the recorder keeps its own START circle. |
| Planned workout Start starts the run (mobile, #1374) | With an active plan and an open workout today: tap Start on Today's workout; cancel the countdown; then open the plan, tap the workout, tap Start workout; then open a route and tap Start run | Each Start lands on the Run page with the workout (or route) loaded and the 3-2-1 already counting; a tap on the centre button during it cancels and leaves the workout loaded. Offline, the workout still loads and the countdown follows within 15 s. A guided run's "Use this run" only arms the script. |

---

## Editors and forms (mobile, #1374)

Round 2 of issue #1374 (conventions § Mobile editors). Run each on a small phone (or a 320 dp emulator) with 3-button navigation and the largest OS text size, then repeat one in French or German.

| Scenario | Steps | Pass |
|---|---|---|
| One pinned Save | Open each form: Add gear, New club, New event, New challenge, a goal, Log gym workout, New routine, Log food → Enter manually, Plate photo, edit a plan workout, Add run, New plan, Season plan, Join with code, New group. Tap into a field so the keyboard comes up | The app bar has only a close X and the title. The form's one action (Save / Create / Add / Join) sits in a bar right above the keyboard, whole and tappable; with the keyboard down it sits above the Back/Home/Recents bar. There is no Cancel button and no second Save in the app bar or at the bottom of the list. The fields scroll under the bar. |
| Delete beside Save (TO-7) | Edit an existing goal at the largest text size | Delete sits at the left of the bar and Save at the right; when they no longer fit on one line, Save drops under Delete rather than being cut off at the right edge. |
| Unsaved changes (NS-6) | New plan: type a name and a goal time, then press Back; choose Cancel; press the close X; choose Discard. Then open New plan from a race (name filled in for you) and press Back | Back and the X both ask "Discard changes?"; Cancel keeps everything typed, Discard leaves. The form opened from a race closes without asking until you change something. |
| Season plan (NS-7) | Season plan: add a race and press Back (asks). Describe three races, tap Find my races, then Confirm races and preview plans, then tap Create 2 plans (or however many it proposes) and press Back straight away (try it on a slow connection) | The first Back asks before discarding. During Create, Back is refused with "Still saving. You can leave when it finishes." and the button reads Creating…; when it finishes the first plan opens, or the "created A, B failed" message shows in the bar with Create the remaining plans. |
| A message draft survives (NS-8) | Open a 1:1 conversation, type half a reply, go back to the inbox, open another conversation, then reopen the first | The first conversation's composer still holds the text; the other conversation's is empty. Send it: reopening shows an empty composer. A group conversation behaves the same. |
| Short form under the keyboard (IK-11) | Rotate to landscape, open Social → Clubs → Join with code, tap the code field | The intro and field scroll; Join stays visible above the keyboard and works. |

---

## Failed reads, failed writes and Back (#1374 round 2)

Round 2 of issue #1374, findings FS and NS. "Offline" means airplane mode after the app has loaded once. Conventions: [§ A write that failed keeps what the person typed](../architecture/conventions.md), [§ Mobile openers that read first](../architecture/conventions.md), [§ Mobile shell Back](../architecture/conventions.md).

| Scenario | Steps | Pass |
|---|---|---|
| Club Routes / Templates fail (both) | Offline, open a club → Routes, then Templates | Each tab says it couldn't load, with Retry; never "No routes shared…" / "No templates". Back online, Retry loads it. On mobile the empty state can be pulled to refresh. |
| Gear rotations fail (both) | Offline, open Gear → Rotations; online, delete a rotation with the network cut mid-delete | Load: "Couldn't load your rotations" with Retry, no "Couldn't save rotation", no empty list. Delete: "Couldn't delete rotation", the row stays. |
| Coaching fails (mobile) | Offline, open Coach → Athletes & coaches | A whole-page error with Retry, not "No athletes yet". With only the roster failing, its card says so with Retry while athletes and coaches show. |
| Adopt a public routine on a weak signal (mobile) | Gym → Routines → Library → a routine → Adopt, with the network dropping after the tap | Never "Couldn't adopt" once the copy is made; the button reads "Added to my routines" and cannot be tapped again; if the copy hasn't reached the phone yet the banner says it will show once synced. My routines holds one copy. |
| RSVP failure names its cause (mobile) | Offline, tap I'm in on an event; then sign out and try again | Offline: the banner says you're offline, with Retry. Signed out: it says to sign in, with no Retry. |
| Discovery map fails (both) | Offline, open Routes → Explore's map (web: `/explore`) | The pill (mobile) / list (web) says routes couldn't load, with Retry — not "No routes here". Tapping it reloads. |
| Caption edit fails (both) | On your own run, route or club photo, edit the caption, go offline, Save | The editor stays open with your text and Save becomes available again; the old caption is not shown in its place. |
| Star a club route (mobile) | Open a club-owned route you own → star it → back to Routes | The route keeps its club and its Official badge. |
| Delete a run on a dead network (mobile) | Run detail → ⋮ → Delete run → Delete, with the network hanging | The ⋮ becomes a spinner at once; within 15 s the run is kept and queued ("will retry when back online"). Make private cannot open a second confirm while its write runs. |
| Mark read fails (mobile) | You → Notifications, go offline, tap an unread notification, Back | The row is unread again. Mark all read cannot fire twice. |
| Local save on a weak signal (mobile) | Finish a guided gym session; delete a routine, a workout and a pair of gear, each with no signal | Each confirms within about 5 s; with no sync it says "Saved on this phone…" / "Deleted on this phone…" rather than "Saved". |
| Back in select mode (mobile) | Fitness → Runs → long-press a run → Back; again on Routes (Mine); then select a run, tap Home in the nav bar, press Back | Back closes the selection and stays on the tab; a second Back goes Home. With a selection left on Runs, Back on Home leaves the app. |
| Feed shows engagement from the run page (mobile) | Feed → open a friend's run → kudos and comment → Back | The card shows the new kudos and comment count; its heart is filled. |
| People follow state (mobile) | Social → People → open a profile → Follow → Back | The row reads Following. |
| Blocked people leave People (mobile and web) | Social → People → search a name → open the profile → Block → Back; then look at Suggested, and type @ and their name in a run comment | They are gone from the search results, from Suggested and from the @ picker, with no reload needed on the phone. |
| Double tap opens once (mobile) | On a slow network, double-tap a run in History, and Add gear on a run | One run detail; one gear picker. |
| Notification tap that can't resolve (mobile, device) | With a weak signal, tap a club or event push | "Opening…" shows if the lookup takes a moment; if it fails, "Couldn't open that notification" with Retry. A club that is gone lands on Clubs. |
| Age gate Back (mobile) | Sign in to an account with no consent stamp; press Back on the gate | A banner says to confirm both or sign out, with a Sign out action. |
| Plate photo across a kill (Android device) | Enable "Don't keep activities"; Nutrition → plate photo → camera → take a photo; reopen the plate logger | The photo is already there, ready to estimate. |

## Nutrition (mobile)

Turn on Settings → Show nutrition and give health-data consent first. Design: [multi_modal.md § Nutrition](../features/multi_modal.md#nutrition--surfaces-mirror-web-nutrition).

| Scenario | Steps | Pass |
|---|---|---|
| Page order | Open Fitness → Nutrition with nothing logged today | Day picker, summary, Breakfast, Lunch, Dinner, Snack, water, then Nutrients and trends. Every meal shows, each with an add button. |
| Pick a day | Slide the week sideways; tap the date, slide the month, tap a day; tap Today | Sliding moves the week or month, not the Fitness tab. Picking a day closes the month and shows that day's meals and water. Today shows only while another day is open, and returns to it. Days after today cannot be picked. |
| Day bars | Log food on two days, one over the calorie goal | Each day with food has a bar; the one over the goal is full. A day with no food has none. |
| Summary | Tap it, then tap it again; repeat with no body metrics saved | It opens to calories, protein, carbs and fat with bars and the Targets link, then closes. With no body metrics it says what to add and links there. |
| Add to a meal | Tap Lunch's add button, search, add a food, add another, tap Done | The form is titled with Lunch and has no meal picker. It stays open after each food and counts them. Both are under Lunch. |
| Recent and saved | Open the form again without typing | Foods eaten recently, then saved meals and recipes. One tap adds, and Undo takes it back. |
| Usual foods | Log the same food at breakfast on two days, then open a day with an empty breakfast | Breakfast offers that food; one tap adds it to the day on screen. The offer goes once the meal has food. |
| Correct a food | Tap a logged food; set the amount to 2, save; tap it again and change the meal; then delete it and tap Undo | Calories and macros double. The food moves to the other meal. Undo brings it back. |
| Save one meal | Log breakfast and lunch; open Breakfast's menu → Save as a meal | Only the breakfast foods are saved, and the meal is in the add form. |
| Offline | Airplane mode, restart the app, open today, then a past day the phone does not hold | Food can still be logged. The past day says it could not load and offers Retry; it does not say nothing was logged. |
| Small and large | 320 dp wide at 2x text, then dark mode, then with TalkBack or VoiceOver | Nothing overflows or is cut. Every button has a name, and the chosen day is announced as selected. |

---

## Tablet / expanded-width layouts (mobile)

Use a ≥840dp-logical-width device: a 10" tablet AVD (e.g. Pixel Tablet) in landscape, a resizable-emulator profile, or a desktop-class window on iPadOS. The `expanded` recompositions gate on `widthClassOf(context)` (decisions §256) — a phone in landscape (<840dp logical) must keep every phone layout.

| Surface | What to test |
|---|---|
| Nav shell | The NavigationBar + docked centre button are replaced by a left `NavigationRail` (Home / Fitness / Social / You) with the centre button in the rail's leading slot. Tapping it opens the Run page; rail destinations switch pages; a live recording survives switching. |
| Today | One reading column capped at 720dp and centred; no two-column grid. |
| Progress | Open it from Today's progress summary card: the column caps at 1100dp and centres; the week lead, goals and period totals lead, then the streak and the trend groups alternate between two columns. Rotate to portrait (<840dp) → the single stacked column returns. |
| Run detail | For a run with a track: map renders as a full-height left pane (~55% width) with the stats/sections scrolling beside it; replay and a segment tap still work inside the map pane; a tap's stats card opens at the top of Preview in the stats pane (Close clears it), and a pending, skipped or failed map match is a line under the key stats there, with Re-match for the owner. |
| Runs list | Run-list mode flows tiles into a 2–3 column card grid grouped under month headers; long-press still enters bulk-select; Load more still pages. |
| Feed / timeline / plan detail | Single-column surfaces center and cap (feed + Fitness→All timeline at 720dp, plan detail at 900dp) instead of stretching full-bleed. |

---

## Exercise demonstrations (web and mobile)

Behind `exercise_demos`, which the local seed turns on ([exercise_demos.md](../features/exercise_demos.md)). Not yet walked on any platform.

1. Build a session plan with "Squats", then a movement no how-to file names, then "Plank". Start it on web and on a phone.
2. Squats: a moving figure above the name and "How to do it" (a disclosure on web, a bottom sheet on the phone) with Set up, Steps, You should feel, Avoid, Easier, Sides and "Not yet checked by someone qualified".
3. The unmatched movement: the player as it was, with no gap where the figure would be.
4. A rest before Plank shows the plank figure.
5. Dark theme, a 320 px wide window, and 2x text on a 320 dp phone: nothing clipped.
6. Reduced motion (the browser setting, Android "Remove animations", iOS "Reduce Motion"): one still pose, nothing moving.
7. Phone offline after one visit online: the figure still shows. Sign out and in as another account while offline: no figure.
8. Outside the player: the session plan page, the exercise picker, the workout form (type "Squat"), the gym session runner, your routine's page and an official routine's preview each show "How to do it" beside a movement with a drawing (a text button on web, an icon button on the phone) and nothing beside "Hip Thrust". It opens the figure with its text; closing it returns to where you were, and tapping it in the picker does not pick the row.
9. With the flag off (`update private.feature_flags set enabled = false where name = 'exercise_demos'` on a local stack), none of those surfaces shows it.

## Cross-platform fixture contract

The single most important thing to keep aligned across all five clients (mobile_android, mobile_ios, web, watch_wear, watch_ios). One JSON fixture, four tests:

```
fixtures/watch_run_payload.json
├── apps/mobile_android/test/watch_payload_fixture_test.dart
├── apps/mobile_ios/test/watch_payload_fixture_test.dart  (byte-identical twin)
├── apps/web/src/lib/watch_payload_fixture.test.ts
└── apps/watch_wear/.../WatchRunPayloadFixtureTest.kt
```

If you edit the fixture, **all four tests must update** in the same commit. The CI guard runs all four; missing any one is a deliberate hard-fail.

To verify locally:

```bash
# Dart side
cd apps/mobile_android && flutter test test/watch_payload_fixture_test.dart

# Web side
cd apps/web && npx tsx --test src/lib/watch_payload_fixture.test.ts

# Wear OS side
cd apps/watch_wear/android && ./gradlew :app:testDebugUnitTest --tests "*WatchRunPayloadFixtureTest"
```

The contract is precise about lap shape: 1-based `index`, cumulative-BEFORE `start_offset_s`, per-lap-delta `distance_m` + `duration_s`. Every writer must conform. The Apr 2026 audit caught a Wear OS bug here (`start_offset_s` was cumulative-AFTER); the fixture test pinned the fix.

---

## When in doubt

- **Where does this feature live?** Start with [parity.md](../product/parity.md) — every shipped feature is a row with the file pointer in Notes.
- **Why was it built this way?** [decisions.md](../architecture/decisions.md) is the ADR log.
- **What's still pending?** [roadmap.md](../product/roadmap.md) is the canonical backlog.
- **Per-app local quirks?** That app's own `local_testing.md`.

If a manual test produces a result that contradicts this guide, the guide is wrong. Edit it in the same turn.
