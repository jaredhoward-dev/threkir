# Long-course recording modes: research

Research for [issue #1446](https://github.com/jaredhoward-dev/threkir/issues/1446), box "Research long-course recording modes (sparse fixes, GNSS duty cycling, screen and map cost) on Android and iOS". The third box, a long-course mode, is now built as option C on the Android phone, behind a setting that is off by default ([§ What is built](#what-is-built), [decisions § 2625](../architecture/decisions.md)); the second box, measuring 1 s against sparser fixes on a real phone, is still open, so nothing here or in the app claims a saving.

Every external claim links its source; all sources were read on 2026-11-29. Paragraphs marked **Inference** are this doc's reasoning, not something a source states. Repo facts cite the file they were read from. Nothing here has been measured on a device; the recordings that will measure the fix interval are described in [§ Measured from real recordings](#measured-from-real-recordings).

**Contents:** [What is built](#what-is-built) · [What the app records today](#what-the-app-records-today) · [What course timing needs from the fixes](#what-course-timing-needs-from-the-fixes) · [Where the power goes](#where-the-power-goes) · [Platform levers](#platform-levers) · [Options for a long-course mode](#options-for-a-long-course-mode) · [What competitors document](#what-competitors-document) · [Recommendation](#recommendation) · [Measurement plan for box 2](#measurement-plan-for-box-2) · [Sources](#sources)

## What is built

Option C below, on the Android phone only, built 2026-11-29 ([run_recording.md § Long-course mode](run_recording.md#long-course-mode-1446)):

- **Setting.** "Sparse GPS on long courses" (`long_course_sparse_fixes`, device-local, default off). The default stays off until a saving is measured, which since 2026-12-17 comes from real recordings rather than box 2's bench runs ([§ Measured from real recordings](#measured-from-real-recordings)).
- **Rate.** While a park course is being timed and the runner is on it, the satellite receiver stream is asked for a fix every **5 s** when the runner is more than **300 m** beyond the reach of the start line, the finish line and every checkpoint, and every second otherwise (50 m of hysteresis to go back to sparse). The decision is the pure `longCourseRate` in `apps/mobile_android/lib/long_course_rate.dart`. Checkpoints are included, as the checkpoint-geometry inference below says they must be.
- **The bound, stated.** The rate is decided on each fix, so the runner can travel one sparse interval T before the switching fix, then wait L for the reopened receiver's first 1 s fix. Nothing is missed when N ≥ v_max · (T + L). v_max = 10 m/s (the estimator's speed cap; world-record marathon pace is about 5.9 m/s), T = 5 s, and L ≤ 13 s because a receiver silent past the 12 s stale window hands the run to the fused stream, which stays at 1 s. That needs 180 m; N = 300 m. **Inference:** the receiver's reopen latency itself is unmeasured; the fused fallback is what bounds it.
- **Why 5 s and not 10 s.** This doc's recommendation, plus the run screen's GPS-lost banner at 10 s (two sparse fixes). The recorder refuses an interval over 5 s.
- **Software windows.** The recorder's stale window scales to three requested intervals (at least 12 s), the estimator is told the sparse interval (one new stretch at the first sparse request, not one per switch), and the live pace window seals at the stretch's gap. Moving time and the "Stopped" chip already compare fix timestamps; there is no live auto-pause.
- **Fallback.** Any failure in the mode puts the receiver back to 1 s; the recording never depends on it.

Still research, not built: options A, B, D, E, F and G; the Wear OS and Apple Watch recorders; iOS (no interval to set). **Open question for box 2:** the fused stream stays at 1 s `PRIORITY_HIGH_ACCURACY` beside the sparse receiver, because reopening it would drop the foreground service. If that request keeps the GNSS engine at 1 Hz on its own, the built mode saves only receiver deliveries, and option D (a lower fused priority while the receiver holds the run) is what would make it save anything. Arm 3 against arm 2 in the plan below answers it, provided arm 3 runs as built (fused left at 1 s); if it shows no saving, arm 5 shows whether option D would. The built mode can serve as arm 3's interval override.

## What the app records today

| Recorder | Location request | Filters at the OS | Screen and map during a run |
|---|---|---|---|
| Android phone | Two streams at once: `GnssLocationBridge.kt` asks `LocationManager.GPS_PROVIDER` for 1000 ms / 0 m, and geolocator's fused stream (`PRIORITY_HIGH_ACCURACY`, 1 s interval) stays open beside it as the foreground-service carrier and fallback ([run_recording.md § Android location source](run_recording.md#android-location-source)) | `distanceFilter: 0`; all filtering is in software ([§ Stream configuration](run_recording.md#stream-configuration)) | `WakelockPlus.enable()` from the countdown while `keepScreenOn` is on, which defaults to **true** (`apps/mobile_android/lib/preferences.dart`, `run_screen.dart` `_preload`). The live map (`LiveRunMap`) renders throughout. "Dim the map while recording" exists but defaults to **false** and only applies while the wakelock holds |
| iOS phone | `bestForNavigation`, `activityType: fitness`, `pauseLocationUpdatesAutomatically: false`, `allowBackgroundLocationUpdates: true`; no interval knob, so CoreLocation's ~1 Hz ([§ iOS-specific settings](run_recording.md#ios-specific-settings)) | none (distance filter 0) | Same Dart code as Android (byte-identical twin): wakelock on by default, live map |
| Apple Watch | `kCLLocationAccuracyBestForNavigation`, `.fitness`, background updates on, distance filter left at its default `kCLDistanceFilterNone` (`apps/watch_ios/WatchApp/WorkoutManager.swift`) inside an `HKWorkoutSession` | none | watchOS-managed (wrist-down dimming) |
| Wear OS | Fused `PRIORITY_HIGH_ACCURACY` 1 s plus `GPS_PROVIDER` 1 Hz, arbitrated as on the phone (`GpsRecorder.kt`) | none | `AmbientLifecycleObserver` in `MainActivity.kt` |

The software side matters for any sparser mode:

- The distance estimator's gap and fresh-fix windows scale with the expected fix interval (`GpsDistanceEstimator(expectedIntervalS:)`, `packages/run_recorder/lib/src/gps_distance_estimator.dart`), so a longer interval can be told to it.
- The source arbiter's 12 s "receiver is silent" limit was a constant (`_gnssStaleAfter`, `packages/run_recorder/lib/src/run_recorder.dart`). **Inference:** at a 15 s interval every receiver fix would arrive "stale" and hand the run to fused; the limit has to scale with the interval too. Since the long-course mode it is three requested receiver intervals, at least 12 s ([§ What is built](#what-is-built)).
- The battery cost of 1 s against 5 s fixes has no result yet ([§ Stream configuration](run_recording.md#stream-configuration), #1090 item 0); since 2026-12-17 every phone recording stores what is needed to read it ([§ Measured from real recordings](#measured-from-real-recordings)). Still never measured on a device: neither has `bestForNavigation` against `best` on either Apple device (comment in `WorkoutManager.swift`).

## What course timing needs from the fixes

From the matcher (`apps/web/src/lib/segments/segments.ts`, version 4) and the box simulation (`apps/web/src/lib/parks/course_box_timing.test.ts`):

- **Start and finish.** Timing starts on leaving the start box and stops on entering the finish box; the box is 10 m deep (`COURSE_GATE_BOX_DEPTH_M`) with 5 m of GPS slack (`GLOBAL_SEGMENT_BOX_SLACK_M`). A gap across a line counts up to 60 s (`GATE_REJECT_GAP_S`), and across the finish up to 300 s when the speed across it is plausible (`GLOBAL_SEGMENT_FINISH_MAX_GAP_S`).
- **Checkpoints.** Each checkpoint needs a **track fix** within 35 m of it (`passesCheckpoints`, tolerance `kGlobalSegmentToleranceM`). It tests points, not the line between them.
- **Sparse fixes, measured in simulation.** Before matcher v4, a fix every 5 s timed 80-96% of runs against 1 s (issue #1446 table). The v4 CI simulation requires at least 95% timed at 5 s and at least 90% at 15 s over the catalogue courses; those are the test's floors, not its measured rates (the rates print as test diagnostics and were not re-run for this doc).
- **Live cues.** "Timing started" and "Finished! 8:42:10" fire from the recorder's line as fixes arrive ([§ Live park course timing](run_recording.md#live-park-course-timing-1446)). Any delivery delay (batching) delays those cues by the same amount.

**Inference, checkpoint geometry.** A runner passing a checkpoint at lateral offset *d* spends a chord of 2·sqrt(35² − d²) metres inside its circle: 70 m through the centre, 57 m at 20 m off, 36 m at 30 m off. At 3 m/s a 15 s interval spaces fixes 45 m apart, so a pass about 27-35 m off the point (where the chord drops below 45 m) can land no fix in the circle and the course fails as "skipped a checkpoint". At 3 m/s a 10 s interval (30 m) is inside every chord up to about 30 m off; at 4 m/s it spaces fixes 40 m apart, more than that 36 m chord. The bound is interval × speed ≤ chord, so faster runners need a shorter interval. So the sparse rate must either stay at or below about 10 s, or go back to full rate near each checkpoint as well as near the start and finish. The issue's third box names only the start and finish; checkpoints need the same treatment.

**Inference, distance.** Fix spacing longer than the estimator's gap window credits only the chord (or steps × stride) across the gap ([gps_distance.md](gps_distance.md)). On a winding trail the chord under-reads, so a sparse interval also costs distance accuracy unless the estimator is told the interval and the pedometer fills between fixes.

## Where the power goes

- Android's own guidance names three drivers of location battery drain: accuracy, frequency (how often location is computed) and latency (how quickly it is delivered); higher accuracy, more frequent computation and lower latency each cost more ([Android: Optimize location for battery](https://developer.android.com/develop/sensors-and-location/location/battery), accessed 2026-11-29).
- AOSP's power-profile reference gives **example** values (not any particular phone): `gps.on` "Additional power used when GPS is acquiring a signal", example 50 mA; `gps.signalqualitybased` example 30 mA (weak) to 10 mA (strong); `screen.on` example 200 mA at minimum brightness; `screen.full` an additional 100-300 mA at maximum brightness; `ambient.on` around 100 mA ([AOSP: Power values](https://source.android.com/docs/core/power/values), accessed 2026-11-29).
- Android documents that dark theme "reduces power usage by a significant amount, depending on the device's screen technology" ([Android: Dark theme](https://developer.android.com/develop/ui/views/theming/darktheme), accessed 2026-11-29).
- Strava's own help: "Turning off the phone's screen is the best way to prolong the duration of battery life" (iOS), and keep screen use to a minimum on long activities (Android) ([Strava: Extending battery life, iOS](https://support.strava.com/en-us/articles/15402131-extending-battery-life-ios); [Android](https://support.strava.com/en-us/articles/15402055-extending-battery-life-on-android), both accessed 2026-11-29).
- Published measurement: RAPS, a rate-adaptive GPS scheme that delays turning GPS on when a duty-cycled accelerometer shows low activity, reported more than 3.8× phone lifetime against GPS always on, on a 2010 smartphone ([Paek, Kim, Govindan, MobiSys 2010, doi:10.1145/1814433.1814463](https://doi.org/10.1145/1814433.1814463), abstract accessed 2026-11-29 via [UCL listing](https://solar.cs.ucl.ac.uk/appoptimization.github.io/publications/PKG2010)). A 2015 receiver study found receiver energy "in large part linear with the number of tracked satellites" ([Chen, Tan, arXiv:1503.02656](https://arxiv.org/abs/1503.02656), accessed 2026-11-29). Neither measures a current phone.

**Inference.** With the example profile values, a screen held on at low brightness (about 200 mA) costs several times what a tracking GNSS engine does (10-50 mA). On this app's defaults (wakelock on, live map drawn) the screen is likely the largest single cost of a long run, ahead of the fix rate. That ordering is the first thing box 2 must confirm on a real phone, because a 2010 lifetime figure and an example power profile do not describe a 2026 phone.

## Platform levers

### Android

- **Fix interval on the receiver stream.** `LocationManager.requestLocationUpdates(GPS_PROVIDER, minTimeMs, …)` already takes the interval; the bridge passes 1000 ms.
- **Chipset duty cycling.** `GnssMeasurementRequest.Builder.setFullTracking(false)` is the default, under which the chipset "optimizes power via duty cycling, constellations and frequency limits"; full tracking "will consume more power" and "always override[s] non-full tracking requests" device-wide (API 31+) ([GnssMeasurementRequest.Builder](https://developer.android.com/reference/android/location/GnssMeasurementRequest.Builder), accessed 2026-11-29). The app does not request GNSS measurements (it uses `GnssStatus`), so it does not force full tracking. **Inference:** whether the chipset actually duty cycles at a 5 s or 10 s request interval is chipset-specific and undocumented; only a device measurement shows it. If another app on the phone requests full tracking, no interval saves anything.
- **Batching.** `LocationRequest.Builder.setMaxUpdateDelayMillis`: when the delay is at least twice the interval "location providers may provide batched results"; default 0, no batching ([android.location.LocationRequest.Builder](https://developer.android.com/reference/android/location/LocationRequest.Builder), accessed 2026-11-29). Android recommends a delay several times the interval when the app does not need each update at once ([Optimize location for battery](https://developer.android.com/develop/sensors-and-location/location/battery)). Batching saves application-processor wake-ups, not GNSS work, and delays the live course cues.
- **The parallel fused request.** `PRIORITY_HIGH_ACCURACY` "may cause significant battery drain" and uses GPS, Wi-Fi, cell and sensors; `PRIORITY_PASSIVE` "receives locations passively from other apps" ([Optimize location for battery](https://developer.android.com/develop/sensors-and-location/location/battery)). **Inference:** while the receiver holds the run, the fused request at high accuracy is a second active request whose only jobs are carrying the foreground service and being a warm fallback. Dropping it to balanced or passive while the receiver is current could save its Wi-Fi scanning and sensor fusion; whether that is measurable is a box-2 question.
- **Screen.** The run screen's wakelock and the live map are the app's own choice; the foreground service and notification keep recording without them ([§ Background recording](run_recording.md#background-recording)).

### iOS

- **No interval knob.** Core Location delivers at its own rate; the levers are accuracy, distance filter and activity type.
- **Accuracy.** `kCLLocationAccuracyBestForNavigation` "uses additional sensor data"; "Because of the extra power requirements, use this level of accuracy only while the device is plugged in" ([kCLLocationAccuracyBestForNavigation](https://developer.apple.com/documentation/corelocation/kcllocationaccuracybestfornavigation), accessed 2026-11-29). Apple: "To reduce your app's impact on battery life, assign a value to this property that's appropriate for your usage"; the iOS default is `kCLLocationAccuracyBest`, the watchOS default `kCLLocationAccuracyHundredMeters` ([desiredAccuracy](https://developer.apple.com/documentation/corelocation/cllocationmanager/desiredaccuracy), accessed 2026-11-29). The app uses `bestForNavigation` on both the iPhone and the Apple Watch for a whole run.
- **Distance filter.** The minimum horizontal movement before an update is generated; default `kCLDistanceFilterNone` ([distanceFilter](https://developer.apple.com/documentation/corelocation/cllocationmanager/distancefilter), accessed 2026-11-29). Apple does not state that a distance filter powers the receiver down. **Inference:** it thins deliveries (fewer wake-ups) but probably not GNSS work.
- **Activity type.** `.fitness` "might cause the system to pause location updates when the user doesn't move a significant distance", and disables indoor positioning ([CLActivityType.fitness](https://developer.apple.com/documentation/corelocation/clactivitytype/fitness), accessed 2026-11-29). Pausing is the system's power lever ([activityType](https://developer.apple.com/documentation/corelocation/cllocationmanager/activitytype), accessed 2026-11-29); the app turns it off (`pausesLocationUpdatesAutomatically` false) because a pause on in-use authorization "ends access to location changes until the app launches again" ([pausesLocationUpdatesAutomatically](https://developer.apple.com/documentation/corelocation/cllocationmanager/pauseslocationupdatesautomatically), accessed 2026-11-29). That stays off.
- **Batching.** `allowDeferredLocationUpdates(untilTraveled:timeout:)` was the GPS-buffering API and is deprecated since iOS 13 ("You can remove calls to this method") ([allowDeferredLocationUpdates](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowdeferredlocationupdates(untiltraveled:timeout:)), accessed 2026-11-29). There is no current iOS batching lever.
- **Background.** With `allowsBackgroundLocationUpdates` true and updates started in the foreground, "Core Location configures the system to keep the app running to receive continuous background location updates" ([allowsBackgroundLocationUpdates](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates), accessed 2026-11-29). **Inference, unverified:** stopping and restarting updates mid-run to duty cycle the receiver risks losing that keep-alive in the background; this doc did not find an Apple page that settles it, so no iOS duty cycling is recommended.
- **Apple Watch.** Apple's own Workout app can take "fewer GPS and heart rate readings" in outdoor walk, run and hike workouts under Low Power Mode (watchOS 9.1+, Series 8 and later, SE 2nd gen, Ultra) ([Apple: Use Low Power Mode on your Apple Watch](https://support.apple.com/en-us/108320), accessed 2026-11-29). Apple does not state the reading interval, and this doc found no Apple statement that third-party workout apps get the same treatment. The rates reviewers report (GPS about every two minutes) are not from Apple and are not used here.

### Wear OS

- Ambient mode is the low-power display state; on Wear OS 6+ an app targeting SDK 36 stays visible in ambient with updates "as infrequent as once per minute"; `keepScreenOn` "severely impacts battery life"; for workout apps, use an Ongoing Activity and a low-power ambient layout with at least 85% of the screen black ([Wear OS: Always-on apps](https://developer.android.com/training/wearables/apps/always-on), accessed 2026-11-29).
- Health Services batches exercise data while the screen is off "to avoid waking the main processor", and warns that overriding batching costs battery ([Health Services: ExerciseClient](https://developer.android.com/health-and-fitness/guides/health-services/active-data), accessed 2026-11-29). The watch app uses its own location requests, not `ExerciseClient`.

## Options for a long-course mode

Effects are **Inference** unless a source is cited; none is measured.

| Option | Expected battery effect | Risk to course timing | Notes |
|---|---|---|---|
| **A. Screen off by default, map not drawn while the screen is off** | Likely the largest saving on this app's defaults (screen ~200 mA example vs GNSS 10-50 mA example, AOSP); Strava names it the best single lever | None: fixes, the recorder and the live course tracker run in the foreground service; the cues are voice and haptic | Default `keepScreenOn` to false for a long course, or offer it at Start. Stop map tile and polyline work while the app is backgrounded or the screen is off. Lowest risk, both platforms |
| **B. Dark, static map while the screen is on** | Saving depends on panel type (Android dark-theme guidance); unmeasured | None | Extend the existing "dim the map" setting; follow-cam and pulsing-dot animations cost redraws |
| **C. Sparse fixes mid-course, full rate near start, finish and every checkpoint** (Android receiver stream, Wear OS) | Unknown until measured: saves only if the chipset duty cycles at the longer interval; deliveries drop 5-10× regardless | At 5-10 s mid-course, low: the v4 simulation floors are 95% (5 s) and 90% (15 s). Near-gate full rate removes the start/finish risk; near-checkpoint full rate removes the 35 m circle risk above | Switch to 1 s within a few hundred metres of the next gate or checkpoint (the live tracker already knows the course). Estimator and arbiter windows must scale with the interval. Distance under-reads on winding trails between fixes unless steps fill |
| **D. Lower fused request to balanced or passive while the receiver holds the run** (Android, Wear OS) | Possibly saves Wi-Fi scans and fusion work; unmeasured | Low: fused is the fallback; *Inference:* its warm-up after receiver loss likely takes longer | Must keep the foreground service alive; the arbiter's switch-back has to tolerate a colder fused stream |
| **E. Batching (`setMaxUpdateDelayMillis`)** | Fewer app wake-ups; no GNSS saving | Delays "Timing started" and "Finished!" by the batch delay; no effect on the board time (fixes keep their own timestamps) | Only mid-course with the screen off, and never within reach of a gate. iOS has no current equivalent |
| **F. iOS `best` instead of `bestForNavigation`** | Apple says bestForNavigation has "extra power requirements" and is for plugged-in use; size unknown | Low; *Inference:* `best` should still use full GPS accuracy | The cheapest iOS change. iOS cannot set an interval, so option C does not exist there |
| **G. Duty cycle by stopping and restarting location** (iOS, or Android off-periods of 30 s+) | Largest possible GNSS saving (the COROS/RAPS approach) | High: re-acquisition time near a line, 60 s line-gap limit, checkpoint misses; iOS background keep-alive risk | Not recommended for a timed course |

## What competitors document

- **Garmin UltraTrac:** records track points and sensor data less often; "Enabling the UltraTrac feature increases battery life but decreases the quality of recorded activities" ([Garmin Forerunner 245 manual: About UltraTrac](https://www8.garmin.com/manuals/webhelp/forerunner245/EN-US/GUID-AFF93BBA-2F68-4C2A-9667-DE3168B3C49C.html), accessed 2026-11-29). Search summaries of other Garmin manuals mention a default of one point per minute; that figure was not read on a Garmin page for this doc and is unverified.
- **Garmin data recording:** "Smart" records key points where you change direction, pace or heart rate; "Every Second" records a point every second ([Garmin Forerunner 920 manual: Data Recording Settings](https://www8.garmin.com/manuals/webhelp/forerunner920/EN-GB/GUID-62E32BA1-D258-421A-A192-D7DB5453F7EB.html), accessed 2026-11-29). Garmin frames this as file size, not battery.
- **COROS UltraMax:** the COROS support pages returned 403 to this session. Search summaries of them say the mode switches GPS off periodically, on for 30 s in every 120 s, estimating distance and pace in between, and that it is the least accurate mode ([COROS: UltraMax GPS mode](https://support.coros.com/hc/en-us/articles/360039841212-UltraMax-GPS-mode); [COROS: Battery conservation tips for ultras](https://support.coros.com/hc/en-us/articles/11608550508436-Battery-Conservation-Tips-for-Ultras), not read directly). **Unverified.**
- **Strava (phone):** no sparse-fix mode is documented; the help pages say screen off, and switch off Beacon, Live Segments and audio announcements, and that modern phones "can successfully record more than 5 hours of activity" (Strava pages above).
- **Apple Workout app:** fewer GPS and heart-rate readings in Low Power Mode on supported watches (Apple page above).

**Inference.** The watch makers sell sparse GPS as a whole-run trade of accuracy for hours, with no notion of timed lines. None documents a mode that goes dense near a timing line. A course-aware mode (dense near gates and checkpoints, sparse between) is this app's own design and has no published precedent to copy.

## Recommendation

1. **Ship the screen lever first (options A and B), on both phones, as the long-course default:** screen allowed to sleep, no map work while it is off, voice and haptic cues carry the course. It has no timing risk and is likely the biggest saving.
2. **On Android and Wear OS, make sparse fixes (option C) the second step, gated on box 2:** 1 s within about 300 m of the start, the finish and every checkpoint, 5 s between (10 s only if box 2 shows a real saving at 10 s over 5 s), with the estimator's and arbiter's windows scaled to the interval. On iOS, replace option C with option F (`best` for the course middle, `bestForNavigation` near gates) if box 2 shows a difference.
3. **Do not duty cycle or batch near a gate (options E and G).** Batching mid-course only with the screen off, and only if box 2 shows app wake-ups matter.

## Measurement plan for box 2

Goal: the numbers that decide steps 1-3 above, on the owner's phone(s).

**Runs.** The same outdoor loop, same phone, starting at 100% charge, airplane mode off, the same brightness, 60 minutes each (long enough to read a percentage drop; repeat each arm twice). Arms:

| Arm | Fix interval | Screen | Map |
|---|---|---|---|
| 1 (today) | 1 s | on (wakelock) | live |
| 2 | 1 s | off (pocket) | not drawn |
| 3 | 5 s | off | not drawn |
| 4 | 10 s | off | not drawn |
| 5 (Android) | 1 s receiver, fused at balanced | off | not drawn |
| 6 (iOS) | `best` instead of `bestForNavigation` | off | not drawn |

Arms 3-5 need a debug-only interval and priority override in the recorder; that is a small code change box 2 has to make first.

**How to measure.**

- Android: `adb shell dumpsys batterystats --reset` before the run, then `adb bugreport` after and read it in Battery Historian (GPS on-time, screen-on time, wake-lock time, estimated app mAh); also note the battery percentage before and after.
- iOS: Xcode's Energy Log / Instruments on a tethered warm-up run to confirm location and display share, then the battery percentage before and after for the 60 minute arms (Instruments cannot run untethered for an hour of running).
- Every arm: upload the run and record whether a test park course was timed, the timing difference against arm 1 (seconds), the distance difference (%), and the count of fixes stored.

**Numbers that decide.**

- Screen (arm 1 vs 2): if the screen-off arm saves 30% or more of the hourly drain, step 1 alone is the long-course mode's core. **Inference:** expected, given the example profile values.
- Interval (arm 2 vs 3 vs 4): ship sparse fixes only if 5 s saves at least 10% of the screen-off hourly drain against 1 s; go to 10 s only if it saves a further 10% against 5 s. Below that, the timing and distance risks are not worth it.
- Fused priority (arm 2 vs 5) and iOS accuracy (arm 2 vs 6): adopt if either saves 5% or more with no change in course timing and distance within 1%.
- Any arm: a course that arm 1 times and the arm does not, or a course time more than 1 s from arm 1's, rejects that arm.

The percentage thresholds are this doc's proposal, not from a source; the owner may move them before box 2 runs.

### Measured from real recordings

Since 2026-12-17 the interval question (arm 2 against arm 3) and the screen question (arm 1 against arm 2) no longer wait for bench runs on one phone. Every phone recording saves `metadata.battery`: the battery level at the start and the end, the seconds between, the seconds the receiver was on a sparse interval, the seconds the app was in the foreground, and whether the phone was charged ([run_recording.md § Battery drain per recording](run_recording.md#battery-drain-per-recording-1446), [decisions § 3030](../architecture/decisions.md)). `private.battery_drain_summary(<since>)` groups recordings of 30 minutes or more, never charged, by fix mode (`full`, `mixed`, `sparse`) and `location_provider`, and returns the count and the 25th, 50th and 75th percentile of percent per hour with the median foreground share.

- **Interval.** Compare `sparse` with `full` within `location_provider = gps`, between groups with a similar foreground share. The thresholds above carry over: ship sparse fixes by default only if the median hourly drain is at least 10% lower.
- **Screen.** Within one fix mode, recordings with a low foreground share against those with a high one show what the lit screen costs. The summary gives only each group's median share; a finer split needs a query on the stored objects.
- **What it does not replace.** Arm 4 (10 s; the recorder refuses more than 5 s), arm 5 (fused priority) and arm 6 (iOS accuracy) are not built, so no recording exercises them. Battery Historian's split of the drain by component is still only available from a bench run. Course-time and distance differences against a 1 s recording of the same run still need paired runs.
- **How good the numbers are.** Whole-percent battery levels, no phone model, battery age or brightness, and sparse recordings only from runners who turned the setting on and ran a long timed course. Read the count beside every percentile, and treat a group of a handful of recordings as no result.

## Sources

All accessed 2026-11-29.

- Android: [Optimize location for battery](https://developer.android.com/develop/sensors-and-location/location/battery); [android.location.LocationRequest.Builder](https://developer.android.com/reference/android/location/LocationRequest.Builder); [GnssMeasurementRequest.Builder](https://developer.android.com/reference/android/location/GnssMeasurementRequest.Builder); [Dark theme](https://developer.android.com/develop/ui/views/theming/darktheme); [AOSP power values](https://source.android.com/docs/core/power/values)
- Wear OS: [Always-on apps](https://developer.android.com/training/wearables/apps/always-on); [Health Services ExerciseClient](https://developer.android.com/health-and-fitness/guides/health-services/active-data)
- Apple: [desiredAccuracy](https://developer.apple.com/documentation/corelocation/cllocationmanager/desiredaccuracy); [kCLLocationAccuracyBestForNavigation](https://developer.apple.com/documentation/corelocation/kcllocationaccuracybestfornavigation); [distanceFilter](https://developer.apple.com/documentation/corelocation/cllocationmanager/distancefilter); [activityType](https://developer.apple.com/documentation/corelocation/cllocationmanager/activitytype); [CLActivityType.fitness](https://developer.apple.com/documentation/corelocation/clactivitytype/fitness); [allowsBackgroundLocationUpdates](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowsbackgroundlocationupdates); [pausesLocationUpdatesAutomatically](https://developer.apple.com/documentation/corelocation/cllocationmanager/pauseslocationupdatesautomatically); [allowDeferredLocationUpdates (deprecated)](https://developer.apple.com/documentation/corelocation/cllocationmanager/allowdeferredlocationupdates(untiltraveled:timeout:)); [Use Low Power Mode on your Apple Watch](https://support.apple.com/en-us/108320)
- Competitors: [Garmin About UltraTrac](https://www8.garmin.com/manuals/webhelp/forerunner245/EN-US/GUID-AFF93BBA-2F68-4C2A-9667-DE3168B3C49C.html); [Garmin Data Recording Settings](https://www8.garmin.com/manuals/webhelp/forerunner920/EN-GB/GUID-62E32BA1-D258-421A-A192-D7DB5453F7EB.html); [COROS UltraMax GPS mode](https://support.coros.com/hc/en-us/articles/360039841212-UltraMax-GPS-mode) (not read directly); [Strava battery, iOS](https://support.strava.com/en-us/articles/15402131-extending-battery-life-ios); [Strava battery, Android](https://support.strava.com/en-us/articles/15402055-extending-battery-life-on-android)
- Measurements: [Paek, Kim, Govindan, RAPS, MobiSys 2010](https://doi.org/10.1145/1814433.1814463); [Chen, Tan, arXiv:1503.02656](https://arxiv.org/abs/1503.02656)
