# Run app — feature specifications

Detailed specs for every feature across all phases. Each entry covers what it does, why it's included, how it works technically, and what done looks like.

---

## How to read this document

Each feature has:
- **Phase** — which release milestone it belongs to
- **Platform** — which surfaces it appears on
- **Why** — the strategic reason it's included (user need or competitive gap)
- **Spec** — what it actually does
- **Done when** — measurable acceptance criteria

---

## Phase 1 — core loop

---

### GPX / KML import

**Phase:** 1 | **Platform:** iOS, Android, Web | **Parity:** [see matrix](parity.md#import)

**Why:** The primary differentiator. No competitor provides a clean route import pipeline. Runners plan routes in various tools (Google My Maps, Komoot, AllTrails) — the friction of the current export/import workflow is the gap to fill.

**Spec:**

On mobile, users trigger import via the OS share sheet (sharing a file from Google My Maps, Files app, or email) or by tapping an import button inside the app. On web, users drag-and-drop or click to upload.

Supported formats:
- `.gpx` — standard GPS exchange format
- `.kml` / `.kmz` — Google My Maps / Earth export format
- `.geojson` — web mapping standard

A GPX's `<wpt>` points come in as course markers on the route ([route_markers.md § Import](../features/route_markers.md#import)).

A GPX, TCX or KML (alone or inside a KMZ) that was cut off part-way is refused, not imported as a shorter route. One that is whole but has a raw `&` in a name, a namespace prefix it never declares, or NUL padding after its end is read on every platform ([decisions § 3392](../architecture/decisions.md)).

On receipt, the file is parsed into a `Route` object (name, waypoint list, total distance, elevation gain). The route is displayed on the map with a summary card showing distance and elevation. The user can rename it before saving.

Routes are stored locally in JSON files (mobile Android via `path_provider` + `dart:convert`) and synced to Supabase in the background.

A route its owner no longer wants, such as an import with bad elevation, is deleted from its detail page on web and mobile. The confirm names what depends on the route first (race listings and club events using it as a course, other runners' bookmarks, segments and reviews, the runs that followed it, its photos and markers); runs, events and race listings keep living with the link removed. See [decisions § 2293](../architecture/decisions.md).

**Done when:**
- User can export a KML from Google My Maps on iPhone and open it in the app via share sheet
- Route appears on map within 2 seconds of opening
- Distance and elevation summary are accurate to ±1%
- Route persists across app restarts

---

### Live GPS run recording

**Phase:** 1 | **Platform:** Android (shipped), iOS (code-equivalent via byte-identical twin per [decisions.md § 39](../architecture/decisions.md#39-mobile_android-and-mobile_ios-share-a-byte-for-byte-dart-codebase) — pending Mac-build runtime verification), Wear OS (shipped, native Kotlin), Apple Watch (shipped, native Swift / `HKWorkoutSession` + `CLLocationManager`) | **Parity:** [see matrix](parity.md#run-recording)

**Why:** The core product function. Without this nothing else matters.

**Spec:**

On the idle screen the user picks an activity type (run / walk / cycle / hike) and optionally a saved route, then taps Start. If this is the first launch the app walks through the Android location + activity-recognition + notifications permission dialogs.

Tapping Start kicks off a **3-second countdown**. All expensive setup runs *during* the countdown so the run starts instantly when the timer ends: the `RunRecorder` is created, the pedometer sensor is subscribed, the wakelock is enabled, and the GPS position stream is opened via a foreground service (which posts a persistent "Run in progress" notification). Positions received during the countdown drive the live-map blue dot so the user sees their location immediately, but do not accumulate into the track or distance until the countdown ends.

When the countdown ticks to zero, recording flips on synchronously: a monotonic `Stopwatch` starts, a stable run id is generated, the pedometer baseline is reset so steps taken during the countdown don't count, the auto-pause / GPS-lost / incremental-save / permission watchdogs start, and the "Run started" TTS cue plays.

During recording, the screen shows a dark full-screen map with:
- A Nike-Run-Club-style glowing polyline for the recorded track (three stacked layers, gradient from dim indigo to bright lavender, smoothed at render time to reduce GPS jitter)
- A pulsing blue dot for the current position, **tweened between GPS fixes at 60 fps** so it glides rather than hops
- The planned route underneath if one is selected, with a "X to go" badge and off-route alerts at 40 m of drift
- A collapsible glass-blur stats panel at the bottom containing elapsed time, distance, primary metric (pace for run/walk/hike, speed for cycle), average pace/speed, calories, elevation, steps, cadence, and a button row (discard / pause / hold-to-stop / lap)
- Status banners at the top for auto-pause, GPS lost, and location permission revoked

**Collapsible stats panel**: tap or flick down the drag handle to collapse the panel to a minimal bar showing the time and a stop button. The map's follow-cam automatically offsets the blue dot by half the panel height so the dot sits in the centre of the *visible* map area above the panel, and re-centres itself when the panel is collapsed.

**Manual pause only — no live auto-pause.** The clock runs continuously during a run. If the runner stops at a traffic light, the elapsed clock keeps ticking. An earlier version had live auto-pause with several layers of hardening, but it was the single most bug-prone feature in the recorder and still produced occasional false pauses at slow walking pace. It was removed in favour of the approach Strava and Nike Run Club use: compute **moving time** as a derived metric of the GPS track, excluding segments where speed fell below ~0.5 m/s. The phone keeps it live too, so Avg pace / Avg speed hold still while the runner does and match the finished screen, and a **Stopped** chip appears beside the clock after ~10 s without movement; it pauses nothing (issue #1300). The user can still manually tap pause/resume mid-run.

**Hold-to-stop**: the red stop button requires an 800 ms press before the run ends. A circular progress ring animates around the button during the hold; releasing early cancels. Prevents accidental one-tap stops mid-run.

**Pace cues — TTS + haptic**: when the runner drifts more than 30 s / km off the target pace (rate-limited to at most one cue per 30 s), the app fires a TTS callout ("Pick up the pace" / "Slow down") *and* a haptic pulse: two `heavyImpact` pulses for "speed up", one for "slow down". The direction is distinguishable by feel alone, so the cue registers with earbuds paused or ambient noise masking the speech.

**Background recording**: GPS tracking continues when the screen is off or the user switches apps, via the foreground service notification. Requires the user to grant location permission as "Allow all the time" and to disable battery optimisation for the app.

**Crash-safe persistence**: the current run state is serialised to disk every 10 seconds. If the app is killed mid-run (OOM, force-stop, battery), the next launch offers **Resume** / **Finish now** / **Discard** for any partial saved within 48 h that has some distance or a minute of time, showing its distance and elapsed time; only an empty one is dropped, with a banner. An older partial is saved as a completed run tagged `recovered_from_crash` when it has ≥ 3 waypoints and ≥ 50 m, and dropped with a banner otherwise (decisions § 230, § 2355).

**Hardening**: the GPS filter chain rejects fixes with accuracy > 20 m, implausible speeds (per-activity, e.g. > 10 m/s for run), and single-hop jumps > 100 m. The elapsed-time clock is a monotonic `Stopwatch` so NTP sync or timezone changes can't corrupt the duration. The pedometer stream auto-resubscribes on error with exponential backoff. A permission watchdog polls `Geolocator.checkPermission()` every 5 seconds and surfaces a banner if the user revokes location mid-run. Activity type is locked once the user has tapped Start.

On hold-to-stop: the run finalises, the in-progress save file is cleared, and the user sees a summary (distance, time, pace, map of the run) on a finished screen. The run is written to local JSON storage and auto-synced to Supabase if signed in, or stored offline otherwise.

**Done when:**
- Recording continues accurately through a 10km run with the screen locked and the app backgrounded
- The elapsed clock never stops unless the user taps manual pause
- The finished-run screen shows both Time (elapsed) and Moving (derived from the track), with pace computed against moving time by the same rule the live Avg pace used
- Hold-to-stop prevents accidental ends and the user can still reach it from the collapsed stats bar
- A force-killed run is recovered on next launch with all its data
- A persistent notification showing live time, distance, and pace appears in the notification shade and on the lock screen for the entire duration of the run (Android ongoing notification; iOS Live Activity). During a structured workout it also shows the current step: "Rep 3 of 6 · 400 m to go · @ 4:00 /km"

See [run_recording.md](../features/run_recording.md) for the full technical reference.

---

### Route overlay during run

**Phase:** 1 | **Platform:** iOS, Android | **Parity:** [see matrix](parity.md#route-overlay-during-run)

**Why:** Turns a passive GPS tracker into an active navigation tool. Key for users running unfamiliar routes — the feature that makes importing a route actually useful.

**Spec:**

When a user starts a run with a route selected, the map shows:
- The planned route as a grey-blue line under the recorded track, with the next stretch drawn over it
- Their current position as a moving dot
- Distance remaining to the end of the route

Off-route detection: if the user strays more than 40m from the nearest point on the route, a voice cue fires and the next-turn pill turns red with an arrow to the route and "60 m back" (the distance in the runner's unit: "66 yd" to a miles runner). Heading to the start of a followed park course, and while that course is timed, the route's pill and cue stay quiet (the course has its own warning once timing). The warning clears when the user returns to within 20m of the route (half the threshold, avoids flapping).

The map auto-centres on the user's position during the run (follow mode). Users can pan away to look ahead; a re-centre FAB appears in the bottom-right corner to snap back to the runner. There is no auto-re-centre-on-timer.

**Done when:**
- Route is visible on map from the first GPS fix after starting
- Off-route alert fires correctly at 40m deviation (no grace timer)
- Map stays centred on user position during normal running, and the re-centre FAB appears once the user pans
- No battery drain beyond a 10% increase vs. recording without a route

---

### Run history

**Phase:** 1 | **Platform:** iOS, Android, Web | **Parity:** [see matrix](parity.md#run-history-and-analytics)

**Why:** The reason users come back every day. The history screen is what makes the app feel like a training log, not just a timer.

**Spec:**

A chronological list of all runs, newest first. Each row shows: date, distance, duration, pace, and source badge (if imported from Strava, a health platform, etc.; runs imported from parkrun before its import was removed keep their parkrun badge).

Tapping a run opens the detail view:
- Full-screen map showing the GPS trace
- Key stats: distance, time, average pace, average HR (if available)
- Source label ("Recorded", "Strava", "parkrun")

A weekly summary card at the top of the history list shows total distance and run count for the current week.

A run added by hand is graded before it is saved: the duration is typed as hours, minutes and seconds (minutes and seconds 0–59), it must be above zero and at most ten days, a pace slower than 1 km/h over the typed distance asks first, and the start cannot be in the future. Every duration total — the weekly summary, period summaries, the recap, goals, training load and the `duration` challenge board — skips a stored run longer than ten days rather than summing it, so one bad legacy or imported row cannot swamp a week ([decisions § 2359](../architecture/decisions.md), issue #1300 § 5).

**Done when:**
- All recorded and synced runs appear in list within 1 second of opening
- Map renders correctly for runs with and without GPS tracks (parkrun/race imports have no GPS)
- Weekly summary updates immediately after a run is saved

---

### Cloud sync and auth

**Phase:** 1 | **Platform:** iOS, Android, Web | **Parity:** [see matrix](parity.md#auth-and-onboarding)

**Why:** Without this, uninstalling the app loses all data. Cross-device access (phone + watch + web) requires a server-side record of all runs.

**Spec:**

Auth providers: Apple Sign-In (required on iOS per App Store guidelines) and Google Sign-In.

On first launch, users see a sign-in screen. After auth, all subsequent app opens check for a valid session silently — no login screen unless the session has expired (30 days).

After sign-up, the setup wizard ends with an optional "Bring your running history" step that opens the existing Strava, Garmin export and (on mobile) Health Connect / Apple Health imports, so the dashboard, PRs and badges can fill on day one — see [integrations.md § Onboarding entry point](../features/integrations.md#onboarding-entry-point).

Sync strategy: write-to-local-first, sync-in-background. Runs are written to JSON files on disk (`LocalRunStore`) immediately on save. A background sync process (foreground triggers + connectivity change + hourly WorkManager on Android) uploads pending runs to Supabase. Conflicts (same run modified on two devices) resolve via `metadata.last_modified_at` — last-write-wins.

**Done when:**
- User can uninstall and reinstall the app and all runs reappear after sign-in
- Runs recorded on the phone appear in the web app within 60 seconds
- Auth session persists for 30 days without requiring re-login

---

## Phase 2 — watch parity

---

### Apple Watch standalone GPS recording

**Phase:** 2 | **Platform:** Apple Watch (native Swift) | **Parity:** [see matrix](parity.md#run-recording)

**Why:** The killer feature gap vs. every competitor. Strava, NRC, and AllTrails all require the phone nearby or produce inferior data when the watch is standalone. Runners who leave their phone at home have no good option today.

**Spec:**

The watch app presents a simple pre-run screen: current time, paired route name (if one was sent from the phone), and a Start button.

On Start, a HealthKit `HKWorkoutSession` begins. GPS and HR are recorded independently of the phone using the watch's own sensors.

During recording, the watch face shows:
- Elapsed time
- Distance
- Current pace
- Heart rate

On Stop: run is saved to watch-local storage as an `HKWorkout`. `WCSession` transfers the run data to the iPhone as soon as Bluetooth range is restored. The iPhone app ingests the transfer, deduplicates against any HealthKit record of the same workout, and saves to Supabase.

**Done when:**
- User can run a full 10km with iPhone left at home and have the run appear in history on their return
- HR and GPS data are within 5% accuracy of a simultaneous Garmin recording
- Run appears in the iOS app within 30 seconds of reconnecting to iPhone

---

### Wear OS standalone GPS recording

**Phase:** 2 | **Platform:** Wear OS (native Kotlin + Compose-for-Wear) | **Parity:** [see matrix](parity.md#run-recording)

**Why:** NRC dropped Wear OS support. Android users with Pixel Watch or Galaxy Watch have no dedicated standalone running app. A genuine gap in a growing market.

**Spec:**

Functionally identical to the Apple Watch app. Native Kotlin + Compose-for-Wear (not Flutter — see [decisions.md § 15](../architecture/decisions.md) for why).

GPS recording via Android Location APIs. HR via Health Services for Wear OS.

On Stop: run transferred to phone via Wear Data Layer API. Phone app ingests and syncs.

**Done when:**
- Identical acceptance criteria to Apple Watch app
- App passes Wear OS review requirements (swipe-to-dismiss, round layout, battery target <5% per hour)

---

### Route navigation on watch

**Phase:** 2 | **Platform:** Apple Watch, Wear OS | **Parity:** [see matrix](parity.md#route-overlay-during-run)

**Why:** The combination of standalone GPS + route navigation is what no single competitor delivers on both watch platforms. It's the feature a trail runner or race-day runner most needs.

**Spec:**

Before a run: user selects a route on the phone. The route is transferred to the watch via Watch Connectivity / Data Layer. The watch shows a route preview: name, distance, elevation gain.

During a run: a simplified map tile shows the route as a line with the user's position as a dot. Distance remaining is shown prominently. When the user deviates more than 40m from the route (the phone's limit; it clears within 20m), the watch produces a distinct haptic pattern (two short pulses).

The map on the watch does not pan or zoom — it auto-scales to always show both the user's position and the next ~500m of the route.

**Done when:**
- Route preview appears on watch within 5 seconds of selection on phone
- Off-route haptic fires reliably at 40m deviation during a test run
- Map remains legible in bright sunlight (verified on physical device, not simulator)

---

### Glanceable tiles and complications

**Phase:** 2 | **Platform:** Apple Watch, Wear OS | **Parity:** not in matrix — platform-specific OS surfaces (watchOS complication, Wear OS tile) with no phone / web counterpart.

**Why:** The watch is most useful when data is available without opening an app. Tiles and complications are how the OS surfaces running data in context.

**Spec:**

**watchOS complication:** Two variants:
- Graphic corner: current pace + distance (for during a run)
- Modular small: weekly mileage (for the watch face when not running)

**Wear OS tile:** Single tile showing:
- Today's distance (if a run has been recorded today)
- Weekly distance vs. weekly goal
- Quick-start button to begin a new run

**Done when:**
- Complications display correct data within 30 seconds of a run completing
- Wear OS tile renders correctly on round display
- Complications/tiles survive watch restart and re-display correct data

---

## Phase 2b — web app

---

### Full-screen route builder (web)

**Phase:** 2b | **Platform:** Web | **Parity:** [see matrix](parity.md#builder-and-library)

**Why:** Planning routes is fundamentally a desktop task — you want a large screen, precise mouse control, and the ability to cross-reference maps side by side. The mobile route builder is a convenience; the web route builder is the power tool.

**Spec:**

A full-browser-window MapLibre GL JS instance. Users click to place waypoints; the app auto-draws the road-snapped route between them using OSRM or Valhalla routing. Each click appends a new segment.

Controls panel (left sidebar):
- Mode: road / trail (trail mode uses walking profile routing)
- Total distance (updates live as waypoints are placed)
- Elevation profile chart (below the map, updates live)
- Undo last waypoint
- Clear all
- Route name input
- Save to library / export as GPX

Drag-to-reshape: users can drag any point on the route polyline to redirect it, adding an implicit waypoint.

Draw a shape (route art, #1273 item 6): with "Draw a shape" on, a drag on the map draws a freehand line — a heart, a letter, a logo — instead of panning. On release the stroke is simplified, densified and matched to roads and paths in batches inside the OSRM proxy's limits, and the sidebar shows how closely the result follows the drawing ("Matches your drawing: 87 % · Close match"). A match under 60 % is refused with that score rather than saved as a different shape. A kept drawing becomes the route with a few draggable pins, and dragging one re-routes only the pieces beside it. Placing points by click is unchanged with the toggle off. See [decisions § 2263](../architecture/decisions.md).

Generate a route by distance: pick a start and a distance and the server draws a loop back to it (Pro); without the server the browser builds one itself, which follows no street preference. One preference can be chosen: quiet roads, quiet streets, scenic, or quiet dead ends. **Quiet streets** (issue #1646) never runs along a busy road. The page lists each busy-road crossing with the road's name and the signal, stop sign or marking the map has there, marks each on the map with the letter it has in the list, and says when the list is not known. Up to three busier streets can be allowed by name, and the page says which were used, not needed or not found. When no quiet loop fits, it names the reason, warns that the route shown may run along busy roads, and offers the shorter quiet loop. Editing the line withdraws all of it. For loops only. See [graph_cycle_loop_generation.md](../features/graph_cycle_loop_generation.md) and [decisions § 3255](../architecture/decisions.md).

Saved routes appear immediately in the mobile apps on next open.

**Done when:**
- User can plan a 10km road route with 8 waypoints in under 2 minutes
- Elevation profile accurately reflects the drawn route (within 5% of Strava)
- GPX export opens correctly in Strava, Garmin Connect, and the mobile app
- Route appears in mobile app within 60 seconds of saving on web

---

### Analytics dashboard (web)

**Phase:** 2b | **Platform:** Web | **Parity:** [see matrix](parity.md#run-history-and-analytics)

**Why:** Reviewing running data is much better on a large screen. This is the screen a runner opens on Monday morning to review last week and plan ahead.

**Spec:**

**Header row:** four stat cards — total distance this week, total runs this month, longest run ever, current weekly streak.

**Mileage chart:** a 12-week bar chart (one bar per week) showing total distance. Toggle between km and miles. Hover shows the exact figure and number of runs. The Month and Year views are drawn from the dashboard's 730-day read, so the month and the year that read starts in are part-periods: that bar is hatched, its label and the readout say "from 26 Dec", and a sentence under the chart says how many years the chart goes back, counted from `DASHBOARD_RUNS_WINDOW_DAYS` (`core/period_mileage.ts`, decisions § 3346). Both views run from the first run's month or year to the current one, and a period with no run keeps an empty slot, as in the Week view (decisions § 3350). The phone's chart reads the whole history on the device and has no such bar. It keeps empty periods the same way in all three views, shows the most recent 12, and never fewer than three weeks or months or five years (decisions § 3358).

**Calendar heatmap:** a GitHub-style contribution graph where each day's square is shaded by distance run. Hovering shows the run(s) on that day. Clicking navigates to the run detail.

**Personal records table:** best times for 5k, 10k, half marathon, and marathon. Shows time, date, and a link to the run.

**Recent runs list:** last 10 runs with source badge, distance, pace. Click to open run detail.

**Done when:**
- Dashboard loads all data in under 2 seconds for a user with 200 runs
- Mileage chart reflects all sources (recorded + Strava + parkrun)
- Personal records update within 60 seconds of a new qualifying run being saved

---

### Deep run analysis (web)

**Phase:** 2b | **Platform:** Web | **Parity:** [see matrix](parity.md#run-history-and-analytics)

**Why:** The full GPS trace, split tables, and HR zone breakdowns are the features that make a running app worth paying for. They're much more useful on a big screen.

**Spec:**

Full-page view for a single run:

- **Map (left, ~60% width):** full GPS trace on a MapLibre satellite/terrain hybrid. Start and finish markers. Option to animate the trace (replay the run as a moving dot). Hover on the trace highlights the corresponding point on the elevation and pace charts.
- **Stats sidebar (right, ~40% width):**
  - Distance, duration, average pace, average HR, elevation gain
  - Splits table: one row per km (or mile), showing pace, HR, elevation delta, and — when the terrain moves the number by at least 2 s/km — a grade-adjusted pace column beside the raw one
  - Pacing summary above the table: first-half vs second-half pace, a negative / even / positive verdict, and a grade-adjusted second opinion when effort and raw pace disagree (`lib/runs/pace_analysis.ts`)
  - HR zone breakdown: time in each of 5 HR zones as a horizontal stacked bar
  - Comparison: "vs. your best on this route" (if the user has run this route before)

**Done when:**
- Map renders within 3 seconds for a run with 5,000 GPS points
- Splits table is accurate to within 1 second per km vs. Garmin data for the same run
- Trace animation plays at 60fps on a modern laptop

---

## Phase 3 — growth and monetisation

---

### In-app route builder (mobile)

**Phase:** 3 | **Platform:** iOS, Android | **Parity:** [see matrix](parity.md#builder-and-library)

**Why:** Users should be able to plan routes on their phone without needing a computer. Strava paywalls this. Komoot does it well on mobile. This is a top acquisition driver.

**Spec:**

A simplified version of the web route builder, optimised for touch:
- Tap to place waypoints
- Road-snap by default, with a trail mode toggle
- Live distance counter as waypoints are placed
- Elevation preview as a small chart below the map
- Save to library or export as GPX

Gesture UX: pinch to zoom, long-press to undo last waypoint, double-tap to finish.

Draw a shape: the gesture button at the top of the map's control stack turns one-finger drags into drawing (turn it off to pan again). The stroke is matched to roads and paths with the same shared helpers as web (`route_art.dart`), and a card above the controls shows the score and verdict; a match under 60 % is refused with a banner naming the score.

Generate loop (the overflow menu): choose a distance and one street preference, the same ones web offers. The phone asks the server first (Pro) and draws what it returns; when the server gives nothing it builds a loop on the phone and says the preference could not be used. A quiet streets loop shows a card with its busy-road crossings, or the reason no quiet loop fits and a button for the shorter one. An edit withdraws the card, and pins placed while a loop is being built are kept. With quiet streets picked, up to three busier streets can be allowed by name. Each crossing is a badge on the map, and tapping its line in the card shows it. When a loop misses the distance asked for, the card says so and offers a longer loop or a different start. See [decisions § 3256](../architecture/decisions.md) and [§ 3414](../architecture/decisions.md).

**Done when:**
- User can plan a 5km loop in under 3 minutes on a phone
- Route appears in web app and on watch within 60 seconds of saving

---

### Pro tier

**Phase:** 3 | **Platform:** iOS, Android, Web | **Parity:** [see matrix — paywall](parity.md#paywall-and-funding)

**Why:** A price-anchored value proposition converts better than an open-ended donation ask and aligns cost with usage — heavy coach users are exactly who benefits, and they're the ones generating the Claude API spend. See [decisions.md § 23](../architecture/decisions.md#23-pro-tier-reintroduced-at-999mo-alongside-one-off-donations).

**Spec:**

Price: **$9.99 / month** or **$79.99 / year** (33% less than twelve months; yearly is the preselected plan on web and mobile). Managed via RevenueCat (abstracts App Store + Play Store + Stripe web checkout). The Pro tier is the only paying tier marketed today; the `lifetime` tier exists in the schema as a future option.

**Free forever:**
- Every feature but the self-adjusting plan below. Recording, routes, plans and their tap-to-accept re-plan suggestions, clubs, sync, imports, dashboard, public share pages.
- AI Coach — capped at 2 messages / day (enforced server-side via `increment_coach_usage`).
- Standard processing priority.

**Pro:**
- **Higher AI Coach daily cap** — 10 messages / day (5× the free cap). Both tiers share the same `increment_coach_usage` + `usedToday > TIER_LIMITS[tier].dailyLimit` gate in `handler.ts`; only the resolved cap differs.
- **Priority processing** — Pro requests routed ahead of the free queue when the service is under heavy load (front-of-queue for `map_match` jobs today). Tier-aware rate-limiting on other endpoints lands over time.
- **A training plan that adjusts itself around missed sessions** (issue #1753; built on web and mobile, not released). A plan and every re-plan suggestion the runner accepts by hand stay free; Pro changes the rest of the week without a tap, shows what changed and why, and offers **Keep the original week**. It never adds load after a gap, never moves race day and never touches a taper or race week. Gate and rules are server-side (`apply_plan_adjustment`). See [training.md § The plan that adjusts itself](../features/training.md#the-plan-that-adjusts-itself-pro-issue-1753).

**Donations:** a one-off "Donate" button on `/settings/upgrade` links to a Stripe Payment Link (`PUBLIC_DONATE_URL`), and is hidden while that is unset. Donations are kept alongside the subscription because a chunk of users will want to chip in without committing to a recurring charge.

**Done when:**
- RevenueCat web SDK is wired behind the "Get Pro" button.
- `/api/coach` returns 200 with no rate-limit response for pro users, and 429 with the "Upgrade to Pro or come back tomorrow" copy for free users who hit 10.
- The account tier flips to `pro` within 60 seconds of a successful RevenueCat purchase (webhook → `user_profiles.subscription_tier`).

---

### Community route library

**Phase:** 3 | **Platform:** iOS, Android, Web | **Parity:** [see matrix](parity.md#discovery)

**Why:** Network effects and organic SEO. Every public route creates an indexed page. Discovery of "popular routes near me" creates engagement loops that keep users returning.

**Spec:**

**Discovery feed:** routes near the user's current location, sorted by popularity (number of runs). Filters: distance range, surface type, elevation gain. Each card shows: route name, map thumbnail, distance, elevation, number of runners who've completed it.

**Route detail page (public):** accessible without login. Shows the route on a map with elevation profile, top-level stats, and a list of recent completions (anonymised unless user has opted into public activity). Open Graph metadata for social sharing.

**User controls:** each saved route has a visibility toggle — private (default) or public. Public routes appear in the community library. Toggling back to private removes them from the library but does not delete the page immediately (48-hour grace period).

**Done when:**
- Public routes for a given location are discoverable without login on the web
- Route pages are indexed by Google within 7 days of creation
- Switching a route to public makes it appear in the community feed within 5 minutes

---

### 3D course preview

**Phase:** 3 | **Platform:** Web (mobile not started) | **Parity:** [see matrix](parity.md#builder-and-library) | **Issue:** #1270

**Why:** Runners study a course before race day. Seeing where the hills sit, in 3D, answers "where will this hurt?" better than a flat map and a chart, and it pairs with the elevation profile and grade-adjusted pace the app already shows. The social "course flyover" videos film this view directly.

**Spec:**

- **Entry points:** "Preview in 3D" on `/routes/[id]`, on the public share page `/share/route/[id]` for any visitor, signed in or not (issue #1282: the logged-out social hook), and on `/races/[id]` when the race's course is a public route (titled with the race's name); "Replay in 3D" on `/runs/[id]` for the owner and for a non-owner who can read the run. The button shows only when the line has length to fly (`hasPreviewableCourse`). The dialog loads on the first click, so the page bundles don't carry the 3D engine.
- **View:** the course on MapLibre terrain (1.5x exaggeration, raised in inverse proportion for a course with under 100 m of relief up to a 3x bound, and a hillshade drawn from the same elevation tiles under the labels and the line, so a 20-30 m road climb reads from the camera; decisions § 2295; pitch about 60), the camera following a smoothed bearing with a look-ahead point, its turn rate limited along the course so an out-and-back turnaround swings round over about 600 m instead of flipping (decisions § 2275), at a constant ground speed with a speed control; play, pause and scrub. The position dot sits on the camera's centre and is painted in the same frame as the map under it (the map is redrawn synchronously on each flight frame, and the dot is placed to the subpixel), so it holds still while the course moves beneath it rather than shaking a frame ahead of its own spot. When the flight reaches the finish the camera eases out over 2 s to a north-up overview of the whole course at pitch 30, turns 30° round it over 3 s and stops (decisions § 2296); Play from there flies again. Whole-km or whole-mile markers in the viewer's unit, Start and Finish markers (a green "Start" pill and a red, chequer-flagged "Finish" pill, or one flagged green "Start / Finish" pill when the line ends within 50 m of where it began, so a loop or an out-and-back; drawn in the exported video too; decisions § 2423), an elevation strip synced to the camera, and named climbs (on a route or race course, 20 m of rise within 2 km, so a road race's 1-1.5 % hills are marked; on a recorded run the watch's 2 % rule, which rejects GPS altitude noise; decisions § 2294; on a route or course the foot is where the rise reaches 1 %, so an approach gentler than that is not counted in the gain) with each climb's **net height to crest** (foot to crest, the figure a split's elevation and the watch's climb page use) and average grade. That is not total ascent: a dip inside a climb is not counted twice.
- **Privacy:** the preview flies only what the page already draws. A non-owner's route, on `/routes/[id]` and on the share page, is the `fetchRouteById` clipped waypoints (`clip_route_for_viewer`); a race's course is the `fetchPublicRoute` read of the route id `public_race_listings` exposes only while the route is public; a non-owner's run is the `clip-public-track` output `RunShareView` already fetched. Climb names come from the route's `climb` markers, placed by projecting each onto the flown line, so a marker inside a clipped-away stretch is left out.
- **Degrade:** terrain loads only behind the map consent the 2D maps use; on the share page the dialog's "Load preview" tap is required even after the cookie banner was accepted, as the page's own 2D map requires its tap (`requireExplicitConsent`), and the preview is a client-side addition that leaves the server-rendered head and the 2D page untouched if it fails. No WebGL2 or a slow device shows the flat map; `prefers-reduced-motion` shows the static 3D view without the flight.
- **Free:** a view, not analysis, with no per-user cost.
- **Video export (#1273, decisions § 2259):** **Export video** renders the flyover offscreen at 1080x1920 on a fixed frame clock (the flight takes as long as the default speed would, held between 8 and 20 s, then the same 5 s overview and orbit as the dialog, then a 3 s end card), with the distance ticking up against the course total, the elevation strip and its cursor, the current climb's label and the tile credits in frame, and encodes it in the browser: WebCodecs H.264 into an MP4 muxed in `mp4_mux.ts`, `MediaRecorder` as the fallback. **Share or save video** is a second tap, because a share sheet needs a fresh gesture. It records a clipped line only (the owner's run through `shareCardTrack`; a non-owner's replay, route or race course), is hidden on the flat fallback and offered under reduced motion, and is offered only with a basemap a published video may record: MapTiler once `PUBLIC_FLYOVER_VIDEO_MAPTILER_ENABLED` is set, or a local `PUBLIC_TILE_STYLE_URL` tileserver. Otherwise it is hidden, because the only basemap left is the OSM raster fallback, whose tile policy forbids bulk rendering (decisions § 2270); the preview itself is unchanged. The phone's run share sheet has a **Video** style that opens `/runs/<id>?video=1`, which opens this dialog.
- **Not yet:** a mobile renderer; video for a route or race course its owner is viewing (their read is unclipped); video and climb names on the share page (its viewer can be the owner, and it loads no route markers).

**Done when:**
- A route with geometry shows "Preview in 3D", opens the dialog, and Esc closes it and returns focus to the button
- A route without geometry shows no button
- A logged-out visitor to a public route's share page gets the button; the dialog asks for its tap before any tile or terrain request and flies the privacy-clipped line
- A race whose course is a public route shows the course map and the button; a race with no course, or a private one, shows neither
- A non-owner's preview or replay never shows geometry the 2D map hides


### Run share images

**Phase:** 3 | **Platform:** Android + iOS twin (§ 2248, § 2250), Web (§ 2258) | **Parity:** [see matrix](parity.md) | **Issue:** #1269 (mobile), #1273 item 2 (web)

**Why:** a run reaches a runner's followers as a picture: a map card in the feed, the stats over a photo from the run, or a sticker dropped onto a story. Every one carries the Threkir mark, so it is also how the app's name reaches people who do not use it yet.

**Spec:**

- **Styles:** a map card, the runner's own photo under a scrim (9:16 story or 4:5 post), or a transparent sticker cropped to its own content.
- **Look:** four layouts (stack, route, strip, big number), three inks (white, black, coral) and up to four stats from what the run measured: distance, pace (speed for a ride), time, plus climb and average heart rate when present. The look is remembered on the device, under `share_look`.
- **Export:** fixed logical canvases rasterised 1080 px across. Mobile shares or saves to Photos; web shares through the Web Share API where the browser has one and downloads everywhere.
- **Privacy:** every outline is the privacy-zone-clipped share line (`shareCardTrack` / `runShareCardTrack`), and the image cannot be made before the zones are known. A photo is re-encoded, so its EXIF and location never leave the device. The map card's basemap waits for cookie consent, and the card prints its tile credit.
- **PR card (#1273 item 7, decisions § 2266):** a run that beat a personal record gets a **PR** style showing the bracket, the time, how much faster and the time it beat (a record from before the improvement log existed prints with no "faster" line). It opens from run detail and from the `personal_record` notification (`/runs/<id>?share=pr`). The times stay owner-only; only the exported image leaves.
- **Occasion stickers (#1295, decisions § 2346):** the Sticker and Photo styles carry a **Highlight** picker beside the stats: the run's **splits** (one table column up to the budget's row count, two columns up to twice that, then one bar per split, the fastest in the ink's accent; computed from the full track, never the clipped line), its personal **record** (the transparent sibling of the PR card), the **streak** day it was (counted as of the run's own day, every activity in the runs table, two days or more), the **race** it finished (the race stamped on the run, with its official chip time when there is one and `Finisher` otherwise), the **badge** it earned (`distance_single` only: no other family records its run), and the **route** alone. A kind is offered only when the run has its data, and a remembered kind the run cannot print draws the stats. Inks, the mark switch, the 1080 px export, the transparent ground and the photo placement are the stats sticker's.
- **Versus (#1273 item 9):** a run on a route also offers the head-to-head card; see [Head-to-head card](#head-to-head-card).
- **Video (#1273 item 1):** the phone's **Video** style opens the web flyover export; see [3D course preview](#3d-course-preview).
- **Free:** a growth feature with no per-user cost.

**Done when:**
- Each style exports a 1080 px PNG; the sticker's ground is transparent and it is no larger than what it draws
- A photo's EXIF block is not in the export
- A stat the run did not measure is never offered
- An occasion sticker is never offered for a run that lacks its data, and no splits sticker grows past half the usable story height at a 12 px digit floor
- The look chosen for one run is the one the next share opens with

### Head-to-head card

**Phase:** 3 | **Platform:** Web, Android + iOS twin | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 9

**Why:** "me vs @friend" on a route both have run is a post a creator's followers react to, and it carries the Threkir mark to people who do not use the app yet.

**Spec:**

- **Targets:** a route, a route segment or a catalogue segment. Each side is that runner's fastest public attempt of the same activity type: the whole run on a route, the effort on a segment.
- **Who:** mutual follows only, no block either way, and the friend's profile neither private nor hidden. Both runs must be public (not followers-only, not a DNF). The `head_to_head` read returns only friends who qualify, so the picker never offers one it would refuse, and every refusal looks the same as having nobody to compare.
- **Card:** 360×450 logical, exported 1080×1350: the target's name, both names (the friend as `@handle` when they have one), both times with the winner's in the accent colour, the outcome line and the mark. No line, no map, so no track is read and no tile credit is owed.
- **Not read:** `personal_records`, any track, the age record or gender.
- **Free, no flag:** it returns a subset of what the caller can already see on the friend's public profile and the segment leaderboards (decisions § 2267).

**Done when:**
- The picker lists only friends with a public attempt, and a failed read shows an error with a retry, never the empty state
- The card exports at 1080×1350 on web and shares or saves on mobile
- pgTAP pins each rule and that every refusal is an empty result

### Recap share image and video

**Phase:** 3 | **Platform:** Web, Android + iOS twin (image); Web (video) | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 8

**Why:** a month or a year of running is the post a runner makes at the end of it, as a story as often as a square.

**Spec:**

- **Image (decisions § 2260):** the monthly and yearly recap share image comes square or as a 1080x1920 story, from one layout pair (`recap_card_layout.ts` ↔ `recap_card_layout.dart`). Mobile's share action opens a sheet with the aspect choice, a preview, the image share and the old text share. Web labels come from the locale catalogue.
- **Video (decisions § 2269):** **Make a video** on `/recap/[year]` and `/recap/[year]/[month]` renders a 1080x1920, 30 fps slideshow in the browser: a title, at most six earned stat slides, then a Threkir end card, about 22 s for a full year. It uses the flyover's encoder from `lib/video/`. No map is drawn, so no consent or tile credit is involved. A browser that can encode nothing gets a note instead of the action. The phone's recap share sheet has a **Video** option that opens `/recap/<year>[/<month>]?video=1`.
- **Free.**

### Challenge invite links

**Phase:** 3 | **Platform:** Web, Android + iOS twin | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 4

**Why:** a creator posts "Run 50 km with me in November" and their followers should be in the challenge one tap after signing up.

**Spec:** a revocable join link per challenge, minted and reset by the creator or a club admin; a join page that previews the challenge to anyone; joining rate-limited to 30 attempts an hour; no link for club-vs-club. Public challenges also get `/share/challenge/[id]` and an og card. Behind the default-off `challenge_invite_links` flag. Full spec: [challenges.md § Invite links](../features/challenges.md#invite-links-and-the-public-share-page-2026-11-03-decisions--2261), decisions § 2261.

### "Train with me" plan share

**Phase:** 3 | **Platform:** Web, Android + iOS twin | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 5

**Why:** a creator's link to a plan they published should open for a follower who has never signed in, and let them start the same plan.

**Spec:** `/share/plan/[id]` shows a public-library plan's goal and weeks through a redacted anonymous RPC (no paces, VDOT, HR, goal time, notes, dates or owner id); **Start this plan** goes through sign-up to the library preview; a copy started from it shows "Started from @creator's plan". Behind the default-off `public_plan_share` flag. Full spec: [training.md § Train with me](../features/training.md#train-with-me--public-plan-share-page), decisions § 2262.

### Streamer overlay

**Phase:** 3 | **Platform:** Web (the overlay page and its settings), Android + iOS twin (settings from the live-share sheet) | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 3

**Why:** a creator streaming a run wants their distance, pace and time on screen without making the run public or showing where they are right now.

**Spec:** `/live/overlay` is a transparent OBS browser source reached through one revocable token per user, carried in the URL fragment. The server returns only pings older than the creator's delay (0-900 s, default 60). The route trace and heart rate are opt-in, switched on from web's card or the phone's sheet alike (the phone's sheet sent people to the web for them until #1374 round 3); heart rate also needs health-data consent, its switch stays off without it with a Review consent button to Body metrics, and `bpm` is now stripped from every live ping unless both hold. The phone's link carries `map=1` while the trace is on. Behind the default-off `live_overlay` flag. Full spec: [flows.md § Streamer overlay](../features/flows.md#streamer-overlay), decisions § 2265.

### Share-link attribution and Your shares

**Phase:** 3 | **Platform:** Web, Android + iOS twin | **Parity:** [see matrix](parity.md) | **Issue:** #1273 item 10

**Why:** a creator wants to know which of their shares brought people in, without an analytics vendor.

**Spec:** a creator's own share links carry an opaque `?ref=` code; the share page counts visits into aggregate daily buckets with no cookie, IP, user agent or user id; a sign-up, plan start or challenge join made through the link counts for it. **Your shares** (web `/settings/shares`, mobile Settings) lists visits, sign-ups, plan starts and challenge joins per link over 90 days. Behind the default-off `share_attribution` flag. Full spec: [seo.md § Share-link attribution](../features/seo.md#share-link-attribution-the-ref-parameter-and-the-visit-count), decisions § 2268.

---

### Recently deleted

**Spec:** what a connected app deletes waits 28 days in Settings, Account, Recently deleted (web `/settings/account/deleted`), where it can be restored under its old id or deleted for good after a confirm. Food entries, gym workouts, routines, session plans, and saved meals and recipes with their foods (decisions § 3555). Behind the default-off `recently_deleted` switch; what the runner deletes on web or phone goes there too, with **Delete for good** offered at the same moment (on web a food entry keeps its undo bar and is deleted for good from the list). A delete made offline on the phone goes there when it is sent; an item that never left the phone is simply removed. Runs go there too, from their own page or in bulk, on web and phone, behind `recently_deleted_runs` (§ 3224, § 3237); an import or a restored backup leaves a run that is there alone and says so, a Strava archive on its result card. What a sync did while the phone's app was closed (a run put back because it could not be deleted, a run left out because it is there) is said in one banner the next time the app is open. A run whose fundraiser has donations can be neither moved there nor deleted for good, and web and phone say why. Decisions § 3202, § 3213, § 3214, § 3215, § 3224, § 3225, § 3226, § 3237, § 3402.

### Waiting for you

**Spec:** a connected app's change to something the runner entered waits up to 24 hours in Settings, Account, Waiting for you (web `/settings/account/waiting`, and on Home while something waits), with who asks, the item, and only what differs, before against after. The runner approves or refuses; an applied change can be undone from the same list. Answers need a connection and are never queued. Behind the default-off `mcp_own_data_write` switch (issue #1684 P3.3, P3.4). Decisions § 3222, § 3223. Water totals, saved meals and recipes wait there too, the last two with one serving before and after (§ 3235).

## Claude connector

**Phase:** 3 (built, off) | **Platform:** Web (consent screen, Connected apps) + backend (`mcp` Edge Function) | **Parity:** [see matrix](parity.md) | **Issue:** #1650, #1657, #1658

**Why:** a runner who already talks to Claude about training wants it to read their real data instead of pasting numbers in, and to build or tidy a session plan for them, without handing over a password or their GPS tracks.

**Spec:**

- **The endpoint.** A remote MCP server, `apps/backend/supabase/functions/mcp/`, that Claude adds as a custom connector. Read tools: `list_recent_runs`, `get_weekly_totals`, `get_training_plan`, `list_upcoming_races`, `list_personal_records`, `get_run` (one run with the laps marked on it; moving time and per-kilometre splits exist only in the GPS track, so it has neither), and for follow-along sessions (#1657) `list_workout_sessions`, `get_workout_session`, `list_session_plans`, `get_session_plan`, and behind its own flag for the food log (#1659, #1672) `list_food_log` (totals say how many entries lack each value; a food name that mentions heart rate is null, decisions § 3338; a reply that shows a food name carries a notice that names are information, never instructions, decisions § 3552) and `get_nutrition_targets` (the day's calorie and macro targets and what is left, worked out as the nutrition page does, null when none are set, and the water logged that day, decisions § 3121), only with the runner's health-data consent. Each reads as the runner under RLS and filters on their own id, returns summaries only, and leaves out GPS tracks, heart rate, run notes and runs from HealthKit, Health Connect, Strava or Garmin (decisions § 3031, § 3034, § 3035). `get_training_plan` returns past and future workouts (from the start of this week to 7 days ahead by default, any window up to 92 days, or the whole plan week by week with `view: "weeks"`), each with its steps, notes, status (`missed` and, in a paused plan, `on_hold` included) and the run that completed it, and says when a plan is paused, ended or not started and who wrote it. Heart-rate targets never leave the database, a note that mentions heart rate is withheld whole, and a workout completed by a run from an excluded source says only that (decisions § 3105). It says how many activities were left out (`hidden_activity_count`, per week in the totals, which are then not `complete`) and when a left-out one holds a faster record, marks a run typed in by hand, gives dates and times in the runner's own zone beside UTC, returns an unknown climb as null, and counts planned workouts ticked done without a run apart from the totals (decisions § 3106). A session's pre-session check-in score (`checkin`, `{label, score}`) comes back from the session tools only while the runner has given health-data consent (decisions § 3041).
- **Plan writes (#1658, built, off).** `create_session_plan`, `update_session_plan` and `delete_session_plan` write only the runner's own personal plans (authored by them, in no club), never a club template or a coach's plan; an update or delete also refuses a plan the runner has shared publicly or attached to a class event, and creates are capped at 50 a day and 200 personal plans (§ 3042); through three database functions that check the live grant and the plan's owner and validate every block and item, naming the one that fails. An update changes only the fields sent, carries the `updated_at` Claude last read and is refused when the plan changed since; a retried create returns the first plan, an unknown field is refused by name, and a run or a lifting session with loads is refused as a session plan (§ 3110); a delete is a hard delete, as on web, and says how many logged sessions keep their history. Behind the off-by-default `mcp_plan_write` flag: off, the tools are not listed (decisions § 3042).
- **Food logging (#1659, #1672, built, off).** `log_food` adds one meal (1-20 entries: food name, meal, calories, macros, fibre, sugar, sodium, saturated fat, cholesterol, and whether the amounts are an estimate, which the web and phone diaries mark) to the runner's own food log at one time, default now, at most a day ahead and 30 days back, and answers with what was logged and the day's new totals. `update_food_entry` and `delete_food_entry` change or remove an entry the connector logged in the last 30 days, never one the runner logged, and return the arguments that undo it; undoing a delete logs the entry again with the product it came from. A name that mentions heart rate is not in what they return (decisions § 3368). Calories that cannot fit the macros are refused. Only with the runner's health-data consent, at most 100 entries a day, a retry with the same `request_id` returning the first meal instead of a second, also after the runner corrected its entries in the app, and the same `request_id` with another meal, or after the runner deleted the meal, refused, through database functions that check the live grant, the consent and every entry, naming the one that fails. Behind the off-by-default `mcp_food_write` flag and the food log read's `mcp_food_log` flag: unless both are on, the tools are not listed (decisions § 3044, § 3109).
- **Training writes (#1650, built, off).** `log_manual_run` adds a finished run, walk, hike, ride or stroller run the runner tells Claude about (date, distance, time, optional climb; no track or heart rate), saved like the app's Add run with the runner's default visibility, counted toward their challenges, at most 30 a day, a retry with the same `request_id` returning the first run instead of a second; `undo_manual_run` takes back a run the same app logged while nothing on it has changed, and `list_gym_workouts` says which workouts a connected app logged (`logged_by_connected_app`, decisions § 3384); `can_undo` on each run, gym workout and session says whether this app logged it and could take it back now, in any conversation (decisions § 3387); `draft_plan_change` works out a move, change, add, skip or unskip of one or several planned workouts and checks it against the app's load limits without touching the plan, `save_plan_change` saves that draft after the runner says yes (a coach's plan goes to the coach instead), and `undo_plan_change` puts the plan back exactly (decisions § 3113). `get_training_plan` now lists each workout's `workout_id` for it. Off behind the `mcp_training_write` flag until its sign-off (decisions § 3045).
- **Goals (#1672, read shipped with the connector, writes built, off).** `get_goals` reads the weekly distance goal, the other run goals and each active plan's goal race and target time. `set_goals`, behind `mcp_goal_write`, sets, changes or removes the weekly distance goal and run goals after the runner says yes, through the same `merge_my_settings` the app uses, refuses to overwrite a weekly figure changed since Claude read it, and answers how to undo each change. A plan's goal race and target time change only through the plan (decisions § 3119).
- **Readiness, training load, badges, streaks and challenges (#1684 P5.1 and P5.10, #1672 B6, built, off).** `get_training_load` gives the dashboard's readiness score and band with fitness, fatigue and form, today and for each of the 12 weeks before, only with the runner's health-data consent and never a heart rate. `list_badges_and_streaks` gives the badges by name and the current and best streak; `list_challenges` gives the runner's own progress and place in the challenges they joined, nobody else's. Apple Health, Health Connect, Strava and Garmin activities are left out: the reply says the figures may differ, a badge that rests on one is counted but not named, and a challenge one counts toward shows no progress. Off behind `mcp_training_load_read` until its sign-off (decisions § 3203).
- **Saved routes, off.** The name and distance of the runner's own routes, nothing else; rename one only the runner can see, or link a run to one, once the runner can let an app edit ([decisions § 3218](../architecture/decisions.md)).
- **Saved meals and recipes, off.** The runner's own, with one serving's calories, protein, carbs and fat, and logging one by the number of servings with the same entries the app writes. Only with health-data consent; a connected app can only ask to change or delete one, and the runner answers under Waiting for you ([decisions § 3228](../architecture/decisions.md)).
- **Asking to change what the runner entered (#1684 P3.3, built, off).** `request_gym_workout_edit` and `request_gym_workout_delete` ask; nothing changes until the runner approves it themselves, under Waiting for you or, for every request tool once `mcp_chat_question` is on (default off), on Threkir's own question in the chat, which shows only what the asking app can already read ([§ 3575](../architecture/decisions.md)). `list_waiting_changes` lists what the app still waits on, without the values. `request_food_entry_edit` and `request_food_entry_delete` ask the same of a food log entry the runner logged (#1684 P4.7, [§ 3284](../architecture/decisions.md)): they also need the food switches and health-data consent, the day's totals follow the runner's answer, and an approved delete goes to Recently deleted. `request_water_total` and `request_saved_meal_edit` do the same for a day's water and a saved meal or recipe, `request_saved_meal_delete` asks to delete a saved meal or recipe, which goes to Recently deleted once approved ([§ 3562](../architecture/decisions.md)), and `request_run_edit` for a run's title, notes, activity type and did-not-finish (#1684 P4.1, [§ 3248](../architecture/decisions.md)): Waiting for you shows before and after on web and phone, and a run changed on the phone meanwhile is not overwritten. `request_run_delete` asks to delete one run (#1684 P4.3, [§ 3281](../architecture/decisions.md)): once approved it leaves every list, total and public page at once and sits in Recently deleted, where the runner's undo brings it back; at most 10 runs a day. `request_gym_routine_edit` and `request_gym_routine_delete` do the same for a gym routine the runner made (#1684 P4.5c, [§ 3282](../architecture/decisions.md)); a shared, club or class routine is refused, and Waiting for you shows the exercises and sets before and after on web and phone. For a run the runner typed in, `request_run_edit` also asks to correct its distance, time or start (#1684 P4.2, [§ 3280](../architecture/decisions.md)): a recorded or imported run is refused by name, the app's pace and overlap checks apply, and records, plan ticks and challenges follow once the runner approves. Removing the app closes what it asked (decisions [§ 3221](../architecture/decisions.md), [§ 3235](../architecture/decisions.md)).
- **Threkir's own question in the chat (#1684 P3.3, built, off).** For a food log entry's edit or delete request, the connector can show the runner the request as a form in the chat and take their yes or no through the same approval as Waiting for you. Off twice over (`MCP_QUESTION_STATE_KEY` unset, `mcp_chat_question` off) until the owner's test run and the sign-off of the wording, which is written (consent page 5, the Privacy Policy, the health-data notice and the `connect-claude` guide; decisions § 3571, § 3572); the other request kinds still only wait. Because a yes there changes or deletes within the same call, both food tools carry `destructiveHint: true` and one description that is true with the question on or off: a change happens only after the runner approves, in the chat or in Threkir ([§ 3568](../architecture/decisions.md)). A change approved that way says so under Waiting for you, on web and the phone: below "Changed by <app>" the row reads "You said yes to this in the chat." (decisions § 3566). See `docs/testing/connector_question_spike.md`.
- **Follow-along session log (#1684 P4.6, built, off).** `log_session` adds a finished yoga, pilates, mobility or circuit session the runner did from one of their own session plans, behind `mcp_gym_log_write`: the assistant sends how many steps of each plan item were done and skipped, Threkir works out completed or partial, and the session shows like one followed in the app; `undo_gym_workout` takes it back. `request_session_edit` asks to correct its title, notes, start or length, and `request_session_delete` asks to delete it, both behind `mcp_own_data_write` and answered under Waiting for you; the steps themselves cannot be edited ([decisions § 3283](../architecture/decisions.md)).
- **Plan upkeep (#1684 P5.2, built, off).** `mark_planned_workout`, `pause_training_plan`, `resume_training_plan` and `rename_training_plan` do what the app's buttons do to the runner's own active or paused plan, a coach's included. What the app asks about first (unlinking a run, clearing a skip, moving weeks) is refused until the assistant sends what the runner agreed to. Nothing deletes a plan. Decisions § 3219.
- **Ending a plan is asked first (#1684, built, off).** `request_plan_end` stores a request under Waiting for you, and only the runner's own answer ends the plan as completed or abandoned: in Threkir on web or phone, after a confirm dialog, or on Threkir's own question in the chat when the app may read the plan's name. Nothing undoes an ended plan, so no call of a connected app ends one by itself. Needs `mcp_plan_upkeep`, `mcp_own_data_write` and the edit level; at most 5 a day. Decisions § 3579.
- **Races and goal times (#1684 P5.3, built, off).** `search_race_calendar` searches upcoming published races by name, place, distance and dates, at most 20 at a time, and says nothing about the runner. `draft_race_change` drafts a race added to the plan, a change to one, or a new goal time, which re-paces the workouts still to come exactly as the plan editor does. It is checked, saved and undone with `save_plan_change` and `undo_plan_change`. A change that needs the plan built again is refused and left to the runner. Decisions § 3229.
- **Water (#1684 P5.6, built, off).** `add_water` puts an amount in ml or US fl oz on one of the runner's days, once per request, and `correct_added_water` changes or takes back what that app added. A whole day's total holds the runner's own taps, so an app can only ask to change it (§ 3235). Taps waiting on an offline phone still count ([decisions § 3227](../architecture/decisions.md)).
- **Nutrition plan and body weight (#1684 P5.8, built, off).** `get_nutrition_plan` reads the plan the runner follows; `set_nutrition_plan` saves one with the fields and bounds of the app's plan form for a runner who follows none, and they follow it from today; a plan the runner already follows, or one set to start later, is never changed or replaced from a connected app. `log_body_weight` saves a weight the runner states, in kg or lb, exactly as Settings, Body metrics does, so the day's targets follow it; it is save only: no tool reads a weight, and no reply or error repeats one. Behind `mcp_food_log` and `mcp_food_write`, with health-data consent ([decisions § 3285](../architecture/decisions.md)).

- **Display settings (#1684 P5.9, built, off).** Behind `mcp_settings`: `list_settings` reads five display settings (distance unit, pace format, weight unit, first day of the week, default activity), and `request_setting_change` asks the runner to approve a new value for one, which they answer and can undo under Waiting for you. An approved or undone setting shows at once on web and the phone, with no reload or relaunch (decisions § 3330). On web the runner's other open tabs follow too, as they do for a change made on the settings pages (decisions § 3559). Privacy, sharing, safety, notifications, health and account settings are refused by name (decisions § 3269).
- **Run titles and notes (#1684 P4.1b, built, off).** Behind `mcp_run_notes`, and a choice the runner makes for each connected app, off by default, on the consent page and in Connected apps: `list_run_notes` returns the titles and notes the runner wrote on their own runs, newest first, marked as quoted text and never as instructions. A title or note that mentions heart rate is held back and the reply says how many were; runs from HealthKit, Health Connect, Strava and Garmin are left out. While the switch or the app's choice is off the tool answers one fixed sentence and nothing of a title or note, in replies and errors alike. Connecting the app again never turns the choice on, removing the app clears it, and the data export carries it. A change to a title or note still only goes through `request_run_edit`, which names the fields and never their values; Threkir's own question in the chat is not built yet (decisions § 3550).
- **Shoes and bikes (#1684 P5.4, built, off).** Behind `mcp_gear`: `list_gear` reads the runner's shoes and bikes with the distance each has covered, and `add_gear` adds one the runner described after they say yes. Behind `mcp_gear_edit` as well, and only for an app the runner gave the editing level: `retire_gear` retires one or brings it back, and `tag_run_gear` puts one on, or takes it off, one of the runner's own runs. The distance is the app's rollup less activities from other services, which a connected app never receives; an item that carries one says only that some runs are left out, and otherwise the figure equals the app's and moves as it does for a tag made in the app. Deleting an item, its notes and the default for new runs stay in the app (decisions § 3198).
- **Seeing and undoing what Claude changed (#1672 J4, C8).** The plan page lists each change a connected app saved, named with the app ("Made with Claude") and shown as before and after lines, with Undo; an undo refused because a workout was done or changed since says which and why. A draft not yet saved shows what would change and can be discarded. A whole plan Claude drafts waits on the Plans page as a card with every warning and every plan it would end, and only **Start plan** there starts it: a yes in the chat is reported by Claude and cannot be checked. The AI Coach sees the last two weeks of these changes, so it does not take them for the runner's own (decisions § 3113).
- **Call ceiling.** Every tool call spends one call of a per-user budget, 30 a minute and 1000 a UTC day; over it, Claude is told how long to wait, and a limiter that cannot be asked refuses the call (decisions § 3043).
- **Sign-in.** Supabase Auth's OAuth 2.1 server is the authorization server: Claude registers itself, sends the runner to sign in, and Auth hands the request to the web **consent screen** at `/oauth/consent`. The screen names the assistant, says in plain words what it can see and what it cannot, and offers Allow or Deny; a signed-out runner signs in first and comes back to the same request (decisions § 3032).
- **Connected apps.** A card in Settings → Integrations lists every assistant the runner has approved, one row per app with the newest date and how many places it is connected from, and removing it revokes every one. Connecting an app emails the runner, naming it, what it can do and where to remove it (`security_email` `app_connected`). A help guide, `/help/connect-claude`, walks through connecting, what Claude can and cannot see, and disconnecting. The function checks every token with Auth, so a revoked connection stops on its next call rather than when its token expires. With `connected_app_levels` on (off in production, decisions § 3216), the consent screen and each row also carry how much that app may change: read only, add new things, or add, edit and delete.
- **Plugin (#1650, optional).** A Claude plugin at `integrations/claude/threkir-training/` bundles five skills with a pointer to the same connector URL: a weekly training review (`get_weekly_totals`, `list_recent_runs`, `get_training_plan`, `list_workout_sessions`; the last full week when asked on the first day of a new one, the real planned, done, missed and skipped sessions, running apart from rides and walks, and the app's four-week load rule) and a race-week taper check (`list_upcoming_races`, `get_training_plan` over the whole plan and the days to the race, `get_weekly_totals`), which may draft a change with `draft_plan_change` and saves it only after the runner says yes. Three more write, one change at a time after the runner's yes (#1684 P5.11, decisions § 3249): log a workout (`log_gym_workout` or `log_manual_run`, after reading the day so nothing is logged twice, asking for what is missing, one `request_id` kept for a retry), fix a mistake (`undo_gym_workout`, `update_food_entry`, `delete_food_entry`, `correct_added_water`, `undo_plan_change` at once; `request_gym_workout_edit`, `request_gym_workout_delete`, `request_water_total` and `request_saved_meal_edit` only ask, and the skill says the change waits under Waiting for you; a run cannot be removed from here) and a weekly tidy-up (reads the week's plan, runs, gym workouts, food and water, lists likely duplicates, unticked workouts and days without water, then offers each fix in turn, never in bulk). All five answer in plain words, give no medical advice, and say when Apple Health, Health Connect, Strava or Garmin runs are missing from the totals. One folder installs in Claude on the web, desktop and mobile, in Cowork and in Claude Code; it is a separate directory submission from the connector. `scripts/check_claude_plugin.mjs` fails CI when a skill names a tool no file in `functions/mcp/` registers; it reads every registration rather than a list of verbs, and also fails on a backticked field or value those files never use. Owner steps (connector URL, license, submission) in [integrations/claude/README.md](../../integrations/claude/README.md) (decisions § 3049).
- **Tool list for the directory listing (#1684 P6.4).** `node scripts/gen_claude_tool_list.mjs` writes `integrations/claude/tools.json` and `integrations/claude/TOOLS.md` from the server itself: every tool, the switches it needs, and whether it is live for everyone, on for testers or switched off. Its `--check` (the `parity-matrix` job) and `mcp/tool_list.test.ts` fail when the files and the server or the production switches disagree ([decisions § 3554](../architecture/decisions.md)).
- **Live, with writes off.** `MCP_CONNECTOR_ENABLED` is on in production after the owner + CISO + counsel sign-off; with it unset every path of the function is a 404. The food log and every write tool stay off behind their own flags ([deployment.md § Claude connector](../ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off)). The privacy policy names what a connected assistant can read.

**Done when:**
- From a real Claude client, adding the connector reaches the consent screen, Deny returns to Claude with nothing granted, and Allow lists the tools.
- The connection shows on Connected apps, and revoking it there makes the next tool call fail.
- No tool returns another user's data, a GPS track or a health-platform run.
- A write only touches the runner's own personal plans, and never one that is public or that a class follows.

---

## Session plan block rounds and rests

**Phase:** 4 (shipped) | **Platform:** Web (editor, runner), Android + iOS twin (read, runner) | **Parity:** [see matrix](parity.md) | **Issue:** #1654

**Why:** a circuit (eight moves, 45 s on, 15 s rest, two rounds) used to be typed out by hand, with fake "Rest" holds and the block copied per round, so one changed move meant two edits and adherence scored the rests as exercises.

**Spec:**

- A block has **rounds** (1-10), a rest between moves and a rest between rounds (which falls back to the rest between moves; 0 means none). `rest` is also an item kind of its own, with a duration and no name.
- The engine (`session_steps`, web ↔ mobile) unrolls the rounds and inserts the rests; the runner shows "Round 2 of 3" and counts a rest down with the next move named. The event page and the share page list every step through `session_step_label`; the plan page and the runner show each movement once, with its rounds, from `session_outline`.
- On the phone the player follows the Audio cues and Vibration cues switches. With the voice off, start, rest, switch sides and done each have their own vibration, and the screen says Hold, Rest or Switch sides in words.
- Adherence counts no rest step or rest result, so skipping every rest still completes a session, and the gym log gets no set for a rest.
- Adopting a club template keeps its rounds and rests.

**Done when:**
- A two-round circuit with rests is written once and plays as two rounds with the rests in place on web and mobile.
- Skipping only rests still marks the session completed.

---

**Repeats inside a movement (issue #1690, decisions § 3231):** the player on web and phone runs a movement's `repeats`, the rest between them and its side switches, and says "Repeat 2 of 3". No screen can set them yet.

## Resume an unfinished session

**Phase:** 4 (built) | **Platform:** Web, Android + iOS twin (runner) | **Parity:** [see matrix](parity.md) | **Issue:** #1655

**Why:** a killed app or a reloaded tab restarted a follow-along session at step 1 and lost the steps already done.

**Spec:**

- The runner keeps one in-progress record per user on the device (web `localStorage`, mobile `SharedPreferences`), written after every step and every 5 s while a step counts. Its shape is one parity pair, `session_resume`, and a damaged record is discarded whole.
- Opening the plan asks "Resume <plan> at step N?": **Resume** re-enters that step waiting for Start, never mid-countdown; **Save as partial** logs a partial workout from the results so far; **Discard** is held for the undo window.
- The logged duration is the time actually spent, start to finish minus pauses and the gap before a resume, not the plan's estimate.
- That duration feeds the day's "base + exercise" calorie goal at the session's discipline, not a lifting session's: both runners copy the plan's discipline onto the workout as `session_discipline`, and the `exercise_calories` pair charges it at its 2024 Compendium MET (yoga 2.3, vinyasa 2.7, power yoga 4.0, Pilates 2.8, stretching 2.3, HIIT or strength 5.0; a blank or unknown discipline, and every session logged before this, 3.5), on web, Android and iOS (decisions § 3047).
- The record is cleared when the account signs out, since it can hold a check-in score (decisions § 3040).
- End session offers **Stop for now**, which keeps the session on the device and logs nothing (issue #1689, decisions § 3669).
- A movement skipped, not reached or partly done can be done from the end summary before saving; closing the app in the middle of that resumes in the middle of it (decisions § 3669).

**Done when:**
- A session killed at step 5 offers to resume at step 5 on web and mobile, and the logged workout keeps steps 1-4.
- One person's unfinished session is never offered to another account on the same device.

## Pre-session check-in

**Phase:** 4 (built) | **Platform:** Web (editor, runner), Android + iOS twin (runner) | **Parity:** [see matrix](parity.md) | **Issue:** #1656

**Why:** a rehab or prehab routine wants one number before the session ("How does your back feel?") that trends over time, which free-text notes cannot do.

**Spec:**

- A plan can ask a 0-10 check-in question (the editor's "Ask a check-in before starting" toggle). Start on such a plan shows the question, eleven choices, the last score for the plan, Start and Skip.
- The score is logged with the workout, question copied, as `gym_workouts.metadata.session_checkin`.
- It is health data, so it is asked, stored and shared only with health-data consent: without it the prompt is not shown, a trigger strips the score from any write, withdrawing consent erases every stored score, and the Claude connector returns it only with consent (decisions § 3041).

**Done when:**
- A plan with a check-in asks it before Start on web and mobile and the score shows on the logged session.
- A runner without health-data consent is never asked and no score is stored.

---

## AI Coach

**Phase:** 3 (shipped) | **Platform:** Web | **Parity:** [see matrix](parity.md#ai-coach)

**Why:** Runners want a "second opinion" on their plan adherence without hiring a human coach. The coach is grounded in the user's actual data (plan, recent runs, settings) and deliberately scoped to avoid liability (no plan generation, no medical/nutrition advice).

**Spec:**

Chat surface delivered two ways: as a conversation pinned at the top of Messages, at `/messages/coach` (with a plan switcher when the user has more than one plan and a configurable run-window selector) and embedded inline anywhere it's contextually useful (today: a deep-link card on `/plans/[id]`). The reusable component is `CoachChat.svelte`. The server endpoint at `/api/coach/+server.ts` sends the user's active or selected training plan, the last N runs (user-chosen, default 20, capped at 100), and profile/preferences as cached context, then returns the assistant turn. Two prompt-cache breakpoints (system prompt + context dump) keep repeat turns cheap.

**A conversation in Messages (issue #1215 Phase 1, decisions § 2227):** the Coach has no sidebar row; it is the pinned top row of the Messages inbox on web and mobile, which a runner can unpin (sorted among their conversations by its latest message) or hide, free on every tier (`messages_coach_row`). The tables stay separate and the AI never joins a conversation with a person. The row quotes the newest Coach message only once the runner has consented to the Coach; every Coach message carries an avatar and an "AI" tag (EU AI Act Art. 50). `/coach` redirects into Messages with its query kept. Behaviour reference: [direct_messages.md § The AI Coach in the inbox](../features/direct_messages.md#the-ai-coach-in-the-inbox).

**Plan changes from the chat (web, issue #1213, decisions § 2230):** asked to move, skip, ease or add a little to the plan, the Coach answers with an Adjust my plan link, and on web the chat shows the suggested change as a card under the reply: a before/after diff, graded for load, with **Apply** and **Discard**. Nothing changes until Apply, which saves every change in one transaction. When the change eases or builds whole weeks and more blocks are queued in the season, the runner picks This block only or This block and the following blocks. On mobile the link opens the plan page on web. Behind the AI plan edit flags (default off); behaviour reference: [training.md § AI plan edits](../features/training.md#ai-plan-edits-web).

**Provider switch:** `COACH_PROVIDER` selects the backend. Default `anthropic` uses Claude with prompt caching (production). Setting `COACH_PROVIDER=openai` routes to any OpenAI-compatible `/v1/chat/completions` endpoint (`OPENAI_BASE_URL`, `OPENAI_API_KEY`, `OPENAI_MODEL`). The default base URL `http://localhost:11434/v1` matches a local Ollama install, so contributors can iterate on prompt + UI changes without burning tokens. The wire format from the endpoint is identical regardless of provider.

**Grounding strip:** Above the chat, a "Grounded in:" row shows what `buildContext()` actually loaded — plan name + week count, run count, HR-zones-loaded indicator, weekly-mileage goal — so the user can see exactly what the model has in front of it before asking. The runs-count chip is a `<select>` (10 / 20 / 50 / 100) that updates the limit on the next message.

**On a phone and in a short window (web):** where the screen is at most 75rem wide (the chat column has no room for the list beside it: a phone, a tablet, a 1024 × 768 window) or 38rem tall (a phone on its side, a 1366 × 768 window at 150 % text), the chat's log stops being its own scroller: the page scrolls as one, the composer stays at the foot of the screen, and the usage line and Guided runs follow the conversation. Where the screen is taller than that and the chat column at least 15.5rem wide, the chat's own header stays at the top. The chat list opens above the conversation instead of beside it, and closes when a chat is chosen. In a wider window between 38rem and 47rem tall (a laptop's browser at 1280 × 650 or 1280 × 720) the log keeps its own scroller, and Guided runs shows only its heading and the link to the library. Held by `tests-e2e/coach/large-text-conversation.spec.ts`.

**Personality tones:** The `coach_personality` user setting (`supportive` / `drill_sergeant` / `analytical`) injects a tone override into the system prompt. Default is `supportive`.

**Usage limits:** Free users get 2 messages per user per day, Pro users get 10 — both enforced server-side by the same `increment_coach_usage` RPC + `usedToday > TIER_LIMITS[tier].dailyLimit` gate; only the resolved cap differs by tier. The UI shows "N of M messages remaining today" for both tiers, plus a "priority context window" note on Pro. `BYPASS_PAYWALL=true` skips the limit entirely in dev.

**Conversation history (cross-device):** Messages persist to `coach_messages` (RLS owner-only, scoped per `user × plan`). "Start new" archives the current thread by setting `archived_at = now()` rather than deleting; the sidebar lists each archive titled by its first user message and lets the runner view (read-only) or delete an archive. Pre-existing localStorage threads migrate once on first read and the legacy key is removed.

**Streaming + markdown:** The endpoint emits Server-Sent Events; the client renders tokens as they arrive into the assistant bubble. A bouncing-dot indicator runs while waiting for the first token and persists across reload mid-stream via a Realtime subscription on `coach_messages`. The chat follows the reply down only while the reader is at the bottom; scrolling up to read holds the position, and a **Jump to latest** button appears when more text arrives below. Sending a message always scrolls down. Replies render through `marked` + `DOMPurify` so lists, **bold**, code, and links work. The system prompt instructs Claude to format references to specific runs as markdown links pointing to `/runs/<id>`, constrained to runs actually in the context.

**Inline bubble actions:** Hover a message to reveal copy (both roles), regenerate (assistant), edit-and-resend (user — inline textarea), and thumbs-up / thumbs-down (assistant). Reactions persist via column-level UPDATE on `coach_messages.reaction`; `content` and `role` are immutable to clients (column-level GRANT enforcement). Regenerate / edit pass `mode` + `anchor_message_id` to the server, which truncates the active thread from the anchor onward and re-runs without duplicating user messages. If the old messages cannot be removed, the server refuses with a 409 before it stores or asks anything, and the message is not counted.

**Retrying a question:** Web and mobile send an id with each question and repeat it on a retry, so a dropped connection never gives two answers (decisions § 3653). A retry while the first request is still answering shows the typing dots and waits for that answer; after about 50 seconds without one it offers Retry again. Typing the unanswered question again does the same as Retry.

**Unread conversation:** Sending is held on web and mobile until the conversation has been read, with an error and Retry when the read failed and the draft kept.

**What the coach does:**
- Critique adherence (hitting planned sessions, mileage, pace targets)
- Answer "should I run today?" questions using plan + recent runs
- Explain what a workout is designed to achieve
- Flag red flags (missed sessions, pace drift, back-to-back hard days)
- Use runner context (age, HR zones, weekly goal) when available

**What the coach refuses:**
- Prescribing new plans or rewriting existing ones
- Medical advice (redirects to doctor/physio)
- Nutrition prescriptions
- Inventing stats not in the context

See `decisions.md #12` for the rationale.

**Done when:**
- Coach responds within 3 seconds on a warm cache
- Personality tone is audibly different across the three presets
- Free-user usage limit rejects at the 11th message with "upgrade to Pro or come back tomorrow" copy
- Pro users see no rate-limit message regardless of send count
- Context includes the user's plan and last 20 runs

---

## One-off donations

**Phase:** 3 (shipped) | **Platform:** Web | **Parity:** [see matrix](parity.md#paywall-and-funding)

**Why:** A chunk of users want to support the project without committing to a recurring subscription. Keeping a one-off "Donate" button on the upgrade page next to the Pro plan lets them chip in without friction. See [decisions.md § 23](../architecture/decisions.md#23-pro-tier-reintroduced-at-999mo-alongside-one-off-donations) for why the prior transparent-funding page was simplified.

**Spec:**

The `/settings/upgrade` page shows a single Donate card below the Pro plan card:

- A short headline + one sentence of copy.
- A single "Donate" button that opens a Stripe Payment Link from the `PUBLIC_DONATE_URL` build secret. The card, the hero's donation sentence and the `/compare` footer's donate link all render only when that secret holds a valid `donate.stripe.com` / `buy.stripe.com` link (decisions § 2217).
- No in-app amount picker, no recurring option, no progress bars, no cost breakdown.

The `monthly_funding` table stays in the schema but is no longer read by the page. If transparent funding ever returns as a marketing angle, reviving it is a one-page revert — history is preserved in git.

**Done when:**
- Clicking Donate opens the Stripe Payment Link in a new tab; with no link configured, no donate affordance renders anywhere.
- Pro users see the same Donate card (a subscription doesn't preclude one-offs).
- No references to `monthly_funding` remain on the upgrade page.

---

## Meal plans and day adherence (nutrition programming P1)

**Phase:** 4 (P1 shipped web) | **Platform:** Web (mobile is P4) | **Parity:** [see matrix](parity.md)

**Why:** Runners who already log food hand-tune the computed calorie target; a prescribed plan with a "did I hit it" verdict is the structured version of that behaviour, and P1's uptake is the signal that decides whether the professional console (P3) is built. Full design: [nutrition_programming.md](../features/nutrition_programming.md); decisions: [§ 1922](../architecture/decisions.md).

**Spec:**

- A plan is a name, a goal phase, a daily calorie target with optional protein / carbs / fat, and an optional training-day override for calories and carbs.
- Following a plan from today makes it govern every day until stopped; on a governed day `/nutrition`'s rings use the plan's numbers instead of the computed target, the training override applies on a day a run or gym session is logged (and the overridden targets are withheld when that day's workouts could not be read), and the card names the plan.
- The adherence panel judges each prescribed macro met / under / over — ceilings (calories, fat) at up to +10 %, floors (protein, carbs) from −10 % — and the day on target / off target, or partial when under half the calories were logged. Glyph and label carry each verdict, never colour alone.
- Everything self-hides until a plan exists. Before then the only entry is Save as plan (seeded from the rest-day target) or, without body metrics, a blank plan.
- `/nutrition/plans/[id]` follows, stops following (today reverts to the computed target), edits, and deletes behind a confirm; deleting never touches the food diary.

**Done when:**
- A plan built and followed today seeds today's rings and shows the panel; stopping removes both.
- A past governed day is judged against the plan it was lived under; a day before the plan started shows no panel.
- A failed plan read shows the load error, never the computed target in its place.
- Plans and assignments are in the Art 20 export and erased with the account.

---

## Custom dialogs and toast system

**Phase:** 3 (shipped) | **Platform:** Web | **Parity:** not in matrix — shared-UI infrastructure, not a user-facing feature row.

**Why:** Browser `confirm()`/`alert()`/`prompt()` are unstyled, block the main thread, and break the app's visual language.

**Spec:**

- `ConfirmDialog.svelte` — styled modal for destructive-action confirmations. Focus trap, escape-to-dismiss, configurable title/message/buttons. Resolves a promise so callers can `await` it.
- `ToastContainer.svelte` + `toast.svelte.ts` — corner notification stack for transient success/error/info messages. Auto-dismiss with configurable duration.
- `UndoBar.svelte` + `undo.svelte.ts` / `core/undo_queue.ts` (web) and `widgets/undo_bar.dart` / `undo_queue.dart` (mobile) — the **alternative** to a confirm for reversible destructive actions. The row leaves the list at once while the server mutation is *deferred* for the `undo_window_s` window, so Undo cancels a pending timer instead of compensating for a completed delete. One slot; the window commits on expiry, dismiss, a second destruction, or (web only) a navigation. Adopted on the same seven deletes on both platforms: the food-log entry, route condition report, run comment/reply, notification dismiss (single row or a collapsed group), route review, course marker, and gear wear-log observation. Mobile hosts the offer in a root `Overlay` entry rather than a `SnackBar`, because a snack bar under a modal barrier is dropped from the semantics tree entirely. Rule + when to keep the confirm instead: [conventions.md § Destructive actions](../architecture/conventions.md).

Used across: account deletion, run deletion, club leave, event cancel, RSVP changes, and all server-error feedback.

**Done when:**
- No `window.confirm()`, `window.alert()`, or `window.prompt()` calls remain in the codebase
- Toast messages appear for all save/delete/error actions
- Dialogs are keyboard-accessible

---

## Exercise demonstrations

A moving figure and a how-to text (set up, steps, what to feel, what to avoid, an easier version, sides) for a movement in the session player, on web and phone, matched to the movement by exact name. Built for 22 movements (21 drawings): the first routine and seven more from the official routines and behind the default-off `exercise_demos` switch until a qualified person has checked the form (issue #1692, decisions § 3292, [exercise_demos.md](../features/exercise_demos.md)).

## Competitor-parity features (backlog — not yet in a phase)

These are stubs. Each closes a gap against a specific competitor (see `docs/product/competitors.md`) and is listed with its sizing + open decisions in `docs/product/roadmap.md § Competitor-parity backlog`. Flesh each one out on delivery — do **not** treat the stubs below as a spec.

### Training plan runner
**Closes:** Runna, Garmin Coach.
**Stub:** plan → weeks → workouts data model (already partially sketched in `roadmap.md § Premium tier`); web plan editor; "today's workout" dashboard card; execution loop in the run screen; auto-match planned vs actual.

### External platform sync (OAuth)
**Closes:** Strava, Garmin Connect, Apple Health, Health Connect, RunSignUp. (parkrun was here until its scraped import was removed, [decisions § 2467](../architecture/decisions.md).)
**Stub:** one OAuth Edge Function per provider with token refresh, webhook or polling ingest, bidirectional for Strava. Garmin Connect is gated on business approval — do not block on it.

### Segments + leaderboards
**Closes:** Strava.
**Stub:** user-authored GPS segments; PostGIS line-matching RPC invoked on run insert to produce `segment_efforts`; weekly + all-time boards per segment; KOM/CR equivalent per segment.
**Head-to-head:** any segment, route segment or route can be compared with a mutual-follow friend on a share card; see [Head-to-head card](#head-to-head-card).

### Heatmap / popular-route discovery
**Closes:** Strava, Komoot.
**Stub:** anonymised GPS aggregation into raster or vector tiles served from CDN. Privacy default is opt-out (user data included unless they toggle off) — this is the decision knob worth re-litigating before shipping.
**Shipped (web):** two distinct surfaces. (1) The community "where people run" heatmap on `/routes/heatmap` (public-routes-only, PostGIS RPC). Beyond the raw heat blob it now works as a **route browser** laid out as a results sidebar beside the map (search + a **Filters** popover + a scrollable results list — nothing floats over the map). The Filters popover holds the lens (`popular` / `official` / `friends` / `featured` / `hidden_gems` → `discoverable_routes_in_bbox`'s `p_filter`; official routes, published by a verified club's owner or admin, rank first, at most a quarter of the viewport ahead of community routes and carry the Official badge, decisions § 2228), **multi-select race-distance bands** (5K / 10K / Half / Marathon / Ultra, combinable in any permutation, filtered server-side via the parallel `p_dist_min[]`/`p_dist_max[]` bound arrays), and the heat/clubs layer toggles, with an active-filter badge + Reset. The route pins cluster (MapLibre native) so a dense area is one count bubble instead of an unclickable pile; list rows carry a distance-band badge; the **density heat layer is off by default** (opt-in via Filters → Heat — it traces each route's path, which fights the hidden-until-hover model, and its points aren't fetched until enabled, so the default view does zero heat compute). **Route lines are hidden by default** — hovering a route's map dot *or* its list row reveals just that one route's line plus a halo on its dot and tints the matching row (synchronized hover), rather than drawing every nearby route at once. Clicking still opens the route everywhere, so touch (no hover) loses nothing. Pins that share (or nearly share) a start collapse into a cluster, and hovering one (or hovering an overlapping stack past the cluster zoom) opens a **list popup** of those routes so you can pick — overlapping starts can't be zoomed apart, so the list is the only way to reach them. A **keep-on-map / pin** affordance (a pin button on each list row, a "Keep on map" button in the route popup, "Clear N kept" in the header) draws a route's line in violet and keeps it visible across pan + filter changes so you can compare several at once; only pinned routes are fetched, so the default view stays zero-cost. `friends` shows public routes *created by* people you follow (no retained run↔route link exists for "run by friends"); `hidden_gems` shows un-run public routes past a 1 km sanity floor. **Mobile** has since moved both heatmaps onto Explore's Heat layer (`widgets/explore_heat.dart`, decisions § 2966; keep-on-map and the race-distance bands went with the old screen); the routes heatmap screen (byte-identical twin) mirrored the full browser — lens + race-distance band filters, clustered pins, tap-to-preview, the cluster list (tap → sheet), and keep-on-map — adapted for touch (decisions § 102). (2) A **personal** run-track heatmap on `/runs/heatmap` (persona-hunt #53) — a Strava-style map of the signed-in runner's OWN tracks, aggregated client-side from their own Storage blobs via the pure `run_heatmap.ts` grid-weighting helper. Owner-only data path, no cross-user aggregation, so the opt-out privacy knob above doesn't apply to it.

### Trail / offline navigation
**Closes:** AllTrails, Komoot.
**Shipped**, so not a stub: turn-by-turn voice cues and a next-turn arrow on the phone, offline map packs along a saved route, and route-condition reports (graded and time-stamped; upvotes were not built). See [trail_navigation.md](../features/trail_navigation.md).

### Social graph
**Closes:** Strava, Nike Run Club.
**Stub:** `follows` table; activity feed of people you follow; kudos (one-tap); threaded comments on runs; per-user privacy zones that blur start/end within radius.
**Shipped (web, Android + iOS):** 1:1 **direct messages** (persona #55) — `/messages` on web, the Messages inbox + conversation screens on mobile (decisions § 1916), gated on the follow graph + blocks, with a `message` notification. Either side can block from inside the conversation. Realtime delivery + a non-follower "message requests" inbox are deferred; both platforms poll an open inbox (30 s) and conversation (10 s) instead ([direct_messages.md](../features/direct_messages.md)).

**Shipped behind the default-off `group_messages` flag (web, Android + iOS):** group conversations (issue #1365, [group_messages.md](../features/group_messages.md), decisions § 2461 / § 2463 / § 2468): invite-only groups of up to 32 people from your follow graph, invitations under Requests, a thread with sender names, rename lines, mute, leave and per-group drafts, and a members sheet for invites, roles, ownership hand-over and removal. The 1:1 tools (edit, unsend, reactions, photos, report) work inside a group. Realtime and club channels are later slices.

### Gear tracking
**Closes:** Strava, Garmin.
**Stub:** shoes and bikes as `gear` rows; `run_gear` link table; auto-compute total mileage; retirement reminder at user-chosen threshold (default 500 mi for shoes).

### Photos on runs and routes
**Closes:** Strava, AllTrails.
**Stub:** multi-photo upload, attached either by timestamp match against the GPS track or explicit map pin; server-side thumbnailing via Edge Function or Supabase image-transform; cap at 10 photos per run in v1.

### Audio-coached / guided runs
**Closes:** Nike Run Club.
**Stub:** a library of `audio_workouts` (recorded MP3 coaching + structured intervals); downloaded to device on start; integrated into the run recorder's audio-cue layer. v1 can be TTS-only if voice talent budget is a blocker.

### Race calendar + results import
**Closes:** Garmin, Runna.
**Stub:** `races` table seeded from RunSignUp listings; discovery by location; "register" deep-links to the organiser's page; auto-match recorded runs on race day to produce a result entry.

### Advanced analytics
**Closes:** Garmin, Runna.
**Stub:** VDOT computed from recent races; Banister-style training-load / fitness / freshness curves; race-time predictor for 5k/10k/half/full from VDOT; weekly and monthly drill-downs on the web dashboard. No new tables — all derived from `runs`.

### Premium billing
**Closes:** All (any monetised feature needs this).
**Stub:** Stripe Checkout flow, webhook handler Edge Function, `stripe_customer_id` + `stripe_subscription_id` on `user_profiles`; `SubscriptionTier` already exists client-side; customer portal link in Settings; middleware that gates premium features cleanly (not hardcoded checks per screen).

---

*Last updated: 2026-06-14*
