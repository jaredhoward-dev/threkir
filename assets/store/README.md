# Store screenshots

The Play and App Store screenshots are made from the real app on seeded demo data, not by hand (issue #1375). There are two stages: CI captures the app's screens, and a renderer composes the captioned panels from those captures.

## 1. Capture (CI: Android emulator and iOS simulator)

`.github/workflows/store-screenshots.yml` runs on demand (Actions → Store screenshots → Run workflow) and on any PR that touches this pipeline. Its `capture` job makes the Play set on an Android emulator and its `capture-ios` job makes the App Store set on an iOS simulator, from the same suite. The Android job does the following:

1. Starts the local Supabase stack (`.github/actions/start-supabase`) and loads `demo/store_demo_seed.sql`. That file creates a dedicated demo account (`store-demo@threkir.test`, "Sam Rivera") on the free tier with health-data consent and no sex set, an active plan for the fictional Wrenfield Half Marathon and a coach thread on that plan. It also holds a private yoga session plan, "Runner's yoga: hips and hamstrings" (seven movements, four of them per side, so eleven steps), for the session-plan panel. The gym-routine panel's routine ("Runner strength A": four exercises of three planned sets each, `demoRoutineExercises` in `demo_data.dart`, sized so every card fits on the screen) is not in the SQL: the suite writes it into the device's routine store with `LocalRoutineStore.createLocal`, the path the routine editor takes, pushes it to the local stack (an unsynced routine's screen opens with a banner saying so) and deletes it from both after the capture (and any copy an earlier run left first). The weights shown are targets the runner set, never lifts the app claims were done. For the club panel the file seeds five fictional members (no password; they never sign in) and a public club, "Wrenfield Harriers", that the demo runner belongs to, with its next event (Saturday's long run, two days out, five going) and three posts from the other members. For the park-course panel it seeds a fictional park, "Wrenfield Common", whose one course is laid on the hero run's loop (`hero_route.dart` every 200 m, so the map draws a real line under a made-up name), with a board of five public runs by the other members, placed this season in the park's timezone so a capture on 1 January still has one. Re-running the file deletes and rewrites both. Free, because the listing says the analysis is not locked, so nothing in it may come from a paid state; consent, because per-point heart rate is kept only with it. The plan is what the app's generator writes for that profile and a 1:45:00 half with no recent 5K (a female profile would take a 3% slower pace calibration): VDOT 42.64 (`vdotFromRace`), tempo 4:50/km (Daniels' threshold pace at that VDOT) and the other paces `resolveTrainingPaces` gives for that goal. Its latest quality session before today is a 10K tune-up. Every date is relative to the run day, so a capture made on any day shows today in week 6 of 12 with the race six weeks out. The plan's Monday-to-Saturday sessions are rotated so that today is always the tempo (Sunday stays the long run, and on a Sunday today is the long run), because the Today panel's caption promises a run one tap away and a rest day would contradict it. `demoSlotFor` in `demo_data.dart` is the same rotation. No session is ticked off by hand: the app pushes a run for every past session and the server's run-to-workout matcher links each one, as it does for a real runner. A hand tick on top of a run counts the session twice in the week's distance.
2. Boots an API 34 Pixel 6 emulator and runs `apps/mobile_android/integration_test/store/store_screenshots_capture.dart` with `flutter drive --profile` through `capture.sh`, which also works by hand against any booted device and local stack. The suite does the following:
   - writes six weeks of base running and the plan's runs into the device's run store (`demo_data.dart`). Without the base, five weeks of history from nothing reads as heavy fatigue on Today's readiness line. Two runs are written by hand rather than from the session's target:
     - the hero run, the most recent run that is not a long run: one counter-clockwise lap of Central Park's full loop of drives from Columbus Circle (6.1 miles; 9.76 km traced), over a real line and real elevations (`hero_route.dart`, below). It is run at an even effort that tires a little, so raw pace fades up Harlem Hill in the sixth km while the grade-adjusted pace holds, and it carries a heart rate on every point;
     - the 10K tune-up, raced in 47:50, which the Race-time predictor anchors on, so its Half row reads 1:45:19. The coach thread quotes that tune-up and a 1:45 to 1:46 half.

     `apps/mobile_android/test/store_demo_hero_run_test.dart` pins what the app makes of both, through the run detail's and the predictor's own helpers: a positive raw split with an even grade-adjusted one, the slowest km being the climb and at least 30 s/km slower raw than grade-adjusted, heart rate in all five zones, and the predicted half on every weekday a capture can run.
   - starts the real `main()`, which signs in through the app's own dev auto-login (loopback only)
   - waits for every seeded run to reach the server (and fails if the device holds a different number of runs), and for Today to show today's session with no "missed" prompt, which it does once the plan re-reads after the server linked the runs
   - records a run in progress for the live-run panel: it replaces the app's location platform with `ScriptedLocation` (`scripted_location.dart`, the one location source the App Preview below records on too), which walks the hero route at 3 m/s from its first listener: the start at once, then one fix a second in real time, each with the heading of the stretch it is on. It then opens the Run page, taps Start and lets the real recorder run for 185 s. The fixes are the same on the emulator and the simulator, so no `adb emu geo fix` or `simctl location` is needed. As in the App Preview, the Run page is pushed with a recorder that reads only that stream, since the emulator's own satellite fixes would otherwise win the recorder's source arbitration. Start still asks for the Run page's runtime permissions, each a system dialog the test cannot answer, so on Android the suite prints `THREKIR_GRANT_RUN_PERMISSIONS` before opening it, `capture.sh` grants them with `pm grant`, and the suite waits until they read granted. On iOS `capture.sh` grants location and motion with `simctl privacy` before the app launches (`store_grant_ios_permissions` in `drive_env.sh`, installing the prebuilt app first), because granting motion terminates a running app. The run is never finished: closing the page checkpoints it as an in-progress run, which the suite drops straight after (and drops any a failed run left before), so it never reaches the run store or the server
   - captures what the panels crop (below), and writes `bounds.json` and `numbers.json` beside the PNGs
3. Uploads the raw captures (`store-screenshots-raw`). The compose job then renders the panels and uploads them as `store-screenshots-panels`.

The `capture-watchos` job makes the App Store watch panel's watch screen: `assets/store/watch/capture-watchos.sh` builds `apps/watch_ios` in Debug for the newest 46 mm Apple Watch simulator, launches it with `-store-demo-running` (`StoreDemo` in `WorkoutManager.swift`: the running screen on fixed values, 6.12 km in 30:38 at 152 bpm, set directly on the manager so nothing records, syncs or asks for HealthKit), screenshots it with `simctl io` and writes `watch-running.png` and `watch.json`, an index the renderer merges with `bounds.json`. It needs no backend, so it runs on the standard macOS image, and uploads `store-screenshots-raw-watchos`, which compose puts beside the iOS captures. The App Store set renders only when both macOS jobs passed. GitHub sometimes finds no Mac for this job and drops it after about a quarter of an hour in the queue (the job's annotation reads "The job was not acquired by Runner of type hosted"; `needs.capture-watchos.result` is then `abandoned` or `cancelled`). No capture failed in that case, though a watch job that timed out reports `cancelled` too, so compose's last step (`appstore_set_missing.sh`) names both and points at the job: choose **Re-run failed jobs**, which runs only this job and compose again and keeps the iPhone captures already uploaded.

The `capture-ios` job runs the same suite from `apps/mobile_ios` (the byte-identical twin) through `STORE_APP=mobile_ios bash assets/store/capture.sh <udid> <dir>`, in debug mode because a simulator cannot run a profile build. It selects the newest Xcode on the image (the Intel image defaults to an older one than `macos-latest`, and the plugins need the newer SDK), then builds the app for the simulator, with retries, first, so the Swift packages' binary downloads (Sentry, gRPC) are done and cached before the capture. Once the backend is reachable (below), and before the simulator boots (booted first, its indexing slowed the build from 10 minutes to 26 and then failed it), `build-ios-apps.sh` builds the two apps the simulator runs, the capture suite and the App Preview script, with the dart-defines `drive_env.sh` holds for every store run, and `capture.sh` and `record-preview.sh` drive them as prebuilt apps through `STORE_APP_BINARY`. flutter drive's own iOS build asks xcodebuild for the booted device's build settings, which timed out on the Intel runner, and its retry then launches whatever app is in the build directory: in run 50125650687 that was the plain app, with no test in it, and the driver waited until the job limit. Without `STORE_APP_BINARY` (a run by hand) the scripts remove that stale app first, so a failed build fails the launch. The capture step stops after 50 minutes and the preview after 35, so a stuck driver fails its step, not the job. Both scripts stop reading the drive's output at its exit marker, so a process the drive leaves behind cannot hold the step open; the app must connect to the drive within 10 minutes of its launch (from the drive's start for a prebuilt app, from the end of the drive's own build otherwise), or the scripts print the drive's processes, whether the app runs, what its Flutter engine logged and the simulator's log about it, and fail; once the suite has printed its result, the drive gets 120 seconds to exit; a drive is killed with its whole process group, and each run first ends a drive an earlier, killed step left on the device (one installing over the next step's app terminates it); before an iOS drive the scripts wait for the host's load average to settle below four per CPU, up to 20 minutes (10 for the preview, on a simulator past its first boot); and the preview gives the recorder 60 seconds to finish its file after it is stopped. After a failed capture or preview, the job prints the load, every request the forwarder sent with its status and time (slowest first), and any crash report the simulator app left; the stack's side (each container's CPU and memory, Postgres's heaviest queries, the gate's and the tunnel's logs) is printed by `capture-ios-backend` on every run. flutter drive finds the app through one line it logs as it starts (the Dart VM service's URL), and the pinned Flutter launches the app without waiting for the log stream it reads that line from: when the app was up first, the drive waited until the bound above with the app running normally. So the job first runs `assets/store/flutter/patch-flutter-tool.sh`, which puts the upstream fix ([flutter/flutter#193142](https://github.com/flutter/flutter/pull/193142), merged 2026-10-15, in no stable release up to 3.50.4) into the runner's SDK. It fails if the patch does not fit a new Flutter pin, and says to delete itself once the pin ships the fix. If the drive still does not connect, read "what its Flutter engine logged" in the dump: a "Dart VM service is listening" line there means the drive missed it, and none means the app's engine never started (decisions § 3154). It boots the newest iPhone Pro Max simulator the image offers, since every Pro Max since the 16 is the 6.9" class (1320 x 2868, 440 pt at 3x); the suite fails on any other size. GitHub's macOS images have no Docker, and a Docker VM nested in the macOS runner's own VM (Colima, until issue #1666) answered about 50 times slower than a workstation, so sign-in and the capture's queries timed out. The stack therefore runs on Linux, in the `capture-ios-backend` job, started and seeded exactly as the Android job's is (the `start-supabase` action, then `store_demo_seed.sql`), and the macOS job starts no Docker and no VM (decisions § 3151). Two hosted jobs cannot reach each other, so the two halves meet through a Cloudflare quick tunnel, which needs no account and no stored secret; `.github/actions/store-backend-link/` holds both ends. The hand-off, in order: after its first build the macOS job makes an RSA key pair and uploads the public half (`store-backend-key-<attempt>`); the Linux job, which on starting made a random 256-bit token and put `link.mjs gate` and, in front of the gate, a pinned, checksummed `cloudflared` in place (first, because Cloudflare can take minutes to publish a new quick tunnel's DNS record, and the first build outlasts that), has been waiting for the key; it starts and seeds the stack, checks through the tunnel that the stack answers with the token and that a request without it gets 403, and uploads the tunnel's URL, the anon key and the token encrypted to that public key (`store-backend-endpoint-<attempt>`); the macOS job downloads it and starts `link.mjs forward`, which listens on `localhost:24321` and sends each request through the tunnel with the token. The app is built against `http://localhost:24321` as before, which its dev auto-login requires (`dev_auto_login.dart` signs in only against a loopback backend). The Linux job then holds the stack until the macOS job has finished, and closes the tunnel and stops the stack on every path. **What is public, and for how long:** one `https://<random words>.trycloudflare.com` hostname, from the start of the Linux job until the macOS job ends (350 minutes at most, the Linux job's own limit), which answers 403 to every request that does not carry the run's token. Behind the token, once the stack has started, is the local stack's whole API gateway (auth, REST, Storage, and Studio's database API) holding only migrations, `seed.sql` and the store demo account; the token exists only on the two runners and, encrypted, in the artifact, because this repository's logs and artifacts are readable by anyone and the local stack's service role key is the CLI's published default. The forwarder does not carry WebSocket upgrades, so Realtime does not connect for the iOS capture, as it did not when § 3089 left it out of the stack: every captured screen loads over REST. Every wait is bounded and names what did not arrive. The Linux job waits up to 140 minutes for the key, which covers the macOS job's first build (36 minutes when measured) and about 100 minutes of queueing for a runner; past that it fails, and the macOS job, when it does start, fails at "Reach the backend on localhost": re-run all jobs. From the moment the key arrives it keeps the backend for up to 200 minutes, the macOS job's own limit, so the backend outlasts any capture that has asked for it; reaching that end means GitHub's API stopped answering or the two limits were changed apart. The stack start is stopped at 22 minutes, and the macOS job waits 30 for the endpoint. With 10 minutes for setup and shutdown that is the job's 350, under GitHub's 360 for a hosted job; `hold_for_job.test.mjs` checks the sum. Each wait also ends within a minute or so if the other job has ended. Both jobs ask GitHub once a minute, since `GITHUB_TOKEN`'s 1,000 requests an hour are shared by the whole repository; API errors are printed when they change, a rate limit is waited out, and five other refusals in a row fail the wait. **Re-run all jobs, not only the failed ones:** a re-run of the macOS job alone has no Linux job beside it, and fails at "Reach the backend on localhost" saying so. Quick tunnels carry no uptime guarantee and at most 200 requests in flight; if one drops mid-capture, the Linux job's hold step, the forwarder's 502s or its "broke off" lines (a response cut short, with the end that broke) say so. It uploads `store-screenshots-raw-ios`. If that job fails, compose still renders and uploads the Play set and then fails, naming the missing App Store set.

### What the suite captures

Each capture is the pushed screen's own layer (`RenderRepaintBoundary.toImage`, in `integration_test/store/store_capture_kit.dart`), not a platform screenshot. So the Android and iOS captures are made the same way, carry no status bar, navigation bar or home indicator, and can be laid out at a width the device doesn't have:

| Capture | Screen | Width, pixel ratio | Theme | Sections |
|---|---|---|---|---|
| `run-zones` | run detail, scrolled to Heart rate zones | 320 dp at 3.0 (Play) / 3.666 (App Store) | dark | `hr-zones` |
| `run-splits` | run detail, scrolled to Splits | 320 dp, same | dark | `splits-title`, `pacing-card`, `gap-header`, `split-row-<n>`, `splits-hint` |
| `run-pacing` | the same, at text scale 1.5 | 320 dp, same | dark | `splits-title`, `pacing-card`, `gap-header`, `split-row-1`, `split-row-2` |
| `progress` | Progress, scrolled to the Race-time predictor | 360 dp at 2.667 / 3.258: its four columns need about 270 dp of row, which 320 cannot give | light | `predictor-card`, `predictor-row-{5k,10k,half,marathon}` |
| `plan` | plan detail with "Plan progress" open | the device's width and ratio | light | `plan-header`, `plan-week`, `plan-progress` |
| `coach` | the Coach on the seeded thread | the device's width and ratio | dark | `coach-context`, `coach-last-exchange` |
| `session-plan` | the seeded yoga session plan (`SessionDetailScreen`), the screen as it opens: the title and the first movements | the device's width and ratio | light | `session-hero`, `session-first-movement` |
| `gym-routine` | the demo strength routine (`RoutineDetailScreen`), the screen as it opens, every exercise card on it | the device's width and ratio | dark | `routine-hero` |
| `club` | the seeded club's feed (`ClubDetailScreen`) with its hero scrolled under the app bar, which then names the club: the next-event card and the members' posts | the device's width and ratio | light | `club-next-event` |
| `park-course` | the seeded park course's leaderboard (`ParkCourseBoardScreen`) on this season | the device's width and ratio | light | `park-board-controls` |
| `live-run` | the Run page 185 s into a recording on the scripted location: the map with its trace and the stats panel | the device's width and ratio | dark | `live-stats` |

The run-detail (320 dp) and Progress (360 dp) captures set the test view's size and pixel ratio, so the app lays itself out at that width and the column fills the panel card pixel for pixel (960 px for Play, 1173 px for the App Store). The plan capture's view is 1600 dp tall so the "Plan progress" card is on screen with the header; the panel crops sections, so the height never shows.

Each section is a keyed widget in the app (`run-detail-*` in `run_detail_screen.dart`, `race-predictor-*` in `race_predictor_card.dart`, `planDetailHeroCard` and `plan-disclosure-progress` in `plan_detail_screen.dart`, `coach-context-strip` in `coach_screen.dart`), or a widget type, all listed in `store_selectors.dart`. The coach's last exchange runs from the bubble holding the seed's last question to the end of the answer bubble below it, above the answer's action icons. A section that is missing, runs off the screen or is clipped by its list fails the capture with its name.

The coach's usage banner (`coach-limit-banner`) and the typing indicator are never shown in a crop. If either is on screen, the suite records its rect under `forbidden` in `bounds.json`, fails if it overlaps a section, and the renderer refuses any crop that reaches it. That means it is cropped out, as the spec asks, and never hidden in the app. The seeded thread has no timestamps for a "now" to show in.

`numbers.json` is read off the screens as they are captured. Each display string is the text the screen shows, and each is recomputed through the helpers that screen calls: `computeSplitDurations`, `gradeAdjustedSplitPaces` and `analysePacing` for the splits and pacing, `predictRaceLadder` over `qualifyingRuns` for the predictor, and the plan row behind the header card. A mismatch fails the capture. The helpers also supply what the screen doesn't print: each km's climb, the pacing verdicts and the confidence grades. The tier is the coach's own `is_pro` read. The driver (`store_screenshots_driver.dart`) writes the PNGs and both JSON files from the suite's report data, and only when the run passed.

`test/store_capture_kit_test.dart` checks, without a device, the arithmetic from widget box to capture pixels, the colour sampling, and the forbidden-widget and clipped-section failures.

Nothing in the capture reaches production. The stack is local. `WEB_BASE_URL` points at a loopback port where nothing listens, and the only outside request is for MapTiler map tiles. Those use the `PUBLIC_MAPTILER_KEY` secret, and a fork PR without it falls back to OSM tiles.

Every place the suite depends on the app's layout is in `store_selectors.dart`. The hero screens are pushed with the app's own constructors, so a renamed screen or a changed constructor fails `dart analyze` rather than the emulator run. The suite is not a `*_test.dart` file, so the backend-free `mobile-android-e2e` job never loads it.

### The hero run's route

`apps/mobile_android/integration_test/store/hero_route.dart` (and the iOS twin) is generated by `python3 -I assets/store/demo/hero_route.py`, which needs the network and takes a few minutes. It traces the loop over the OpenStreetMap ways named East, West and Center Drive (via the Overpass API, ODbL) and samples USGS 3DEP elevations every 20 m (Elevation Point Query Service, public domain, 1 m lidar in the park). `demo_data.dart` smooths the elevations, since the bare-earth model drops the drive where it crosses an arch, then times the run and puts the heart rate on it. Re-run the script only to move the route on purpose; its diff shows what moved upstream.

## 2. Compose (`gen-store-screenshots.sh`)

```
bash assets/store/gen-store-screenshots.sh --captures play-phone=<dir> [--captures appstore-6.9=<dir>] --out <dir>
```

`render_panels.py` builds each panel as SVG and renders it with Inkscape in Manrope from `packages/ui_kit/fonts` (and, for `ja`, the Japanese fallback face in `assets/store/fonts`). A panel is a ground (dark, ramp or light), a left-aligned headline at 0.104 of the panel width with an optional kicker and accent-coloured numbers, and below it a rounded card of cropped screen sections with a lift shadow. A panel has a `kind`. `cards` (the default) is the rounded card of cropped sections described here. `device` shows one capture whole-width inside a phone frame (`"screen": {"capture": ..., "from": <optional section>, "pad_top_dp": ...}`, or that keyed by target), scrolled to `from` and stopped at the capture's bottom, as tall as the room under the headline allows and no wider than 0.82 of the panel; a forbidden widget in the visible screen fails the panel. `watch` composes the phone the `device` kind draws (on the headline margin, at most 0.62 of the width) with a watch beside it overlapping its lower right, 0.46 of the width on the right margin, its screen scaled to cover the frame's screen. `"watch"` names each target's screen: `{"frame": "rect", "capture": "watch-running"}`, a watchOS simulator capture, for the App Store, or `{"frame": "round", "file": "wear/en-US/01-running.png"}`, a committed Wear render (square); a missing file or capture, an unknown frame, or a non-square screen in the round frame fails the panel. The frames are `watch/watch-frame-round.svg` and `watch/watch-frame-rect.svg` (edit in Inkscape, keep the `case` and `screen` ids), exported beside them by `bash assets/store/watch/gen-watch-frames.sh`; commit both. The `watch` panel is on the App Store targets only and not in their main set: that listing names no watch until the watch app is in production, so it is the `watch` variant, which takes the place of `predictor` and renders as `<locale>/<target>-watch/` (decisions § 2667). `watches` is Play's watch panel (`wrist`, fifth in Play's set): three round watches and no phone. `"watches"` lists a target's three screens in the same form as `"watch"`, the large one first: the Wear running screen, then the tile and the complication (`wear/en-US/01-running.png`, `03-tile.png`, `04-complication.png`). The large watch is 0.65 of the width on the headline margin; the other two are 0.40 of the width on the right margin, above and below its centre, drawn first so the large case sits over the edge of theirs and clear of their screens. The group is centred in the room under the headline. Fewer or more than three screens, a missing file or capture, an unknown or rectangular frame, a non-square screen, or a caption too tall to leave the group its room fails the panel. Both panels' watch screens are English in every locale. `opener` (panel 1) is the ramp ground, the app icon's mark (read from `assets/icon.svg`) with the wordmark beside it, and the headline below, with no capture. The frame is drawn in `device-frame.svg` (edit it in Inkscape, keep the `<rect id="screen">`) and exported to `device-frame.png` by `bash assets/store/gen-device-frame.sh` (ImageMagick 7); commit both, and the renderer refuses an export that doesn't match its source. Content longer than the card fades into the screen colour at its bottom. The layout constants at the top of `render_panels.py` are Play pixels and scale with the panel width. The style frames for concept C (#1375) are the reference.

It writes `<out>/<locale>/<target>/<NN>-<panel>.png`, plus `<out>/<locale>/play-phone-variant-b/` for the Play store listing experiment. That folder holds the whole set with the alternate first screenshot panel (`slowest-km-alt`, after the opener, "Your slowest km wasn’t slow."), so it can be uploaded in order as variant B. Each variant renders the same way, and the renderer refuses a variant that replaces a panel its target doesn't list (it would render the listing unchanged), so the watch variant names only the App Store targets and writes `<out>/<locale>/appstore-6.9-watch/` and `<out>/<locale>/appstore-6.3-watch/`. It also writes `<out>/report.json` with each panel's headline size, card box and worst text contrast.

| Target | Size | Captured on | Store slot |
|---|---|---|---|
| `play-phone` | 1080 x 1920 | Android suite | Play Console → Store listing → Phone screenshots |
| `appstore-6.9` | 1320 x 2868 | iOS suite | App Store Connect → 6.9" Display |
| `appstore-6.3` | 1206 x 2622 | iOS suite (the same captures) | App Store Connect → "iPhone with Dynamic Island (medium display)", which since late 2026 takes only 6.1"/6.3" sizes (1179 x 2556, 1206 x 2622) |

The App Store set must come from the iOS captures, since an Android screen in an App Store listing breaks Apple's rule 2.3.10. Without `--captures appstore-6.9=<dir>` the render fails. `--appstore-from-android` draws that set from the Android captures for a local look only, and prints a warning that it must not be uploaded. The workflow never passes it: it passes the iOS job's captures, or renders `--target play-phone` alone when that job failed.

Before the script exits 0, it checks every PNG for the exact size and for 8-bit RGB with no alpha, which is what Play's "24-bit PNG" means. It needs `inkscape` (1.2 or later, for `--export-png-color-mode`) and `python3`, and nothing else. It runs the same on a Mac (Homebrew `inkscape`) as on the CI runner (`ubuntu-24.04`'s packaged Inkscape).

### What it refuses to render

- **A typed number in a caption.** Every number comes from a `numbers.json` placeholder.
- **A number that isn't on the panel's own screen.** Each panel's `numbers` list names the placeholders it may show.
- **A claim the data doesn't support.** The panel's `claims` (plus the top-level `claims`) are checked in `store_numbers.py`:
  - `free_tier`: every capture is on a free account.
  - `slowest_km_uphill`: the slowest km has a net climb.
  - `slowest_gap_at_least_30`: raw minus grade-adjusted is at least 30 s/km on that km.
  - `slowest_gap_near_median`: that km's grade-adjusted pace is within 3 s/km of the median.
  - `raw_positive_gap_even`: raw pacing is a positive split and grade-adjusted is even.
  - `zones_all_five`: the heart rate reaches all five zones.
  - `predicted_half_is_goal`: the Half rung shows the goal's h:mm, from :00 to :29.
  - `plan_is_half`: the plan's race is a half marathon.
  - `vdot_matches_goal`: the VDOT chip equals `vdotFromRace` of the goal.
  - `session_plan_yoga_steps`: the session plan is yoga and expands to at least 8 steps; at least 6 step rows sit wholly in the captured screen above the Start button, never more than the plan has; and a movement's left and right steps are both in view.
  - `routine_sets_planned`: the routine lists at least 4 exercises, matching the hero's count; every exercise card sits wholly in the captured screen above the Start button and draws as many set rows as it plans, at least 2.
  - `live_run_map_trace`: the recording is running, not paused; the clock reads at least 3:00 and the panel at least 400 m; the map draws at least 100 track points and covers at least half the screen.
  - `club_event_and_posts`: the next event's card and its going count sit wholly in view, and at least 2 members' posts do too.
  - `park_board_ranked`: the board's times are fastest first and at least 5 rows sit wholly in view, never more than the board has.
- **A store listing rule broken in a headline or kicker.** No Free, Best, Top, New, Sale, call to action, price, other app or platform, miles or feet, "real" or "true" pace, all-caps word or emoji.
- **A line that only fits below 0.094 of the panel width.** Rewrite the line instead.
- **Text under 4.5:1 against its ground.** This is measured from the ground's own gradients.
- **A capture in the wrong theme, or a column capture at the wrong width** (320 dp for the run detail, 360 for Progress).

### Captions (`captions/<locale>.json`)

Each panel has:

- `headline`: a list of lines, broken by hand.
- `kicker` (optional): the small line above the headline.
- `accent` (optional): substrings of the headline drawn in the ground's accent colour.
- `subline` (optional).

Numbers are written as placeholders: `{slowest.km}`, `{slowest.raw}`, `{slowest.gap}`, `{plan.weeks}`, `{plan.goal}`, `{plan.goal_hm}`, `{plan.vdot}`, `{predictor.half}` and `{predictor.half_hm}`. An `_hm` value is h:mm, truncated. To add a locale, add a file. The script renders every locale it finds and fails on any panel a locale leaves out.

There is one file per shipped locale: `en`, `de`, `fr`, `es`, `ja`, `pt-PT` and `pt-BR`, the locales the apps ship (`check_listing.py` fails when one is missing or an extra appears). The translations are machine-drafted and want a native speaker's review before upload (decisions § 2645). Each translated caption is held to the same rules as English: the store-rule lint also bans the promo words of each language (`kostenlos`, `meilleur`, `mejor`, `grátis`, `無料`, and so on), and the English list still applies, so a Spanish line can't say "mi" nor a Portuguese one "real". Headlines are broken by hand per language; a long German or Spanish line usually needs a third line rather than a smaller size. `test_render_panels.py` composes every rendered locale at every target, so a line that would only fit under 0.094 W fails in the tests, not at render time.

Every character of a caption must be in Manrope or in its locale's fallback face, or the render fails naming it: Inkscape would otherwise draw it in whatever face fontconfig finds, or as a box, and the width check would measure it wrong. Manrope has no Japanese glyphs, so `panels.json`'s `locale_fonts` gives `ja` the fallback "Noto Sans JP Panels": Noto Sans CJK JP at weights 500, 700 and 800, subset to kana, CJK punctuation, full-width forms and the kanji `captions/ja.json` uses, committed in `assets/store/fonts/` with its OFL licence (decisions § 2649). Its text is written `font-family="Manrope, 'Noto Sans JP Panels'"` and measured per character the same way, Manrope first. **A new kanji in `ja.json` fails the glyph check until you rerun `python3 assets/fonts/gen-noto-jp-panels.py`** (needs fontTools and the Noto Sans CJK 2.004 variable collection; the script pins its SHA-256) and commit the regenerated fonts. Japanese lines are broken by hand like any other: about 8 characters a line at full size, 9 at the floor. `deferred_locales` in `panels.json` (no entries now) still skips a locale the fonts can't draw yet; the tests fail when a deferred locale would render.

### Panels (`panels.json`)

The order of `panels` is the listing order. Each panel has:

- `ground` and `theme` (the capture's app theme).
- `numbers` and `claims`.
- `crops`: a list, or a map of lists keyed by target.
- `targets` (optional): the targets the panel ships on; without it, every target. Each target's `max_panels` is what its store takes (Play 8 phone screenshots, the App Store 10), and the render fails when a set has more. Play's set is the opener, plan, slowest-km, coach, wrist (the three watches), live-run, club and park-course. The App Store's is the opener, plan, slowest-km, coach, predictor, live-run, club, park-course, session-plan and gym-routine. The owner picked both orders on 2026-12-17 (issue #1461). `pacing` and `splits-zones` are alternates no set ships today: `wrist` took the place of `splits-zones` on Play (issue #1578), and a variant can put either back (decisions § 2665, § 2666).

Each crop takes `capture`, plus `from` and `to` section names. The crop runs from the top of `from` to the bottom of `to`, at the capture's full width. Optional keys:

- `pad_top_dp` / `pad_bottom_dp`: a pad stops at a neighbouring section.
- `gap_px`: a visible gap before this crop.
- `lift`: draw the section as a card lifted over the panel card.
- `window`: on a run longer than `max` km, keep only the split rows from `before` the slowest km to `after` it.
- `optional`: skip the crop when its sections are missing.
- `rect`: `[x, y, w, h]` in capture pixels, or a map keyed by target. This is the fallback when the bounds don't name the sections.

Each panel may also set:

- `callout`: rebuilds one row from `numbers.json` at `scale` times its size, in place of the captured row. `split` is the slowest km (2.5x, with no duration lane). `predictor` is the Half rung (1.6x, all four columns).
- `dim`: section-name prefixes covered by a 55% scrim of the screen colour, so the lifted callout is the brightest thing at thumbnail size.
- `valign: "center"`: centres a short card in its space instead of leaving bare ground under it.
- `fade: "always"`.

A card that still leaves more than 200 px of bare ground is named in the render's output and in `report.json`. Fix that with a narrower capture, not in the renderer.

### What the capture suite writes beside its PNGs

`bounds.json` says where each section sits in each capture, in capture pixels:

```json
{
  "schema": 1,
  "captures": {
    "run-splits": {
      "file": "run-splits.png", "theme": "dark", "dpr": 3.0,
      "sections": { "gap-header": [0, 312, 960, 66], "split-row-1": [0, 378, 960, 96] },
      "colours": { "pacing-card": "#36323F" }
    }
  }
}
```

- **`dpr`** converts dp pads to pixels. **`size`** is the PNG's own size, for reading the file by eye.
- **`forbidden`** (optional) gives the rect of a widget that must never show in a crop, such as `coach-limit-banner`. A crop that overlaps one is refused, and a pad stops at one as it does at a neighbouring section.
- **`colours`** (optional) gives the fill behind a section that becomes a callout or a lift: `pacing-card` and `predictor-row-half`. Without it the renderer uses the theme's container colour (for a lift) or the page background (for a callout).
- **Captures and sections the panels use:**
  - `run-splits`: `splits-title`, `pacing-card`, `gap-header`, `split-row-<n>` for every km, and `splits-hint`.
  - `run-zones`: `hr-zones`.
  - `run-pacing`: captured at text scale 1.5, with `splits-title`, `pacing-card`, `gap-header`, `split-row-1` and `split-row-2`.
  - `progress`: `predictor-card` and `predictor-row-{5k,10k,half,marathon}`.
  - `plan`: `plan-header`, `plan-week`, and optionally `plan-progress`, which is "Plan progress" expanded.
  - `coach`: `coach-context`, which is the chip row, and `coach-last-exchange`, from the question bubble to the end of the answer bubble.
  - `session-plan`: `session-hero` (the plan's title block) and `session-first-movement`; the device panel shows the captured screen from its top.
  - `gym-routine`: `routine-hero` (the title and exercise count); the device panel shows the captured screen from its top.
  - `club`: `club-next-event` (the event's title); `park-course`: `park-board-controls`; `live-run`: `live-stats` (the stats panel). Each device panel shows its captured screen from the top.
- **Width:** the run-detail captures are 320 dp wide and Progress 360, so the predictor's columns never wrap.

`numbers.json` holds the numbers as the app formats them on screen, from the code the screens use:

```json
{
  "schema": 1,
  "tier": "free",
  "labels": { "grade_adj": "Grade-adj." },
  "run": {
    "splits": [ { "km": 1, "raw": "5:14", "gap": "5:10", "elev_delta_m": 1.0 } ],
    "slowest_km": 6,
    "pacing": {
      "raw": { "first": "5:10", "second": "5:21", "delta_s": 11, "verdict": "positive" },
      "grade_adjusted": { "delta_s": 1, "verdict": "even" }
    },
    "hr": { "avg": 149, "min": 116, "max": 181 },
    "zones": [ { "zone": 1, "time": "2m 40s", "pct": 6 } ]
  },
  "predictor": {
    "anchor": { "distance": "10 km", "time": "49:58" },
    "rungs": {
      "5k": { "distance": "5 km", "time": "23:58", "pace": "4:48/km", "confidence": "high", "confidence_label": "High" },
      "10k": { "...": "..." }, "half": { "...": "..." }, "marathon": { "...": "..." }
    }
  },
  "plan": { "weeks": 12, "goal": "1:45:00", "goal_distance_m": 21097.5, "vdot": "42.6", "race_name": "..." },
  "screens": {
    "session": { "title": "...", "discipline": "Yoga", "movements": 7, "movements_in_view": 5, "each_side_in_view": true, "kinds": ["flow", "hold", "reps"] },
    "routine": { "title": "...", "exercise_count": 4, "exercises": [ { "name": "Goblet squat", "modality": "weight_reps", "sets": 3, "sets_drawn": 3, "in_view": true } ] },
    "club": { "event": "Saturday long run", "event_in_view": true, "going": 5, "going_in_view": true, "posts": 3, "posts_in_view": 3 },
    "park_board": { "rows": 5, "rows_in_view": 5, "times_s": [2391, 2458, 2547, 2689, 2902] },
    "live_run": { "clock": "3:05", "elapsed_s": 185, "distance": "0.55", "distance_unit": "km", "distance_m": 550, "pace": "5:36", "trace_points": 181, "map_share": 0.62, "paused": false }
  }
}
```

- **`splits`** lists every whole km in order. `elev_delta_m` is the net climb inside that km.
- **`slowest_km`** must be the km with the slowest raw split.
- **Verdicts** are `analysePacing`'s: `negative`, `even` or `positive`.
- **`confidence`** is `high`, `moderate` or `low`. `confidence_label` is the chip's own text.
- **`labels`** and the display strings are in the capture locale.
- **`screens`** describes the whole-screen captures. `session` is the plan as `outlineSession` lists it, a movement once however many sides it has, checked against the title in the hero. Every movement row the screen built must read its movement's name and amount in order, or the capture fails; `movements_in_view` counts only the rows wholly inside the captured screen above the Start button (a row built in the list's cache area below the fold is not seen), and `each_side_in_view` says a movement done on each side is among them. `routine` is the routine from the device's routine store, checked against the hero's title and exercise count; each exercise carries `sets_drawn`, the set rows its card draws (the capture fails when that differs from `sets`), and `in_view`, whether the card sits wholly in the captured screen above the Start button. `club` is the feed as drawn: the going count is the card's own `clubDetailGoingCount` text, and every post card must read one of the seeded posts (the composer card is skipped). `park_board` is each board row's time parsed back from the row, top to bottom; a row faster than the one above fails the capture. `live_run` is the stats panel's own strings and the map's track; the capture fails when the distance shown is more than a quarter (plus 50 m) off what the scripted fixes covered. It is optional to the loader; a claim that needs a screen fails without it.

`test_fixtures/` holds a complete pair of these files.

### Tests

```
python3 -m unittest discover -s assets/store -p 'test_*.py' -v
```

`test_render_panels.py` covers:

- the claims and placeholders;
- the store-rule lint;
- the layout numbers from the spec;
- the split window, the fallback rects, and the theme and width guards;
- the missing-iOS-captures failure;
- the watch panel: both frames against their exports, its geometry in each frame, a determinism check, and the failures for a missing Wear render, watchOS capture, phone capture or target entry, an unknown frame, a non-square round screen and a `watch.json` that shadows a phone capture;
- the watches panel: its place in Play's set and in no App Store set, the three watches' sizes and positions under the headline, the three screens and frames in drawing order with no phone, a determinism check, and the failures for a missing Wear render, an unknown or rectangular frame, a non-square screen, an entry with no screen, a count other than three, a missing target entry and a caption too tall for the group;
- every rendered locale composing at every target, the translated store-rule words, the glyph check per locale (Japanese only where `locale_fonts` names its face), and the fallback face's metrics;
- one full Inkscape render from the fixtures, skipped where Inkscape isn't installed.

`test_listing.py` covers the listing check (below): the shipped files pass, each limit as the stores give it, bytes for keywords, and each failure it lists.

The workflow's `renderer-tests` job runs both on every PR that touches this directory, after a `check_listing.py` step that prints each field's length.

## Listing text (`listing/<locale>.json`)

The App Store and Play listing text is kept here so it can be reviewed and diffed, one file per shipped locale, beside the captions:

| Key | Console field | Limit |
|---|---|---|
| `store_locales` | the locale code each console uses (`de-DE`, `ja` / `ja-JP`, `pt-BR`, ...) | |
| `app_store.name` | App Store Connect → App Information → Name | 30 characters (at least 2) |
| `app_store.subtitle` | App Information → Subtitle | 30 characters |
| `app_store.keywords` | the version's Keywords, comma-separated with no spaces | 100 bytes, each keyword more than 2 characters |
| `app_store.promotional_text` | the version's Promotional Text | 170 characters |
| `app_store.description` | the version's Description (a list of paragraphs) | 4,000 characters |
| `play.title` | Play Console → Store listing → App name | 30 characters |
| `play.short_description` | Short description | 80 characters |
| `play.full_description` | Full description (a list of paragraphs) | 4,000 characters |

A list field is pasted as its paragraphs joined by a blank line, and that is what is measured. The keywords are measured in UTF-8 bytes, as Apple counts them, so a Japanese list holds about a third as many characters. The limits are from Apple's and Google's help pages, cited at the top of `check_listing.py`.

```
python3 assets/store/check_listing.py
python3 assets/store/check_listing.py --show de play.full_description
```

The first checks every locale and prints each field's length against its limit. The second prints one field, ready to paste. The check also fails on:

- the name, subtitle, keywords, Play title or short description breaking the captions' store-rule lint (no Free, Best, New, price, call to action, emoji or all-caps word, in any of the seven languages);
- a keyword with spaces around it, one of two characters or fewer, a repeated one, or one that repeats the app name (the name is searchable already);
- another app or company named anywhere (App Review 2.3.7);
- the other store's platform named in a store's fields: no Android, Google or Health Connect in the App Store text (App Review 2.3.10), no iPhone, Apple Watch or HealthKit in the Play text;
- a claim the product cannot back: "unlimited" (the coach has a daily message cap on every tier, `docs/features/paywall.md`), a "real" or "true" pace (grade-adjusted pace is an estimate), or "ad-free".

The text says what the captions say: every screen is open to every runner, and the optional Pro subscription only raises the coach's daily message limit, which is the `free_tier` claim the renderer holds every capture to. It names only features the Android app ships (`docs/product/parity.md`); the Play text alone mentions Health Connect import. The Play text names the Wear OS app and, by Wear OS's own word in each language, every tile and complication the Wear manifest declares: Play's Wear review rejects a listing that ships one without saying so (2026-12-06), and `check_listing.py` reads the manifest's `BIND_TILE_PROVIDER` and `BIND_COMPLICATION_PROVIDER` to hold it there. The English App Store description is the one live on the App Store, which names the Apple Watch app; the other locales' shorter drafts name no watch. Nothing in it is a store-console declaration (`docs/compliance/store_declarations.md` covers permissions and data types, not listing text), but it claims no data practice either. The workflow's `renderer-tests` job runs the check on every PR that touches this directory.

The text is a draft for the owner to approve (decisions § 2645); the translations are machine-drafted and want a native speaker's review.

## Release notes

`whats-new-en.txt` is the Play "What's new" text for the release that ships the new navigation (it replaces "Threkir is now on Google Play."). It is at most 500 characters. It goes in the GitHub Release body's `## What's New` section, which `release-android.yml` sends to Play (see `apps/mobile_android/deployment.md`).

## App Preview and promo video (issue #1461)

A 26 s portrait video of a run being recorded and then reviewed, made from the real app like the screenshots. The App Store shows it as the App Preview (it autoplays muted in search results); Play shows it from a YouTube link.

1. **Script.** `apps/<app>/integration_test/store/app_preview_capture.dart` (driver `app_preview_driver.dart`; the iOS copy is the byte-identical twin) signs in to the store demo account, pushes the Run screen and plays five scenes: the idle screen, START and the countdown, about twelve seconds of recording, a real hold on Finish and the summary, then the Central Park hero run's detail scrolled to its splits. Location is scripted by the same `ScriptedLocation` the live-run capture uses (`scripted_location.dart`), built with `startOnListen: false` so its fixes start with the recording scene rather than on the idle screen: it replays the hero route (`hero_route.dart`) at one fix a second and 3 m/s, so the clock, distance and pace on screen agree in real time. The Run screen is pushed with a recorder that reads only that stream, because the Android emulator's own satellite fixes would otherwise win the recorder's source arbitration. The suite prints `THREKIR_PREVIEW_READY`, waits five seconds, and reports each scene's start in seconds after that line.
2. **Record (CI).** `record-preview.sh <device> <dir>` runs the script with `flutter drive` and, on the READY line, starts the screen recorder, having granted the Run screen's runtime permissions so no system dialog is filmed (on the READY line on Android; on iOS before the app launches, since granting motion terminates a running app, which is how run 50439139258 lost its app under the driver). The recorder is `adb shell screenrecord` on the emulator, `xcrun simctl io recordVideo` on the simulator (`STORE_APP=mobile_ios`). It writes `recording.mp4`, `marks.json` (the scene starts) and `recording.json` (how long after READY the recorder started). Both capture jobs of `store-screenshots.yml` run it after the screenshots and upload `store-preview-raw` (Android) and `store-preview-raw-ios`. A failed recording fails its job but never costs the screenshots: compose reads each capture job's `screens` output, not its result.
3. **Cut.** `gen-app-preview.sh --footage <dir> --target appstore|play --out <dir> [--locale <l>]` runs `app_preview.py` per locale. `preview/plan.json` takes a window from each scene (`skip` off its start, at most `take` seconds, clipped at the next scene, failing under `min`); the cut must run 15 to 30 s. The footage is fitted under a caption band on the dark brand ground at the exact target size, 30 fps, and each scene's line from `preview/captions/<locale>.json` is burned in, in Manrope ExtraBold (Japanese: the Noto Sans JP Panels subset, so a Japanese line may use only kana and the kanji that subset carries; the tests check every character). It encodes H.264 High 4.0 at about 11 Mbps with a silent stereo 256 kbps AAC track, then ffprobes the file and fails on any size, codec, frame rate, duration, audio or file-size miss. The workflow's `preview` job uploads `store-preview-video`: `<locale>/appstore-preview.mp4` (886 x 1920, from the iOS footage) and `<locale>/play-preview.mp4` (1080 x 1920, from the Android footage).

| Target | Size | Footage | Store |
|---|---|---|---|
| `appstore` | 886 x 1920 | iOS simulator | App Store Connect → the iPhone App Preview slot (every Face ID / Dynamic Island size takes 886 x 1920) |
| `play` | 1080 x 1920 | Android emulator | YouTube, then the link in Play Console |

The recording only runs in CI, on the emulator and simulator; locally, `gen-app-preview.sh` cuts any footage folder and `test_app_preview.py` checks the plan, the filter graph and the spec checks without a device. The scene marks and the recorder start are matched through the log, so a cut can sit up to about half a second off a scene's true start; the plan's `skip` margins absorb that.

**Owner steps.** Watch every locale's file through before uploading. App Store Connect: upload `<locale>/appstore-preview.mp4` as the first App Preview of the next app version, under the matching localization, and pick its poster frame (the recording scene reads best). Play: upload `en/play-preview.mp4` (and any other locale you list) to the project's YouTube channel as **unlisted or public, never private**, with **ads and monetisation off** and **no age restriction**, embedding allowed; then paste the plain video URL (not a playlist, channel or timecoded link) into Play Console → Store presence → Main store listing → Video. Only the first 30 s autoplay, which is the whole cut.

## Ratings (issue #1461)

The ratings count is the one listing gap only users can close, so both apps ask for it in the app, through the store's own sheet and nothing else (decisions § 2685). `apps/<app>/lib/review_prompt.dart` asks `in_app_review` (StoreKit `requestReview` on iOS, Play In-App Review on Android) when the runner taps Done on a clean, synced run summary that timed a park course, set a first 5K or longest run, or reached the 5th, 10th, 25th, 50th or 100th run. It never asks while recording, after a failed save or sync or a DNF, before the third run, within two days of first launch, twice in one app version, or within 120 days of the last ask; the OS throttles on top (Apple: three a year) and may show nothing. There is no "enjoying Threkir?" pre-prompt and no reward for a rating: App Review allows only the system prompt, and Play forbids incentives. Settings, About & updates carries a **Rate Threkir** row that opens the store listing (the App Store's write-a-review page, id `6819364574`) whenever the runner chooses.

## Uploading (owner)

Download `store-screenshots-panels` from the workflow run and look through every panel. Then upload `<locale>/play-phone/*` in Play Console and in App Store Connect `<locale>/appstore-6.3/*` (or `<locale>/appstore-6.9/*`, whichever size the iPhone slot accepts), in file-name order, under each locale's listing language (`store_locales` in `listing/<locale>.json` gives the code each console uses). Paste the listing text for the same language from `check_listing.py --show`. App Store screenshots belong to an app version: an approved version's media is locked, so upload them to the next version and they ship with its build. Only upload the App Store set from a run whose `Capture on the iOS simulator` job passed; a run where it failed has no `en/appstore-6.9/` folder at all. `en/play-phone-variant-b/*` is variant B of the Play store listing experiment. Store uploads are manual. No workflow holds store-listing write access.
