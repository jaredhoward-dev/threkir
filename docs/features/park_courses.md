# Park courses

Standing time-trial courses in state and national parks, each with a yearly
leaderboard. There is no organiser and no race day: a run that covers the course
is timed against it. Virginia was the pilot; the US National Parks follow
(issue #1542: Maine, Ohio, Indiana, West Virginia, Kentucky, North Carolina,
Tennessee, South Carolina, Arkansas, Colorado, California, Arizona, Utah,
Nevada, Washington, Wyoming, Texas, North Dakota, South Dakota, Minnesota,
Hawaii and Alaska so far), then the running parks of the big US cities
(issue #1546: New York, Washington DC, Texas, Pennsylvania, Missouri, Massachusetts and North Carolina so far). Issue #1313;
decisions § 2383.

## What ships today

| Piece | Status |
|---|---|
| `parks` + `park_courses` tables, RLS, grants | Shipped (migration `20271115002383`) |
| Checkpoint rule in the catalogue matcher (`segments` parity pair) | Shipped, web + Dart |
| Live course timing on the Apple Watch (#1446): "Timing started" on leaving the start box, "Finished! 8:42:10" on entering the finish box, each with a buzz (every lap buzzes; the line kept on screen and on the summary is the fastest lap, the one the board keeps: "Finished! Best 21:42" once there are two), by the box rule streamed on the watch's own line fixes (`CourseBoxTiming.swift`, a one-way port of `_scoreByGates`, held to `segments_gate_cases.json` and `park_course_runs.json` to the millisecond) (decisions § 2598, § 2599). The fastest lap is held to the server's physics check before the watch says "Finished!" (`EffortPhysics`, a one-way port held to `segment_effort_physics_cases.json`, decisions § 2708): a lap it refuses (a mocked fix, a jump between fixes, over the activity's ceiling, faster than the world best) says the phone's "This won't count as a course time. Your run is still saved." with the warning buzz instead | Built and simulator-tested on watchOS; the phone sends the `park_course` push on Run this course (row below). The rectangular complication shows the same line in place of RUNNING (#1438, decisions § 2643). Checkpoint cues (#1438, decisions § 2646): "Checkpoint 2 of 6" (`.start` buzz) and once "Missed checkpoint 3. Go back to it, or this run won't count." (`.notification` buzz) on the screen and the complication, by the phone's rule, following the course line the `park_course` push carries (`line_lat` / `line_lng`, thinned to 200 points by the phone, decisions § 2652), or, from a phone that predates it, the armed route when it is this course (`ParkCourse.line(from:)`); XCTests written, run on the macOS CI job only. No device run |
| Season argument on `global_segment_leaderboard` (`p_season`) | Shipped |
| Most-completions board (`global_segment_completions`) | Shipped |
| `park_season` computed field (current year where the park is) | Shipped |
| Leaderboard card near the top of the course page: the runner's place and time this year and the fastest time, leading to the boards; a runner placed past the 50 rows listed gets their own place under them (`global_segment_board_standing`, migration `20280215100000`, decisions § 3003). On the phone the boards are their own page (`ParkCourseBoardScreen`), which a month-close notice and a run's course chip open directly; on the web they stay on the course page, the card shows below 72rem only, and links that name a board end in `#leaderboard` | Built: backend, web, Android + iOS |
| Monthly boards: `p_month` on both boards, `park_month` computed field, `month` / `month_rank` on `run_park_course_times` (issue #1343, migration `20271226001343`, decisions § 2426 / § 2511). See *Months* | Shipped: backend, and on web and mobile the This month / This year / All time control with month arrows (`?period=YYYY-MM` on web), the run-detail places and the sticker |
| Month-close notice `park_course_month_closed` (migrations `20271226011343`..`41343`). See *Months* | Shipped: backend, worker, the web bell and inbox, the phone inbox, and the `notify_park_course_month` switch on both platforms' Notifications. Off behind `park_course_month_notices` until the owner declares it in `prod_config.json` with sign-off |
| Official monthly passport "Run 3 Virginia park courses in {period}" (official catalogue, issue #1343) | Shipped; published by the release's official catalogue stage |
| `park_months` badge (distinct local months with a completion, 3 / 6 / 12 / 24; migration `20271227001343`) | Shipped: `achievement_tiers_met`, `badges.ts`, `badges.dart` and labels in every locale. See *Months* |
| Runners this month per course on the park page (`park_course_month_runners`, migration `20271227011343`) | Shipped, web and mobile, signed in |
| Web `/parks`, `/parks/[region]/[park]`, `/parks/[region]/[park]/[course]` (the full index and the deep-link target; reached from **Run any time** on `/races` (its park cards, a searched course card and its park link, and the section heading's **Map**) and share pages, with a back-link to Races & courses and no run-surface strip of its own; decisions § 2436, superseding the Parks tab of § 2431) | Shipped |
| Web **Run any time** on `/races` (Races & courses, issue #1352): up to eight parks, each a park card (course lines, agency, course count and distance range) opening its park page of courses, nearest first once the page has a place or the runner's location (the park's nearest course start), otherwise region then name; a park whose courses are all closed last (`orderAnyTimeParks` in `lib/parks/any_time_courses.ts`). A course is listed on its own, with distance, shape, its park and this season's record, only when the search finds it by its own name (`anyTimeSearchHits`, `orderAnyTimeCourses`; decisions § 2550). Its own loading, error and `EmptyState`, independent of the race calendar above it. An **All · Races · Courses** switch (`?show=`, `lib/races/races_show.ts`; decisions § 2480) shows either section alone, and Courses lists every park with the place control beside them, 20 at a time behind a **Load {n} more** footer (`anyTimeWindow`, the search and course filters running over every park first; the count and the scroll come back after a park page; issue #1628, decisions § 2985); All's heading carries **See all**, opening the Courses view, beside **Map**; mobile has the same switch, paging, See all and Load more on the Races & courses tab | Shipped |
| `park_course_records()`: this season's record on every course in one call, a security-invoker wrapper over `global_segment_leaderboard` (migration `20271129002436`); verified times only behind the off `park_course_records_verified` gate (`20280118140000`, decisions § 2702) | Shipped; the verified-only record is gated off |
| Mobile `ParkScreen` → `ParkCourseScreen`, with every park on Explore's Park courses layer and in `ParksListScreen` behind its Show all parks (from Races & courses: the park cards, a searched course card and its park link, and the section heading's **Map**, which opens Explore on Park courses and Races with the search carried, decisions § 2965; a course screen's park name links back to its park; decisions § 2480) | Shipped |
| Park and course pages with no signal (mobile, issue #1584): the phone keeps the last 8 park pages, 16 course pages and 16 course routes it loaded (`park_course_cache.dart`, one JSON file in the app support folder, least recently used first out). A park or course page whose read fails shows that copy with "Saved copy from {date}. No connection, so it may be out of date." and Refresh; a page never viewed still says it could not load. While it shows the copy the page re-reads by itself once each time signal comes back (no network to some network, measured from the state `checkConnectivity` reads when the page lands on its copy: the plugin's shared stream sends its current state only to its first listener, the sync service, so this one hears only changes; decisions § 2958) and each time the app returns to the foreground (`saved_copy_refresher.dart`, on the `connectivity_plus` stream the sync service already uses and an `AppLifecycleListener`): fresh data replaces the copy and the note goes, keeping a picked course that is still there; a failed re-read keeps the copy and says nothing, while Refresh pressed by hand still says "Still no connection". One read at a time, the listener goes once fresh data lands or the page closes, and a listener or read that fails is logged and never touches the page. The course page reads its route once on opening (and the park page on a pick), so Run this course starts from the route already on screen, from the kept copy when the read fails. Public catalogue data only: the course list, the course with its segment, and the official route as a non-owner reads it, already clipped by `clipRouteForViewer`; nothing about the reader. The boards, records and runners this month still need signal | Built and widget-tested, Android + iOS; web out of scope |
| Local fixture park (`seed.sql`, "Fixture State Park") | Shipped, local and CI only |
| Geometry pipeline (`scripts/parks/`) and the load (`private.load_park_catalogue`, migrations `20271126002425` + `20271127002429`, last replaced by `20280101001431`; the full list is in [api_database.md](../backend/api_database.md); decisions § 2425, § 2429), run by the release's "Sync production state" step (`scripts/parks/sync.mjs`) | Shipped. Pocahontas (Beaver Lake Trail + the five Swift Creek distances) was loaded by hand on 2026-11-10; every backend release since re-syncs it. Since decisions § 2826 its Swift Creek half, marathon and 50K are held on `road_connector` (TIGER service roads open to cars, over 250 m in one go), but they are already loaded, so they stay open in production with their old route guides (`held_live`, § 2602) until the owner closes them with an ops task or the fire roads' OSM tags are corrected. The Virginia Capital Trail (a `trail`, nine point-to-point and out-and-back courses up to 50 miles, decisions § 2581) is staged by the go-live gate (every course crosses a trunk road, or a primary road with no signal, at grade; the Shiplock marathon and the Jamestown marathon also have no public car park within 800 m of an end; and since § 2826 six courses also fail `road_connector` on the Charles City on-road stretch: Herring Creek Road and State Route 640, 290 m each, and Courthouse Road, 574 m). High Bridge Trail State Park (a state park that is a rail trail, so a `park`: it has its own hours; six linear race courses, 10K to 100K) loads its 10K and 50K and holds the other four (§ 2602). Whether a park loads is the gate's call (decisions § 2600). See *Loading courses* |
| Live course timing on the Wear OS watch: "Timing started" / "Finished! 8:42:10" with a buzz (each lap announced with its own time; the screen and the summary keep the fastest, "Finished! Best 21:42", what the board keeps), fed every stored line fix at its stored `ts`, by the matcher's box rule ported to Kotlin (`LiveCourseTimer.kt`, the `live_course_timer` pair, held to `fixtures/park_course_runs.json`; issue #1446, decisions § 2595) (decisions § 2595, § 2599); a lap the matcher times is "Finished!" only when the board's effort (the fastest lap) also passes the physics check `segment-match` applies (`EffortPhysics.kt`, the `effort_physics` port, held to `fixtures/segment_effort_physics_cases.json`, the recording's activity type, every stored fix with its `mocked` and `offTrack` flags), and otherwise reads the phone's "This won't count as a course time. Your run is still saved." on the screen, the tile and the summary, with no buzz or voice (decisions § 2707); the active-run tile shows the same line in place of RUNNING (#1438, decisions § 2643); checkpoint cues (#1438, decisions § 2646): "Checkpoint 2 of 6" with the step buzz and once "Missed checkpoint 3. Go back to it, or this run won't count." with the "speed up" buzz, spoken only while `voice_feedback_enabled` and `voice_cue_types.park_course` are on (the start and finish lines too; the phone's own "Park courses" switch, a device-bag write the watch cannot read, rides the `/park_courses` item as `park_course_voice` and is re-sent when it changes, and wins over the universal bag, which still decides for a phone that does not send it, decisions § 2652; the master switch `voice_feedback_enabled` rides the same item and wins the same way, and the phone sends either key only once it knows the value, decisions § 2656; the buzzes always fire), on the screen and the tile, by the phone's rule over the pushed course line (`CourseLinePlacer.kt`; `LiveCourseCheckpointCuesTest`) | Built and unit-tested; the phone writes the `/park_courses` Data Layer item (row below), not yet run on a device |
| The phone puts courses on the watches (#1446): Run this course sends the course to the wrist. Wear OS gets the courses the runner navigated, newest first, up to 8, as `/park_courses` (`watch_park_courses.dart` + `WearParkCoursesBridge.kt`, held to `fixtures/wear_park_courses_payload.json`), restated at startup, re-read against every full catalogue read (a course pulled or closed since leaves the wrist; each one still listed is read whole by id and sent as it stands, or kept as stored if that read fails) and emptied on sign-out, every operation run in the order it was asked for so a sign-out cannot be undone by a Navigate in flight (decisions § 2715); the Apple Watch gets the one being navigated as its armed route plus the `park_course` push, which carries the course line too (`AppleWatchRouteBridge.armParkCourse`, claim (7c) of `check_watch_ios_source.mjs`), and every other arm clears it. The phone records the course the wrist was last told to time (`AppleWatchRouteBridge.armedParkCourse`), so the same full catalogue read clears an armed course pulled or closed since, re-arms one edited since (only when what the wrist would be told changed) and keeps it when its by-id read fails; a sign-out clear that finds no watch to take it (unpaired, or the watch app missing) is held by the native bridge and sent when the watch is next there (decisions § 2716). Public catalogue geometry only | Built and unit-tested on both phones, no paired device run |
| Server-side matching (issue #1313 Phase 1) | Shipped (migration `20271117002392`, decisions § 2392 / § 2393). See *Matching* |
| Launch backfill (`enqueue_segment_backfill`) | Shipped; an operator call per new course |
| Start and end lines; loop courses | Shipped (#1308, migration `20271122002402`, decisions § 2402 / § 2403). See *Matching* |
| Badges (`park_courses` / `park_complete` / `park_passport`), passport challenge metric, recap entries, course share sticker | Shipped (migration `20271123002404`, decisions § 2404 / § 2405); see *Collections*. The `parks` metric and `park_collection_id` scope: migration `20280130110000`, decisions § 2903 |
| "Report a problem with this course" (issue #1346, migrations `20271213000001`..`005`, decisions § 2449): signed in or signed out, on web and mobile, reviewed and acted on from `/admin/reports`. See *Reports and closures* | Shipped |
| NPS closures job (`park-closures-sweep`, migrations `20271214131302` + `20271214131303`, decisions § 2454): a daily read of NPS alerts that flags courses for operator review at `/admin/park-alerts`, closing one itself only for an alert that leaves nothing to weigh and only with `park_course_alert_close` on (decisions § 3268). Inert until `NPS_API_KEY` is set and the schedule is armed. See *Reports and closures* | Shipped (code); waits on the NPS key |
| Closure pages of parks with no feed (issue #1647, decisions § 3205): a daily read of the pages each park's spec cites, which opens a draft pull request when a notice changed, never closing a course. See *Closure pages of parks with no feed* | Shipped (code); the workflow has not run yet |
| Run detail park course chips: the owner sees each park course the run completed, its time and its place on that season's board, linking to the course (web + mobile). A course the run started and got no time on gets a card below the chips saying which rule it missed (stopped short, a missed checkpoint, too far off the course, the wrong way round) with a bar of how far along it got, linking to the course; owner only, and a failed read leaves the cards out (web `RunParkCourseAttempts.svelte` over `fetchParkCourseAttempts`, issue #1446) | Shipped |
| Run detail park course attempts, mobile half (#1446): the owner sees one card per park course the run started but got no time on, the one sentence saying which rule it missed (stopped short, missed checkpoint n of count, off the course, wrong way round) and a bar of how far along it got in their unit, opening the course; a failed read leaves the section out (`RunParkCourseAttempts`, `get_run_park_course_attempts`) | Shipped on mobile |
| Indexable course page `/share/course/<region>/<park>/<course>` + sitemap | Shipped (decisions § 2394); live with the next `terraform apply` + `web@*` deploy. See *SEO* |
| Indexable park pages | Not built; see *SEO* |
| Live start and finish on the phone (#1446): following a course's route, the run screen says "Timing started" on leaving the start box and "Finished! 8:42:10" with a buzz when the board would time the run (the same `computeGlobalSegmentEffort`, then the same physics check, decisions § 2705), and a stop between the two says on the summary that it won't count and the run is still saved. The pre-run and live maps draw the course's green and red boxes; the top chip says how far it is to the start line, then "In the start box", then counts the course itself down from the start (not the route's walk-in); Start says once "Timing starts when you leave the start box." (decisions § 2606). Off the line by more than the 35 m checkpoint tolerance it says "You're off the course. Head back to checkpoint 3." (voice, buzz, banner, once until back within 25 m); the live map numbers each checkpoint and ticks it when passed (the matcher's own `advanceCheckpointWalk`); the to-go chip and "Timing started: {course}" name the course; and a run that chose no course gets none of this: the courses starting within 400 m (`fetchParkCoursesStartingIn`) are followed in silence so the finished summary can know a time offline, and nothing reaches the screen, the voice or the haptics (issue #1661, decisions § 3096, reversing the adoption this row shipped with). See [run_recording.md § Live park course timing](run_recording.md#live-park-course-timing-1446) (decisions § 2597) | Shipped, Android + iOS; web records no runs |
| The start before Start on the phone (#1584): with a course loaded and a fix outside its start box, the idle Run page's map says how far the start line is under the GPS chip, at the map's end edge, frames the runner and the start box together and joins them with a dashed pointer (`courseApproach` in `live_course_timing.dart`, the tracker's own waiting rule; `LiveRunMap.keepInView`). In the box the chip reads "In the start box" and the map returns to the runner; past 5 km (`kPreRunStartInViewM`) only the chip shows. A last-known position is not measured from. When the course stores a walk to its start (`park_courses.walk_in`), the map draws that walk dashed, as the course page does, in place of the straight pointer and frames it with the runner and the start box, the chip says what is left along it once the runner is within 40 m of it, and the line is named on the map; the recording map keeps drawing it after Start (see The walk to the start, decisions § 2936). With no walk, or one that cannot be read, the pointer is the straight line as before | Shipped, Android + iOS; web records no runs |
| Checkpoint voice cues on the phone (#1438): while a course is timed live, "Checkpoint 2 of 6" with a buzz as the matcher's checkpoint walk passes each one, once each; a runner who gets past a checkpoint without passing it (or enters the finish box without it) hears once "Missed checkpoint 3. Go back to it, or this run won't count.", by the attempt card's own `skipped_checkpoint` rule (`CourseLinePlacer`, decisions § 2642); every spoken course cue sits behind its own Voice cues toggle, Park courses (`park_course`), on by default. See [run_recording.md § Live park course timing](run_recording.md#live-park-course-timing-1446) | Built, Android + iOS; both watches too (rows above, decisions § 2646), not yet run on a device |
| Geometry credit in GPX / KML exports, course GPX (web download, mobile share) | Shipped (decisions § 2395); see *Attribution* |
| Help guide `park-courses`, Learn page `/learn/park-courses-how-timing-works` | Shipped |
| Route guide per course (`park_courses.route_guide`, migration `20271212001344`, decisions § 2448): generated with the geometry, shown on the course page, the share page, its search text and the GPX, web + mobile | Shipped; every guide stays marked as a draft until someone sets its `ground_checked_at`, which holds no park back (decisions § 2600). See *Route guide* |
| Staged parks and held courses: a park's `release`, derived by the go-live gate's machine checks into its manifest (`live`, `live` with `held` courses, or `staged` naming the failing checks), decides what the release sync loads; a held course is never created and, if already loaded, never closed (`held_live`); a staged park is validated and reported, never loaded (decisions § 2460, § 2600, § 2602). The gate's one note, `start_parking` (a loop whose lap passes within 100 m of a public car park while the start is over 150 m from every one), holds nothing: the build prints it so a course that could start at a lot is looked at (decisions § 2899). See *Loading courses* | Shipped |
| Third-party event marks refused by the catalogue build and payload check (parkrun / parkwalk in any spelling, or a link to its site), decisions § 2460. See *Wording and safety* | Shipped |
| "Times here are Threkir times…" notice on every course page and share page, and the `shared_use` give-way note (`park_courses.shared_use`, migration `20271215120001`), web + mobile | Shipped |
| Start and finish coordinates to copy, with directions to each, on the course page (web + mobile) and on a web race page with a linked course (`courseEnds` / `formatLatLng` in the `park_courses` pair; decisions § 2551). See *The pages* | Shipped |
| **Deep Run Park, 5 km and 10 km (2 laps)** (Henrico County, VA; issues #1345, #1430): built from OSM under `scripts/parks/catalogue/us-va/deep-run/` | **Live** once a backend release loads it, 1 of 2 courses; **held** by the go-live gate: `deep-run-park-5k` (`backtrack`) |
| **James River Park Loop, half-marathon distance and marathon distance (2 laps)** (James River Park System, City of Richmond; issue #1430): one 20,746 m ring of the park built from OSM under `scripts/parks/catalogue/us-va/james-river-park/`, with one 7.7 m join and 13 m across the Tredegar Street lot (`road_connectors`) | **Live** once a backend release loads it: all 6 courses pass the go-live gate |
| **Pony Pasture Loop, 5 km and 10 km (2 laps)** (James River Park System, City of Richmond; issue #1430): built from OSM under `scripts/parks/catalogue/us-va/james-river-park/` beside the Forest Hill Park courses | **Live** once a backend release loads it: all 6 courses pass the go-live gate |
| **Rockwood Park, 5 km and 10 km (2 laps)** (Chesterfield County, VA; issue #1430): built from OSM under `scripts/parks/catalogue/us-va/rockwood/` | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Cold Harbor, 5 km and 10 km (2 laps)** (Richmond National Battlefield Park, NPS `rich`; issue #1430): built from OSM under `scripts/parks/catalogue/us-va/cold-harbor/`, joining the three trail pieces along the tour road (`trail_review.road_connectors`, a `road` step in the guide) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Powhite Park, 5 km and 10 km (2 laps)** (City of Richmond; issue #1430): built from OSM under `scripts/parks/catalogue/us-va/powhite-park/` | **Live** once a backend release loads it: both courses pass the go-live gate since the lap was re-pinned to walk the whole arc of way 570752216 (4,631.1 m a lap, no stub; § 2849) |
| **Poor Farm Park, 5 km, 10 km (2 laps) and half-marathon distance (3 laps)** (Hanover County, VA; issue #1430): built from OSM under `scripts/parks/catalogue/us-va/poor-farm/`, closing two near-miss junctions with `trail_review.joins` | **Live** once a backend release loads it: all 3 courses pass the go-live gate since the 5K and 10K lap was re-pinned to walk the whole arc of way 279650397 (4,854.5 m a lap, no stub; § 2849). The owner asked (2026-12-09) for the starts to move to a car park. The 10K (2 x 4.6 km, 0 % backtracking) and the half (3 x 6.8 km, 8 %) now start 25 m along the trail from lot way/264554721 on the park road, on laps `scout.mjs --lot way/264554721 --lot-junction 6116970541` found, and pass every check. The 5K now starts at the same lot too (§ 2905): one 4.2 km lap through the same junction, the start 60 m along the lot's trail (the scout's `LOT_START_IN_M`, twice the gate's 30 m runout), after the gate held the 25 m version on `end_runout`; the lap leaves the junction on the 10K's way and never runs the start trail, since the scout now keeps a fixed lead-in's edges out of the loop as well as the spur. All three courses pass every check with no `start_parking` note. The lot the old 5K loop passed (way/264554025) still has no OSM trail to the singletrack (its footways end 32.6 m from the path, over the 10 m join limit) |
| **Pole Green Park: no course** (Hanover County, VA; issue #1430): nothing under `scripts/parks/catalogue/`. The county's 5K cross-country course map (open field and a woodland loop, separate start and finish lines) and trails map are the land manager's maps, but OSM has only 1.6 km of four unnamed paths here (2026-12-04) and none of the course or the loops, and the build takes geometry only from OSM. Once the course is mapped, the 10K needs a lap that closes on itself, not the county's line-to-line course run twice (§ 2857) | **Not built**: waits on the XC course and woodland loops being mapped in OSM |
| **Gaines' Mill: no course** (Richmond National Battlefield Park, NPS `rich`; issue #1430): nothing under `scripts/parks/catalogue/`. The NPS brochure's three trail loops add up to about 4.3 km and the scout finds no 5K loop. OSM names the trail "Confederat Attack Trail" (ways 834815642-834815644, 1115987537); the NPS spelling is "Confederate Attack Trail", and since the route guide prints OSM names as they are, a course on it would show the typo until OSM is corrected. The 2020 NPS brochure describes it as a public trail; the park's current trails page doesn't name it (§ 2857) | **Not built**: too short for a 5K |
| **Bryan Park: no course** (City of Richmond; issue #1430): nothing under `scripts/parks/catalogue/`. Scouted on paved park roads at 27 to 29% backtracking in 2026-11, and again on 2026-12-09 with the Fall Line Trail mapped through the park (9.3 km of trail): the best 5K lap still repeats 24% of itself with no start clear of the lap, over the 15% cap (decisions § 2898). | Not built; the two near-miss junctions the scout found are on #1595 |
| **First Landing State Park, 5 km, 10 km, half and marathon (2 laps)** (Virginia DCR, Virginia Beach; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/first-landing/`, every way checked against the DCR trail guide; the half is one 20.7 km lap | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **James River State Park, 5 km, 10 km, half and marathon (2 laps)** (Buckingham County, Virginia DCR; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/james-river-state-park/`, one loop per distance with a shared lead-in from the Discovery Area lot, every way checked against DCR's trail guide and Avenza map. The 5K, half and marathon run the River Trail, which DCR's page said on 2026-12-30 has sections closed by flooding, with no reopening date: they carry an open-ended `seasonal_closures` entry from that day and stay closed until a reopening date is set in the spec; the 10K does not use the River Trail and stays open | **Live** once a backend release loads it: all 4 courses pass the go-live gate; three are closed from 2026-12-30 until the flood closure gets a reopening date |
| **Douthat State Park, 5 km, 10 km, half and marathon (2 laps)** (Virginia DCR, Bath and Alleghany Counties; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/douthat/`, every walked way a named trail in DCR's trail guide, unnamed OSM paths refused; the half is one 20.8 km lap. Mountain course | **Live** once a backend release loads it: all 4 courses pass the go-live gate (the 5 km re-pinned off a dead-end stub, § 2850) |
| **Shenandoah River State Park, 5 km, 10 km (2 laps) and half (3 laps)** (Virginia DCR, Warren County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/shenandoah-river/`, every walked way a named trail in DCR's trail guide (shared with bikes and horses), unnamed OSM connectors refused. No marathon: the longest no-repeat loop is 8.8 km | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Sky Meadows State Park, 5 km, 10 km and half (2 laps)** (Virginia DCR, Fauquier County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/sky-meadows/`, every walked way a named trail in DCR's trail guide, the 10 km and half on the Appalachian Trail. No marathon: the only loop that fits three laps measures 13,999 m, under the 14 km minimum lap | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Hungry Mother State Park, 5 km, 10 km and half (3 laps)** (Virginia DCR, Smyth County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/hungry-mother/`, every walked way a named trail in DCR's trail guide (Lake Trail Loop, C.C.C., Molly's Knob and Ridge trails, shared with bikes), each a loop that repeats none of its own trail from a Lake Trail Loop lead-in; the 10 km is one 8.1 km lap and the half three 6.4 km laps. Short, steep climbs. No marathon: the best three 14 km laps backtrack 21 % each, over the 15 % cap | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Chippokes State Park, half (3 laps)** (Virginia DCR, Surry County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/chippokes/`, three 6.8 km laps of the eastern Equestrian Trail loop (DCR's trail guide; flat, unpaved, through woods and along the Chippokes Creek marshes, shared with horses and bikes) from a 493 m Equestrian Trail lead-in; each lap repeats about 2 % of itself. The start sits on the lead-in by the equestrian parking area, 338 m from the nearest car park and clear of Chippokes Farm Road. No 5 km or 10 km: OSM's straight "Lower Chippokes Creek" footway (way 20515256, `access=no`) is not a trail on DCR's map and is refused, and without it the shortest loop on DCR's trails is 6.3 km, too long for a one-lap 5 km, while the best two-lap 10 km backtracks 16 %, over the 15 % cap; one 6.8 km lap behind a 1.6 km lead-in would pass the gate only because the lead-in hides about 32 % repeated running, so it was not built | **Live** once a backend release loads it: its course passes the go-live gate |
| **Caledon State Park, 5 km, 10 km (2 laps) and half (3 laps)** (Virginia DCR, King George County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/caledon/`, every walked way a named hiking-only trail in DCR's trail guide (Smoot, Fern Hollow, Poplar Grove, Laurel Glen, Benchmark, Belmont, Cedar Ridge) plus the 60 m visitor-center walkway from the Smoot Trail to the Fern Hollow trailhead, with one 5.1 m join where OSM leaves a near-miss junction. A 429 m lead-in from the Smoot Trail start, then the 5 km and 10 km run 4.6 km laps and the half 6.8 km laps that add Cedar Ridge and a 215 m out and back on the Smoot Trail. Boyd's Hole Trail (eagle-nesting closures in past years) is not walked; the whole park closes a few days each November and December. No marathon: three 14 km laps would backtrack 38 % | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Grayson Highlands State Park, 5 km and 10 km (2 laps)** (Virginia DCR, Grayson County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/grayson-highlands/`, every walked way a trail in DCR's trail guide (Horse Trail North and East shared with horses; the start on the Appalachian Spur Trail), with one unnamed 118 m OSM way kept as the Cabin Creek Trail's start at Massie Gap and the other unnamed paths refused; a 4.7 km lap. High, rocky course around Massie Gap (1,300 to 1,470 m). No half: the longest no-repeat lap on the named trails is 6.4 km, and its 0.9 km lead-in puts the start 877 m from the nearest car park, over the 800 m limit. No marathon: no lap reaches 14 km | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Sweet Run State Park, 5 km, 10 km (2 laps) and half (3 laps)** (Virginia DCR, Loudoun County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/sweet-run/`, every walked way a named trail in DCR's trail guide and park map (shared with horses), day-use walkways and unnamed paths refused (among them way 1222817664, a loop off the Mountain View Trail DCR's map does not draw, § 2850); the Arnold Trail runs on gravel Arnold Lane (`highway=track`, private to motor vehicles) where DCR draws it. Each course starts on the Derry Loop Trail: the 5 km and 10 km on one 5.0 km loop that repeats none of its own trail, the half on three 6.4 km laps. Four wet crossings from DCR's map are recorded as fords (Piney Run, Lower Sweet Run, Bypass, and Butterfly Alley over Sweet Run, where OSM maps a footbridge from aerial imagery: DCR's word kept until checked on the ground; the route guide follows the list there too and calls it a ford, issue #1492; the other listed crossings are placed from the snapshot's `waterways`, decisions § 2664, so every Sweet Run course shows the no-bridge notice). No marathon: three 14.1 km laps backtrack 33 %, over the 15 % cap | **Live** once a backend release loads it: all 3 courses pass the go-live gate (the half re-pinned off a dead-end stub and given a longer lead-in, § 2850) |
| **Twin Lakes State Park, 5 km and 10 km (2 laps)** (Virginia DCR, Prince Edward County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/twin-lakes/`, every walked way a named trail in DCR's trail guide: a 457 m Beaver Point Trail lead-in (hiking only), then a 4.6 km lap of the Otter's Path Trail (shared with bikes) that takes Poplar Pass, OSM's name for DCR's Otter's Path High Water Route, and crosses Cedar Crest Road. The unnamed track 744519186 is refused. No half: on DCR's named trails the best is three 7.0 km laps that each repeat 17 % of themselves, over the 15 % cap (rescouted 2026-12-01, unchanged). OSM leaves the Dogwood Hollow Trail cut off from the network, 66 m from where Poplar Pass meets Twin Lakes Road; with that link checked on the ground and mapped, the scout rates a half of three 7.0 km laps at 4 % (decisions § 2691). Rechecked 2026-12-04: the link is still unmapped and the best half re-runs 16 % per lap, so it stays unbuilt (§ 2855). Rechecked 2026-12-13 (OSM data of 2026-12-14T04:27Z): unchanged, 16 % per lap, and no DCR trail GIS layer was found to cite as a land-manager connector, so the link still has to be mapped in OSM | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Occoneechee State Park, 10 km, half (3 laps) and marathon (3 laps)** (Virginia DCR, Mecklenburg County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/occoneechee/`, every walked way part of DCR's Panhandle Multi-use Trail (shared with bikes and horses), every course from one 380 m lead-in from the trail's west end. The half: three 6.9 km laps of the PMT Loop, each with a 175 m out and back on the Panhandle Trail (3 % repeated), its start about 450 m from the nearest car park. The 10 km: one 10.0 km lap (a 180 m out and back on the trail's western branch, the PMT Loop and its 0.4 mi cut-off), start about 600 m from the car park. The marathon: three 14.0 km laps over the PMT Loop's eastern 1.5 mi section with a 770 m out and back at the far end, start about 550 m from the car park; the scout put the 10 km and marathon laps at 13 % and 14 % repeated, under the 15 % cap. No 5 km: the Beaver Pond Trail's 4.7 km ring is reached by a 1.9 km connector from the PMT car park, the only one OSM maps near it, so no start lies within 800 m of a car park | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Kiptopeke State Park, 5 km and 10 km (2 laps)** (Virginia DCR, Northampton County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/kiptopeke/`, on the Baywoods, Raptor and Songbird trails (named in OSM) and the Brown Pelican and Mockingbird trails (unnamed in OSM, drawn where DCR's trail guide map draws them), all hiking and biking trails on DCR's guide. Each course starts on the Wren Trail by the cabins and runs one 4.9 km lap (two for the 10 km) that goes out to the Baywoods Trail's north end and back, about 3 % of the lap: the loop alone is 4.8 km, too short for a 5 km behind the 144 m Wren Trail lead-in. The unnamed paths by the camp store and Monarch Meadow are refused | **Live** once a backend release loads it: both courses pass the go-live gate |
| **York River State Park, 5 km and 10 km (2 laps)** (Virginia DCR, James City County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/york-river/`, every walked way a hiking or hiking-and-biking trail on DCR's trail guide (Taskinas Creek, Mattaponi and Beaver trails hiking only; Woodstock Pond and Backbone trails shared with bikes), with the unnamed OSM links designated where the guide map draws them. One 4.5 km lap (two for the 10 km) around the visitor center from the fork of the Taskinas Creek Trail, its stem and the day-use path run out and back (12 %); the start is on the Taskinas Creek loop, within 650 m of the visitor-center car parks. The mountain-bike-only trails (John Blair, Bobcat Run, Black Bear Run, Marl Ravine, Laurel Glen), the equestrian Meh Te Kos trails and the storm-closed Majestic Oak boardwalk are refused; the south of the park is not used (decisions § 2680) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Powhatan State Park, 5 km and 10 km** (Virginia DCR, Powhatan County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/powhatan/`, every walked way a trail on DCR's trail guide (the unnamed OSM ways are the Pine Trail's inner links and the Cabin Trail's east hook as the guide map draws them). The 5 km is one 4.4 km loop of the Campground, Pine, Big Woods and Cabin trails behind a 338 m Coyote Run and Campground Trail lead-in. The 10 km is one 9.9 km lap that adds Coyote Run, Gold Dust, Turkey and River trails, starts on the River Trail by the canoe launch, crosses Powhatan State Park Road twice and re-runs the Campground Trail link and a short Gold Dust spur, within the 15 % cap. The issue's 2 × 5 km at 12 % was beaten by the single 10 km lap. DCR closes the trails to bikes and horses in wet weather; foot use stays open | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Machicomoco State Park, 5 km, 10 km (2 laps) and half (3 laps)** (Virginia DCR, Gloucester County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/machicomoco/`, every walked way a trail in DCR's trail guide: the paved Loop Trail (hiking and biking) around the park road and the Forestry Trail (hiking only), joined by an unnamed 81 m OSM way read as the Forestry Trail's link where the guide map draws it meeting the Loop Trail. The 5 km and 10 km start on that link and run one or two 4.9 km laps of the Loop Trail, crossing Timberneck Farm Road and Braeburn Lane each lap. The half starts on the Forestry Trail and runs three 7.0 km laps: the Loop Trail, the Forestry Trail back through the woods, and a 0.5 km out and back on the Loop Trail that turns about 50 m short of the Forestry Trail junction (7 % repeated; the route guide's turnaround step gives the turn, decisions § 2655). No join is needed. The unnamed paved path off the Loop Trail's north side is refused. Nearest mapped car park about 600 m from each start. No marathon: three 14.1 km laps would repeat 43 % | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Lake Anna State Park, half (3 laps)** (Virginia DCR, Spotsylvania County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/lake-anna/`, every walked way a trail on DCR's trail guide map. A 394 m lead-in on the Sawtooth Trail, crossing Cabin Road, then three 6.77 km laps of the Sawtooth, Glenora, Big Woods, Cedar Run and Turkey Run Trails, no lap re-running its own trail. Each lap crosses the Cabin Road trailhead car park on its parking aisle (way 696004653) as a 13 m road connector between the Turkey Run Trail's end and the short path to the Sawtooth Trail (way 696224359), which the route guide names as a `road` step (decisions § 2674). The trails are shared with bikes and horses, so the start note asks runners to give way to horses. Nearest mapped car park about 190 m from the start. No 5 km, 10 km or marathon: each would need the Mill Pond Trail's 11.9 m near-miss read as a join, and #1433 asks for the half only | **Live** once a backend release loads it: its course passes the go-live gate |
| **Seven Bends State Park, 10 km and half (2 laps)** (Virginia DCR, Shenandoah County; issue #1433): built from OSM under `scripts/parks/catalogue/us-va/seven-bends/`, every walked way a trail in DCR's trail guide or October 2026 park map (Pawpaw Hollow, River Bend Rise, Talus, Reservoir and, for the half, Stonecrop Ridge; hiking and biking, no horses), plus 2.3 km of the Forest Service's Massanutten Trail and the 2.4 km switchback link up to it (unnamed in OSM) that DCR's map draws outside the park on National Forest land. Both courses start on a 1.5 km Pawpaw Hollow Trail lead-in from the Bass Bight Trail, the start line within 800 m of the Hollingsworth Access car park, then the 10 km runs one 8.1 km lap (back to Reservoir Trail by its lower link) and the half two 9.4 km laps that add the Stonecrop Ridge Trail; no lap repeats its own trail. Steep mountain course (about 440 m of climb for the 10 km, 930 m for the half). The unnamed track 974090034 beside the Stonecrop Ridge Trail is refused. No 5 km: the best 5 km lap backtracks 29 %, over the 15 % cap. No marathon: it would take four laps | **Live** once a backend release loads it: both courses pass the go-live gate |
| **False Cape State Park: no course** (Virginia DCR, Virginia Beach; issue #1433): nothing under `scripts/parks/catalogue/`. The scout's 5.0 km loop (OSM ways 20612218, 20612827, 20613935, 20613988, 0 % backtracking) would carry the 5K and a two-lap 10K, but no start in the park can pass the go-live gate's `parking` check (a public car park within 800 m). DCR's trail guide and park page say there is no public vehicle access at any time; day visitors park at the Back Bay National Wildlife Refuge visitor center (about 4 miles from the park's north boundary) or Little Island City Park, and come in on foot, by bike, by boat or on the reservation-only tram. From November 1 to March 31 the refuge's East and West Dike trails are closed and the only land route is the beach. OSM maps no car park inside the park; the nearest to the scout's start are 5.4 km south (a sand lot in Carova, NC, reached by four-wheel drive on the beach) and 8.8 km north (the refuge visitor center). The gate is not widened for a walk-in park (decisions § 2681, rechecked § 2856) | **Not built**: no public car park within reach of any start |
| **Manassas National Battlefield Park, 5 km and 10 km (2 laps)** (NPS `mana`; issue #1434): built from OSM, every walked way checked against the NPS Public Trails layer, under `scripts/parks/catalogue/us-va/manassas/`. No half or marathon: every 21.1 km loop crosses US-29 or VA-234 at grade four or more times a lap | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Prince William Forest Park, 10 km, half and marathon (2 laps)** (NPS `prwi`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/prince-william-forest/`, every walked way matched to the NPS Public Trails layer or one of the park's fire roads (Chopawamsic backcountry left out: permit only); the 10 km is one 9.0 km lap, the half one 21.1 km lap. No horses; bikes on the fire roads only. No 5 km: the scouted loop backtracks 18 % | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Great Falls Park, 5 km, 10 km (2 laps) and half (3 laps)** (NPS `grfa`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/great-falls/`, every walked way matched to the NPS Public Trails layer; Old Carriage Road and the Ridge and Matildaville trails are shared with horses (and bikes on the first two). The Difficult Run Trail is refused (NPS reports a washout), so the half is three 6.9 km laps rather than the scouted two of 10.6 km. No marathon: it would take four laps | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Elizabeth Furnace and Signal Knob, 5 km, 10 km (2 laps), half and marathon (2 laps)** (USFS, George Washington & Jefferson National Forests; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/elizabeth-furnace/`, every walked way matched to a Forest Service system trail in the NFS Trails layer (Mudhole Gap, Sidewinder, Tuscarora-Bear Wallow, Bear Wallow Spur, Massanutten), none in Wilderness, all shared with bikes and horses. Every course starts from a 453 m lead-in on the Mudhole Gap Trail by the Picket Spring lot; the 5 km is one 4.7 km lap, the half one 20.9 km lap over the ridge past the Signal Knob overlook with an out-and-back on the lower Tuscarora-Bear Wallow Trail, and its lap fords Little Passage Creek (a ford step in the half's and marathon's guides, placed from the snapshot's `waterways`, decisions § 2664). An organised race needs a USFS event permit | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Petersburg National Battlefield, Eastern Front, 5 km, 10 km (2 laps) and half (3 laps)** (NPS `pete`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/petersburg-eastern-front/`, every walked way matched to the NPS Eastern Front trail map and the NPS Public Trails layer. The 5 km is one 4.5 km lap of the Encampment Loop with a short out-and-back, the 10 km two 4.2 km laps of it, the half three 6.9 km laps adding the Harrison Creek Loop; every lap crosses the tour road (Siege Road) twice. Refused: Poor Creek north of Fort Haskell (NPS closed it after a washout), the walking-only interpretive trails at Fort Stedman, and the Harrison Creek stretch OSM marks closed in 2020, so the scouted single-lap 10 km and 2-lap half (both over those ways) are not built. Shared with horses and bikes. No marathon: it would take four laps | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Chancellorsville Battlefield, 5 km and 10 km (2 laps)** (Fredericksburg & Spotsylvania NMP, NPS `frsp`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/chancellorsville/`, every walked way matched to the NPS Public Trails layer and the park's Chancellorsville History Trail map. A 4.6 km loop of the History Trail plus an out-and-back on its eastern arm, 5.0 km a lap; each lap crosses Elys Ford Road and Bullock Road twice and Hooker Drive once at grade | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Theodore Roosevelt Island, 5 km and 10 km (2 laps)** (George Washington Memorial Parkway area, NPS `this`, region US-DC; issue #1434): built from OSM under `scripts/parks/catalogue/us-dc/theodore-roosevelt-island/`, filed under DC per the owner's decision (the island is in the District; only its lot is in Arlington), every walked way matched to the NPS Public Trails layer (THIS and GWMP). A 3.6 km loop of the island's Swamp, Woods and Upland Trails, reached by a 750 m lead-in from the Mount Vernon Trail by the Virginia-shore lot (bikes on that stretch) over the footbridge; the 10K's 4.3 km lap adds out-and-backs to the island's south tip and toward the memorial plaza. The scouted 3% lap ran through the memorial plaza, which OSM has since remapped with gaps over the 10 m join limit, so it was not used. The lead-in crosses the lot's driveway at a marked crosswalk; the island is foot only. The 5K was re-pinned off an 8.2 m stub at the Swamp Trail fork (§ 2847) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Appomattox Court House National Historical Park, 5 km and 10 km (2 laps)** (NPS `apco`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/appomattox-court-house/`, every walked way matched to the NPS Public Trails layer and the park's hiking trails page: the Stage Road, Sweeney and Tibbs trails and the village lanes, 5.0 km a lap. The scouted loop's two gap joins (12.4 m and 12.7 m, over the gate's 10 m) and two unnamed paths the NPS map does not show are refused, so the lap takes a longer out-and-back on the Sweeney Trail; the start is on Bocock Lane, within 250 m of the village car park. The village trails are open 9:00 to 5:00 | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Shenandoah National Park, Big Meadows and Skyland, 5 km, 10 km (2 laps), half and marathon** (NPS `shen`; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/shenandoah-big-meadows/`, every walked way a trail on the NPS Skyland, Big Meadows, Hawksbill and Whiteoak Canyon maps and the NPS Public Trails layer (the yellow-blazed horse trails and fire roads are shared with hikers; the canyon trails are hiking only). The 5 km and 10 km are a 4.9 km Limberlost and Whiteoak Canyon loop, the half one 19.8 km lap with Cedar Run, and the marathon one 36.5 km lap from Big Meadows to Skyland with a 2.9 km Appalachian Trail lead-in each way. Each lap repeats none of its own trail. Steep mountain courses (the marathon climbs about 1,950 m); the marathon crosses Skyline Drive (OSM `secondary`, so the gate's major-road rule passes it) twice at grade, once across a trail_review join, which the guide and the gate now read as a crossing | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Shenandoah National Park, Loft Mountain and Big Run, 5 km, 10 km (2 laps), half and marathon** (NPS `shen`, south district; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/shenandoah-loft-mountain/`, every walked way a trail on the NPS Public Trails layer, the Appalachian Trail (not in that layer's SHEN features) or Madison Run Fire Road (an NPS fire road open to hikers and horses); the unnamed OSM ways read from the layer are listed in `trail_review.access_notes`. The 5 km and 10 km are a 4.96 km Loft Mountain loop (Frazier Discovery Trail, Appalachian Trail and campground trails) from Amphitheater Parking, crossing Loft Mountain Road twice a lap; the half is one 17.8 km Big Run lap (Big Run Portal, Rockytop and Big Run Loop trails) with a 1.65 km lead-in each way (the start line is 230 m along the 1.9 km walk from Browns Gap parking); the marathon is one 42.15 km lap from Blackrock Summit Parking through Trayfoot Mountain, Furnace Mountain, Madison Run, Austin Mountain, Rockytop, Big Run and the Doyles River and Jones Run trails, crossing Skyline Drive (OSM `secondary`) twice at grade. Steep and remote mountain courses (the marathon climbs about 1,820 m, the half about 735 m); the Big Run Portal Trail and Madison Run Fire Road are shared with horses | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Shenandoah National Park, Elkwallow and Jeremys Run, half** (NPS `shen`, north district; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/shenandoah-elkwallow/`, every walked way a trail on the NPS Public Trails layer (Jeremys Run Upper Trail, hiking only; Knob Mtn Trail, shared with horses; Knob Mtn Cutoff Trail) or the Appalachian Trail (not in that layer's SHEN features). One 17.1 km lap of the Knob Mountain Cutoff, Knob Mountain and Jeremys Run trails with a 1.98 km lead-in each way (from the start line) down the Appalachian Trail and the Jeremys Run Trail from Elkwallow Picnic Area (Skyline Drive mile 24); about 770 m of climb. The lap crosses Jeremys Run 17 times with no bridge mapped and OSM tags none as a ford, so the three ways are listed in `trail_review.fords` so the route guide places a ford step at each crossing of a mapped stream (24 a lap, Jeremys Run and its side streams, plus one side stream on the lead-in out and back, from the snapshot's `waterways`; culverts are not fords, and a split channel crossed beside the main run is one ford) and the course page shows the no-bridge notice; the getting-there note also says the course fords the run with no bridges and is not for high water (decisions § 2664). Not the scout's Mathews Arm lap, which needs a 12.4 m gap mapped in OSM (over the 10 m join limit) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Pandapas Pond and Poverty Creek, 5 km, 10 km, half and marathon (2 laps)** (George Washington & Jefferson National Forests, USFS, Montgomery County; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/pandapas-pond/`, every walked way matched to a Forest Service system trail in the USFS trail layer (the unofficial bike trails left out); none of them restricts foot travel, though six of them are managed for bikes and the Poverty Creek Trail for horses, and the forest roads Horse Nettle follows are closed to motor vehicles. The half and marathon lap is one 21.1 km lap with an out-and-back on May Apple; the courses start beside the pond, and the Poverty Creek Trail meets Forest Service Road 808 over a 9.2 m join. Mountain course, about 530 m of climb a lap | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Lake Moomaw (Bolar Mountain), 5 km** (USFS, George Washington & Jefferson National Forests, Bath County; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/lake-moomaw/`, every walked way matched to a Forest Service system trail in the NFS Trails layer (Fee Booth Spur, Sugar Hollow, Bolar Loop), hiker use managed all year, shared with bikes. One 4.5 km lap plus a 239 m lead-in each way, 5.0 km in all, with about 220 m of climb (505 to 653 m): the lead-in is the Fee Booth Spur's 621 m up from Moomaw Road to the Sugar Hollow Trail junction, and the start line sits on it 239 m below that junction; the lap walks the rest of the spur to the Bolar Loop once and goes round Sugar Hollow and the Bolar Loop (decisions § 2823). The recreation area's campgrounds, beach and day-use area run a summer season (2026 road construction noted in the issue), but no source read on 2026-11-30 dates it or closes the trails: the Forest Service's recreation-area record gives day-use hours "when open for the season" and no dates, Recreation.gov's facility record states no season, the NFS Trails layer manages every Bolar Mountain trail for hikers all year, nothing read says whether the entrance road is gated out of season, and the fs.usda.gov pages refused automated reads (403). Nearby Forest Service sites run Memorial Day to Labor Day weekends, dates that move every year. So its `trail_review.seasonal_closures` entry stays prose only (decisions § 2660) and the course loads `open` all year. Its route guide names the beach-area lots as the summer day-use car parks and tells runners outside the summer to call the Forest Service ranger district office (540-839-2521) before driving. An organised race needs a USFS event permit | **Live** once a backend release loads it: its course passes the go-live gate |
| **Mount Rogers NRA: Iron Mountain and Feathercamp, half** (USFS, George Washington & Jefferson National Forests, Mount Rogers National Recreation Area, Washington County; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/mount-rogers-feathercamp/`, every walked way matched to a Forest Service system trail or road (Beartree Gap, Chestnut Ridge, Sawmill, Feathercamp Ridge, Iron Mountain, Sturgill Road FS 615, Feathercamp Road FS 90), none in Wilderness, several shared with mountain bikes; the Iron Mountain Trail's segments here have no line in the NFS Trails layer and were checked by name and land ownership (decisions § 2701, § 2854). One 15.3 km lap of the Chestnut Ridge, Sturgill Road, Sawmill, Iron Mountain and Feathercamp Ridge route with no out-and-back (0 % backtracking; the Sturgill Road turnaround that made the length was padding and was dropped on 2026-12-04, § 2854), behind a 2.9 km lead-in up the Beartree Gap Trail from a start about 245 m south of its Yancy Trail junction, about 850 m on foot from the Beartree day-use lots. Every node is north of US 58, so it crosses no road. No 5 km or 10 km: the nearest loop is about 2.6 km of trail from anywhere within the gate's 800 m of a public lot, and a rescout on 2026-12-04 found none that fits behind that lead-in (§ 2854). No marathon yet: its only loop crosses US 58 at grade and waits on an owner decision, and north of US 58 the network has no lap that fits without padding (§ 2854, #1434). Recreation.gov listed the Beartree beach and picnic area closed while the lake is drained (checked 2026-12-01), and the route guide says to check parking with the NRA office. An organised race needs a USFS event permit | **Live** once a backend release loads it: its course passes the go-live gate |
| **High Bridge Trail State Park: High Bridge Station 10 km and Pamplin 50 km, 50 miles and 100 km out and back, River Road to Prospect half and Orchard Road to Elam marathon point to point** (Virginia DCR, Farmville; issue #1432): built from OSM under `scripts/parks/catalogue/us-va/high-bridge-trail/`. The 50 mile turns about 4 km past High Bridge Station, just before Rice's Depot Road; the 100K turns about 1.9 km before the trail's east end near Burkeville, so its snapshot carries the two ways past Orchard Road (§ 2593) | **Live** once a backend release loads it, 2 of 6 courses; **held** by the go-live gate: `river-road-to-prospect-half` (`major_road_crossing`); `orchard-road-to-elam-marathon` (`major_road_crossing`); `pamplin-50mi` (`major_road_crossing`) and `pamplin-100k` (`major_road_crossing`) |
| **Washington & Old Dominion Trail: Ashburn to Sterling 5 km, Reston to Vienna 10 km, Leesburg to Sterling half, Purcellville to Reston marathon, Purcellville to Clarks Crossing 50 km, all point to point, and Purcellville to Clarks Crossing and back, 100 km** (NOVA Parks, `kind` trail; issue #1432): built from OSM under `scripts/parks/catalogue/us-va/washington-old-dominion-trail/`. The 10K starts at the Old Reston Avenue lot rather than the Sunset Hills park-and-ride, which is only about 9.2 km from Vienna; the 5K finishes 260 m short of the Pacific Boulevard lot | **Live** once a backend release loads it, 1 of 6 courses; **held** by the go-live gate: `wod-reston-to-vienna-10k` (`major_road_crossing`); `wod-leesburg-to-sterling-half` (`major_road_crossing`); `wod-purcellville-to-reston-marathon` (`major_road_crossing`); `wod-purcellville-to-clarks-crossing-50k` (`major_road_crossing`) and `wod-purcellville-to-clarks-crossing-100k` (`major_road_crossing`) |
| **New River Trail State Park: Foster Falls to Hiwassee half, Austinville to Pulaski marathon, Ivanhoe to Pulaski 50 km and Galax to Pulaski 50 miles, all point to point** (Virginia DCR, a rail trail through Grayson, Carroll, Wythe and Pulaski Counties; issue #1432): built from OSM under `scripts/parks/catalogue/us-va/new-river-trail/`, every course starting beside a DCR trailhead lot. Measured from DCR's trailheads the trail is shorter than the issue's figures (taken between unnamed OSM car parks): Foster Falls to Allisonia is only 19.2 km, so the half runs on past Allisonia and finishes about 400 m short of the Hiwassee lot; the 50K starts about 500 m south of the Ivanhoe lot. The whole trail end to end is 79.9 km, so the 50 mile finishes about 1.2 km along the Town of Pulaski's Dora Trail past Dora Junction, and the 50K about 2.4 km along it (open owner question: the Dora Trail is the town's, not the park's) | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Mount Vernon Trail: Belle Haven 5 km and Roosevelt Island 10 km out and back, Gravelly Point to Fort Hunt half point to point, and Roosevelt Island marathon out and back** (NPS `gwmp`, `kind` trail; issue #1432): built from OSM route relation 1161688 under `scripts/parks/catalogue/us-va/mount-vernon-trail/`. OSM routes the trail along about 1.6 km of Old Town Alexandria streets and about 400 m of Northdown Road and Alexandria Avenue, listed as `road_connectors` (decisions § 2651). The 5K is an out-and-back from Belle Haven rather than the issue's Belle Haven to Chadwick Avenue, which runs the Northdown Road stretch; the 10K is an out-and-back from 100 m south of the Roosevelt Island lot, turning just south of Gravelly Point about 2 km short of the airport ramp, rather than the issue's Roosevelt Island to Slaters Lane, which the gate held on that ramp's unsignalled crossing and on Slaters Lane having no mapped car park within 800 m; the half finishes about 200 m past the parkway lot near Fort Hunt | **Live** once a backend release loads it, 2 of 4 courses; **held** by the go-live gate: `mvt-gravelly-point-to-fort-hunt-half` (`major_road_crossing`, `road_connector`) and `mvt-roosevelt-island-marathon` (`major_road_crossing`, `road_connector`) |
| **Huckleberry Trail: York Drive to Merrimac 5 km and Merrimac to Heritage Park 10 km, both point to point** (Blacksburg, Christiansburg and Montgomery County, `kind` trail, paved; issue #1432): built from OSM route relation 9193693 under `scripts/parks/catalogue/us-va/huckleberry-trail/`, every walked way tagged `foot=designated` or `foot=yes` and open on foot per the Friends of the Huckleberry Trail map page. The issue measured the 5K at 4.96 km between lots; the course starts about 60 m north of the trail's Cambria Street crossing by the York Drive access (clear of the road for the start runout) and finishes about 280 m past the Coal Mining Heritage Park lot to make 5.0 km. The 10K starts about 75 m north of the Merrimac Road crossing by the same lot, joins the Huckleberry Trail North and finishes about 300 m past the Glade Road crossing, short of the Heritage Park lot. It crosses ten roads at grade, Prices Fork Road and Heather Drive at a signal; the 5K crosses Merrimac Road. | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Virginia Creeper Trail: Abingdon half, marathon and 50 km, out and back, the Whitetop to Alvarado marathon and Whitetop to Watauga 50 km, point to point, and a Whitetop half, marathon and 50 km, out and back** (the towns of Abingdon and Damascus on the open section, USFS Mount Rogers NRA past Damascus; `kind` trail, `agency` other; issue #1432): built from OSM route relation 1715009 under `scripts/parks/catalogue/us-va/virginia-creeper-trail/`, both starting 100 m east of the Abingdon trailhead and turning toward Damascus (the half at 10.5 km, the marathon at 21.1 km). Damascus (from Trestle 16) to Whitetop Station and the North Carolina line has been closed since Hurricane Helene and reopens on 2027-03-31, recorded in the park spec's `trail_review` (`seasonal_closures` and `access_notes`); the half and marathon from Abingdon stay on the open section by their geometry. The Abingdon 50K (Abingdon to Damascus and back) starts 30 m east of the trail's Abingdon end and turns on Trestle 16, 1 m short of its east end: the open trail from the Abingdon end to the far side of Trestle 16 is 25,031 m in OSM, so no other start fits, and the course's dated `seasonal_closures` entry keeps it closed until 2027-03-31 in case the Helene closure, which its sources say runs "from Trestle 16", takes in the trestle (decisions § 2690). At Alvarado (SR 710, about 13.7 km out) OSM maps the trail through the trailhead car park as a parking aisle, a road open to cars, so the Abingdon marathon's and 50K's guides carry a 105 m road step there each way (decisions § 2826). The five Whitetop courses are built ahead of the reopening (an owner decision, decisions § 2981) and the same dated closure keeps them closed until 2027-03-31. Two are point to point. Whitetop Station's lot to the Alvarado lot is 39.6 km in OSM and to the Watauga lots 47.2 to 47.4 km, so each of those starts on the trail beside the Whitetop Station lot, runs east toward the trail's end at the state line and back (the marathon turns 1,368 m out, the 50K 1,414 m out, 22 m short of the end), then runs down through Green Cove, Taylors Valley and Damascus. The marathon finishes 55 m short of Alvarado Road, 118 m from the Alvarado lot; the 50K runs the Alvarado aisle (one 105 m road step) and finishes beside the paved trail lot about 180 m east of the Watauga Road crossing, 42 m from it. Their first checkpoints sit at the turn (30 and 34 checkpoints), so a run that skips the out and back is not timed. The gate holds both on the US 58 crossing in Damascus, which each crosses once, and on two ways OSM still tags closed during the rebuild (Trestle 17, way 126517199, `access=no` with no foot tag; way 126545987, `foot=no`), which need a snapshot re-fetch once OSM is retagged after the reopening. The other three are out and back from the same start beside the Whitetop Station lot, down the trail toward Damascus: the half turns 10.5 km out, the marathon 21.1 km out and the 50K 25 km out, about 18.0 km, 7.5 km and 3.6 km of trail short of the US 58 crossing, so none crosses a trunk road, with 4, 6 and 10 checkpoints, the last on the turn. The way out is all downhill and the way back climbs about 250 m, 410 m and 470 m. The gate holds them on `foot_access` alone (way 126545987), so they go live after the reopening once OSM is retagged and the snapshot re-fetched | **Live** once a backend release loads it, 2 of 8 courses; **held** by the go-live gate: `creeper-abingdon-50k` (`major_road_crossing`), `creeper-whitetop-to-alvarado-marathon` and `creeper-whitetop-to-watauga-50k` (`foot_access`, `major_road_crossing`), `creeper-whitetop-out-and-back-half`, `creeper-whitetop-out-and-back-marathon` and `creeper-whitetop-out-and-back-50k` (`foot_access`) |
| **Fall Line Trail: Ashland 5 km, 10 km and 15 km out and back** (`kind` trail, agency `other`; Town of Ashland, Hanover and Henrico counties; issue #1432): built from OSM route relation 17953307 under `scripts/parks/catalogue/us-va/fall-line-trail/`, every walked way paved and tagged `foot=designated`. All three start on one line 50 m south of the trail's north end in Ashland (by Ashcake Road and Maple Street, beside unnamed OSM car parks about 70 m away) and run south on the Ashland Trolley Line and Hanover Power Line sections; the 5K turns 2.5 km out, between Gwathmey Church Road and Cobbs Road, the 10K 5 km out, and the 15K 7.5 km out, about 470 m short of the open section's end at Woodman Road. The 10K's route guide names five road crossings each way (Giddy-Up Lane, Maple Street, Gwathmey Church Road, Cobbs Road, Cedar Lane), the 5K's the first three, none a trunk or unsignalled primary road. The 15K's guide adds Holly Hill Road, six crossings each way. The open section measures 8.0 km (snapshot 2026-12-12), so the 15K fits with about 470 m to spare (decisions § 2904, § 2943) | **Live** once a backend release loads it: all three courses pass the go-live gate |
| **Great Dismal Swamp National Wildlife Refuge: Washington Ditch 10 km out and back** (USFWS, `agency` usfws, the catalogue's first wildlife refuge; Suffolk; issue #1432): built from OSM under `scripts/parks/catalogue/us-va/great-dismal-swamp/` on Washington Ditch Road (ways 20615842, 828685843, 828685844, OSM route relation 11340473, the refuge's Washington Ditch Trail: a dirt and gravel ditch road closed to vehicles, open on foot). Starts at the road's east end by the Washington Ditch entrance and turns 5 km out, about 2 km short of Lake Drummond; the turn is the guide's turnaround step and the fourth checkpoint (decisions § 2655). Refuge hours (sunrise to sunset), the special use permit for organised events and the autumn hunt days are in the park spec's `trail_review` notes (undated, so they close nothing). The 14.5 km Washington Ditch to Lake Drummond and back is not built: it is not a standard race distance | **Staged** by the go-live gate (every course fails: `gds-washington-ditch-10k` (`parking`)) |
| **Chincoteague National Wildlife Refuge: Wildlife Loop 5 km** (USFWS, `agency` usfws; Accomack County, Assateague Island; issue #1434): built from OSM under `scripts/parks/catalogue/us-va/chincoteague/`. OSM draws the refuge's paved Wildlife Loop as the road Wildlife Drive (`highway=unclassified`, foot and bikes yes, ways 415336977 and 52276225, 4,836 m), not as a path, so the course lists it and the gravel access road from the Wildlife Loop car park (way 75009342) as `road_connectors`, not `designated`: one lap the way the one-way stretch runs, behind a lead-in from the car park, 5.0 km in all and flat. The refuge's hiking page (checked 2026-12-01) opens the loop to hikers and cyclists, and to cars from 3 pm to dusk, and bars pets; the issue's nesting closures and 2-week event permit are in the spec's `trail_review` notes (undated, so they close nothing) | **Staged** by the go-live gate (every course fails: `chincoteague-wildlife-loop-5k` (`road_connector`, `road_share`)) |
| **Acadia National Park: Carriage Roads 5 km, 10 km, half-marathon distance and marathon distance (2 laps); Schoodic 10 km and half-marathon distance (3 laps)** (NPS `acad`, Mount Desert Island and the Schoodic Peninsula, ME; issue #1542): built from OSM under `scripts/parks/catalogue/us-me/acadia-carriage-roads/` and `us-me/acadia-schoodic/`; the Mount Desert Island courses keep to the NPS carriage roads, leaving out the privately owned ones (decisions § 2729), and the Schoodic courses run on the gravel bike paths (§ 2746); every walked way checked against the NPS Public Trails layer and the Carriage Road User's Map (§ 2730). Gravel, no cars, shared with bikes and horses; entrance pass required | Acadia National Park: Carriage Roads: **Live** once a backend release loads it: all 4 courses pass the go-live gate. Acadia National Park: Schoodic Peninsula: **Live** once a backend release loads it: both courses pass the go-live gate |
| **Cuyahoga Valley National Park: Kendall Lake 5 km, 10 km (2 laps) and half-marathon distance (3 laps); The Ledges 5 km and 10 km (2 laps)** (NPS `cuva`, OH; issue #1542): built from OSM under `scripts/parks/catalogue/us-oh/cuyahoga-valley-kendall-lake/` and `us-oh/cuyahoga-valley-ledges/`, hiker-only trails checked against the NPS Public Trails layer and the park's area maps (§ 2730). The Oak Hill / Plateau loops wait on an 11.8 m OSM gap at the Oak Hill trailhead | Cuyahoga Valley National Park: Kendall Lake: **Live** once a backend release loads it: all 3 courses pass the go-live gate (the 5K re-pinned off a 5 m dead end, § 2848). Cuyahoga Valley National Park: The Ledges: **Live** once a backend release loads it: both courses pass the go-live gate |
| **Indiana Dunes National Park: Glenwood Dunes 5 km** (NPS `indu`, IN; issue #1542): built from OSM under `scripts/parks/catalogue/us-in/indiana-dunes-glenwood/`, kept south of the Marquette Greenway construction closure; the 10K and longer wait for the closure to lift (decisions § 2731); the park's other units were scouted and skipped (§ 2740) | **Live** once a backend release loads it: its course passes the go-live gate |
| **New River Gorge National Park and Preserve: Arrowhead Trails 5 km and 10 km** (NPS `neri`, Fayetteville, WV; issue #1542): built from OSM under `scripts/parks/catalogue/us-wv/new-river-gorge-fayetteville/`, singletrack shared with bikes and open on foot per the NPS Public Trails layer; no half or marathon (decisions § 2732); the park's other areas were scouted and skipped (§ 2739); the 10K was re-pinned off a 10.4 m stub onto the Connector Trail (§ 2847) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Mammoth Cave National Park: Maple Springs 10 km, half-marathon distance and marathon distance (2 laps)** (NPS `maca`, KY; issue #1542): built from OSM under `scripts/parks/catalogue/us-ky/mammoth-cave-maple-springs/` on the backcountry horse trails north of the Green River, no ferry needed. The visitor-centre trails wait on NPS rehab closures and Big Hollow on its trailhead lot being mapped (decisions § 2734). Maple Springs is staged on `lead_in`: every loop closes on the Sal Hollow Trail the lap walks from the trailhead, and no re-pick of the reviewed ways can move the start off it, so it waits on OSM, for a mapped NPS trail leaving the trailhead that the lap does not walk or a public car park mapped near another junction (decisions § 2825) | **Staged** by the go-live gate (every course fails: `mammoth-cave-maple-springs-10k` (`lead_in`); `mammoth-cave-maple-springs-half` (`lead_in`) and `mammoth-cave-maple-springs-marathon` (`lead_in`)) |
| **Great Smoky Mountains National Park: Deep Creek 10 km and half-marathon distance (2 laps); Cataloochee half-marathon distance (2 laps of the Boogerman Loop); Cosby half-marathon distance; Twentymile half-marathon distance (2 laps); Newfound Gap half-marathon distance** (NPS `grsm`, NC and TN; issue #1542): built from OSM under `scripts/parks/catalogue/us-nc/great-smoky-mountains-deep-creek/`, `us-nc/great-smoky-mountains-cataloochee/`, `us-tn/great-smoky-mountains-cosby/`, `us-nc/great-smoky-mountains-twentymile/` and `us-nc/great-smoky-mountains-newfound-gap/`, mostly horse and hiking trails; Cosby climbs about 1,230 m and Newfound Gap about 1,180 m; creek crossings on Cataloochee, Cosby, Twentymile and Newfound Gap are not yet confirmed as footlogs and the course notes say so (decisions § 2747, § 2751); every other area is skipped with its reason (§ 2751); every parked vehicle needs a park parking tag. A Cades Cove marathon was built and removed: its lap reached 14 km only through a 31 m padding stub (decisions § 2735) | Great Smoky Mountains National Park: Deep Creek: **Live** once a backend release loads it: both courses pass the go-live gate. Great Smoky Mountains National Park: Cataloochee: **Live** once a backend release loads it: its course passes the go-live gate. Great Smoky Mountains National Park: Cosby: **Live** once a backend release loads it: its course passes the go-live gate. Great Smoky Mountains National Park: Twentymile: **Live** once a backend release loads it: its course passes the go-live gate. Great Smoky Mountains National Park: Newfound Gap: **Live** once a backend release loads it: its course passes the go-live gate |
| **Congaree National Park: 5 km, 10 km (2 laps) and marathon distance (3 laps)** (NPS `cong`, SC; issue #1542): built from OSM under `scripts/parks/catalogue/us-sc/congaree/` from the Harry Hampton Visitor Center over the boardwalk and floodplain trails; the floodplain floods about ten times a year, closing all but the boardwalk, Bluff, Firefly and Longleaf (decisions § 2736) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Hot Springs National Park: Gulpha Gorge 5 km, 10 km and half-marathon distance (2 laps); West Mountain 5 km** (NPS `hosp`, AR; issue #1542): built from OSM under `scripts/parks/catalogue/us-ar/hot-springs-gulpha-gorge/` and `us-ar/hot-springs-west-mountain/`; Bathhouse Row starts wait on four OSM junctions over 10 m being mapped (decisions § 2737); the Gulpha Gorge 10K was re-pinned off a 12.2 m stub up the Goat Rock spur (§ 2847) | Hot Springs National Park: Gulpha Gorge and Hot Springs Mountain: **Live** once a backend release loads it: all 3 courses pass the go-live gate. Hot Springs National Park: West Mountain: **Live** once a backend release loads it: its course passes the go-live gate |
| **Rocky Mountain National Park: Bear Lake 10 km, half-marathon distance and marathon distance; Upper Beaver Meadows 5 km** (NPS `romo`, CO; issue #1542): built from OSM under `scripts/parks/catalogue/us-co/rocky-mountain-bear-lake/` and `us-co/rocky-mountain-beaver-meadows/`, single-lap mountain courses at 2,430-3,260 m; timed entry and winter road closures in the access notes (decisions § 2741) | Rocky Mountain National Park: Bear Lake and Glacier Gorge: **Live** once a backend release loads it: all 3 courses pass the go-live gate. Rocky Mountain National Park: Upper Beaver Meadows: **Live** once a backend release loads it: its course passes the go-live gate |
| **Yosemite National Park: Yosemite Valley 5 km, 10 km, half-marathon distance and marathon distance (2 laps)** (NPS `yose`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/yosemite-valley/`; the 5K and 10K on the paved east-Valley paths shared with bikes, the half and marathon on the Valley Loop Trail with about 60 m over Pohono Bridge (decisions § 2742). A Glacier Point half (3 laps of the Sentinel Dome and Taft Point loop) is under `us-ca/yosemite-glacier-point/`; Tuolumne, Hetch Hetchy, Mariposa Grove and Wawona were scouted and skipped (§ 2745) | Yosemite National Park: Yosemite Valley: **Live** once a backend release loads it: all 4 courses pass the go-live gate. Yosemite National Park: Glacier Point: **Live** once a backend release loads it: its course passes the go-live gate |
| **Saguaro National Park: Rincon Mountain 5 km, 10 km, half-marathon distance and marathon distance (2 laps); Tucson Mountain King Canyon half-marathon distance (2 laps)** (NPS `sagu`, AZ; issue #1542): built from OSM under `scripts/parks/catalogue/us-az/saguaro-rincon-mountain/` and `us-az/saguaro-tucson-mountain/`, desert trails shared with horses; NPS heat guidance in the access notes (decisions § 2743, § 2744) | Saguaro National Park: Rincon Mountain District (Cactus Forest): **Live** once a backend release loads it: all 4 courses pass the go-live gate. Saguaro National Park: Tucson Mountain District (King Canyon): **Live** once a backend release loads it: its course passes the go-live gate |
| **Grand Teton National Park: Two Ocean Lake half-marathon distance and marathon distance (2 laps); Christian Pond 5 km and 10 km; Jenny Lake half-marathon distance; Laurance S. Rockefeller Preserve 5 km, 10 km and half-marathon distance (2 laps); Signal Mountain 5 km** (NPS `grte`, WY; issue #1542): built from OSM under `scripts/parks/catalogue/us-wy/grand-teton-two-ocean-lake/`, `us-wy/grand-teton-christian-pond/`, `us-wy/grand-teton-jenny-lake/`, `us-wy/grand-teton-rockefeller-preserve/` and `us-wy/grand-teton-signal-mountain/`; bear spray guidance, winter road closures and lot limits in the access notes. The park is finished: every other area is skipped with its reason (decisions § 2748, § 2752) | Grand Teton National Park: Two Ocean Lake and Emma Matilda Lake: **Live** once a backend release loads it: both courses pass the go-live gate. Grand Teton National Park: Christian Pond: **Live** once a backend release loads it: both courses pass the go-live gate. Grand Teton National Park: Jenny Lake and String Lake: **Live** once a backend release loads it: its course passes the go-live gate. Grand Teton National Park: Laurance S. Rockefeller Preserve: **Live** once a backend release loads it: all 3 courses pass the go-live gate. Grand Teton National Park: Signal Mountain: **Live** once a backend release loads it: its course passes the go-live gate |
| **Bryce Canyon National Park: Bryce Amphitheater 5 km and 10 km** (NPS `brca`, UT; issue #1542): built from OSM under `scripts/parks/catalogue/us-ut/bryce-canyon-amphitheater/`; the Queen's Garden and Navajo and the Figure-8 combinations from Sunset Point, steep and at 2,255-2,456 m, with the fee, the optional shuttle, winter ice and closures, horses on Peekaboo and the permit rule in the access notes. The NPS Public Trails layer draws only fragments of these trails, so the named trails on the park's day-hikes page fill them in (decisions § 2755); Fairyland, Swamp Canyon, Rainbow Point and Mossy Cave are not built | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Capitol Reef National Park: Chimney Rock 5 km and Old Wagon Trail 5 km** (NPS `care`, UT; issue #1542): built from OSM under `scripts/parks/catalogue/us-ut/capitol-reef-chimney-rock/` and `us-ut/capitol-reef-old-wagon-trail/`; one lap of each loop after a lead-in from its trailhead (Highway 24, never crossed, and the Scenic Drive), 1,830-2,110 m, with the fee, heat and water guidance, flash floods, no pets on trails, the Scenic Drive closures and the permit rule in the access notes. The NPS layer draws only part of the Chimney Rock Loop, so the park's trail guide fills it in; Fruita's other trails, the Scenic Drive canyons and the Waterpocket and Cathedral Valley routes are not built (decisions § 2759) | Capitol Reef National Park: Chimney Rock: **Live** once a backend release loads it: its course passes the go-live gate. Capitol Reef National Park: Old Wagon Trail: **Live** once a backend release loads it: its course passes the go-live gate |
| **Grand Canyon National Park: South Rim 10 km and half-marathon distance (3 laps)** (NPS `grca`, AZ; issue #1542): built from OSM under `scripts/parks/catalogue/us-az/grand-canyon-south-rim/`. The 10K is one 9.84 km lap from beside the Grand Canyon Visitor Center: the paved Rim Trail from Mather Point west to the Bright Angel Trailhead, and back east on the Village Greenway, at 2,079-2,177 m, never off the rim and north of the main roads, with 47 m on Village Loop Road at Market Plaza where the NPS Village Greenway line follows the road (§ 2852). The half is three laps of the visitor center, Rim Trail, Kaibab Greenway and Arizona Trail loop, which must cross South Entrance Road and Desert View Drive at grade with no signal (§ 2760, an owner decision). The access notes cover the fee, altitude, heat and water, shuttle and road closures, the railway crossings by the depot and the group permit rule. The North Rim (`us-az/grand-canyon-north-rim/`, § 2864) gets a one-lap 5K and a two-lap 10K on the 4.44 km Bridle Path, Transept Trail and Nature Trail loop from the Bright Angel Point parking area by the former Grand Canyon Lodge, at 2,488-2,546 m, crossing AZ 67 and the campground road at grade; a closure does not stop a build, so the winter closure (2026-11-30 to 2027-05-15) is dated in `seasonal_closures` and the post-fire Transept Trail closure NPS gives no date for is an open-ended entry (§ 2872), so all three courses stay `seasonal` after 2027-05-15 until a reopening date is set, and is in the access notes; a three-lap half (§ 2868) runs a 6.72 km figure-eight of the same three trails, adding the Transept Trail to the former Lodge, from the North Kaibab Trailhead lot, crossing AZ 67 on its lead-in and once a lap; no marathon fits, since no lap of 14 km or more on the NPS-matched trails stays under 15 % backtracking | **Live** once a backend release loads it: `grand-canyon-south-rim-10k` passes the go-live gate; `grand-canyon-south-rim-half` is held (`major_road_crossing`); `grand-canyon-north-rim-5k`, `grand-canyon-north-rim-10k` and `grand-canyon-north-rim-half` pass and load `seasonal`, and stay seasonal after the winter closure ends on 2027-05-15 until the Transept closure is dated (§ 2872) |
| **Joshua Tree National Park: Black Rock 10 km and half-marathon distance (2 laps)** (NPS `jotr`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/joshua-tree-black-rock/`; one loop of the Black Rock Canyon, Burnt Hill, Eureka Peak, Canyon View and Short Loop trails from the Black Rock trailhead, desert trails shared with horses, at 1,211-1,497 m, with NPS heat, water and flash-flood guidance in the access notes. Mastodon Peak, Stubbe Springs and Big Trees waited on OSM gaps (decisions § 2761); rechecked 2026-12-04 (§ 2853): the Stubbe Springs loop now closes, but Juniper Flats gets no course: NPS's loop from the Juniper Flats trailhead is 19.1 km, a half from the lot falls 1.7 km short, and the only longer lead-in ran 975 m east away from the lot as padding, with its start 890 m from it (§ 2859); Mastodon Peak's loop closes only across the Cottonwood Spring Lot at about 3.74 km, which fits no race distance, and is not a trail course either because it is 22.5 % short of the 3 miles NPS publishes (§ 2862); Big Trees' 197-263 m gaps are not gaps in OSM: the Ryan Ranch Trail (ways 244990227 and 244989467, the line the NPS layer draws) already joins both ends, but Big Trees gets no course: from the Ryan Ranch trailhead lot its loop with the Lost Horse Mine, Paac Kü̱vü̱hü̱’k and California Riding and Hiking trails makes 20.24 km, and the scouted half fills the rest with a 1.09 km out-and-back that turns short of Park Boulevard, which is padding (§ 2735, § 2870) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Sequoia National Park: Giant Forest 5 km, 10 km (2 laps), half marathon and marathon** (NPS `seki`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/sequoia-giant-forest/` from the High Sierra Trail below the Crescent Meadow lot, over the Giant Forest sequoia trails, the Congress Trail, Long Meadow and, for the marathon, the Lakes, Panther Gap and Wolverton Cutoff trails at about 1,995-2,620 m; checked against the parks' own Park Atlas trails layer, because the NPS Public Trails layer has no SEKI lines. The access notes cover Crescent Meadow Road's shuttle-only and snow closures, the Generals Highway's winter closure, chains, the fee, no pets, the permit and the Congress Trail's 2026 reconstruction notice. Kings Canyon was held on Grant Grove's prescribed-burn trail closures (decisions § 2762, § 2852) and is now built under the owner's rule that a closure does not stop a build: see the Grant Grove row; Cedar Grove and Redwood Mountain need padding (decisions § 2762, § 2865) | **Live** once a backend release loads it: all 4 courses pass the go-live gate |
| **Kings Canyon National Park: Grant Grove 5 km and 10 km (2 laps)** (NPS `seki`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/kings-canyon-grant-grove/`; one 4.94 km lap from the paved paths by the General Grant Tree, about 250 m from the Grant Tree lot, over the General Grant, North Boundary, Lone Pine, Corrals and Grant Grove Day Ride trails at about 1,925-2,040 m (163 m of climb a lap); checked against the parks' own Park Atlas trails layer. Most of the lap is under the Grant Grove prescribed-burn trail closures (from October 2026, no end date), recorded as an open-ended `seasonal_closures` entry from 2026-10-17 on both courses, an access note and each start note, so the courses load `seasonal` until a reopening date is set (decisions § 2872). The half (16 % backtracking) and marathon do not fit (decisions § 2865) | **Live** once a backend release loads it: both courses pass the go-live gate; they load `seasonal` under the open-ended burn closure |
| **Pinnacles National Park: Bear Gulch 10 km** (NPS `pinn`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/pinnacles-bear-gulch/`; one lap from the Bear Gulch Nature Center up Condor Gulch, round the High Peaks by the Tunnel Trail (never the Steep and Narrow) and back by the Rim and Moses Spring trails above the cave, at 385-775 m, with entrance hours, heat and water, the cave closures, raptor advisories and the fee in the access notes. A Peaks View 10K was left out as padding; every other area is skipped (decisions § 2763) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Lassen Volcanic National Park: Warner Valley 5 km and 10 km (2 laps), Kings Creek 5 km** (NPS `lavo`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/lassen-volcanic-warner-valley/` and `us-ca/lassen-volcanic-kings-creek/`; the Boiling Springs Lake loop on the Pacific Crest and Terminal Geyser trails at 1,805-1,905 m, and a Sifford Lakes, Bench Lake and Kings Creek loop at 2,055-2,215 m that climbs the one-way Cascades section. The access notes carry the hydrothermal stay-on-trail rule, the winter road closure, Dixie Fire damage, the fee and the permit rule. Manzanita Lake waited on OSM gaps (decisions § 2764); rechecked 2026-12-04 (§ 2853): its 3.4 km lake loop now closes but fits no race distance, and is not a trail course either because it is 24 % over the 1.7 miles NPS publishes (§ 2862), and the 4.3 km loop with Reflection Lake still needs unmapped joins of 38-111 m | Lassen Volcanic National Park: Warner Valley: **Live** once a backend release loads it: both courses pass the go-live gate. Lassen Volcanic National Park: Kings Creek: **Live** once a backend release loads it: its course passes the go-live gate |
| **Redwood National and State Parks: Prairie Creek 5 km** (NPS `redw`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/redwood-prairie-creek/`, in Prairie Creek Redwoods State Park, jointly managed with Redwood National Park since 1994. The 5K runs from Big Tree Wayside on the Foothill, Karl Knapp, South Fork, Circle and Cathedral Trees trails, crossing the parkway twice; a 10K from the visitor center waits until a source says where the removed Nature Trail footbridge is. The access notes cover free entry, no pets, the Fern Canyon and Tall Trees reservations, tree-fall closures and the car-free parkway Saturdays (decisions § 2765) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Death Valley National Park: Zabriskie Point 10 km** (NPS `deva`, CA; issue #1542): built from OSM under `scripts/parks/catalogue/us-ca/death-valley-zabriskie-point/`; the Badlands Loop, Gower Gulch and Golden Canyon circuit from Zabriskie Point, at -56 to 203 m, with NPS's advice against running in the hot months (run November to March), water, flash floods, the fee, the permit rule and the December 2026 flood road closures in the access notes. The NPS layer draws only part of these trails, so the park's Golden Canyon page fills them in (decisions § 2768) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Great Basin National Park: Baker Creek half marathon; Snake Creek 5 km and 10 km (2 laps)** (NPS `grba`, NV; issue #1542): built from OSM under `scripts/parks/catalogue/us-nv/great-basin-baker-creek/` and `us-nv/great-basin-snake-creek/`; the Baker Lake and Johnson Lake loop at 2,400-3,450 m and the Serviceberry Loop at 2,450-2,675 m, with the winter road closures, altitude, water and no-pets rules in the access notes. The Baker Creek 10K waits on an OSM near-miss (decisions § 2769) | Great Basin National Park: Baker Creek: **Live** once a backend release loads it: its course passes the go-live gate. Great Basin National Park: Snake Creek: **Live** once a backend release loads it: both courses pass the go-live gate |
| **Yellowstone National Park: Elephant Back 5 km, Canyon 10 km, Tower-Roosevelt 5 km, Fairy Falls 10 km and Mammoth Hot Springs half marathon (2 laps)** (NPS `yell`, WY; issue #1542): built from OSM under `scripts/parks/catalogue/us-wy/yellowstone-elephant-back/`, `us-wy/yellowstone-canyon/`, `us-wy/yellowstone-tower-roosevelt/`, `us-wy/yellowstone-fairy-falls/` and `us-wy/yellowstone-mammoth/`; the Elephant Back Mountain Trail's lollipop above Yellowstone Lake, the Wapiti Lake and Clear Lake - Ribbon Lake loop south of the canyon, the Lost Lake loop from Roosevelt Lodge, the flat Fairy Falls and Imperial Meadows loop, and at Mammoth two laps of the Snow Pass, Fawn Pass and Howard Eaton loop from the Upper Terrace Drive lots (half), at about 1,900-2,630 m. The fee and nonresident fee, the seasonal road dates, the bear, bison and elk rules, the servicewide NPS line discouraging trail running in bear country, horses on the Lost Lake Trail and the Clear Lake hot springs are in the access notes. No course uses a geyser-basin boardwalk; Mammoth Hot Springs' courses keep off the village and the terraces: the Beaver Ponds loop closes only over the Sepulcher Mountain Trail's first 22 m at Liberty Cap, which the NPS trail layer records as wood joined to the Mammoth Terraces boardwalk (§ 2860), so Mammoth's half runs from the Upper Terrace Drive trails instead, every walked way on an earth line of the layer; no 5K or 10K fits, and the Sepulcher Mountain marathon is not built: two 17.84 km laps leave 6.5 km short, the loop is about 430 m from the Upper Terrace Drive lot, and a 3.3 km lead-in each way to a Glen Creek pullout would be length, not access (padding, § 2869); Lamar Valley and Slough Creek and the Gallatin trailheads are scouted with no course that fits (§ 2851); Bechler is finished with no course, because its marathon loop fords the Fall River where the park calls the ford wide, dangerous and not recommended, and without that crossing nothing fits (§ 2861); Tower's half and marathon are re-scouted and not built: way 24263906 joins the Garnet Hill Loop path to the Stagecoach Road, which OSM maps as a service road, so it closes no lap; the laps that fit need the Two Hour Horse Ride Trail, which OSM draws up to 108 m off the NPS line, and either a spur to a dead end (padding) or a lead-in longer than the 207 m path from Roosevelt Lodge, and no 14 km loop exists for a three-lap marathon, so they wait on a check of that trail's alignment (§ 2867); with land-manager realignments (§ 2871) the 108 m stretch of that trail passes every realignment rule on the NPS line, but the only 10.4 km lap also needs the Connector Horse Trail's last 118 m south of the Roosevelt Corral Road, which the NPS layer does not draw and no park page names, so it is not designated, and without it the lap runs 483 m on lodge roads, so Tower gets no half or marathon and the park is finished (decisions § 2770, § 2851, § 2860, § 2861, § 2862, § 2863, § 2867, § 2869, § 2871) | Yellowstone National Park: Elephant Back: **Live** once a backend release loads it: its course passes the go-live gate. Yellowstone National Park: Canyon: **Live** once a backend release loads it: its course passes the go-live gate. Yellowstone National Park: Tower-Roosevelt: **Live** once a backend release loads it: its course passes the go-live gate. Yellowstone National Park: Fairy Falls: **Live** once a backend release loads it: its course passes the go-live gate. Yellowstone National Park: Mammoth Hot Springs: **Live** once a backend release loads it: its course passes the go-live gate |
| **Big Bend National Park: Chisos Basin marathon (2 laps)** (NPS `bibe`, TX; issue #1542): built from OSM under `scripts/parks/catalogue/us-tx/big-bend-chisos-basin/`; the Pinnacles, Boot Canyon, East Rim, South Rim and Laguna Meadows loop at 1,631-2,277 m, with heat and water, bears and mountain lions, storms, no pets and the group rule in the access notes, and the East Rim's yearly peregrine closure (February 1 to May 31) as a dated seasonal closure on the marathon. The half, re-picked off the East Rim (§ 2824), was then dropped: it filled its distance with a 2.4 km out-and-back down the Window Trail, which is padding (§ 2735). Every other area is skipped (decisions § 2774) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Guadalupe Mountains National Park: Pine Springs 10 km, half marathon and marathon (2 laps)** (NPS `gumo`, TX; issue #1542): built from OSM under `scripts/parks/catalogue/us-tx/guadalupe-mountains-pine-springs/`; the 10K by the Foothills Trail and the Smith Spring loop, and the half and marathon up Bear Canyon, round the Bowl and down the Tejas Trail, with water, heat, wind, flash floods and the fee in the access notes. Every other area is skipped (decisions § 2775) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Mesa Verde National Park: Morefield 5 km and 10 km; Wetherill Mesa 5 km, 10 km (2 laps) and half marathon (3 laps)** (NPS `meve`, CO; issue #1542): built from OSM under `scripts/parks/catalogue/us-co/mesa-verde-morefield/` and `us-co/mesa-verde-wetherill/`; the Prater Ridge loops and the Long House Loop and Badger House Community Trail, with no course entering a cliff dwelling. The access notes cover the designated-trails-only rule, Wetherill's season and hours, altitude, water and pets. Chapin Mesa is skipped (decisions § 2778) | Mesa Verde National Park: Morefield Canyon: **Live** once a backend release loads it: both courses pass the go-live gate. Mesa Verde National Park: Wetherill Mesa: **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Theodore Roosevelt National Park: Peaceful Valley half marathon (3 laps)** (NPS `thro`, ND; issue #1542): built from OSM under `scripts/parks/catalogue/us-nd/theodore-roosevelt-peaceful-valley/`; the Ekblom, Maah Daah Hey and Big Plateau loop at 686-825 m, reached by wading the Little Missouri River on the walk in, with the ford, bison, water and no-pets rules in the access notes. The park's other loops fit no race distance (decisions § 2779) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Badlands National Park: Castle Trail 10 km and half marathon (3 laps)** (NPS `badl`, SD; issue #1542): built from OSM under `scripts/parks/catalogue/us-sd/badlands-castle-trail/`; the Medicine Root and Castle Trail loop from the Door and Window area, past the SD Highway 240 crosswalk, with heat, lightning, bison, rattlesnakes, the fee and the permit rule in the access notes. Every other area is skipped (decisions § 2780) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Wind Cave National Park: Sanctuary marathon (2 laps)** (NPS `wica`, SD; issue #1542): built from OSM under `scripts/parks/catalogue/us-sd/wind-cave-sanctuary/`; the Sanctuary, Centennial and Highland Creek trails round the park's Lookout Point loop at 1,205-1,390 m, with the event permit, wildlife distance and bison, no pets and no overnight parking in the access notes. Nothing shorter fits a race distance (decisions § 2781) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Voyageurs National Park: Ash River 5 km and 10 km (2 laps)** (NPS `voya`, MN; issue #1542): built from OSM under `scripts/parks/catalogue/us-mn/voyageurs-ash-river/`; the Kab-Ash loop east of Meadwood Road, with the park's wayfinding warning (narrow, overgrown in places, carry a map and compass), no pets and the snowshoe-only winter in the access notes. Every other road-reachable area is skipped (decisions § 2783) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Haleakalā National Park: Summit crater marathon (2 laps)** (NPS `hale`, HI; issue #1542): built from OSM under `scripts/parks/catalogue/us-hi/haleakala-summit/`; down Keoneheʻeheʻe (Sliding Sands) to two laps of the crater floor by Ka Moa o Pele, Halemauʻu and the Palikū junction, and back up, at 2,023-2,980 m, with the sunrise reservation, fee, altitude and cold in the access notes. Kīpahulu and Hosmer Grove are skipped (decisions § 2785) | **Staged** by the go-live gate (every course fails: `haleakala-summit-marathon` (`end_runout`)) |
| **Denali National Park: Entrance Area 5 km, 10 km and half marathon (2 laps)** (NPS `dena`, AK; issue #1542): built from OSM under `scripts/parks/catalogue/us-ak/denali-entrance/`; the Taiga, Roadside Bike, Roadside, McKinley Station, Spruce Forest, Rock Creek, Meadow View, Morino and Horseshoe Lake trails from the Denali Visitor Center lots, crossing Denali Park Road twice a lap and the Alaska Railroad at grade on the Horseshoe Lake Trail (once on the 5K, three times on the 10K, six on the half; the route guides carry each as a `rail` step from the snapshot's `rail_crossings`, § 2827), with the fee, the Visitor Center season, winter snow, bears (NPS: jogging raises the chance of surprising one), wildlife closures and bicycles on the Roadside Bike Trail in the access notes. No marathon fits, and Savage River adds no course (decisions § 2787) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Mount Rainier National Park: Sunrise 5 km and 10 km (2 laps)** (NPS `mora`, WA; issue #1542): built from OSM under `scripts/parks/catalogue/us-wa/mount-rainier-sunrise/` on the NPS Frozen Lake loop (Sourdough Ridge, Wonderland and the old Campground Trail) at about 1,910-2,070 m, checked against the park's Sunrise trail map where the NPS Public Trails layer leaves trails out; OSM tags the lower old Campground Trail an unpaved service road with `motor_vehicle=private`, which the tooling reads as closed to public motor traffic, so it stays designated trail (decisions § 2753, § 2826); Sunrise Road's seasonal closure, the fee, the event permit and stay-on-trail rules in the access notes. The park's other areas were scouted and skipped (decisions § 2753) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Central Park: Reservoir running track and bridle path Reservoir loop** (Central Park Conservancy, New York, NY; issue #1546): two trail courses, not race distances, under `scripts/parks/catalogue/us-ny/central-park/`: the 2.5 km track (counterclockwise only) and the 2.7 km bridle path loop, both live. The drives are mostly `highway=pedestrian` in OSM with `unclassified` and `service` stretches, so no race distance is built on them yet (§ 2801). | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Prospect Park: 10 km** (Prospect Park Alliance, Brooklyn, NY; issue #1546): one 9.9 km lap under `scripts/parks/catalogue/us-ny/prospect-park/` over the East and Center Drive pedestrian lanes and the Midwood, Lullwater and Peninsula trails, live; the 3.36-mile drive loop fits no race distance (§ 2802). | **Live** once a backend release loads it: its course passes the go-live gate |
| **Rock Creek Park: 5 km, 10 km and half marathon (2 laps)** (NPS `rocr`, DC; issue #1546): built from OSM under `scripts/parks/catalogue/us-dc/rock-creek/` from the Picnic Grove 10 lot, over the Black Horse Trail stepping stones; ways kept only where they match the NPS Public Trails layer. Live; no marathon fits without padding (§ 2803). | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Ann and Roy Butler Hike-and-Bike Trail: 10 km (2 laps)** (City of Austin, TX; issue #1546; kind `trail`): the Pfluger Bridge to MoPac loop at Lady Bird Lake under `scripts/parks/catalogue/us-tx/lady-bird-lake/`; the 5K is dropped, because the only loop is 4,986 m, too close to 5 km to leave room for a lead-in off the lap (§ 2822); the east loops wait on the I-35 and boardwalk works (§ 2804). | **Live** once a backend release loads it: its course passes the go-live gate |
| **White Rock Lake Loop** (City of Dallas, TX; issue #1546): the 14.9 km paved lake loop as one trail course under `scripts/parks/catalogue/us-tx/white-rock-lake/`, with two short street stretches as road connectors, live; no race distance fits without padding (§ 2805). | **Live** once a backend release loads it: its course passes the go-live gate |
| **Washington Park Outer Loop** (Denver Parks and Recreation, CO; issue #1546): the city's 2.5-mile gravel Outer Loop round the park as one 4.0 km trail course under `scripts/parks/catalogue/us-co/washington-park-denver/`, with about 450 m on the car-free park drive where OSM marks the south-west corner path informal, live; no race distance fits without padding, and the Roadway Loop runs 400 m on a drive still open to cars (§ 2831). | **Live** once a backend release loads it: its course passes the go-live gate |
| **Chautauqua Park, 5 km, 10 km and half marathon, and the Mesa Trail 10 km** (City of Boulder Open Space and Mountain Parks, CO; issue #1546): a 4.9 km lap below the Flatirons on the Baseline, Bluebell-Baird, Chautauqua, Bluebell Mesa, Flatirons Loop, Royal Arch and Bluebell Road trails, with a lead-in on the Bluebell trail by the Ranger Cottage; a 9.7 km lap round by the Amphitheater, Saddle Rock, 1st/2nd Flatiron, Flatirons Loop and Bluebell Mesa trails, with a lead-in on the Meadow Trail about 90 m west of the Ranger Cottage lot; a half of three 7.0 km laps up the Amphitheater, Saddle Rock and 1st/2nd Flatiron trails and back down by the 6th Street Connector, with a lead-in on the Chautauqua Trail 64 m from the Ranger Cottage lot (§ 2846); and a point-to-point 10K on the Mesa Trail from the Bluebell Hiking Trail (OSMP's Bluebell Road), 500 m up from the Ranger Cottage, to about 540 m short of the South Mesa Trailhead, with OSMP's paid Chautauqua and South Mesa trailhead lots within 800 m of each end (§ 2846). Every way matched to OSMP's own trail layer, under `scripts/parks/catalogue/us-co/chautauqua-park-boulder/`, live. The 5K was re-pinned off its 2.5 m stub (§ 2844). No marathon: no 14 km lap without padding (§ 2835). | Live, nothing held |
| **Central Park: drive 10 km** (Central Park Conservancy, New York, NY; issue #1546): one 9.8 km lap of the car-free park drive under `scripts/parks/catalogue/us-ny/central-park/`, from a start on the Terrace Drive path 114 m before West Drive, beside the round-1 track and bridle loop. The scout now walks car-free `highway=pedestrian` ways; the half and marathon don't fit (§ 2807) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Van Cortlandt Park: 5 km, 10 km and half marathon (2 laps)** (NYC Parks, Bronx, NY; issue #1546): built from OSM under `scripts/parks/catalogue/us-ny/van-cortlandt/` from one start on the Putnam Greenway by the Golf House lot; no parkway is crossed at grade; no marathon without a padding spur (§ 2808) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Wissahickon Valley Park: 5 km, 10 km and half marathon (2 laps)** (Philadelphia Parks & Recreation, PA; issue #1546): built from OSM under `scripts/parks/catalogue/us-pa/wissahickon/` on Forbidden Drive and the ridge trails, ways kept only where they match the city's trails layer; no marathon without a padding spur (§ 2809) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Forest Park, St. Louis: Dual Path loop and 10 km** (City of St. Louis / Forest Park Forever, MO; issue #1546): the 9.3 km soft-surface Heels Path loop as a park course and a one-lap 10K on it from the Visitor Center lots, under `scripts/parks/catalogue/us-mo/forest-park-st-louis/`, round the Glade construction detour; no 5K, half or marathon (§ 2810) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Franklin Park: 5 km and 10 km (2 laps)** (City of Boston, MA; issue #1546): built from OSM under `scripts/parks/catalogue/us-ma/franklin-park/` on the paved Loop path round the golf course and the Wilderness paths, from the Valley Gates lot; golf and zoo paths left out; no half or marathon within the backtrack cap (§ 2813) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Middlesex Fells Reservation: 5 km, 10 km and half marathon (3 laps)** (Mass DCR, MA; issue #1546): built from OSM under `scripts/parks/catalogue/us-ma/middlesex-fells/` from the Sheepfold lot, on ways matched to DCR's roads-and-trails layer; no marathon within the backtrack cap (§ 2814) | **Live** once a backend release loads it: all 3 courses pass the go-live gate (the 5K and half re-pinned off a 20 m dead end, § 2848) |
| **Frick Park: 5 km, 10 km and half marathon (2 laps)** (Pittsburgh Parks, PA; issue #1546): built from OSM under `scripts/parks/catalogue/us-pa/frick-park/` from the Lower Frick lot, on ways matched to the city's trails layer, past the Nine Mile Run Trail bridge works; Schenley Park gets no course (§ 2815) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **William B. Umstead State Park: Sycamore 5 km, Company Mill 10 km and half marathon (3 laps)** (NC State Parks, NC; issue #1546): built from OSM under `scripts/parks/catalogue/us-nc/umstead/`, the 10K and half on the hiking-only Company Mill Trail loop from the Reedy Creek lot and the 5K on the hiking-only Sycamore Trail loop near the Sycamore Road lot; no marathon (§ 2816); all three close on Christmas Day each year, dated in the spec | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Piedmont Park: no course** (City of Atlanta / Piedmont Park Conservancy, GA; issue #1546): nothing under `scripts/parks/catalogue/`. The one clean loop on the paths the Conservancy map draws is 3.29 km, too short for a 5K without padding; every 5K, 10K and half lap the scout finds threads 39 or more unnamed paths with six or seven near-miss joins and side trips into entrance plazas. The BeltLine Eastside Trail was not used (§ 2828) | **Not built**: no course passes the keep rule |
| **Memorial Park, Houston: Seymour Lieberman Trail, 5 km and 10 km (2 laps)** (City of Houston / Memorial Park Conservancy, TX; issue #1546): built from OSM under `scripts/parks/catalogue/us-tx/memorial-park-houston/` on the pedestrian-only gravel Seymour Lieberman Trail, every way matched to the Conservancy's own map layer: the 4.9 km loop as a park course from the Eastern Glades entrance, and a 5K and two-lap 10K with a lead-in on the paved path to the Cullen Running Trails Center; the multi-use Bayou Wilds and Northwest trails are not used, and no half or marathon fits without padding (§ 2830) | **Live** once a backend release loads it: all three courses pass the go-live gate |
| **Chain of Lakes Regional Park: Lake Harriet Walking Loop, 5 km and 10 km (2 laps)** (Minneapolis Park and Recreation Board, MN; issue #1546): built from OSM under `scripts/parks/catalogue/us-mn/chain-of-lakes/`, one park for the regional park, every course on Lake Harriet's pedestrian path and the William Berry Parkway Walking Trail from the Bandshell lots, with the separate bike paths refused; Bde Maka Ska, Lake of the Isles and Cedar Lake get no course yet (§ 2829) | **Live** once a backend release loads it: all 3 courses pass the go-live gate |
| **Forest Park, Portland: 5 km and 10 km** (Portland Parks & Recreation, OR; issue #1546): built from OSM under `scripts/parks/catalogue/us-or/forest-park-portland/` in the park's south end, both one-lap loops with no trail run twice: the 5K (4.9 km lap) from the Wild Cherry/Dogwood trailhead on NW 53rd Drive over the Dogwood, Keil, Wildwood, Alder and Wild Cherry foot trails and a stretch of Leif Erikson Drive, and the 10K (9.7 km lap) from the Leif Erikson Drive gate at NW Thurman Street, out on the foot trails and the Morak Trail to Firelane 1 and back along Leif Erikson Drive. Leif Erikson Drive and Firelane 1 are shared with bikes and horses; every other trail used is foot only on the city's map. No half or marathon fits without padding near a public trailhead (§ 2832) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Griffith Park: 5 km over Mt. Hollywood** (City of Los Angeles Recreation and Parks, CA; issue #1546): built from OSM under `scripts/parks/catalogue/us-ca/griffith-park-los-angeles/`, every way checked against the department's own park map (read through the Wayback Machine, since laparks.org refuses scripts): one 4.9 km lap over the Mount Hollywood, Hogback, North and 3-Mile Trails and car-free Mount Hollywood Drive, with a lead-in on the Mount Hollywood Trail about 800 m up from the Charlie Turner Trailhead; no 10K or half, since the clean ones start deep in the park or need near-miss joins and sidewalk links round the Observatory (§ 2833) | **Live** once a backend release loads it: the course passes the go-live gate |
| **The Presidio: no course** (Presidio Trust / NPS `prsf`, CA; issue #1546): nothing under `scripts/parks/catalogue/`. The Crissy Field 5K built in round 2026-12-03b reached 5 km only through a 658 m out-and-back to a dead end by the airfield and a 17 m stub over a join, so it was removed after review; the plain 4.2 km Crissy Field loop has no published distance to be a park course, and the Trust's interior trails (Ecology Trail, Lovers' Lane, Bay Area Ridge Trail, Presidio Promenade) form no lap OSM can trace without a maze of sidewalk links and near-miss joins (§ 2834) | **Not built**: no honest course fits |
| **Palos Preserves: 5 km, 10 km (2 laps) and half marathon (2 laps)** (Forest Preserves of Cook County, IL; issue #1546): built from OSM under `scripts/parks/catalogue/us-il/palos-preserves/` west of Wolf Road between Pulaski Woods and Bullfrog Lake, on the colour-coded Palos Trail System (Orange, Green, Brown, Blue, Red, Purple and Yellow trails, unpaved and shared with bikes), every walked way matched to the District's own trail layer; one 4.94 km lap and 2 x 4.97 km from one start near the Orange and Green trails' junction, and 2 x 10.47 km out to the Yellow trail from a start 80 m up the Orange trail from that junction, all by the District's Pulaski Woods and Wolf Road Woods lots, no joins or crossings (§ 2837, § 2845). | **Live** once a backend release loads it: its courses pass the go-live gate |
| **Swope Park: no course yet** (Kansas City Parks and Recreation, MO; issue #1546): nothing under `scripts/parks/catalogue/`. The only laps the scout finds (a 5K and a two-lap 10K at 1 %) run on the Swope Trails mountain-bike and hiking singletrack, whose only trail map, linked from KC Parks' own trail page, is a 2016 volunteer map of 12 of today's 20 miles and is a dead link on the city's site; both laps walk newer connectors that map does not show, and the 5K also takes a technical alternate line beside Wudchuk Run; and the whole trail area is inside the city's managed archery deer hunt from 1 November to 15 January. Paved park drives are open to cars, and the zoo's paths are customers only (§ 2838) | **Not built**: no lap can be checked way by way against a current land-manager map |
| **Chattahoochee River NRA: Cochran Shoals, 5 km** (NPS `chat`, Atlanta, GA; issue #1546): built from OSM under `scripts/parks/catalogue/us-ga/chattahoochee-river-cochran-shoals/`, one park entry per NRA unit as the split national parks are: one 4.9 km clockwise lap of the Columns Drive section (hillside trails, the crushed-stone fitness loop and the hiking-only river path), every walked way on a Hiking Only or Multi-Use line of the NPS unit map, from a lead-in about 500 m from the NPS Columns Drive lot. Sope Creek, the Palisades, Vickery Creek, Island Ford and Jones Bridge are not built yet (§ 2836) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Mission Trails Regional Park: Old Mission Dam, 5 km** (City of San Diego Parks and Recreation, CA; issue #1546): built from OSM under `scripts/parks/catalogue/us-ca/mission-trails-san-diego/`, every walked way checked against the city's own trail map (overlaid at its scale bar, the unnamed short pieces included): one 4.95 km lap north of the dam on the Grasslands Loop, Grasslands Crossing, North Fortuna Perimeter, Fortuna Saddle and hiking-only Oak Canyon Trails, starting about 180 m from the Old Mission Dam Trailhead lot; the Visitor Center loops measured 9,896 m as a 10K with no room for a longer lead-in, and the scout's park-centre picks start over 1 km from any public lot (§ 2839) | **Live** once a backend release loads it: the course passes the go-live gate |
| **Green Lake Park: Green Lake Loop and 5 km** (Seattle Parks and Recreation, WA; issue #1546): built from OSM under `scripts/parks/catalogue/us-wa/green-lake-seattle/`, both courses clockwise in the pedestrian lane of the 2.8-mile paved inner loop (4.5 km, 0.0 % off the published length), against the wheeled lane's one-way counterclockwise flow as Seattle Parks advises; the 5K's lead-in is the park footway from East Green Lake Drive North by the community center lot. No 10K: every lead-in long enough runs on city sidewalks outside the park. The outer loop is street-side and not built (§ 2840) | **Live** once a backend release loads it: both courses pass the go-live gate |
| **Discovery Park: Loop Trail** (Seattle Parks and Recreation, WA; issue #1546): built from OSM under `scripts/parks/catalogue/us-wa/discovery-park-seattle/`, the foot-only 2.8-mile Loop Trail on the park map (4.5 km, 0.8 % over) as one trail course, clockwise from where it meets the car-free stretch of Utah Street by the East Lot. No race course yet: every lead-in long enough for a 5K runs into the Fort Lawton historic district's paths, which were not matched to the park map way by way (§ 2840) | **Live** once a backend release loads it: its course passes the go-live gate |
| **Balboa Park: no course yet** (City of San Diego Parks and Recreation, CA; issue #1546): nothing under `scripts/parks/catalogue/`. The whole-park 5K and 10K laps the scout finds thread 21 or more near-miss joins and 18 or more sidewalk links, and the 10K runs through the San Diego Zoo's paid-admission paths, which the park's OSM outline takes in. Florida Canyon and Morley Field's longest loop off the street sidewalks is 3.0 km, and the one that is longer closes over 327 m of Park Boulevard sidewalk. The West Mesa and Bridle Trail loop is 3.9 km and needs a 541 m spur for a 5K. No loop matches a length the Balboa Park Trails gateway maps publish (§ 2843) | **Not built**: no course passes the keep rule |
| **Liberty Park, Salt Lake City: no course** (Salt Lake City Public Lands, UT; issue #1546): nothing under `scripts/parks/catalogue/`. The city's own distance, 1.5 miles, is for the paved multi-use ring, which traces 2,290 m in OSM, 5.1 % under it and outside the build's 5 % tolerance, and is shared one way with bikes and skaters; the pedestrian-only wood chip jogging path beside it (a 2,351 m ring in OSM) has no distance the city publishes, so it cannot be a park course. No race distance: either ring is under half a 5K, and the scout's only one-lap 5K threads 24 ways, three near-miss joins and the 900 South sidewalk (§ 2842) | **Not built**: no course has a first-party length within tolerance, and no race lap passes the keep rule |
| **Papago Park: 5 km and 10 km (2 laps)** (City of Phoenix Parks and Recreation, AZ; issue #1546): built from OSM under `scripts/parks/catalogue/us-az/papago-park/`, every walked way matched to the city's own trail GIS layers (80 % within 25 m): one 4.95 km lap round the Papago Buttes on the 5K Fitness Trail, the Double, Big and Little Butte Loops and the car-free paved Elliot Ramada Loop, from a 5K Fitness Trail lead-in beside the free Papago West Park lot. Only the Phoenix trails west of Galvin Parkway are used: no Zoo or Desert Botanical Garden path (ticketed) and none of the Tempe side. No half or marathon: the best laps backtrack 26 % and 37 % (§ 2841) | **Live** once a backend release loads it: both courses pass the go-live gate |

## Model

- **A course is a catalogue segment that belongs to a park.** `park_courses.global_segment_id`
  is unique, so the segment carries the polyline, the length guard and every
  effort; the course row says where it is and how to run it. The course is its
  own table rather than columns on `global_segments`, so the catalogue stays
  free-standing (decisions § 232) and a park can hold several courses.
- **Columns:** `course_shape` (`loop` / `out_and_back` / `point_to_point`),
  `status` (`open` / `closed` / `seasonal`) with `status_note` and
  `status_checked_at`, `geometry_source` (`osm` / `nps` / `agency` / `traced`)
  with `source_ref` and `source_checked_at`, `difficulty`, `checkpoints`, and a
  nullable `route_id` to the public official route a runner follows. Surface is
  the segment's own `surface`, labelled through the route-surface vocabulary.
- **`laps`** (integer 1-1000, nullable; migration `20271130002438`, decisions
  § 2438): laps of the loop in one timed effort. A race course stores its
  manifest `laps` (the Swift Creek 10K, marathon and 50K are 2), a plain trail
  loop 1, and an out-and-back or point-to-point course null. The clients show a
  "2 laps" chip when it is over 1.
- **`attribution`** (text, 1-300 characters after trimming, nullable): the
  manifest's credit line verbatim ("© OpenStreetMap contributors (ODbL);
  elevation: USGS 3DEP"). It is the only place the load writes the credit: the
  segment's and route's description is the course's own text. The route and
  segment pages (web and mobile) read it through `fetchParkCourseCredit` and
  show it once under the description; the `/share/course` lookup carries it with
  `laps`.
- **`walk_in`** (jsonb, nullable; migration `20280131140000`, issue #1584,
  decisions § 2928): the walk from the trailhead to the start line of a lap
  race, whose start sits part way up its lead-in (270 m up it for the Cold
  Harbor 5K). `{ "line": [[lng, lat], ...], "distance_m": 270, "car_park":
  { "lat": .., "lng": .. } | null }`: `line` runs from the trailhead (the
  lead-in's first node) to the start line, `distance_m` is the walk along the
  trail in whole metres, and `car_park` is the nearest public car park within
  150 m of the trailhead that the snapshot's `course_ends` lists, null when
  there is none (the trailhead, `line[0]`, is then where to arrive). Null for
  a course that starts within 20 m of its trailhead and for every trail,
  out-and-back and point-to-point course, which have no lead-in. The build
  writes it (`scripts/parks/lib/walk_in.mjs`), the load stores it, and the
  course row carries it to any reader. The web course page, the
  `/share/course` page, the phone's course page, its Run tab and its
  recording map draw it (see The pages).
- **`short_name`** (text, nullable, 1-32 characters; migration
  `20280226100100`, issue #1661 § 5, decisions § 3103): what a chip or a
  one-line row shows where the full name ("Deep Run Park, 10 km (2 laps)")
  does not fit: "Deep Run 10K". The build derives it by one rule
  (`scripts/parks/lib/short_name.mjs`): the place the course's name states
  before its distance (the lap note and the distance phrase come off the end,
  "X National Park, Y" keeps Y, a trailing designation such as "State Park" or
  "Park" is dropped), then the race distance's label (`5K`, `10K`, `15K`,
  `Half`, `Marathon`, `50K`, `50 Mile`, `100K`). A course with no race
  distance keeps its name. `short_name` on a course in `park.json` overrides
  the rule; the build refuses one that is empty, padded, over 32 characters
  or shared by two courses of one park, and names the override as the fix
  (28 courses carry one). The third-party marks check reads it with the rest
  of the manifest. The build writes it to the manifest, the load stores it
  (a blank or absent one as null), and the course row carries it to any
  reader, which falls back to the name while it is null.
  `run_park_course_times` returns it as `course_short_name` (migration
  `20280226100200`), and the web's and the phone's `RunParkCourseTime` carry
  it; no screen shows it yet (followups).
- **`trail_names`** (text list, never null, at most 60; migration
  `20280411100000`, issue #1647, decisions § 3191): the OSM names of
  the ways the course's line walks ("Boogerman Trail", "Caldwell Fork Trail"),
  each once. The build reads them from the snapshot by the traced line, not
  from the spec's `osm_ways`, so a listed way the trace prunes is not named
  (`scripts/parks/lib/trail_names.mjs`), and writes them to the manifest; the
  load stores them. Names are kept as OSM writes them, "Loop Trail" included:
  which ones are specific enough to match an alert is the closures sweep's
  rule (Reports and closures), so changing it needs no rebuild. On 2026-12-23,
  266 of the 272 live courses walked a named way and 258 (95%) one with a name
  the sweep can use; of the 136 in NPS parks, 133 (98%).
- **Parks:** `slug`, `name`, `kind` (`park` / `trail`: a long trail through
  several parks that belongs to none, such as the Virginia Capital Trail, is
  its own catalogue entry; cards and the park page call it "Trail" in place of
  the agency label; decisions § 2581), `agency` (`nps` / `state` / `county` / `usfs` / `usfws` / `other`;
  a US Forest Service national forest reads "National forest", a US Fish &
  Wildlife Service refuge "Wildlife refuge"; decisions § 2593),
  `nps_park_code` (the NPS Data API `parkCode`, `shen`; only on an `nps` park,
  required there by the catalogue check, which the closures sweep reads),
  `region_code` (ISO 3166-2, `US-VA`; the URL segment is its lower case),
  `country_code`, `timezone` (IANA, validated against `pg_timezone_names` by a
  trigger), `website_url`, centroid and bounding box, `is_active`.
- Every CHECK vocabulary is a rail in `check_constraint_unions.mjs`, held in the
  `park_courses` parity pair (`apps/web/src/lib/parks/park_courses.ts` ↔
  `apps/mobile_android/lib/park_courses.dart`) and the mobile label switches.
- **`shared_use`** (text, nullable; migration `20271215120001`, decisions
  § 2460): when an organised group regularly uses the course's paths, as a key
  (`saturday_morning_group`), never free text, so the give-way note the clients
  render from it names no one. Set per course in `park.json`.

## Checkpoints

`park_courses.checkpoints` is an ordered `[{lat, lng}]` (at most 50). The
matcher only times a run that passes every checkpoint, in order, within the
match tolerance, between the start and end crossings. Each checkpoint takes the
first in-tolerance track index at or after the previous one's. The 25 % length
guard alone admits a cut-through; a checkpoint on the far side of the cut
refuses it.

The scorer fails closed. It reads the checkpoints of every candidate course
before it matches: a failed read scores nothing and the job is retried, and a
course whose list `parseCourseCheckpoints` cannot read is left out of the
sweep.

`segment-match` is the only writer of efforts (`20280214120000`, decisions
§ 2987). Until then the run owner could insert and delete their own effort
rows, which the run-detail fallback scorer used, so a client that skipped the
checkpoint rule could post a time; `global_segment_efforts_client_bounds`
refused only a physically impossible one. Once a phone run's effort showed
Verified on the live board, the fallback, the owner INSERT and DELETE
policies, the client INSERT and DELETE grants and that trigger were removed:
a client write on `global_segment_efforts` is now refused with 42501.

## Matching

Every run is scored on the server (decisions § 2392):

- **When.** A `segment_match` job is queued when a run's `track_url` is set
  (recorded, imported) and when the bytes behind it are uploaded or rewritten
  (a trigger on `storage.objects` with the path rule the map-match rewrite trigger uses),
  and when the owner changes the run's `activity_type` (migration
  `20280108081455`), so a ride changed to a run is held to the on-foot physics
  check before its efforts count on a board, and a run changed to a ride is
  re-scored under the ride ceiling.
- **Where.** The Go job worker claims it and POSTs the payload to the
  `segment-match` Edge Function, which runs the web matcher from the generated
  bundle `_shared/segment_matcher.generated.js` (`pnpm gen:edge-segment-matcher`;
  the web unit suite fails when it is stale). No third implementation of the
  `segments` pair (decisions § 2393).
- **What.** The owner's stored track, with the smoothed sidecar merged when the
  run names it, exactly the line run detail draws for the owner. Candidates come
  from `global_segments_in_bbox` (the track's extent padded 50 m) plus every
  segment the run already holds an effort on (`global_segments_held_by_run`,
  decisions § 2944). The result is
  written by `record_segment_match` as the service role, refused for bytes that
  are no longer stored, and read through the unchanged visibility rule.
- **The rule: leave the start box, enter the finish box.** A course inherits
  its catalogue segment's start and end lines (derived from the polyline by a
  trigger, or placed by a curator), and the course map draws a box on each
  (decisions § 2582). The matcher times by those same boxes, read off them by
  `gateTimingEdges` in the `course_gates` pair (matcher version 4, decisions
  § 2589): the clock starts when the run leaves the start box going forward
  and stops when it next enters the finish box, both interpolated between
  fixes, with the covered distance within 25 % of the course length and every
  checkpoint passed in order between the two. Where the boxes are apart, those
  edges are the start and finish lines themselves. Where both lines sit at
  one spot (a loop, or an out-and-back) the one box is 10 m deep and centred
  on the start line, so a run is timed from its far edge out to its near edge
  back, 10 m less than line to line for every runner.
  - **GPS slack, 5 m** (`GLOBAL_SEGMENT_BOX_SLACK_M`). A recording whose first
    fix is already up to 5 m past the start box's exit edge (begun on the
    line) starts at that fix. One that ends in the finish box, or up to 5 m
    short of it, without the fixes crossing into it finishes at the first fix
    of that last stretch, so standing there before stopping the watch adds
    nothing.
  - **A GPS gap at the finish.** Up to 60 s any crossing counts, as for every
    line (`GATE_REJECT_GAP_S`). A gap of up to 5 minutes across the finish
    still finishes when the first fix after it is in the finish box's lane at
    or past its edge and the straight-line speed across the gap is between 0.4
    and 1.5 times the runner's average since the start; the entry is timed
    back from that fix at the runner's own pace.
  - Every complete lap is a candidate and the fastest counts: laps never
    overlap. Through one shared box, leaving it forward again starts the next
    lap; where the end line is the start line but the boxes are apart (centres
    within the start line's reach, facing within 90 degrees), the finish
    starts the next lap (decisions § 2465). A run that never leaves and enters
    the boxes gets no time, whatever circle it passed through. Only a segment
    without both lines is still matched by the 35 m circles (decisions § 2402).
  - `apps/web/src/lib/parks/course_box_timing.test.ts` runs seeded GPS runs
    over every catalogue course (Pocahontas, Deep Run and the Capital Trail)
    and holds the timed rates for stopping 1 m past and 3 m short, starting on
    the line, 5 s and 15 s fixes, a 90 s gap at the finish and a 50K, and no
    time for stopping halfway or cutting the course.
- **A closed course takes no new effort** (owner, #1313, 2026-11-10; migration
  `20271219001313`, decisions § 2465). `private.global_segment_course_closed`
  is read at every write path: `global_segments_in_bbox` leaves a closed course
  out of both scorers' candidates, `record_segment_match` never inserts,
  corrects or deletes an effort on one whatever its payload names, and the run
  owner's insert policy refuses one. The efforts a course already has stay on
  its boards. A `seasonal` course keeps timing. The status is read when the
  effort would be written and no closure history is kept, so a run recorded
  during a closure and re-scored after the course reopens (a backfill for
  redrawn geometry, a matcher-version re-match) is timed then.
- **The physics check** (issue #1455, decisions § 2616). Every effort the
  matcher times passes `globalSegmentEffortPhysicsRefusal` (the `segments`
  pair, held by `fixtures/segment_effort_physics_cases.json`) before
  `segment-match` writes it. It
  first refuses a **mocked location** (decisions § 2624): any stored fix
  carrying `mocked: true` (the platform said it came from a mock or simulated
  source, [run_recording.md § Mock-location flag](run_recording.md#mock-location-flag))
  from the last fix at or before the effort's start to the first at or after
  its end, off-track fixes included. It then drops a lone multipath spike (a fix 100 m or more from both
  neighbours, which lie within half of either hop of each other), since an
  import is scored raw; then it refuses, in order: a **teleport** (consecutive fixes 100 m or more apart at
  the same instant or faster than 50 m/s); a speed over the **sprint
  ceiling**, 11 m/s on foot and 25 m/s on a ride, held over any 30 s inside
  the effort (straight-line, so GPS zig-zag cannot fake it) and over the whole
  effort (stored length over time, the client bound's own rule); and, on foot
  only, a time that **beats the world best** for the segment's stored length
  by more than 5 % on speed. The world bests are 800 m 1:40.91, 1000 m
  2:11.96, 1500 m 3:26.00, 5 km 12:35, 10 km 26:11, half 57:30 and marathon
  1:59:30, interpolated on a log-log (Riegel) curve between neighbours and
  extrapolated past the ends; the rule starts at 400 m (the extrapolation is
  within 2 % of the 400 m record, and box timing's second or two outweighs
  the margin on anything shorter), and a shorter segment is held by the
  ceiling alone. Only `cycle` counts as a ride; every other
  type, and none, is on foot. A refused effort is left out while its segment
  stays a candidate, so `record_segment_match` also removes one stored for it;
  the reason goes to the function log. Its span does not count as timed to
  the "why no time" diagnosis, so it hides no other course's attempt, but the
  refused course itself gets no card yet: `park_course_attempts.outcome` has
  no value for this reason (follow-up on #1455). There is no held-for-review effort
  state yet (Phase 2 of #1455), so a genuine elite time more than 5 % past the
  record is refused rather than reviewed; the margin is set wide for that.
  The matcher version was not bumped: no time changes, so efforts stored
  before the check stay until their run is re-scored. So do the ride-checked
  efforts of a run relabelled on foot before `20280108081455`. Both are
  reached by `private.requeue_catalogue_effort_rescore` (`20280108111455`,
  decisions § 2621), which queues one `segment_match` job per run with a track
  and an effort. It is a dry run by default and no migration calls it: the
  committed task `20280108111455_preview_catalogue_effort_rescore` records how
  many runs it would queue, and the live run, which takes refused times off
  the boards, is a separate task added once the owner signs off
  ([docs/ops/catalogue_effort_rescore.md](../ops/catalogue_effort_rescore.md)).
- **No client scorer.** Run detail used to score the owner's run on view
  (`computeGlobalSegmentEffortsForRun`) and write the efforts itself. It was
  retired with its policies once the server job had run in production
  (decisions § 2987); run detail now only reads the efforts the server wrote.
  The board still says while any visible effort is a circle match (decisions
  § 2403), until a server pass re-matches it.
- **A matcher change.** Every run with a stored track is re-scored by a
  one-off ops task the release runs after deploying the functions
  (`apps/backend/ops/tasks/`), which queues
  `enqueue_segment_backfill` for every active segment not on a closed course.
  Matcher version 3 ships with `20271219001313_rematch_segments_matcher_v3`
  (decisions § 2465); version 4 (the boxes) with
  `20280102001446_rematch_segments_matcher_v4`, which reads
  `private.segment_matcher_version()` from the same release's migration so a
  sync dispatched before that release leaves it pending (decisions § 2589). A
  later version bump adds its own task and bumps that function.
- **Launch backfill.** After loading a course, run
  `select enqueue_segment_backfill('<global_segment_id>');` as an admin or the
  service role. It scores existing runs 20 a job in id order, each batch queueing
  the next; a run already scored once is only read again when its stored extent
  (`run_track_extents`) can reach the segment. A second call while one is queued
  returns the same job.
- **Fix rate on long courses.** What the matcher needs from a sparser fix
  rate (start and finish boxes, and a track fix inside each checkpoint's 35 m
  circle) and the battery options for a long-course recording mode are
  researched, not yet measured, in
  [long_course_recording.md](long_course_recording.md) (issue #1446).

## Why no time

Issue #1446, decisions § 2596. A run that set out on a course and got no time says which rule it
missed and how far along it got, on run detail, to its owner only, one card per
course beside the course chips.

**The rule** is `diagnoseGlobalSegmentAttempts` in the `segments` parity pair
(web `segments/segments.ts`, Dart `lib/segments.dart`, the same fixture cases
on both). It never changes a time: it runs the box timer first and only
explains a null, so no matcher version bump came with it.

- An **attempt** opens where the run leaves the course's start box forward
  (`gateTimingEdges`, with the timer's first-fix slack) and closes where it next
  enters the finish box having covered the length guard's lower bound (75 %),
  where it ends in the finish box as the timer's tail rule reads it, or at the
  end of the recording. Attempts never overlap; a lapped loop's finish opens
  the next. A run that never left the start box has none; a run timed on the
  course has none.
- A run that crosses into the course **backward through the finish box** opens
  a reverse attempt. A wrong-way run never leaves the start box forward, so this
  is the only way it is seen. It counts only when it reaches the start box from
  the course side having covered 75 % of the length and passed at least two
  checkpoints in reverse order, more than in order.
- The **outcome**, in precedence order: `wrong_direction` (a counted reverse
  attempt; progress 0, since none of the course was run its way round);
  `skipped_checkpoint` (a checkpoint not passed in order, by the timer's own
  first-in-tolerance walk, and the run entered the finish box or got further
  along the line than that checkpoint; `missed_checkpoint` is the first one);
  `gps_gap` (reached the finish box with every checkpoint passed and within
  the length guard, but across a gap between fixes of more than 60 s, or ended
  in it with such a gap before its last stretch there: the timer refused the
  gap, so the card says the recording has a gap where the runner reached the
  finish, not that they stopped short or left the course); `off_course`
  (entered the finish box with every checkpoint passed, yet untimed: the 25 %
  length guard); `stopped_short` (anything else that ended before the finish
  box).
- **A gap at the finish** is read the way the timer reads one. The gap
  detector refuses any crossing across more than 60 s
  (`GATE_REJECT_GAP_S`), so an attempt closes at the finish when the fix before
  the gap is short of the finish edge or outside its lane and the fix after it
  is in the lane at or past the edge (`intoFinishLane`, shared with the
  timer's `enteredAcrossGap`), of any length. The timer itself accepts such a
  gap only up to 300 s and at 0.4 to 1.5 times the runner's average speed, so
  every gap the diagnosis sees at the finish is one it refused.
- **Progress** follows the run along the course line: each fix within 35 m of
  the line is placed at the nearest point of the line to where the runner
  should be by now, searched from just behind the last placed point to 1.5
  times the distance covered since then ahead, so a loop's two ends, a lapped
  course's laps and an out-and-back's legs are told apart. The furthest placed
  point not past the first missed checkpoint is the progress, scaled to the
  stored length. Of several attempts the furthest counts.
- **Three filters** keep a run on one course from reporting every course it
  passes through. The six Pocahontas courses share trailheads and trails, and
  without them a clean half marathon reported three courses it never set out
  on: an attempt that spent half or more of its time inside an effort the run
  was timed by (on any segment) is dropped; a forward attempt on a course with
  checkpoints counts only once it passed the first; a reverse attempt must
  close as above. An untimed run that follows several courses' shared line
  still reports each (the 50K's one-lap case reports the half, the marathon
  and the 50K).

**Server.** The `segment-match` function writes the attempts after the efforts
on every pass, through `record_park_course_attempts` (same stale-bytes refusal;
a re-score replaces the run's rows, an empty list included), into
`park_course_attempts`, owner-only by RLS. The attempts pass has its own
`try`/`catch`: a throw in the diagnosis or a failed write is logged and the
pass still returns the efforts it recorded, so it never fails the job or
stalls a backfill batch on that run; the attempts then wait for the run's next
scoring (`handler.test.ts`). Clients read
`get_run_park_course_attempts` through web `fetchParkCourseAttempts` and Dart
`ApiClient.fetchParkCourseAttempts`; both throw on a failed read, so the card
section is left out and logged rather than shown empty. Reference:
[api_database.md](../backend/api_database.md) (`park_course_attempts`).

**Not covered.** A circle-matched segment (no usable pair of lines) has no start
box and so no attempt. A runner who quits before the first checkpoint gets no
card. A dropout whose first fix back is already off to the side of the finish
box's lane (the runner turned away during it) is not read as reaching the
finish, so it reads `stopped_short`; one whose first fix back is in the lane
reads `gps_gap` however long the dropout. Pocahontas has no out-and-back or
point-to-point course, so the fixture's two are synthetic (cut from Beaver
Lake Trail's line), and no real course of either shape is in the boards
pgTAP test yet. A run scored before this shipped has no attempts until it is scored again
(a backfill or a track rewrite).

### Mocked location and times off the board

Issue #1455, decisions § 2629. Two more things run detail tells the owner, in
the same section (web `RunParkCourseAttempts.svelte`, Dart
`widgets/run_park_course_attempts.dart`):

- **`mocked_location`.** A completed effort the physics check refuses for a
  mocked fix (decisions § 2624) is not written, and `segment-match` records an
  attempt with outcome `mocked_location` for it instead (`withMockedAttempts`
  in `segment-match/lib.ts`: progress the whole course, the diagnosis's own
  length and checkpoint count). The card says to turn mock location off and
  record the course again. Only the scorer writes this outcome, since only it
  knows the refusal reason; the diagnosis on every platform never produces it.
  The speed refusals (teleport, sprint ceiling, world best) stay log-only.
  Migrations `20280108190000` / `20280108190001`.
- **Off the board.** A time the run did set gets a note when it does not
  count: `excluded` or `under_review` (decisions § 2626) shows the course, the
  time and the decider's `state_reason` verbatim; an `ok` time the server
  reports as not counting (`run_park_course_times.counts_on_boards`, from
  `private.effort_counts_on_boards`, migration `20280108190002`) gets one
  note for the run, worded from `metadata.import_provenance` (manual, trainer,
  flagged, or unclassified) and otherwise naming the activity type. The rule
  itself lives only in SQL; the clients word the reason
  (`parks/park_course_standing.ts`, `parkCourseStandingNotes` in Dart).
- **Held catalogue efforts on run detail** (issue #1494). The run detail
  segment list (`RunSegmentEfforts.svelte`, `run_segment_efforts.dart` in
  both phone twins) shows the owner's own `excluded` or `under_review`
  catalogue effort, park course or not, with its state ("Excluded" /
  "Under review") in place of the rank pill and the trimmed `state_reason`
  under the row; the effort read already carries both columns
  (`select('*')`). An `ok` effort and a board row with no state
  keep the rank pill; a state the build does not know reads "Rank
  unavailable" (decisions § 3498). The rule is pure on each side:
  `segments/effort_state.ts` (`effortStanding`) and `catalogueEffortHeld`.

### Fixing a time off the board

Issue #1455, decisions § 2635. Each note offers the fix that applies to it
(`StandingAction` from `parkCourseStandingNotes` on both platforms):

- **Ask for a review** on an `excluded` or `under_review` time. An optional
  note of up to 500 characters goes to `appeal_segment_effort(effort, notes)`
  (migrations `20280110120000` + `20280110120001`, amended by
  `20280115100000`, decisions § 2669), which files a pending `segment_effort`
  report with the `appeal` reason. Only the effort's owner, signed in, may
  file one, and only while the time is off the board: another runner's effort
  or a missing one answers "not found" (`P0002`), an `ok` time answers
  `22023`, and it shares the 10-an-hour `create_report` limit. A second call
  while an appeal waits returns that appeal, so a retry files one row. A time
  whose appeal was decided, with no decision on it since, answers `22023`
  with hint `appeal_reviewed`: one appeal per decision. The appeal changes
  nothing by itself: it lands in `/admin/reports` like a flag, labelled
  "Appeal from the runner" and linked to the effort panel. Appeals never
  count towards the flag threshold. Web `ParkCourseAppealDialog.svelte`, Dart
  `showParkCourseAppealDialog` (`widgets/park_course_fix_dialogs.dart`).
  pgTAP: `segment_effort_appeals_test.sql`.
- **A person answers it** on the effort panel (`SegmentEffortPanel.svelte`),
  which shows the runner's note and, while the appeal waits, offers only
  "Restore to the board" and "Keep off the board" with a required reason:
  `admin_decide_segment_effort_appeal(effort, restore, reason)`. Restore puts
  the time back through `private.set_segment_effort_state` (the runner gets
  `effort_back_on_board`); keep makes it `excluded` with the admin's reason
  and sends `effort_off_board` again, whose "Open the run to see why" lands on
  the card. The appeal closes `reviewed` (restored) or `dismissed` (kept),
  the reason as its resolution. No other admin path closes it silently: the
  queue's generic Dismiss / Mark reviewed (`resolve_target_reports`) skip
  appeals and the detail points the admin at the panel instead, and
  `admin_set_segment_effort_state` refuses while one is pending (`22023`,
  hint `appeal_pending`). The card reads `run_park_course_times.appeal_status`:
  "Review requested" while it waits (also straight after sending, on this
  visit), "Reviewed: a person checked this time and kept it off the board"
  beside the admin's reason once kept, and the button again after a newer
  decision on the time. Whether the EU Digital Services Act's internal
  complaint-handling rules apply to a board decision is a counsel question,
  a pre-deploy item. pgTAP: `segment_effort_appeal_decisions_test.sql`;
  Playwright `parks/park-course-appeal.spec.ts`; Flutter
  `run_park_course_attempts_test.dart`.
- **Change activity type** on the run note when the activity type is what keeps
  the times off (no import provenance blocks them). The dialog offers the four
  on-foot types (`ON_FOOT_ACTIVITY_TYPES` / `kOnFootActivityTypes`, which
  `scripts/check_shared_constants.mjs` holds to `private.is_on_foot_activity`)
  and saves through the run edit path: on web `updateRunActivityType`, a
  compare-and-swap on `activity_type` itself so a change made elsewhere is
  reported, not overwritten; on Android/iOS the run detail's local write plus
  `pushPendingRunEdit`, the same path the edit dialog uses. The
  `runs_activity_type_enqueue_segment_match` trigger (`20280108081455`)
  re-scores the run. Until it has, the note reads "being checked again"
  instead of offering the change, because a run on foot whose `ok` time does
  not count can only be a read from before the change.
  While that note shows, both clients look for the re-score every 30 s, at
  most 20 times (the pending line's cadence), and only in a visible tab or a
  foreground app. `counts_on_boards` cannot say when it has run, because it
  reads the live activity type and turns true with the save. What moves is
  `global_segment_efforts.server_matched_at`, which every pass rewrites on the
  efforts it times again (one it refuses is deleted). Run detail reads those
  stamps when the dialog opens (`fetchRunEffortStamps`) and compares each later
  read with them (`courseStampsChanged`); once they differ and
  `run_park_courses_scored` answers true, it reads the times and the attempts
  again and the note goes. A times read that fails is made again at the next
  check (decisions § 3381). At the cap it reads them once anyway, which shows
  what a reload would (decisions § 3369). A failed check says nothing either
  way. A pass that read the old type cannot pass for the re-score:
  `segment-match` hands `record_segment_match` the type its physics check
  read, and names it again to the attempts and signal-quality writes that
  follow. A pass whose type the run no longer has is refused and retried, and
  `run_park_courses_scored` is false while the last pass's type is not the
  run's (`20280623100000`, decisions § 3381).

The manual, trainer, flagged and unclassified import notes offer no fix: the
provenance is not the runner's to change.

### Signal quality

Issue #1455 Phase 3, decisions § 2640. For each run `segment-match` scores
against at least one catalogue segment, it also computes what the stored track
says about its own signal (`segment-match/signal_quality.ts`, pure functions
of the track and `runs.metadata`) and stores it through the service-role-only
`record_run_signal_quality` in `private.run_signal_quality`, one row per run,
replaced each pass, refused as `stale` when the bytes or the run's activity
type changed under the pass (decisions § 3381),
gone with the run (migration `20280111110000`). The findings, with detector
version 1's thresholds:

| Finding | Reads | Flag (untuned threshold) |
|---|---|---|
| Accuracy | per-fix `accuracyMetres`: count, median, p90 | `poor_accuracy`: p90 over 25 m |
| GNSS summary | `metadata.gnss_signal` (Android and Wear OS only) | `weak_gnss`: median used satellites under 4, or median C/N0 under 25 dB-Hz |
| Cadence vs speed | `metadata.cadence_spm`, else `steps` over the line's elapsed time; speed over the same span | `walking_cadence_at_speed`: 4.0 m/s or faster at under 140 spm; never a `cycle` |
| Timing | intervals between on-line fixes: modal interval and its share; hop-speed coefficient of variation | `fabricated_shape`: 60+ intervals, 98 %+ on the mode and a hop-speed CV under 0.03 |
| Line | hop-to-hop heading changes on hops of 1 m or more | `over_smooth_line`: 60+ turns, 80 %+ of them under 0.5 degrees |

**Logged, and enforced only once tuned.** Under detector version 1 no
effort is refused, held or excluded, no board, record, badge or notice
changes, and the runner sees nothing: a flag they could neither act on nor
contest, from thresholds with no primary source, would only alarm honest
runners (canopy, whole-second receivers, a steady treadmill-like pace). A
failed write is logged and never fails the pass. The plan is the issue's: log
first, tune the constants on real tracks, then enforce, sending a time to
`under_review`, never straight to `excluded`. Whole-second timestamps alone
are normal for a receiver, which is why `fabricated_shape` needs the even pace
too. The run-level cadence check reads a run with long stops as slow and skips
it: a false negative, never a false positive.

**Enforcing a flag** (decisions § 2694, migration `20280118131500`). Two keys,
both off today. (1) The detector version's review set,
`SIGNAL_QUALITY_REVIEW_FLAGS` in `segment-match/signal_quality.ts`, names the
flags that hold a time; version 1 names none. A flag joins a set only in a NEW
version whose thresholds were tuned on the logged tracks, never in a shipped
version's set (a Deno test pins version 1's as empty). (2) The
`park_course_signal_quality_review` gate in `private.feature_flags`, seeded off
and declared off in `apps/backend/ops/prod_config.json`; turning it on is an
owner + counsel decision (followups). With both, after `segment-match` records
a run's findings it calls `review_run_signal_quality` with the flags the
version sends to review. The database reads the flags from the row it just
stored for those bytes and that version (the caller can only narrow them),
answers `disabled` while the gate is off, and otherwise holds every `ok` time
of the run that has never had a decision:

| The time | What happens |
|---|---|
| Counts on a board | `under_review` through `private.set_segment_effort_state` (awards revoked, month notices refreshed, the runner's `effort_off_board`), and a system report with reason `signal_quality` (no reporter, one pending per time) naming the version and flags, so a person reviews it in `/admin/reports` without the runner having to ask |
| On a run that does not count (a ride, a manual import) | `under_review` directly, no report or notice, so retyping the run later cannot publish it |
| Already decided (any state-log row: held, excluded or restored before) | left alone, so a time a person restored is never held again by this check |

The runner reads "This time is off the board while a person checks it,
because the run's GPS recording looked unusual." on the card, beside "Ask for
a review". A failed review call is logged and never fails the pass; the
time then stays on the board until the run's next re-score, which records the
row and asks again. A pass after both keys are on holds a time; so does the
move of an `unclaimed` time to the board (Add to board, a link made later),
which is reviewed on the flags the run's last pass sent to review, kept in
`run_signal_quality.review_flags` with the gate on or off (decisions § 3419).
Nothing else reviews rows logged while the gate was off.

**Tuning them** (decisions § 2650, migration `20280112110000`). An admin
reads the findings at `/admin/signal-quality` (linked from `/admin/reports`):
for the newest detector version, each measured value's threshold, how many
runs had it, how many carry its flag, and its 10th/50th/90th/99th
percentiles, a percentile past its threshold marked; below it, the flagged
runs newest first, filterable by flag, each with the values past their
threshold, the stored findings and a link to each of the run's course times
in the effort panel. Versions are never pooled: the page takes the version
the summary resolved and asks for that version on every flagged-runs page
(the first, each filter change, each "load more"), refuses a page holding
another version, judges each run against its own version's thresholds, and
drops a page a newer filter change has superseded (decisions § 2657,
`signal_quality_load.ts`). The page shows no runner name; it changes
nothing.

**The thresholds travel with the detector version** (decisions § 2653). They
live in `segment-match/signal_quality_thresholds.ts`, one row per
`SIGNAL_QUALITY_VERSION`; the detector reads the current row, and
`signalFlags` takes any row, so a replay can run an older version's cuts. To
tune, add a row under the next version with the changed values and bump
`SIGNAL_QUALITY_VERSION`; never edit a shipped row (a Deno test pins version
1, and another requires a row for every version up to the current one). The
page keeps its own copy per version (`THRESHOLDS_BY_VERSION`), and its unit
test imports the detector's table and fails unless the page has exactly the
detector's versions with the same values, so a bump lands with the page's row
in the same change. The page reads the row of the version it shows; for a
version it has no row for (a backend deployed ahead of the web), it shows no
threshold, marks no percentile and says the version's thresholds are not in
the page yet, rather than comparing against another version's cuts.

## A course time that is not there yet

Issue #1584, decisions § 2922. Between finishing a course and the server
scoring the upload, run detail used to say nothing, and it said nothing for
good when the runner never set off from the start box (no start means no
attempt card either). The owner's run detail now shows one line in that gap.

- **What the run records.** At the final save the phone recorder writes
  `runs.metadata.course_timing` when a park course was loaded for live timing
  (the course the runner chose by following its route; a course merely
  near a plain run writes nothing, decisions § 3096): `not_started` (never left
  the start box going forward), `started` (timing began, no finish) or
  `finished` (the live timer has a course time). It is a hint for this line
  only: the server never reads it and no board trusts it. Watch recordings and
  imports do not write it, so they keep today's behaviour.
- **The three states** come from one pure helper per side, the
  `course_time_status` parity pair (web `parks/course_time_status.ts`, Dart
  `course_time_status.dart`), fed only what run detail already reads (the
  run's park course times and its attempts):
  1. the run holds a time that is neither `unclaimed` nor added by the
     runner on another course (`added_by_runner`), or an attempt card: no line, the chips and cards
     speak (today's behaviour), whatever the phone wrote;
  2. `not_started` and neither: "No course time for this run. The clock never
     started because you did not set off from inside the start box.";
  3. `started` or `finished`, neither, and not yet scored: "Your course time
     is not ready yet. It shows here once this run has uploaded and been
     checked."
- **Scored** is the server's to say: both clients ask
  `run_park_courses_scored` (below) and end the line when it says yes, with a
  24-hour backstop (below). Web's `courseTimeScored` is in
  `parks/course_time_line.ts` and the phone's `courseTimeTreatedAsScored`
  match: neither reads the `global_segments_scored_count` stamp the retired
  web scorer left on older runs, all of them past the 24-hour backstop
  (decisions § 2992). A scored run with no time and no attempt shows
  no line. Until decisions § 2987 web ran its own on-view pass and counted it
  as scored too.
- **The server's fact (issue #1584, decisions § 2927, migration
  `20280131130000`).** The scoring pass (`segment-match`) writes a run's times
  through `record_segment_match`, which stamps
  `run_track_extents.scored_at`, and then its attempts through
  `record_park_course_attempts`, which now stamps
  `run_track_extents.courses_scored_at` for the same bytes: the end of the
  pass, an empty attempt list included, so "scored, matched no course" is
  recorded too. The table has no client grant and both writers are
  service-role only, so a client can neither forge nor clear the stamp.
  `run_park_courses_scored(run)` is the owner's read (SECURITY DEFINER, one
  boolean, false for anyone else's run). It answers true when the row is for
  the track stored now and either `courses_scored_at >= scored_at`, or
  `scored_at` is more than five minutes old. The second arm covers a pass
  whose attempts write failed (the function logs that and still counts the
  pass) and every run scored before the column existed, so no backfill is
  needed. Going by `scored_at` alone would say scored in the gap between the
  two commits, before the attempt card exists. A track rewritten since the
  pass reads false until its own pass.
- **The backstop, on both clients.** `courseTimeTreatedAsScored`
  (`course_timing_note.dart`) and web's `courseTimeScored` take the server's
  answer first; the phone's read
  gives up after four seconds (`kCourseScoredReadTimeout`) and then counts as
  unknown, because the times and attempts reads wait on it. With no yes
  (the answer is no, or the read failed, or the backend predates the
  function) it still stops calling the time pending 24 hours after the run
  ended (`kCourseTimePendingWindow`; `courseRunEndedAt` is the later of start
  plus duration and the last fix's own time, since a recording's duration
  leaves out its pauses). That is no longer how a scored run is recognised:
  it is for a run the server never records a pass for, because its track is
  unreadable or the pass never ran, where "on its way" would otherwise stay
  for good. The phone reads the answer before the times and attempts it
  vouches for, and only for a run whose hint is `started` or `finished`. Web
  holds the same 24 hours (`COURSE_TIME_PENDING_WINDOW_MS`, end time from
  `courseRunEndedAtMs`; a unit test reads the Dart constant and fails when the
  two drift).
- **Web reads the server's answer too (decisions § 2933).** The owner's run
  detail calls `run_park_courses_scored` (`fetchRunParkCoursesScored` in
  `core/data.ts`) when the page opens, only for a run whose hint is `started`
  or `finished` (`courseTimeNeedsScoredRead`, the phone's rule), and a yes
  ends the pending line. A yes also has the chips and
  the attempt cards read again, since what the page read before the answer may
  predate the server's writes; that replaces the phone's ordering (answer
  first, then times and attempts) without holding the chips back on every
  view. A no, a failed read and an answer not yet back all leave the run
  waiting: a failed read is unknown, logged, and never "scored" or "not
  scored" (L4). While the line is still pending the page asks again every
  30 s, at most 20 times and only in a visible tab (a return asks at once,
  decisions § 3381), the phone's cadence
  (`COURSE_TIME_RECHECK_INTERVAL_MS`, `COURSE_TIME_RECHECK_CAP`; a unit test
  reads the Dart constants and fails when the two drift).
- **Both reads, on both clients.** No line shows until the times read and the
  attempts read have both landed for the run on screen, and none when either
  failed: an empty list from a failed read is not "no time and no attempt"
  (web `courseReadsLanded` in `parks/course_time_line.ts`; the phone's
  `_timesRead && _attemptsRead`).
- **The phone keeps looking.** While its line says pending,
  `RunParkCourseAttempts` reads the server's answer, the times and the
  attempts again every 30 s
  (`kCourseTimeRecheckInterval`), at most 20 times (ten minutes), stopping
  when the line is no longer pending and on dispose. In the background it
  reads nothing, and the return reads at once (decisions § 3381). An
  unclaimed time on another course does not stop it (decisions § 3172). When a later read finds
  a changed list of times, an unclaimed one included, or an attempt, it tells
  run detail, which has the chips read again,
  so the time appears without reopening the screen. A failed re-read is
  logged and the next one still runs. Run detail has no pull-to-refresh.
- **L4.** The line is additive: web renders it from derived state that falls
  back to nothing (`RunCourseTimeLine.svelte`), the phone builds it inside
  `RunParkCourseAttempts` in its own try/catch, and a failed read of the times
  or the attempts leaves it out. A run not yet uploaded is only on the phone,
  where both reads come back empty and the line shows.
- **Open.** A course is known only through what the recorder wrote, so a run
  that carries a time on one course and never started another says nothing
  about the second. A run saved by crash recovery writes no `course_timing`.
  A run whose track the server cannot read, or whose pass never runs, still
  reads "not ready yet" for up to 24 hours on both clients (the backstop
  above); the pass records nothing for it, so there is no fact to read. Web
  stops asking the server after ten minutes on the page.
  `course_timing` is owner-only: migration
  `20280131110000` strips it from `public_runs` and `shared_runs` (see
  `metadata.md`).

## A time on a course the run did not choose

Issue #1661 (owner decision 2026-12-19), decisions § 3095. Being near a start
line is not choosing a course. The server half is migration
`20280225100000`; Add to board is on web run detail, the phone's run detail
and the phone's finished-run summary (all below).

**What choosing means.** A run chose a course when one of these holds, read
in one place, `private.run_chose_global_segment`:

- its `route_id` is the course's route (Run this course, and the watches'
  Navigate and arm, all follow that route);
- its `event_id` is an event that names the course (`events.park_course_id`);
- its runner is going to an occurrence of a group run on the course and the
  time started in that occurrence's window, 30 minutes before to 2 hours
  after. A posted group run carries no link on the run, and this is the
  window the group run's own page lists times by
  ([Group runs on a course](#group-runs-on-a-course-issue-1627-decisions--3023)),
  so a time that page would list is one that counts. A group run called off
  before the time started does not count (`20280628130000`, decisions § 3409):
  a runner who turned up anyway keeps the time as their own and has Add to
  board, which is what the phone, whose going list leaves called-off runs out,
  already says. One called off after the time started still counts.

**What `segment-match` writes.** It still times every uploaded run against
every course. A time on a course the run chose is written `ok`, as before. A
time on any other course is written `unclaimed`: the runner's own, on no
board, in no record, badge, month notice or challenge, and not on a group
run's page. Anti-cheat is unchanged for both: the physics check refuses a
time before it is written, and the checks that act on a new `ok` time (the
rewritten-track hold, the outlier report, a decision carried over from a
deleted run, and the signal-quality review while its gate is on) run when an `unclaimed` time becomes `ok`. A catalogue segment
that is no park course has nothing to choose and is timed `ok`.

**Add to board.** `claim_park_course_effort(effort_id)` moves the caller's
own `unclaimed` time to `ok` and nothing else, and returns the state the time
is left in (`under_review` when a check held it). A closed course's board is
frozen, so a time on it cannot be added. Existing times stay `ok`; a re-score
never takes a time off the board for this rule, and moves an `unclaimed` time
to `ok` when the run has chosen the course by then.

**The run remembers what its runner added (decisions § 3404).** The claim is
kept in `park_course_claims`, one row per run and course with when it was
pressed, and hangs off the run rather than the time. A re-score that no
longer times the course (its line moved, or the activity type changed)
deletes the time and leaves the claim, so a later pass that times it again
writes it `ok`, with the same checks a new `ok` time gets. A time that was on
the board with no claim on record (added before the table existed, or older
than the chosen-course rule) gets one with no date when a pass deletes it.
`run_park_course_times` answers `added_by_runner` for a claimed time on a
course whose route the run does not follow.

**A choice made after the run was scored (decisions § 3419).** When the
runner links their run to the course's route, or to an event that names the
course, its `unclaimed` time goes on the board at once, as the next scoring
pass would put it there (trigger `runs_choice_adds_course_times`). It is the
same move Add to board makes, so the same checks run on it and a time one of
them holds is held. Linking is not a way around a hold:

- a held or excluded time keeps its state, whatever is linked or unlinked;
- a time a pass removed does not come back, because the link adds no time;
- a run whose track or activity type changed since it was scored waits for
  the pass that change queued;
- a closed course's board takes no time;
- a link the job worker made by itself, or a connected app made, does not
  count as the runner choosing. Add to board is still there.

The link queues no scoring pass. Taking it off leaves the time on the board,
as before. If the move fails, the link is still saved and the time stays the
runner's own.

**Run detail after a link (decisions § 3498).** Linking a run from run detail,
on web and the phone, reads the times again without a reload. The page asks
`run_park_courses_scored` first and reads the times after it: only times read
after a yes are final, and an `unclaimed` one still among them is on a course
the route is not for, so it keeps its Add to board. Until then no Add to board
is offered on that run, and the line says the time is being checked. A no, or
a read that failed, is asked again every 30 seconds, six checks in all
(`COURSE_LINK_RECHECK_CAP`, the phone's `kCourseLinkRecheckCap`), and none
while the page is hidden; after the last the line says it is taking a while
and to open the run again later. The Segments list and the attempt cards are
read again after each check, and the Segments list also after Add to board
(decisions § 3515).

**Add to board on web run detail.** `RunParkCourseChips.svelte` splits what
`run_park_course_times` returns (`groupCourseTimes` in
`apps/web/src/lib/parks/course_claim.ts`): an `unclaimed` time is not a chip.
It is one line under the chips, "You also ran {course} in {time}", the course
by its short name when it has one, with an
**Add to board** button beneath, and a line that says only the runner sees the
time and that it does not count for their best time, done parks or
achievements until they add it. Pressing
the button calls `claim_park_course_effort` (a POST: the function writes, so
it never takes `{ get: true }`), takes the time off the line at once with the
state the server answered, and reads the times again, so the time becomes a
chip with its month and season places. A time the checks held on the way in
(`under_review` or `excluded`) becomes a chip with no place, and the "off the
board" card under it says so in the wording those states already have, with
its Ask for a review. A claim that went through is said in a toast (the
polite live region), worded by `courseClaimAnnouncementKey` from the time as
the reload left it: "on the board" only for a time that is `ok` and counts,
"under review" for a held one, and otherwise "added, but not counted on the
board"; focus moves from the button, which is gone, to the time's chip
(decisions § 3342). A refusal stays under the time (`role="alert"`): a
closed course says its board is taking no new times and keeps the button; a
time that is no longer waiting (`P0002`, claimed in another tab) says to
reload and drops the button; anything else says to try again. One claim runs
at a time and every Add to board is disabled while it does. Leaving the line
alone writes nothing, and the time is offered again on every visit. The line
is the owner's alone: the component renders nothing for anyone else, and the
row itself is hidden from them by the select policy.

**An unclaimed time is never "rank unknown".** The run's Segments list
(`RunSegmentEfforts.svelte`) reads the owner's own effort rows, so it holds
the unclaimed one. `effortStanding` (`segments/effort_state.ts`) answers
`unclaimed` for it and the pill reads "Not on the board" instead of a place
the ranks read cannot give. A state this build cannot name reads "Rank
unavailable" there on web and the phone, and a course chip shows places only
for an `ok` time, whatever rank arrives with it (decisions § 3498).

**The admin effort panel.** `SegmentEffortState` in `types.ts` holds all four
column values, and `check_constraint_unions.mjs` holds it to the CHECK with
no exemption. What an admin sets is `SegmentEffortDecision` (the other
three). `/admin/reports` shows an unclaimed time as "Not added to a board by
the runner" with one line saying there is nothing to decide, and no reason
field and no exclude, hold or restore (`effortActions('unclaimed')` is
empty). The server refuses one too, as the next paragraph says.

The panel reads the state through `parseSegmentEffortState`
(`segments/effort_state.ts`), which answers `unknown` for any value this
build cannot name and never `ok`. An unknown state is shown as "State not
known to this page" with one line asking for a reload, and
`effortNoDecisionNote` (`admin/reports/segment_effort.ts`) puts that line, as
it does the unclaimed one, in place of the reason field and every action, an
appeal's answers included. A state added to the CHECK later therefore reaches
an older page as a time nobody can act on, not as one on the boards.

An `unclaimed` time is no moderation subject. `private.set_segment_effort_state`,
and so `admin_set_segment_effort_state`, refuses one (`55000`, hint
`unclaimed`) before it reads or writes anything, so the time stays
`unclaimed`, keeps no reason and gets no row in the state log
(`20280226100000`, decisions § 3103). Only its owner's claim moves it.

**Why no time.** The attempt diagnosis is kept only for a course the run
chose, so a plain run that passed a start box is not told it missed a
checkpoint.

**What the runner's own pages count (decisions § 3419).** An `unclaimed` time
shows on its own run and counts nowhere else:

| Own page | Counts it | Why |
|---|---|---|
| Run detail, the course lines and the Segments list (`run_park_course_times`, the owner's effort rows) | Shows it, with no place | It is where the runner adds it |
| "Your best" on the phone's Look around map (`my_course_bests`) | No | It carries the course's done tick, and stands beside the boards' times |
| Done ticks on parks and collections (`park_ticks`, `park_collection_ticks`) | No | A tick means the park badges count it too |
| Achievements, park challenges and the month notices | No | Other people see them, or they are about a board |

Running past a start line is not choosing the course, so counting the time
in any of them would tick a park the runner never set out to do. Run detail
says so where the time is, on web (`courseClaim.privateNote`) and on the phone
(`courseClaimPrivateNote`): "Only you can see this time. It doesn't count for
your best time, done parks or achievements until you add it to the board."

**Add to board on the phone (run detail).** `RunParkCourseChips`
(`widgets/run_park_course_chips.dart`, both phone twins) reads
`run_park_course_times` as before and splits what it gets: a time in any other
state stays a chip, and an `unclaimed` time is a line under the chips, "You
also ran <course> in <time>", with "Not on the board" beneath it and an
outlined **Add to board** button. The line uses the course's short name when
it has one (issue #1661 § 5), as the chips do, and so does web's
(`courseTimeLabel` in `course_claim.ts`, which names the chip, the line and
the button's label alike). The
button calls `ApiClient.claimParkCourseEffort`
(`claim_park_course_effort`) and is disabled, with a spinner in its place,
while a call for any line of that run is in flight, so a second tap sends
nothing. What follows depends on the answer:

- `ok`: the times are read again without clearing the screen, the line
  becomes a chip with its place, and a banner says the time is on the board.
- `under_review` or `excluded`: the same re-read, and the banner is the
  existing sentence for that state (`runDetailParkCourseUnderReviewNoReason`,
  `runDetailParkCourseExcludedNoReason`). Run detail also tells
  `RunParkCourseAttempts` to read the times again (`timesRefresh`), so its
  standing note for the held time, with the stored reason and the appeal,
  appears without leaving the page.
- Refused with 55000 (the course is closed) or P0002 (no longer the runner's
  to add): the reason shows in the line, in the error colour and announced to
  a screen reader. After P0002 the times are read again, since the time may
  have been added from another device.
- Any other failure, a timeout included: the line stays and says the time
  could not be added; the button works again.

Leaving the line alone does nothing. Elsewhere on the phone an unclaimed time
has its own standing: `catalogueEffortHeld` in
`widgets/run_segment_efforts.dart` answers "Not on the board" for it in place
of the rank pill, so it never reads as an unknown rank. The standing notes
(`parkCourseStandingNotes`) leave an unclaimed time out, because the line
above already says where it stands, and `pickShareCourse` leaves it off a
share image because it does not count.

**An unclaimed time answers for no other time (decisions § 3172).** Two rules
shared by web and the phone leave it out. `boardPromptTime` asks a private run
"Show this run on the board?" about its counted time whether or not an
unclaimed one sits beside it, and never names the unclaimed one.
`courseTimeStatus` keeps "not ready yet" (or "the clock never started") for
the chosen course while the only time written is an unclaimed one on another,
and still once the runner has added that time to the board: it is `ok` by
then, and `added_by_runner` is what tells it from the chosen course's own
(decisions § 3404).

**Add to board on the phone's finished-run summary.** A plain run (no chosen
course) that covered a course shows the same line right after Stop:
`FinishedCourseClaims` (`widgets/finished_course_claims.dart`) under the Run
complete heading, built from the pieces run detail uses (`CourseClaimLine`,
`claimCourseTime` and `courseClaimBanner` in `run_park_course_chips.dart`),
with the button under the sentence at full width so it fits the summary's
narrow column at 2x text. No new strings. It has two sources, in this order:

1. **The phone, at once.** `_stop()` reads `LiveCourseDetector.times` once,
   after the detector settles, into `_coveredCourses`. The phone's test for
   "chose a course" follows the server's (`private.run_chose_global_segment`)
   as far as the phone can know it: the list is empty when a course was timed
   live, and it leaves out a course whose own route (`park_courses.route_id`,
   carried on the candidate) is the route the run followed, even when the
   course could not be read at the start, and one whose route the after-Stop
   auto-link then files the run under. The line shows with the detector's
   time and the course's short name (`short_name`, else the full name) before
   anything is uploaded, and offline. Under it, until the server answers, is
   where the time stands as far as the phone knows (decisions § 3400). A time
   inside the window of a group run on the course that the runner is going to
   is one the server counts with no tap: it reads "Your time will be checked
   for the board once this run has uploaded.", then "Your time is being
   checked for the board. This can take a few minutes.", with no button. A
   time the phone knows is no group run's reads "Not on the board" with Add to
   board. A time it cannot place (the going read failed, or does not reach
   the time) has the checking sentence and the button. Signed out it is "Not
   on the board", since nothing will upload. The window is
   `GoingCourseRuns.counts` in `event_course_run_offer.dart`
   (`eventCourseRunBefore`, `eventCourseRunAfter`, tested against the
   migrations' own functions), read against the time's own start as the
   server does; the going list is the idle Run page's last good read, so no
   request is added and it answers offline.
2. **The server, once the run is scored.** The claim needs the effort's id,
   which exists only after the upload and `segment-match`. When the summary's
   sync finishes, the widget asks `run_park_courses_scored` every 3 s, up to
   10 times; when it answers true it reads `run_park_course_times` and the
   run's times replace the phone's lines (matched by `global_segment_id`, by
   name from a row without one). An `unclaimed` time keeps the line and the
   button, at the board's time. A time in any other state is one the server
   already counts as chosen (a group run on the course inside its window, for
   one), so its line becomes the standing
   sentence with no button and no "Not on the board": "{course}: your time is
   on the board." for `ok`, the under-review or excluded sentence otherwise.
   A course the server did not time goes away.

**Add to board** is live from the first moment. Pressed after the effort is
known, it is run detail's claim, with the same answers: the times are read
again, the line leaves and the banner says where the time stands (on the
board, not counted because of the run, or the under-review / excluded
sentence; `claimedCourseBanner`, decisions § 3381); 55000 and any other failure show in the line in the error colour,
announced, and the button works again. After P0002 (the time is no longer
the runner's to add, most often because it was added from run detail) the
times are read again, as run detail does, and the line becomes that time's
standing sentence with no button. Pressed before the effort is known, the
button turns to its spinner and waits: the claim is sent when the effort
lands, and a time the server already counts just shows its standing, never a
refusal. A wait ends in words, never silently: "Couldn't add your time to
the board. Try again." when the upload failed or the score did not arrive in
the 10 reads, and "This time can't be added to the board any more." (line
kept, button off) when the server timed no such course. Try again is a real
retry: on a failed upload the press uploads the run again
(`_retrySummarySync`, the same `saveRun` call the summary's sync makes, which
also turns the summary's status to Synced) and then starts the reads; on a
score that did not arrive it starts the reads again. Leaving the summary with a press still waiting
sends nothing; the time stays private and claimable from the run's page, as
does a line never pressed. A signed-out runner sees the time and no button.

The line is auxiliary (L4): the detector read sits in `_stop()`'s existing
try/catch, the widget's reads and claim each catch and `debugPrint` their own
failure, and nothing in it touches the summary's stats, sync status or Done.
A chosen-course run is unchanged (its own "Finished!" or "won't count" line,
no "You also ran"), and a plain run that covered no course shows nothing: no
missed-checkpoint text. Not covered: a plain run whose nearby-course read
failed at the start (offline) has no detector, so its summary shows nothing
even when the server later times it; run detail offers that time.

## Show this run on the board?

Issue #1588 (owner decision 2026-12-08), decisions § 2973. A run is private
unless its owner makes it public, and a board shows other runners only the
efforts whose run they may see, so a private run's course time is one only
its owner sees. Run detail now asks the owner, once per run, whether to
change that.

- **Where.** The time is scored on the server after upload, so the prompt
  sits where the course time first reaches the runner: run detail's course
  cards, on web (`RunParkCourseAttempts.svelte`) and on the phone
  (`BoardPromptCard` in `widgets/run_park_course_attempts.dart`). The
  phone's finished-run screen shows no course time and so no prompt, and no
  client works a time out for itself to ask sooner.
- **When.** One pure helper per side, the `board_prompt` parity pair
  (`boardPromptTime`): the viewer owns the run; the run's audience is Only
  me (not public, not followers, not shared with named people, and not
  while that is still unknown); the owner has not answered Not now for it;
  and every park course time the run holds, `unclaimed` ones left out, is
  `ok` and `counts_on_boards`, with at least one such time. A run with a time that is excluded, under review or
  blocked by the run-level rule (see "Seasons and boards") shows that
  time's note and no prompt: making the run public would not put it on a
  board, and the note's own fix comes first.
- **What it says.** "Show this run on the board?", then one sentence naming
  the course and the time and saying what making the run public does (the
  run and its track are visible to anyone, privacy zones cut out), then
  Make public and Not now. The first of those times the server lists is the
  one named.
- **Make public is the existing path.** The button opens the confirm every
  other control uses (web `requestMakePublic`, phone `_publish`), which
  reads the owner's privacy zones and says whether the track enters one,
  and refuses when the zones cannot be read. Nothing is written until that
  confirm is accepted, and the write is the same `is_public` flip. There is
  no second way to make a run public from the prompt.
- **Not now** is remembered for that run on that device and writes nothing
  to the server: web keeps the list in `localStorage`
  (`run_app.board_prompt_dismissed_v1:<user id>`, listed in the cookie
  notice), the phone in `Preferences` (`board_prompt_dismissed_runs`,
  `settings.md`). Each keeps the last 200 runs. The run's visibility
  controls are untouched, so the runner can still make it public later.
- **Default and consent.** Runs stay private by default and nothing is
  pre-ticked; the prompt is a question the runner answers, not a setting
  changed for them.
- **L4.** The prompt is additive on both sides: web derives it from what the
  page already read and falls back to nothing, the phone builds it in its
  own try/catch, and storage that cannot be read or written only means the
  prompt shows again.
- **Open.** The answer does not follow the runner to another device, so a
  run dismissed on the phone asks once more on the web. On web the count of
  named-people shares loads after the page, so a run shared with named
  people can show the prompt for a moment before it goes.

## Seasons and boards

- **On foot only** (issue #1455, decisions § 2617, migration
  `20280108051455`). Every board, the season record, the course's runners
  this month, the month-close notice, the effort ranks, the park badges and
  a `park_courses` challenge's count and badge (migration `20280108061455`)
  count an effort only when its run is `run`, `walk`, `hike` or `stroller`
  (`private.is_on_foot_activity`, applied per effort by
  `private.run_counts_on_boards`). A ride keeps its effort and its time in
  the owner's history, with no place. `scripts/check_shared_constants.mjs`
  fails when a new activity type is unclassified or a board reader stops
  calling the rule. pgTAP: `park_course_boards_on_foot_test.sql`.
- **Recorded, not typed in** (issue #1455, decisions § 2623, migration
  `20280108141455`). The same per-effort rule also reads the run's
  `metadata.import_provenance`: a run counts only when the key is absent (the
  app's own recordings, older imports) or `recorded`. A Strava activity marked
  `manual`, `trainer` or `flagged`, a Health Connect workout entered by hand,
  a HealthKit workout with `HKMetadataKeyWasUserEntered`, and a treadmill
  workout from either are on no board; their efforts stay, with no place.
  The importers that write the key are listed in
  [metadata.md](../backend/metadata.md). Every board reader reaches
  `private.run_counts_on_boards` through `private.effort_counts_on_boards`
  (never the bare activity allowlist), which the shared-constants guard
  enforces. pgTAP:
  `park_course_boards_provenance_test.sql`.
- **Verified times** (issue #1455, decisions § 2639, migrations
  `20280111100000`, `20280111100001`). `global_segment_leaderboard` returns
  a `verified` flag per row, derived on read by `private.effort_is_verified`
  and never written by a client: the effort holds a board place, its run's
  `source` is `app` or `watch`, its `metadata` has no `import_provenance`
  key, a segment-match pass scored the track since the scored-track hash
  shipped (the same release whose matcher refuses a mocked fix in the timing
  window, § 2624), the owner never rewrote that track (§ 2631), and the
  effort carries `server_matched_at`, which only `record_segment_match`
  writes on the efforts it matched (a client write never sets it; migrations
  `20280111100100`, `20280111100101`), so an effort the retired web fallback
  wrote on a course the matcher never considered stays unverified. An unverified time keeps its place; the board shows a
  "Verified" badge beside the verified ones (web course page and segment
  page, both phone twins). Awards and notices follow the board rule, not the
  verified tier. The season record can require it (decisions § 2702,
  migration `20280118140000`): `park_course_records()` passes the
  `park_course_records_verified` gate (seeded off, off in
  `apps/backend/ops/prod_config.json`) to the board's `p_verified_only`,
  which ranks each runner's fastest verified time, so a faster unverified time
  of theirs does not hide a slower verified one, and a course with no verified
  time this season has no record. It stays off until the re-score has stamped
  stored efforts and the verified share has been read (§ 2639); with
  `park_course_attestation` on too, the record is the fastest attested
  verified time. pgTAP: `park_course_verified_test.sql`,
  `park_course_records_verified_test.sql`.
- **App attestation** (issue #1455, decisions § 2670, migration
  `20280115120000`, gated on `park_course_attestation`, seeded off and off
  in `apps/backend/ops/prod_config.json`). With the gate on, an effort is
  verified only when its run also has a passing attestation in
  `private.run_attestations` for the exact Storage version the segment-match
  pass scored. The Android app, after a save lands, asks Play Integrity's
  Standard API for a token bound to
  `sha256("threkir-run-attest-v1:<run id>:<sha256 of the inflated track>")`
  and posts it to the `run-attest` Edge Function, which recomputes that hash
  from the stored bytes, decodes the token with Google and stores only the
  verdict summary (pass, reasons, the app / device / licensing verdicts, the
  token's time), never the token. A pass needs this package, the bound hash,
  a token under ten minutes old, `PLAY_RECOGNIZED`, `MEETS_DEVICE_INTEGRITY`
  (or strong) and `LICENSED`. Off, the phone requests nothing and the rule is
  § 2639's. The iPhone app attests with App Attest (decisions § 2671,
  migration `20280116093000`): one key per install, whose attestation object
  goes with its first run and registers the key (`private.app_attest_keys`,
  public key and counter), and an assertion with every later run, each made
  over the same request hash as the client data hash. The server checks the
  chain to Apple's App Attest root, the nonce, the key id, the App ID hash
  (`APP_ATTEST_APP_ID`), the production environment and a rising counter,
  and stores the verdict under platform `app_attest`. An Apple Watch run
  reaches the server only through the paired iPhone (WatchConnectivity, then
  `WatchIngestQueue`), so the iPhone attests the bytes it uploaded with its
  own App Attest key and sends `via: 'paired_phone'` (decisions § 2677,
  migration `20280117104500`); the summary row records `recorder` (`phone` or
  `watch`, read from the run's declared, client-written `source` by
  `record_run_attestation`) and `attested_by` (`recorder` or `paired_phone`),
  which the database derives rather than takes from the body: an App Attest
  verdict on a watch run is the relaying iPhone's (`paired_phone`), anything
  else the recorder's, and a CHECK keeps `paired_phone` to watch runs. The
  `via` claim is only checked (a relay claim on a phone run, or with a Play
  Integrity token, is refused). The verified rule accepts it like a phone run. This vouches for
  the bytes the genuine iPhone app received and uploaded, not for the watch.
  A Wear OS watch uploads its own runs straight to the server, so no phone
  can relay one: the Wear app attests each run it uploaded with Play
  Integrity itself (decisions § 2682): after the upload it hashes the track
  file it gzipped, asks the Standard API on the wrist for a token over the
  same request hash, and posts it to `run-attest` with no `via`, which the
  server records as `recorder` `watch`, `attested_by` `recorder`. Like the
  phone, it reads the gate first and requests nothing while it is off, and
  it is installed only in a build carrying the Cloud project number
  (`-PPLAY_INTEGRITY_CLOUD_PROJECT_NUMBER` on Wear OS). Both release
  workflows read it from the `PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER`
  repository variable (digits only; unset, the build carries none, decisions
  § 2702). Pre-deploy: the privacy and store sign-off, the
  `PLAY_INTEGRITY_SERVICE_ACCOUNT_JSON` secret, and that repository
  variable. pgTAP: `run_attestation_test.sql`.
- **Only `ok` efforts** (issue #1455 Phase 2, decisions § 2626, migrations
  `20280108154723`, `20280108154724`, `20280108163636`). A catalogue effort
  carries `state` (`ok`, `excluded` or `under_review`, default `ok`) and
  `state_reason` (the sentence the runner is shown, required unless `ok`).
  Who decided and when is kept off that table, in
  `private.segment_effort_state_log`, written by a trigger on every state
  change and readable by no client role, so the runner never sees the
  decider. Once the decider deletes their account the log holds the nil uuid in
  place of their id, which the admin history shows as a deleted account; null is
  the system (decisions § 3538). Every board reader calls
  `private.effort_counts_on_boards(run_id, state)`, which is the run-level
  rule above and `state = 'ok'`; the shared-constants guard requires that call,
  `head_to_head`'s catalogue branch asks the same call for an on-foot type (decisions § 2637; its explicit `cycle` mode compares `ok` efforts), the recap's park lines (web
  `fetchRecapParkCourses` and its Dart twin) read only `ok` efforts, and
  course closure (`private.close_park_courses_failing_runs`) counts only `ok`
  efforts as runs that made it round. The base table shows a non-ok effort to
  its owner alone, and `run_park_course_times` returns `state`,
  `state_reason` and `counts_on_boards` (§ 2629) so run detail can say why a
  time has no place. Owners cannot
  write a non-ok state or delete a non-ok effort; only the service role
  changes a state. A re-score (`record_segment_match`) never deletes a non-ok
  effort, even when the pass no longer matches that course, and a re-match
  updates its time but keeps its state. A restore to `ok` re-runs the park
  badge and challenge awarders for the runner; an exclusion does not take back
  a badge, a challenge completion or a month notice already sent (awards only
  add), though the live boards drop the time at once. A mocked fix still
  refuses the effort in the matcher and writes no row. Admin exclude /
  restore and flagging are below, and the runner's appeal is under
  [Fixing a time off the board](#fixing-a-time-off-the-board). pgTAP:
  `park_course_effort_state_test.sql`, `park_course_effort_state_rescore_test.sql`.
- **A scored track rewritten by its owner goes under review** (issue #1455
  Phase 3, decisions § 2631, migrations `20280108180000`..`20280108180003`,
  `20280108200000`).
  Each scoring pass keeps the Storage version and eTag (the MD5 storage-api
  stamps) of the bytes it scored in `private.run_track_scored_hash`. When an
  owner's write (their JWT, or a signed upload URL they created) puts
  different bytes at a scored run's track path, every `ok` effort of that
  run (whether or not the run counts on a board at that moment, so a ride or
  a `manual` import retyped or cleared later stays held; migration
  `20280109210000`) is held through `private.set_segment_effort_state`
  as `under_review`, with a reason naming the track change: the state log
  records a null (system) decider, the badges it alone earned are revoked
  and the runner gets one `effort_off_board` notice (none when the run had
  no board place, since the time was never on a board). The run is marked rewritten after
  scoring, and any effort a later pass newly adds on it is held
  `under_review` too; a re-score also holds any
  `ok` effort on it that nobody has decided on. The run is found from the
  track path, so clearing `runs.track_url` first does not skip the review. The re-score still runs and keeps the state while
  taking the new time, so the reviewer sees what the new bytes give. Not
  reviewed: the first upload, a re-upload of the same bytes (mobile sync),
  and service-role rewrites (the worker's HR erase, Strava re-sync). There is
  no owner trim or privacy-zone path that rewrites the stored track; privacy
  zones are clipped on read. pgTAP: `track_rewrite_review_test.sql`,
  `track_rewrite_review_owner_test.sql`.
- **Admin exclude / restore** (decisions § 2630). An admin opens a time on
  `/admin/reports` (the effort-id lookup, or `?effort=<id>`), sees its state,
  reason and decision history, and excludes it, holds it for review or
  restores it with a required reason (`admin_set_segment_effort_state`).
  Awards follow the `ok` state: a time leaving the boards takes back only the
  park badge tiers, `park_courses` challenge completions and month notice it
  alone earned, and a restored time earns them again. The runner gets an
  `effort_off_board` / `effort_back_on_board` notice linking to the run.
  pgTAP: `admin_effort_state_test.sql`.
- **Flag this time** (decisions § 2634, migrations `20280109230000` +
  `20280109230001`, vetted count `20280110140002`). A signed-in runner flags another runner's time on a
  course's fastest board (web: the flag button on the row,
  `BoardFlagDialog.svelte`; Android/iOS: the flag button on the board row,
  `widgets/board_flag_dialog.dart`), with a confirm and a required note of 1
  to 500 characters. `flag_segment_effort(effort, notes)` files it in the
  report queue as a `segment_effort` report with the `questionable_data`
  reason (`reports_segment_effort_check` ties the two together); it refuses
  anonymous callers, the runner's own time, a time not on the board or on a
  run the caller cannot see ("not found", `P0002`), and a second pending flag
  from the same runner, and shares the
  10-an-hour `create_report` limit. When `private.segment_effort_flag_threshold()`
  (3) distinct vetted runners (at least 5 public runs, the rule
  `auto_hide_target` uses) hold a pending flag filed since the time's latest
  restore (a flag from a runner who has since deleted their account never
  counts; an unvetted runner's flag still reaches the queue), it goes `under_review` through `private.set_segment_effort_state`
  as a system decision (null decider), with the reason "This time is off the
  board while it is checked, because other runners questioned it." and the
  runner's `effort_off_board` notice. Flags stay self-read only, so neither the
  runner nor the public learns who flagged. The queue row links to the effort
  panel (`?effort=<id>`), and the report detail opens it, where an admin
  restores or excludes the time and resolves the flags. Only
  `questionable_data` reports count towards the threshold, so the owner's
  appeal (decisions § 2635) never does. pgTAP:
  `segment_effort_flags_test.sql`.
- **Automatic outlier check** (decisions § 2641, migrations
  `20280111120000` + `20280111120001`). Every newly scored time that counts on
  the boards, and every re-score that makes one faster, is read against two
  rules in `private.segment_effort_outlier_reasons`, each threshold a named
  constant: (a) at least 30 % faster than the runner's own earlier best on
  that course (`private.segment_effort_outlier_improvement_fraction()`), and
  (b) within the fastest 1 % of the course's runners
  (`_top_fraction()`, rounded up), on a course at least 20 others have run
  (`_min_runners()`), from an account younger than 30 days
  (`_new_account_days()`) or with fewer than 5 earlier runs
  (`_few_prior_runs()`). A hit files one pending `segment_effort` report with
  the `outlier` reason, no reporter (`reports_outlier_check`) and the rules'
  sentences as its note, so it reaches `/admin/reports` beside flags and
  appeals, labelled "Automatic outlier check" and linked to the effort panel.
  It never changes the time's state: the time stays on the board until an
  admin decides, and the report never counts towards the flag threshold.
  Since `20280112100000` (decisions § 2647) the check is off the scorer's
  write path: the triggers only put the time in
  `private.segment_effort_outlier_queue`, and the pg_cron sweep
  `segment-effort-outlier-sweep` (`private.drain_segment_effort_outlier_queue`)
  checks the queued times every minute, so a report lands a minute or two
  after the time and rule b reads the board as it stands then. Neither a
  failed enqueue, a failed check nor a timeout can lose the scored time. A
  re-score during a sweep adds its own queue row, which the sweep leaves for
  the next minute; a check that fails (a deadlock, a cancel) is retried, behind
  fresh times, and given up after five attempts (`20280112100100`). The rules read
  only what they need: an established account stops before rule b reads the
  board, and a new account's time counts the runners faster than it and other
  runners only as far as the top share needs. The sweep is bounded in time
  (`20280113100000`, decisions § 2654): it takes no new time once its 20 s
  budget is spent, a check waits at most 5 s for a lock, the cron run carries
  a 50 s statement timeout (binding because hosted Supabase runs pg_cron over
  libpq, not background workers; pgTAP fails if that changes, decisions
  § 2658), and a cancel or timeout counts one attempt for that
  time and ends the run, so a hung check cannot hold the sweep past the minute
  and the untaken times wait for the next one.
  Existing times are not swept. pgTAP: `segment_effort_outlier_test.sql`.
- **A decision outlives the run, not the account** (decisions § 2636,
  migration `20280110100000`). Deleting a run used to cascade away an
  excluded or held effort and its state log, so the same activity uploaded or
  imported again scored `ok`. Now deleting a non-ok effort writes a row to
  `private.segment_effort_decision_tombstones` (runner, segment, start, time,
  state, reason, when decided), and a new effort for the same runner and
  segment starting within 60 s and timed within 2 s of one takes that state
  back as a system decision, with a reason naming the earlier decision's date
  and repeating its reason; the tombstone is then used up. Tombstones go with
  the account and the segment, and are never written during either deletion.
  pgTAP: `segment_effort_decision_tombstones_test.sql`.
- A season is the calendar year in the **park's** timezone, computed from the
  effort's `started_at`. Nothing is stored per season. A catalogue segment no
  park owns falls back to UTC.
- **Fastest:** `global_segment_leaderboard(..., p_season)`, every existing rule
  kept: one row per athlete, block-guarded, run visibility, club filter,
  shadow-hidden masking, consent-gated age band (§ 727), own-row demographics.
  The five-argument call shape still resolves.
- **Most completions:** `global_segment_completions(p_segment_id, p_season, p_limit)`,
  distinct local days with a visible effort, so laps on one day count once. Same
  visibility, block and shadow-hidden rules; no demographic filters. Ties share
  a rank on the clients.
- Clients ask for "this year" by passing `park_season` back, a computed field on
  `parks`, so no client carries a timezone database.
- Both boards need an account (42501 for anon). Signed-out readers see the
  course, its safety notice and attribution, and a sign-in prompt.
- **This season's record on every course at once:** `park_course_records()`,
  for the park page and a searched course on Run any time. It calls the fastest board per course
  with `p_limit` 1 and that park's `park_season`, so it applies exactly the
  board's rules (with the `park_course_records_verified` gate on, only
  verified times, decisions § 2702); a course with nothing this season has no row, and the card
  says no time yet. A failed read leaves the courses listed without records.

## Months

Issue #1343, [decisions § 2426](../architecture/decisions.md) and § 2511. A
month is a filter on the same boards, not a stored period and not an entry.

- **The boards.** `global_segment_leaderboard(..., p_season, p_month)` and
  `global_segment_completions(p_segment_id, p_season, p_limit, p_month)`.
  `p_month` is trailing on both, so every older call shape resolves, named or
  positional (the issue sketched `p_month` before `p_limit` on the completions
  board, which would have read an existing positional limit as a month). A
  month is the calendar month of the effort's `started_at` in the park's
  timezone, local midnight on the 1st to local midnight on the next 1st, read
  with the same `at time zone` the season uses, so DST is handled (pinned
  across 8 March and the repeated hour of 1 November 2026 in New York). A
  month without a season, or outside 1-12, raises `22023`.
- **This month.** Clients read `park_month` beside `park_season` in one select
  and pass both back, so no client carries a timezone database.
- **Nothing is stored per month**, so a late import lands on its own month's
  board and no board is ever frozen.
- **Privacy.** Every rule comes from the recreated bodies: run visibility, the
  block filter, shadow-hidden masking, the consent-gated age band, own-row
  demographics, and 42501 for anon. The month narrows the year and exposes
  nothing new, so there is no opt-in.
- **The run's month place.** `run_park_course_times` returns `month` and
  `month_rank` after its old columns, read from the monthly board the way
  `season_rank` is read from the yearly one. Owner-only, like the rest of it.
  Run detail shows both places on each course chip ("#2 in November, #9 in
  2026", the month name in the reader's language) and opens the course on
  the effort's month. The sticker prints the month place, plus the year place
  only when it is in the top 10 (`shareCoursePlaces`,
  `SHARE_COURSE_YEAR_PLACE_MAX`), and `pickShareCourse` picks the run's best
  month place, the year place breaking a tie, among the times that count on
  the boards (`counts_on_boards`); with nothing placed it takes the first
  counting time, and with none (every time `excluded` / `under_review` or off
  the boards) the run gets no course sticker (issue #1494). The issue's "2nd" ordinals were
  not taken: neither catalogue format has an ordinal selector, so the places
  read "#2" as the yearly chip always has.
- **The period control.** Both boards have **This month /
  This year / All time**; This month shows the park's current month with
  arrows to step back a month at a time (to January 2000, the boards' first
  season) and forward to the park's current month, never past it. On web the
  choice is a shallow navigation to `?period=YYYY-MM` or `?period=all`; the
  year, the default, keeps the URL bare. A `?period=` the page cannot use (a
  malformed value, a month after the park's current one) opens on the year.
  On mobile it is screen state, and `ParkCourseBoardScreen.initialPeriod` opens a
  month from a notice or a run's chip (the web links for both end in
  `#leaderboard`, which lands on the board on a phone, decisions § 3003). The parse, the parameter, the
  `p_season` / `p_month` pair and the step are pure helpers in the
  `park_courses` parity pair (`parseBoardPeriod`, `boardPeriodParam`,
  `boardPeriodArgs`, `stepBoardMonth`); each platform words the month
  itself.
- **Signed out on the phone.** `ParkCourseBoardScreen` shows the sign-in
  line and its Sign in button in the page itself
  (`SignInRequiredState(inline: true)`), at the height of their content and
  scrolling with the page. It used to sit in a fixed 220 dp box with a scroll
  view of its own, which at 320 dp cut Sign in off from 1.5x text up (the
  content measured 309 dp at 1.5x; WCAG 1.4.4). The worst-case test in
  `park_courses_screen_test.dart` holds it at 2x in every locale and at 1.5x.
  The segment page's leaderboard (`GlobalSegmentDetailScreen`) had the same
  box and is inline the same way, held by the worst-case test in
  `global_segments_screen_test.dart`.
- **Runners this month.** The park page shows, under each course, how many
  runners the reader can see with a time on it this month where the park is
  (`park_course_month_runners(p_park_id)`, one call per park page, migration
  `20271227011343`): run visibility, blocks both ways and an active segment,
  as the monthly completions board applies them. A course nobody ran shows no
  line; a failed read says so with Retry and the course list stands. Signed
  out, nothing is asked for.
- **Month-close notice.** `park_course_month_closed`, raised by the hourly
  `enqueue_park_course_month_notices()` (at :29) in the first three local days
  of the month where the park is, for the month that just closed: one notice
  per runner and course, with the course, the month (`notifications.park_course_month`,
  the local 1st) and the runner's best time (`park_course_time_s`), never a
  rank. The window lets a missed tick or an import on the 2nd still reach its
  runner, and stops a backlog: turning the job on mid-month sends nothing for
  an older month. `private.park_course_month_notices` claims each
  (course, month, runner) once, so a re-run or a cleared notice raises nothing
  more. An empty month raises nothing; `notify_park_course_month = 'off'`
  raises nothing, and the worker holds the same mute on email and push. It is
  bell-only by default (email and push only under `all`), and the email and
  push deep-link to `/parks/<region>/<park>/<course>?period=YYYY-MM#leaderboard`. The web
  bell and inbox and the phone inbox read "{course}: the {month} board has
  closed. Your best: {time}" (the plain "A month has closed on a park course
  you ran" when the course is hidden or a part is missing), open the course on
  that month, and never collapse two notices into one. The mute is the **Park
  course months** switch on Notifications, web and phone. **Off** until the
  `park_course_month_notices` flag is declared in
  `apps/backend/ops/prod_config.json`; every client now renders the kind, so
  that is the owner's sign-off step alone.
- **Monthly passport.** An ordinary official challenge,
  `scripts/official/catalogue/challenges/virginia-park-courses-a-month.json`
  (3 Virginia park courses a month), published a board per month by the
  official catalogue stage. Its window is the UTC month, as every challenge's
  is; each course's board runs on the park's local time.
- **`park_months` badge.** Distinct park-local months with a park course
  completion, 3 / 6 / 12 / 24 (bronze to platinum), completions never rank,
  so an award never moves (migration `20271227001343`). Each effort's month is
  read in its own park's timezone, private runs count, DNF runs do not, and
  the award names a count with no source, like the other park families. The
  ladder is a three-way rail with `badges.ts` and `badges.dart`
  (`check_shared_constants.mjs`).
- **No index.** EXPLAIN on 300,000 efforts (180,000 on one course over four
  years) read the course's efforts in 23 ms by the existing segment index; the
  monthly board took 0.41 s against 1.81 s for the yearly one, the difference
  being the per-effort visibility check on fewer rows, and the close job 0.41 s
  for 20 courses. A `(global_segment_id, started_at)` index would not change
  either, so none was added (decisions § 2511).
## Group runs on a course (issue #1627, decisions § 3023)

A group run can name the park course it is run on. Backend shipped
(migrations `20280223100000` .. `20280223100300`). On web the event editor
links a course (*The picker* below), the event page, the group run page and
the event cards show it with the course times, and the park page and the
course page list the upcoming runs (below); the phone reads the link on the
same surfaces and offers the course to a runner who is going (*Run this
course from the run* below).

- **Linked, not copied.** `events.park_course_id` holds the course's id
  (`on delete set null`). The event copies nothing: its `route_id` is left
  alone, so the course's closures, staging and permit notice are read from
  the course whenever the event is shown, and a redrawn line reaches every
  event that named it.
- **Only a live course can be chosen.** A trigger on `events` refuses
  (`23514` `event_park_course_not_live`) a course whose park is not active,
  whose catalogue segment is not active, or whose status is `closed`. A
  `seasonal` course can be chosen: it reopens, and a run can be planned for
  after it does. The check runs for every writer and only when the link is
  set or changed, so a course that closes or is staged afterwards keeps its
  events and their past times. What an event on a closed course shows is the
  page's job, from the course's own status.
- **Distance.** `event_distance_m(event)` is the event's own distance when
  one was given, else the course's length. It is derived at read and never
  written into `events.distance_m`. The web event page and group run page
  call it (`fetchEventCourseDistanceM`) for an event with no distance of its
  own and show the answer as "Course distance". The web event lists read the
  same length from the course embed they already fetch
  (`EVENT_PARK_COURSE_EMBED`), not one call per row. Mobile still reads
  `events.distance_m` only.
- **Course times from this run.** `event_course_times(event, occurrence)`
  lists, for each person going to that occurrence, their fastest counted
  time on the course that started between 30 minutes before the occurrence
  and 2 hours after it. The window is on the effort's start (leaving the
  start box), is named once in the database (`private.event_course_times_before`
  / `_after`) and is applied only there. It is narrower than the photo
  window (2 hours before to 24 hours after) on purpose: that one would count
  a solo lap later the same day.
- **Per occurrence.** Attendance is keyed by occurrence, so a weekly series
  never pools its weeks.
- **Who reads what.** The read runs as the caller. A reader who cannot read
  the attendee list reads no times; a time is listed only if the reader can
  see that run; only efforts the boards count are listed (`ok`, on foot,
  recorded), for the runner too; blocked pairs do not see each other. A
  signed-out visitor reads a public event's times on public runs, as they
  read its attendee list.
- **Times, not placings.** The read lists times from a run and writes
  nothing. Official placings stay with club races; race mode is unchanged.
- **The picker (web).** On a Group run or a Cycle the club event editor
  has an optional "Runs a park course" field (`EventParkCoursePicker.svelte`
  inside `EventEditor.svelte`; a Class or a Social has none, and switching to
  one drops the pick). The host types two or more letters and gets up to 20
  courses whose own name or whose park's name contains them, closed courses
  left out, a name that starts with the text first
  (`social/event_park_course_read.ts` reads, `social/event_park_course_picker.ts`
  ranks). A staged park's courses and a pulled segment's course are hidden by
  RLS and never offered. A picked course shows its name, park and length,
  the park-permit line every course page carries (`parks.groupPermitNotice`,
  the one string, not a second notice), and a hint that an empty Distance
  shows the course's length. Create and update write `events.park_course_id`
  and nothing else: no `route_id`, no `distance_m`. Remove course writes
  null. The trigger's refusal is shown beside the field in the host's
  language ("This course isn't open to runners right now…") rather than as a
  failed save. An event whose course has closed since still shows it, with
  "This course is closed right now. The event keeps the link, and no course
  times are set while it is closed."; saving without touching the link is
  not refused. Unit: `event_park_course_picker.test.ts`. Playwright:
  `tests-e2e/clubs/event-park-course-picker.spec.ts`. The posted group run
  form and the phone's two forms carry the same picker (*Posted group runs*
  and *On the phone's event screen* below).
  Copy for this list follows *Wording and safety* like every course surface.
- **On the web event (shipped).** `EventParkCourse.svelte`, on the club
  event page and the posted group run's page, says "Runs <course>" with a
  link to the course page, the park's name, the course's length when the
  event gives no distance, and "Course times from this run" for the
  occurrence on screen, each time linking to its run. When that read
  fails the block says so and offers Retry, which reads only the times
  again (the link, the length and the closure stay), as the phone block
  does; the note sits in a live region that is on the page before it has
  anything to say (decisions § 736, § 3639). Until the reader
  picks another occurrence that is the one that started in the last 24
  hours, else the next, else the last (`courseTimesOccurrence`), so a
  weekly run's times do not give way to next week's empty list the moment
  it starts. A `closed` course and
  a `seasonal` one each get a line on the event (the seasonal line carries
  the reopening day from `seasonReopensLabel`, the course page's own
  helper); the link stays. The club page's event rows and next-event card
  and the dashboard's upcoming-event card say "Runs <course>" as text,
  because the card is itself a link to the event. Every event read embeds
  the course (`EVENT_PARK_COURSE_EMBED` in `social/event_park_course.ts`),
  and an event whose course, segment or park the reader cannot see shows no
  course block.
- **On the phone's event screen (shipped, partial).** The club event screen
  reads the same embed (`eventParkCourseEmbed` in `event_park_course.dart`,
  a declared parity pair with the web module) and shows
  `EventParkCourseBlock`: "Runs <course>" with the park's name, opening the
  course screen by id, the course's length when the event gives no
  distance, and the closed or seasonal-closure line. The club screen's
  event rows and next-event card and the Run tab's upcoming-event card say
  "Runs <course>" as text (the upcoming card's read embeds the course in
  the RSVP join). The park and course screens list the next five group
  runs, then Show N more, on the phone too (`ParkCourseGroupRuns` over
  `SocialService.fetchCourseGroupRuns`, the same read and filters as web;
  the pure part is the `course_group_runs` parity pair). The event screen
  lists "Course times from this run" too (`SocialService.fetchEventCourseTimes`
  over `event_course_times`, names and photos through `fetchGroupProfiles`,
  a nameless runner as their `Runner #XXXX` handle, each row opening the
  run), for the occurrence `courseTimesPickedOccurrence` picks, as web
  does. Each row leads with the runner's avatar (`IdentityAvatar`, the
  widget the attendee rows use): the photo the profile read returned, else
  the initial, with no read added for it. A failed read of the times is the
  page's inline failure row (`AppErrorState.inline`, as the going check and
  the course list beside it) with Retry, which reads the times again; it is
  never drawn as the empty line, and it is announced to a screen reader (a
  live region on the message, web's `role="alert"`); the loading and empty
  lines are not. Web's failure line has no retry of its own.
  The club
  event form, creating and editing (an organiser's Edit event on the event
  screen, decisions § 3072), and the posted run form (posting and editing)
  carry the same picker (`EventParkCoursePicker` over
  `SocialService.searchParkCoursesForEvent`, the pure half the
  `event_park_course_picker` parity pair), with the permit line and the
  not-live refusal beside the field.
- **Run this course from the run (phone, shipped; decisions § 3136).** A
  runner who is going to the occurrence on screen gets **Run this course**
  inside `EventParkCourseBlock`, on the club event screen and on the posted
  group run's screen (`GroupRunScreen` now shows the same block: the course,
  its length, its closure and the course times for `courseTimesOccurrence`).
  The press reads the course by id (`loadEventParkCourseIntoRecorder` in
  `park_courses_screen.dart`, since the event's embed carries no route) and
  hands it to `loadParkCourseIntoRecorder`, the course page's own Run this
  course: the clipped line, the saved copy with no signal, the watch
  hand-off, the refusal mid-recording, and the Run tab with the course
  loaded and not started. This is what makes the run count as having chosen
  the course on the phone (*Choosing a course*, issue #1661): live timing
  adopts nothing on its own, and the server's group-run window only decides
  the board afterwards. The action is there only while the course is `open`:
  a `closed` or `seasonal` course shows its closure line and no button, and
  a course that closed after the event was read is caught at the press (the
  fresh row's status), which loads nothing and shows the closure line.
  *When it shows* is one rule on both screens (`eventCourseRunOffered` in
  `event_course_run_offer.dart`): the runner is going to an occurrence, from
  any time before its start until 2 hours after it, the end of the window
  the server gives a going runner's start
  (`private.event_course_times_after()`, applied by
  `private.run_chose_global_segment`; `eventCourseRunAfter` is the phone's
  copy and the two must stay in step). So a late arrival still gets the
  button, and a one-off that finished long ago does not, although its event
  read still carries the old "going" on its start as the fallback next
  occurrence. The event reads know the runner's answer for the next
  occurrence only, so for the one that has already started
  (`eventCourseStartedOccurrence`: a one-off, or this week's of a series)
  each screen makes one auxiliary read, `SocialService.fetchViewerGoingTo`,
  which also drops a called-off occurrence; it runs only while such an
  occurrence exists and a failure leaves the button off. The 30 minutes the
  server allows before the start is not the phone's lower bound: the course
  can be loaded the day before, and the server judges the run's own start.
  The button does not follow the club event screen's occurrence picker. Not
  going, or a next occurrence that is called off or whose cancellations
  could not be read (decisions § 3173), shows the block without the
  button; the "Runs <course>" row still opens the course page, whose own
  button is unchanged. Ignoring the action changes nothing. No new string:
  `parksRunThisCourse` and the existing closure and failure lines. The idle
  Run page offers it too (decisions § 3145): its course chip names the
  course and the group run, wherever the runner stands, from 2 hours before
  the start (`eventCourseRunIdleLead`; the event page's "any time before"
  is the runner's own act, the Run page's offer is unasked, so it waits
  until the next run started is plausibly this one) until the same 2 hours
  after. One read each time the page comes on screen
  (`SocialService.fetchGoingOccurrences`, the read `fetchNextRsvpedEvent`
  is now the first row of, then the course by id), never per fix, silent on
  failure; a course starting where the runner stands shares the chip's
  picker with it. Tests:
  `event_course_run_offer_test.dart` (the rule),
  `event_park_course_block_test.dart`, `event_detail_screen_test.dart`,
  `group_run_screens_test.dart`, `park_courses_screen_test.dart`.
- **In the discovery reads (shipped, web and phone).** `happening_near`
  (`details.park_course`), `public_events_in_bbox` and `search_public_events`
  (a `park_course` column) return the course in the embed's shape (migration
  `20280223100400`, decisions § 3053), so the Near you row, the Discover
  event search and the Explore Events card say "Runs <course>" through the
  same parser on each platform. A course whose park or segment is not
  active is left out and the event is still listed.
- **Posted group runs.** The host edits a posted run through its event row,
  and the host-club freeze does not cover this column, so a host sets it
  like any organiser. `post_group_run` takes the course as
  `p_park_course_id` (migration `20280223100500`, decisions § 3054) and the
  same trigger checks it; the form, posting and editing, carries the same
  picker on web and on the phone.

- **Upcoming group runs on the park and course pages** (web, decisions
  § 3028). The course page lists the upcoming runs that name the course
  ("Group runs on this course", in the side column before the notices); the
  park page lists the runs on any of its courses ("Group runs in this park",
  under the course cards), each row naming its course. A row is the run's
  title, its next occurrence on the event's own clock in the reader's
  locale, and "Hosted by <club>" or, for a posted run, "Posted by <host>"
  with the Unverified tag; the whole row is a link to the event's page
  (`/clubs/<slug>/events/<id>`, or `/events/<id>` for a posted run), so the
  rows add no buttons. Soonest first, five at first
  (`COURSE_GROUP_RUNS_SHOWN`); "Show N more" under the list reveals up to ten
  at a time in place (`COURSE_GROUP_RUNS_PAGE`) from the read already made,
  names the number it adds, and goes away with the last run, on web handing
  focus to the first run it revealed (decisions § 3352). A read that met the
  server's bound of 100 candidates or 100 courses ends the list with "There
  may be more group runs than this list can show." No runs, or a failed
  read, shows no section at all.
  - *The read* (`apps/web/src/lib/parks/course_group_runs.ts`, shown by
    `ParkCourseGroupRuns.svelte`; on the phone
    `SocialService.fetchCourseGroupRuns`) is the `park_course_group_runs`
    RPC (migration `20280614100000`, decisions § 3339, replacing the plain
    select of § 3028). It is SECURITY INVOKER, so which events a reader gets
    is still the `events` and `clubs` policies' answer: a signed-out reader
    gets public events of public clubs that are not hidden, a member also
    their club's members-only events. It returns, for up to 100 courses, the
    runs with an occurrence left that is not called off, soonest next
    occurrence first, at most 100, so a series that has ended takes no place
    and a new one-off is not behind old series (migration `20280616100000`,
    decisions § 3365). A series with no timezone is placed by its UTC
    expansion, and comes last if that has ended. A series is one row at its
    next occurrence not called off (`nextLiveInstance` over
    `event_exceptions`, read by the client), as the club Events tab picks
    it. A one-off that has started is dropped.
  - *Posted runs* follow the discovery rules on the server, in the
    predicates `happening_near` and the other discovery reads use: a posted
    run is left out while `private.clubless_group_runs_enabled()` is false,
    and when the reader and its host are blocked either way
    (`private.viewer_blocks`, so a host who blocked the reader hides the run
    as well as the other way round; the reader could never read that row,
    which is why the client's own filter was dropped rather than extended).
    A club event is the club's listing and is not filtered by its author's
    blocks. A signed-out reader holds no blocks and sees every posted run
    while the flag is on. The run's own page follows the same rule, in the
    `events` policy, except for a runner with an RSVP still ahead (decisions
    § 3367, [clubless_group_runs.md](clubless_group_runs.md)).
  - The course's own status is not checked here: a course that closed after
    a run named it still lists the run, under the page's own closed notice.
  - Tests: `course_group_runs.test.ts`;
    `apps/backend/supabase/tests/park_course_group_runs_test.sql`; on the
    phone `course_group_runs_test.dart` and
    `social_service_course_group_runs_test.dart`;
    `tests-e2e/parks/park-course-group-runs.spec.ts`.

## Where courses are surfaced

Owner decision on #1352 (decisions § 2436): park courses live with races,
because a course is something you go and do, not a stretch you happen to run.

- **Races & courses** (`/races`, the run-surface tab): two sections. *Upcoming
  races* is the race calendar, unchanged. *Run any time* lists parks, not
  their courses (owner decision, decisions § 2550, superseding the flat
  course list of § 2436): each park card shows its course lines, agency,
  course count and distance range and opens the park page, which lists the
  courses with their maps, climb, difficulty and this season's records.
  Parks are ordered nearest first once the runner sets a place or uses their
  location (under Filters in All, or from the search's place rows and Use my
  location in Courses; the same point the race search uses), measured to
  the park's nearest course start (its centroid when no course has one),
  otherwise by region then name; a park whose courses are all closed comes
  last. On mobile the location is the quiet browse fix, read when the
  section is built and again each time the app comes back to the
  foreground, so turning location on after opening the tab reorders the
  list without a restart. Whenever any park is listed, the section heading carries **Map** to
  `/parks` (mobile: Explore on its Park courses and Races layers, decisions
  § 2965), every park as a pin with its own list,
  with the search carried over (`/parks?q=`; mobile `ExploreScreen.initialQuery`), in the All view (which lists
  eight) and the Courses view (which pages every park by 20) alike. It replaced a
  "See all N courses" link shown only when All cut the list short, which
  left the parks map unreachable from the Courses view and from any list of
  eight or fewer parks (decisions § 2613). The All view's heading also
  carries **See all**, before Map, which opens the Courses view: there the
  list shows its first 20 parks and a **Load {n} more** footer adds 20 at a
  time (`anyTimeWindow` in the `any_time_courses` pair; parks first, then
  the courses a search finds by name). The search and the course filters
  run over every park before the window, so a match past the first page
  shows, and a new search or filter starts again at the first page. The
  count and the scroll survive a park page and back: web through the
  page's `snapshot`, mobile because the section's state lives in the
  kept-alive tab (issue #1628, decisions § 2985).
  Every `park_courses` row has a park (`park_id not null`), so no course is
  ever left without one to list it under. A distance away
  reads through the compact formatter (`fmtCompactDistance` /
  `compactDistanceForPref`: one decimal under 10, whole and grouped from 10,
  in the runner's unit, so "3,901 km away", never "3901.14 km"); the race
  cards and the web event and nearby-runner labels use it too. Each section
  loads and fails on its own. On mobile the section also remembers the last
  browse fix the phone read (`last_browse_fix`, written by the browse locate
  helper for every fix it hands out; [settings.md](../backend/settings.md))
  and orders by it from the moment it opens, until a fresh fix lands and
  replaces it, so a fix that is slow or never comes still gives a
  nearest-first list; with nothing remembered the order is region then name
  (issue #1601, decisions § 2914).
- **Search** (issue #1374): one field on the tab's FilterBar, in every view,
  with the help and overflow actions on its row (mobile). It finds races by
  name (the `search_race_listings` RPC, as before), parks by name and place
  (the region's name or code), and courses by their own name, every word
  of the query starting a word of the name or place ("belle" finds Belle
  Isle State Park, "swift cr" Swift Creek; "ark" does not find every park),
  case and accents ignored, the cases shared by both sides in
  `fixtures/park_search_cases.json`
  (`parkSearchTerms` / `parkSearchMatches` / `anyTimeSearchHits` in the
  `any_time_courses` parity pair, on the catalogue's `fold`). A park whose
  name or place matches is listed as its park card; a course that matches
  only with its own name is listed on its own, under a Courses sub-heading,
  with its park, distance and this season's record, so "pocahontas" finds the
  park and "beaver" finds Beaver Lake Trail. Courses are matched on the client: the
  section already holds every course (`fetchAllParkCourses`), so a server
  query per keystroke would buy nothing at thousands of courses. That read
  is a keyset walk (`walkKeyset`, by `id`), not one select: PostgREST stops
  a select at `db.max-rows` (1000) with a 200 and no flag, which past that
  many courses silently cut the list, its "See all N courses" count,
  nearest first and the search to part of the catalogue (issue #1374). The
  other catalogue lists are walked the same way, on web and in
  `api_client`: the parks (`fetchParks`, region, name, id), a park's own
  courses (`fetchParkCourses`, slug, id), this season's records
  (`park_course_records`) and a park's month runner counts
  (`park_course_month_runners`), both RPCs by `course_id`, the recap's
  effort read (`fetchRecapParkCourses`, by effort id) and the sitemap's
  course list (which, like every sitemap list, logs a short walk and keeps
  the rows it read rather than failing the build). A walk that ends short
  fails the read, so a page error shows
  the section's error and Retry rather than a shorter list. The walk holds
  the whole catalogue in the client, which is the point: the count, the
  park cards and nearest first all need every course. If the catalogue
  reaches the tens of thousands, the payload (every segment's waypoints)
  is the cost to move server-side first, with an ordered, searched,
  keyset-paged RPC; until then one walk is a handful of requests. A list
  shorter than `db.max-rows` is one request: the walk takes a page short of
  both the ask and the declared cap (`POSTGREST_MAX_ROWS` /
  `kPostgrestMaxRows`, pinned to `config.toml` and checked against
  production by the backend release) as the end, so a park's courses or a
  month's runner counts no longer pay a second, empty read. Typing
  settles for 250 ms before either list changes; the race search is not run
  while Courses hides the races, and runs when they show again. The hint
  names what the view finds ("Search races, parks and courses…" in All,
  "Search parks, courses or places…" in Courses, "Search races by name…" in
  Races). No match says "No courses match “…”" with Clear search. The Courses
  view's park row follows the search.
- **Places in the Courses search** (web, decisions § 2591): Courses has one
  search box, never a second place field beside it. Names match first, from
  the list already loaded, with no geocoder round trip. From three
  characters the same words are also looked up as a place
  (`searchPlaces` with a `PlaceBias`: held to the countries the catalogue
  has parks in plus the reader's locale region, ranked near the catalogue's
  centre), and any place with a course within 1,000 km is offered below the
  matches as a "Courses near …" row (`course_place_search.ts`). A place is
  never applied by typing: tapping its row clears the search, sets the
  "Near …" chip (focus moves to it; removing it undoes it) and orders the
  parks from it. With no name match the view says "No parks or courses are
  called “…”" above the place rows, or "No parks, courses or places called
  “…”" when there are none; a failed lookup says so and leaves the name
  matches standing. A hidden status line announces the counts. Use my
  location sits beside the chip. The race Filters sheet (All and Races)
  keeps its own labelled "Near a place…" field for the race calendar,
  ranked near the courses but not held to their countries. Mobile has never
  had a place field on this tab (it orders by the phone's fix), so it shares
  only the matching rule.
- **Course filters** (issue #1556, decisions § 2873, both platforms): the tab's Filters sheet
  opens in every view. While Run any time shows (All, Courses) it holds four
  course facets, each one choice with an "Any" chip that turns it off:
  **Course length** (up to 5K, 5K to 10K, 10K to half, longer than a half:
  contiguous bands cut at 5.5, 11 and 22 km, the race bands' upper
  tolerances, so a 7 km course is in a band where the race calendar's 5K and
  10K bands would miss it), **Course surface** (road, trail, mixed, from the
  segment's `surface`, which `fetchAllParkCourses` / `ParkCourseSummary` now
  read), **Course shape** (loop, out and back, point to point) and **Hide
  closed courses** (`status = 'closed'`; seasonal courses stay). While the
  races show (All, Races) it holds the race filters too; each section's
  filters show as removable chips and count on the badge only while that
  section is showing. The facets narrow the loaded courses before the search
  and the order, so a park is listed when any of its courses passes, and its
  card counts only those. A course with no surface, or a distance that cannot
  be read, fails that facet. Filters that leave nothing say "No park courses
  match these filters." with Clear course filters. The rule is
  `courseDistanceBand` / `courseMatchesFilters` / `courseFilterCount` in the
  `any_time_courses` pair, the cases shared in
  `fixtures/course_filter_cases.json`. Near a place stays where it was: the
  Courses search's place rows and Use my location on web, the phone's fix on
  mobile.
- **Show switch.** A switch under the intro, **All · Races · Courses**, shows both or
  either alone (decisions § 2480). Courses hides the race calendar and its
  filters (its Filters sheet holds the course filters instead, issue #1556)
  and lists every course rather than eight. On web
  the choice is `?show=races|courses` (none, or an unknown value, is All),
  written by a shallow navigation, so a link, a refresh and back from a course
  page reopen it; on mobile it is the tab's own state and the courses are
  ordered by the phone's fix, as before.
- **`/parks`** stays the full index and the deep-link target for share pages
  and posts, with a back-link to Races & courses and no strip. Since
  decisions § 2612 it is a map of parks with the list one tap away (see
  [The pages](#the-pages-web-issue-1352)). It has a search of its own (web
  `?q=` opens it filled; mobile `ExploreScreen.initialQuery`, which
  `ParksListScreen` opens on and writes back): a park shows when
  its name or place matches, or any of its courses' names does, and no match
  says "No parks or courses match “…”" with Clear search.
- **Segments**' Park courses action (web header link and empty state, mobile
  control-row action and empty state; the catalogue is Routes → Explore →
  Segments since issue #1374) opens Races & courses on its Courses view:
  `/races?show=courses` on web, and on mobile the Races & courses tab with
  Courses selected, through `openFitnessSurface(..., racesShow:)` rather than
  a pushed copy of the park index (decisions § 2437, § 2480).
- **Courses view** leads with a scrolling row of park cards (the `/parks`
  card, `ParkCard` on both platforms: a static picture of the course lines
  with no tiles, and the whole card one tap target read as one label,
  decisions § 2696), in the order of each park's first
  course, so a set place or fix brings the nearest park first. Each course
  card's park name is a link of its own to the park. All keeps the short list
  with no park row.
- **Segment page**: a catalogue segment a park course is built on links to
  that course (`fetchParkCourseForSegment` on both platforms, one read that
  also carries the course credit; no migration).
- **The idle Run page's course row** (mobile, issues #1661 and #1662,
  decisions § 3131, above the map since § 3668): with nothing chosen and a current fix in a course's
  start box or within 100 m of its start line, the map preview draws that
  course's start box and a row above the map offers it by its short name,
  how far its start is and **Run it**; two or
  more read "2 courses" and open a picker (name, distance, laps, how far),
  and every offered course's start box is on the map (#1661 § 1, decisions
  § 3145). A finish box standing apart from its start is drawn only for the
  course the runner picks.
  A tap follows the course's route as Run this course does (the row shows
  it loading; a run started meanwhile follows it when it lands), so the run
  has chosen the course and is timed,
  guided and boarded as one that did; ignoring the row leaves a plain run,
  which is followed in silence as before. The read is `readNearbyCourses`
  in `lib/nearby_courses.dart`, shared with the Look around map below and
  with the recording's silent lookup (`_lookForNearbyCourse`). The
  same row offers the course of a group run the runner is going to, named
  with the run's title in place of the distance, from 2 hours before its
  start until 2 hours after and wherever they stand (issue #1627, decisions
  § 3145; `eventCourseOfferedOnIdleRun`, `preRunCourseOffers`); with a
  course starting here as well the row reads "2 courses" and the picker's
  title becomes "Choose a course". See
  [run_recording.md § Before the run](run_recording.md#before-the-run-the-idle-pages-gps-status).
- **The Run page's Look around map** (mobile, issue #1630, decisions
  § 2988): the full-screen map the idle Run page's glance opens
  (`run_glance_map_screen.dart`) shows the courses whose start lies within
  3 km of the runner (`kGlanceCourseRadiusM`, `glanceCoursesNear` in
  `lib/glance_courses.dart`). The read is the one live timing makes,
  `fetchParkCoursesStartingIn`, over a wider box (`readNearbyCourses` in
  `lib/nearby_courses.dart` with `courseSearchBox`'s `radiusM`); closed
  courses are left out. The starts are Explore's Park
  courses pins (`MapPinDot` in the layer's colour, grouped as Explore groups
  them, a done tick where the runner has a time) and the map frames the
  nearest one, or the picked one, with the runner. A sheet on
  `MapFirstPage` peeks "N courses near you" and opens to the list, nearest
  first, each row with how far away its start is, its distance, climb and
  surface, and the runner's best counted time where they have one
  (`fetchMyCourseBests`, RPC `my_course_bests`: an effort
  `private.park_efforts_for` returns, the rule the boards and the done tick
  read, so a ride, a DNF or an imported run is never a best; decisions
  § 2992). A
  row or a pin opens the course's card (Explore's `ExploreSelectedCard`)
  with **Run this course**, the course page's own path
  (`loadParkCourseIntoRecorder`: the course's route becomes the planned
  route and the shell returns to the Run page, not started), and **Course
  details**; back closes the card before the map. The ⋮ menu holds **Show
  course markers** (a device-local preference, `glance_course_markers`,
  default on; [settings.md](../backend/settings.md)) and **Open in
  Explore**. Courses only: clubs, routes and events stay in Explore. Every
  read is L4: a failed course read leaves the map with no
  pins and the sheet offering Retry, and a failed best-time read leaves the
  rows without times. The sheet is there from the first frame, so the
  courses landing move nothing (decisions § 2998).
- The run-surface strip has no Parks tab, and since issue #1374 no Segments
  tab either (four tabs: Runs · Plans · Races & courses · Routes, in the
  mobile order; the catalogue is Routes → Explore → Segments).

## The pages (web, issue #1352)

The owner's 2026-11-10 review found the pages primitive; this is what each
one does now. Mobile matches it (Explore's Park courses layer for the map,
`parks_screen.dart` for the list, `park_courses_screen.dart` for a park and a
course; the phone's own parks map, `ParksScreen` and its `ParksMap`, was
retired for Explore in decisions § 2965, and what this document says of the
phone's parks map, its chips, sheet and framing, describes that retired
screen). The OS and
app-bar back pop the Navigator stack, so they already return to the screen
the runner came from.

### On Explore (decisions § 2876, issue #1558)

Park courses are also a layer of the Explore map (`/explore`,
[explore_map.md](explore_map.md)), drawn by the same `ParksMap` with the same
grouping and count bubbles. There a park marker opens the park's card first
(back closes it) and the card opens the park page. A park-course route is
never shown as an anonymous route on Explore's Routes layer, nor a
park-course segment on its Segments layer. Races & courses' **Map** opens
Explore with Park courses and Races on. The parks map itself is Explore now:
`/parks` redirects to `/explore?show=parks` (keeping `q`), while the list
(`/parks?view=list`), the region and park pages stay (decisions § 2881).
On mobile the same holds since decisions § 2965: Races & courses' **Map**
pushes `ExploreScreen` with Park courses and Races on and the course search as
its kept query, and `ParksListScreen` stays behind Explore's Show all parks.

### Map first (decisions § 2612)

The owner reads at a large OS text size and found the list and the park page
too compact; from clickable previews they picked map-first pages. Both
platforms:

- **Parks index = a map of parks.** One marker per park, a link (web `<a>`)
  or button (mobile) to the park, named "{park}, {n} courses". Markers are
  one chip family (design B, decisions § 2663, issue #1508): a 48 px chip
  over a stem and a dot on the exact point; a park's chip holds its name on
  one line, cut with an ellipsis within 168 px, and a "{n} courses" tag on
  the success tint; a chip near the map's side edge slides in to stay whole
  while its dot stays on the point (`chipEdgeShift`), never further than
  half the chip less a third of its height, so the stem meets the chip
  near flat at any text size. The pin sits on the park's stored
  centroid, else the middle of the box round its course lines (most
  catalogue parks carry no centroid; the `park_map` parity pair,
  `parkMarkerPoint`, `fixtures/park_map_cases.json`), and a park with
  neither has no pin but stays in the list. Where pins would overlap at the
  current zoom (a box the chip's size at the reader's text size, 176 x 68 px at the default, read where each chip sits once slid in from the edges, § 2663), the parks
  **group by place, not by pixels** (`groupByPlace`, same pair; issue #1548,
  decisions § 2806): country (the part of `region_code` before its dash),
  then, for the US only, the four US Census Bureau regions (Northeast,
  Midwest, South with DC, West with Alaska and Hawaii), then the state, then
  inside one state the parks whose chips overlap (`groupOverlapping`, most
  courses first). From the countries down, a marker splits into its
  children only when their markers overlap neither one another nor any
  other marker; children that overlap only some siblings merge, and the
  merged marker is **named by the one place all its parks share** (a census
  region, a country), never by one of the merged places, and a state whose
  parks all overlap stays the state. A group is a **count bubble** (the
  count in a primary disc on a 48 px chip, its place in its accessible name
  and tooltip), not a named pill, so its overlap box is the bubble's width
  and a park's is its chip's: with every marker as wide as a park's name
  only two fit across a phone, so neighbouring states merged and a West
  Coast view showed California's twelve parks with no marker (issue #1556,
  decisions § 2875). Each group sits on its **anchor**, the member nearest
  the middle of its members on screen, never on an average of them (the
  first cut placed each crowd at its mean point and, zoomed out at large
  text, put "84 parks" in southern Illinois, where there are none) and no
  longer on its lead park, which pinned a whole West group on a Colorado
  park and the United States on Virginia. A tap on a
  group **fits exactly its parks** (`fitView`: their box inside the map,
  padded so the chips clear the edges, the search and the sheet), always at
  least one zoom step closer and at most zoom 14, from which every park
  gets its own pin, so the group always splits; parks on one spot, which no
  zoom parts, list in the sheet instead (their chip shows a list glyph).
  The first cut of all drew every pill at every zoom, and a regional view
  of Virginia stacked them into an unreadable pile. Every chip is filled
  opaque with the surface colour, so the map's labels never read through it
  (issue #1485). The search filters the pins, the sheet and the list
  together (same `parkSearchMatches` rule; on mobile it sits on the map's
  top edge in the solid header, because a floating field covered Near me
  at 2x text on a 320 dp phone). **Near me** centres the map on a browse
  fix (web `navigator.geolocation`, mobile `locateForBrowse`; no new
  permission flow). On mobile it is the round Where I am on the control
  stack, over the zoom pair: it marks the place with the reader's dot and
  accuracy ring, comes in to zoom 12 and never zooms out, and Show all
  parks at the map's foot frames every park again (decisions § 2962). A half-open **list sheet** over the map's foot
  (issue #1548) replaces the old List · N parks pill: "N parks in view"
  (ICU plural, "No parks in view" at none) and the place they all share
  (`summarisePlaces`: a state, else a census region, else a country); with
  parks in several states a row per state with its count, most first, whose
  tap lists that state's parks ("12 parks in California") and fits the map
  to them, the list staying until the reader moves the map or taps All
  parks in view (issue #1556: the row only fitted the map, whose view still
  held other states, so the sheet went on counting states and the tap read
  as nothing); inside one state the parks themselves (name and course
  count), each opening its page; it follows the map view, and a one-spot
  tap lists that spot's parks the same way. The cards list opens from **Full list** (web:
  the sheet's button, or a drag up on its grip, `/parks?view=list`, so the
  browser's back returns to the map, and its own Map button; from 64rem the
  sheet heads the list beside the map; mobile: the sheet is a draggable
  `MapFirstSheet` whose drag up shows every row, and Full list sits in the
  top bar, reachable at any text size, pushing `ParksListScreen`, which
  shares the map's search). The basemap credit MapTiler and OpenStreetMap
  require stays clear of the sheet: on web, below 64rem, MapLibre's bottom
  control corners sit above the sheet by its measured height; on mobile the
  credit rides the sheet's top edge in `MapFirstPage` (issue #1484). The intro is
  behind **How park courses work** (web `InfoTip` beside the title, mobile
  `InfoTipButton` in the top bar, both linking the help guide). From 64rem
  the web list sits beside the map and both show. The map waits for cookie
  consent (web) like every MapTiler map; the list is always reachable.
- **At catalogue scale** (decisions § 2699): each park's pin point is worked
  out once per read of the parks or the courses, never per build (web: a
  `$derived` on the data; mobile, until § 2965 retired its parks map: `parkPinPoints`), because placing a park
  with no centroid reads its courses' previews; the mobile pins layer groups
  only the parks within one map of the view (`parkPinNearView`), since it
  regroups on every camera frame (web regroups on `zoomend`); and the mobile
  `ParksListScreen` builds its cards as they near the screen, each card
  carrying a live tile map. The list read carries no course line
  (decisions § 2706): `fetchAllParkCourses` selects the course facts a row
  and a card show and each segment's stored `global_segments.preview`
  (`{line, box}`, at most 60 points, both ends kept, derived from `waypoints`
  by a trigger, so the catalogue load moves it with the line), read through
  `parseCoursePreview` / `coursePreviewExtent` in the `park_map` pair. Its
  first point is the near-me start, its box places a park with no centroid,
  and its line is the card thumbnail. A course screen never takes a list row:
  web's course page reads its park's courses itself, and mobile Races &
  courses opens `ParkCourseScreen.byId`, which reads the course whole
  (`fetchParkCourseById`) before it draws the map, gates or live timing.
  Segments explore, which lists every catalogue segment and so every park
  course, reads the same preview through `fetchGlobalSegmentSummaries`, walked
  by keyset with no row cap, and fetches a full line only for the segment
  opened (decisions § 2728). On web the read names each course's park by
  `park_id` only and never embeds the park row: `/parks` lists the parks
  from its own `fetchParks`, and Races & courses reads `fetchParks` beside
  the courses and joins them with `joinCourseParks`
  (`lib/parks/course_parks.ts`), which drops a course whose park RLS hides.
  Both web lists put every park card's link, name and facts in the page at
  once, but a card draws its course-lines thumbnail only as it nears the
  viewport (`nearViewport` in `lib/util/near_viewport.ts`, 600 px ahead,
  drawn once), so a list of several hundred parks draws a screenful of lines
  rather than all of them (decisions § 2733). Segments explore follows the
  same two rules (decisions § 2756): the mobile explore pins layer clusters
  only the segments within one map of the view (`segmentPinNearView`), and
  the web explore list card (`ExploreListCard`, shared with the routes
  explorer) draws its thumbnail only near the viewport.
- **A park = map first.** The park's name once (the bar repeats it only after
  the heading scrolls away), region and agency, then a map with every course
  in its own colour (the categorical `--kind-*` / `ChartPalette.kinds` marks
  keyed on the basemap, `parkCourseLineColour` on both platforms; all six
  clear 3:1 on land, water and the no-key ground of their basemap, pinned in
  `basemap_contrast.test.ts` and `live_run_map_tile_url_test.dart`,
  decisions § 3343) and each distinct start marked. On web the map is about two fifths of the screen and
  the rest follows under it: "N courses", the hint, and roomy cards: a strip
  in the course's line colour with a 2 px edge in the map's ground colour
  (`courseSwatchEdge` on both platforms, also under each mark in the map key,
  so both read when the theme and the map style disagree; decisions § 3418),
  the **whole** name (wraps, never clamped),
  distance · climb · surface (unit-aware), laps / shape / difficulty / status
  chips, this season's fastest time and this month's runners (with their
  failure lines and the park's one "No times here yet this season" line as
  before), then About this park. On the phone the map is the page
  (`MapFirstPage`, decisions § 2919, issue #1601): it pans, pinches and
  flings (north-up), with zoom in and out, **Where I am** and **Whole
  course** over it, and the same cards in the sheet over its foot, which
  peeks "N courses" and the hint and opens to every card and About this park.
  Where I am marks the reader's place with the blue dot and its accuracy ring
  and never zooms out; a refused location is a note at the top of the sheet,
  never a toast. Whole course frames the picked course, or every course with
  none picked, above the sheet. Opening frames every course above the sheet;
  once the reader has moved the map (a drag, a pinch, a fling, the zoom
  buttons, Where I am), a line arriving late never moves it: only a pick, its
  close or Whole course does (the `_readerMoved` latch the parks map has).
- **Picking a course** (a card, or a tap on its line, or on its start
  marker): the line is drawn over the others faded (web: wide over a white
  casing; phone: the shared course line, a 3.5 dp line over a 6 dp dark
  casing with its chevrons and distance marks, the others narrower,
  decisions § 2919, § 2920), the map frames it alone (eased, or at once with less
  motion asked for; above the sheet on the phone), its start says **Start
  here**, and a card (web: floating, fixed to the bottom below 64rem, under
  the sticky map from 64rem; phone: the sheet, which goes to half the map
  and no higher while a course is picked, a longer card scrolling inside it,
  and holds the card alone, its buttons before the facts above 1.3x text;
  on a phone on its side, web and phone, the start half of the screen beside
  the map, decisions § 3666) gives the full name, distance, climb, laps,
  shape, this season's fastest time, the start sentence on web, and its actions
  (decisions § 2889): **Run this course** on mobile (the course page's
  loader, `loadParkCourseIntoRecorder`, decisions § 2604; only where the
  course has an official route and is not closed), **Directions to the
  start** (labelled Directions on the phone's card, named in full for a
  screen reader; the maps app at the course's start, `courseEnds`; not for a
  closed course; for a course with a stored walk, "Get directions to the car
  park" or "Get directions to the trail", ending there, see *The walk to the
  start*) and **Course details**, which opens the course page. A second tap
  on the picked card (web) or a tap on the phone's picked card opens it too.
  On Android the system back closes the
  card before it leaves the park; iOS keeps its edge swipe, which leaves the
  park (a route that blocks its pop loses the swipe there). Close returns to
  every course, framed again above the sheet where the pick left it. A pick
  moves a screen reader's focus to the picked card's heading and Close returns
  it to the course card picked from, on web and on the phone (WCAG 2.4.3); the
  phone sends `FocusSemanticEvent` after the frame, to the heading from a card
  or a line on the map, and back to the card. The list builds its cards as
  they near the screen and comes back at its top, so on a long park list the
  page first steps the list down until that card exists and brings it into
  view, then sends the event (`park_courses_screen_test.dart`). The web choice stays in
  `?course=` as before. On web the park map's credit sits top-left (zoom
  buttons top-right), because below 64rem the floating card used to cover the
  map's lower part and took MapLibre's default bottom-right credit with it
  (issue #1484, before § 2934 kept the card off the map); on the phone the credit rides the sheet's top edge as
  `MapFirstPage` places it. Both park maps are in the every-map inventory in [explore_map.md § The "Every map" baseline](explore_map.md): the phone's park page meets it (decisions § 2919); the course page's movable preview is the `course_preview` work of issue #1601.
- **About this park** folds the description, the Website link and both
  notices (not affiliated, group permit) into one row at the end of the park
  page (web `<details>`, mobile `ExpansionTile`). The notices are still on
  every park page, one tap away.

- **Distances** read through the `park_course_distance` parity pair
  (`lib/parks/park_course_distance.ts` ↔ `park_course_distance.dart`): whole
  when the one-decimal value lands on a whole number, else one decimal, never
  two (`5 km`, `21.1 km`, `3.1 mi`). A park's range reads `5–50 km`.
- **Order:** a park's courses sort closed last, then shortest first, then
  name (`sortParkCourses`), never alphabetically.
- **Shape and laps:** "Loop" is never shown, since nearly every course is one;
  out-and-back and point-to-point are. A course with `laps` over 1 carries an
  "N laps" chip (`courseLapsChip`).
- **`/parks` list:** a responsive card grid by region. Each card has a static SVG
  of the park's course lines (no tile request; mobile paints the same
  projection with `ParkCourseLinesThumb`, decisions § 2696; both draw each
  line through `previewPaths`, at most 60 points, § 2698 and § 2709), the agency, and the course
  count with the distance range. The course read is auxiliary: when it fails
  the parks still list, and parks without a centroid lose their pins.
- **Park page:** region and agency as separate items; the website ("Website",
  not "Park website", since a trail is no park) in About this park; a
  course list beside a map of every course line (`ParkCoursesMap`) with each
  distinct start area marked. Side by side from 64rem; map first on a phone.
  The map waits for cookie consent like every MapLibre map, and it frames the
  lines again whenever its box changes size until the reader drags or zooms
  it, so a fit taken against a box still settling (the consent swap, the
  sticky column, a phone's toolbar) never strands the park in a corner of a
  zoomed-out map. A point at exactly 0, 0 (a null coordinate) is left out of
  the frame (`boundsOf`).
  - **Cards** are `ListCard` buttons, each as tall as its content: the
    course's colour strip, the whole name, distance · climb · surface, the
    laps / shape / difficulty / status chips, this season's record and
    holder when there is one, and this month's runners. The card itself
    previews the course; Course details in the preview, or a second click on
    the picked card, opens it (§ 2612 replaced the card's Open link and route
    thumbnail; § 2889 named the button). From 64rem the courses column
    and the map start on one line. A course with no time says nothing; when
    no course in the park has one, one line under the list says so.
  - **Names** (`courseDisplayNames`, one rule for the whole list): the park's
    own name is dropped from the front ("Virginia Capital Trail, Four Mile
    Creek, …" reads "Four Mile Creek, …"). Then, if the distance (", 10 km",
    ", marathon distance", with a trailing shape) and the laps can go from
    every name without two reading the same, they go from every name; else
    only the laps go, if that keeps them apart; else the names stay as
    stored. Never a mix, so the list never trims one card's ", 50 km" and
    keeps another's ", marathon distance". Pocahontas drops only its laps;
    the Capital Trail's short names (#1435) stay whole.
  - **Preview** (decisions § 2588, reshaped by § 2612): a line above the list
    says "Pick a course to see where it goes and where to start." Tapping a
    card or a line selects its course without leaving the page (tapping it
    again keeps it; Close or Escape clear it): the map frames it, draws it
    wider in its own colour on a halo over the others faded, hides the other
    start areas, labels its start **Start here** and pins its finish (red)
    when it finishes elsewhere (`courseEnds`). The key shows only under a
    drawn map, and names the start marks only (the cards' strips name the
    colours). A panel gives the name, a status pill and the closure note for
    a course that is not open, distance, elevation gain, laps as "2 × 5 km",
    shape, difficulty, this season's fastest time, one sentence of where to
    start (the route guide's own getting-there note, else its first line,
    `startSentence`; not for a closed course), **Directions to the start**
    (to the car park or the trail, and labelled so, when the course stores a
    walk; decisions § 2937) and **Course details** (decisions § 2889; See the route is on the course
    page). From 64rem
    the panel sits under the sticky map; narrower, it floats over the bottom
    of the screen beside the nav rail (decisions § 3673), the list staying where it was, and the page keeps its
    height clear at the end. The floating panel never covers the map it
    describes (decisions § 2934): the drawn map is two fifths of the screen
    with a floor of 224 px, in px because a map does not grow with the
    reader's text size, the panel is at most the screen less the map; past
    that its words scroll and its Directions button stays under them
    (decisions § 3666). A phone on its side (at least 480 px wide, at most
    448 px tall) gives the panel the start half of what the nav rail leaves (`--main-offset`
    is what the rail takes) and the page the other half, so neither the map
    nor the rail's links are under it. Turning the phone with a course picked
    brings the map back into view; a plain resize does not. A picked course, from a card, from a
    line on the map or from a `?course=` link, scrolls the map into the
    space above the panel whenever any of it is outside that space
    (`revealMap`). The consent notice in the map's place is text and grows
    with it. `park-preview-small-phone.spec.ts` holds this at 320 × 568 and
    360 × 640, at 100% to 200% text, and measures the panel, the map and every
    button of its stack there, at 390 × 844 and at 568 × 320, 640 × 360, 667 × 375 and
    844 × 390. Focus moves to the panel's heading and back to the card
    when it closes; the card's button carries `aria-pressed`. While the panel
    floats, the document's `scroll-padding-bottom` is the panel's measured
    height (`--park-preview-space` on the root, read by a rule that applies
    only below 64rem), so a card that takes keyboard focus scrolls clear of
    the panel instead of resting under it (WCAG 2.4.11); the same spec holds
    that. On a touch
    screen the map takes two fingers to move (MapLibre's cooperative
    gestures, its hint in the reader's language), so a thumb scrolling the
    page never pans the park. The choice is `?course=<slug>`, written
    shallow: opening a preview from none pushes one history entry, so the
    browser's or the phone's back closes it, and picking another course
    replaces it. Back from the course page, a reload and a shared link
    reopen it, and a slug the park does not have is ignored. No turnaround
    mark yet for an out-and-back: no park course is one today.
  - **Back** (decisions § 2588): the link returns to the page the reader came
    from in the app and names it: "Races & courses" (with its `?show=` kept,
    even when the Show switch wrote it shallow), "All park courses" for the
    parks index, else "Back". With no in-app history (a shared link, a fresh
    tab) it goes to `/races?show=courses`, "Races & courses", the place the
    sidebar names, rather than the `/parks` index. The target is saved in the
    history entry, so coming back down from a course page or reloading keeps
    it. It is a real `<a href>`, and pops history when the target is the
    entry behind it (stepping over an opened preview's entry, `stacked`, and over
    any same-page hash entry such as the skip link's), so
    that page comes back with its scroll and filters.
- **Course page:** the back link is its park, named for the park; it pops
  history when the reader came from that park (the preview they left comes
  back), and otherwise links to the park with the course previewed
  (`?course=<slug>`).
- **Course page:** the map marks the checkpoints (`CP 1`, `CP 2`, …) and
  carries a key (`ParkMapLegend`). Two checkpoints so close that their
  markers would cover each other at the whole-course zoom share one marker
  carrying both numbers (`CP 1, 2`): closer than 5 % of the line's
  bounding-box diagonal, at least 25 m (`checkpointMarks` in the
  `park_courses` pair). On an out-and-back the last checkpoint is the turn
  and is drawn as a "Turn around" tag with a U-turn instead of a number,
  named in the key as a point the run must pass (decisions § 2582). At the
  fitted whole-course zoom the map stays quiet: the km or mile badges are one
  pass over the ground only (one lap of a lapped course, the way out of an
  out-and-back; `computeDistanceMarkers`' `lapM` in the `distance_markers`
  pair), every badge on a pass of up to 10 units and every 5th on a longer
  one (`badgeAtOverview`), the checkpoints are dots without their "CP n"
  names, and each dot holds its place in the symbol collision pass so no
  badge is drawn under one. One zoom step in, every badge and every name
  appears. The phone's course map draws no badges and numbers its dots. The
  key names only what the map draws at that moment (`courseKeyKinds`): the
  km or mile badges only while at least one is on screen, which `RunMap`
  reports once each render settles (`distanceBadgesShown`), so it updates as
  the reader zooms without flickering mid-move. The key lists the start and finish (below), the
  checkpoints, the turn-around, the kilometre or mile badges and the ▶
  direction arrows. An elevation profile, linked to the map, shows when every
  point has a height. The credit is one line (below). On the phone the
  filled primary action is "Run this course", which loads the course into the
  recorder ready to start and does not start it (decisions § 2604). The Run
  tab's route chip then names the course, and a note under the row of
  controls says so: "Course loaded and ready to run.", the
  course page's own start-box sentence, and a directions button that goes
  where every other directions button to the course goes and says where
  (decisions § 2937, § 2947); a closed course gets no directions, and a route
  that is no course, or a read that fails, shows the card as before. On the web,
  which records no runs, it is "See the route", opening the course's route
  page. "Download GPX" is the outline one (primary when there is no route).
  There is one filled action, and the platforms differ on purpose (decisions
  § 2889). Mobile: Run this course, pinned under the page, with "Get
  directions to the start" an outline button; with no route, the directions
  are the filled one. Web, which records no runs: "Get directions to the
  start" whenever the page shows Getting there, with See the route and the
  GPX outline; without that block, See the route, or the GPX when there is no
  route. A closed course has no Getting there block on either. A stored `road` surface
  reads "Paved" in the facts, never "Road" (`parks.surfacePaved`; the stored
  vocabulary is unchanged). The facts box (distance, gain, shape, surface,
  difficulty) wraps with its last row stretched and each cell drawing its own
  dividers, so no count of facts leaves an empty filled slot. From 72rem the
  page is two independent columns, so neither one's length opens a gap in the
  other: the map, its profile and the board right under them on the left; the
  facts, the start and finish block, the actions, the group runs, the notices
  and the route guide on the right. On a phone, or with no line to draw, one
  column: facts, the card that jumps to the board, map, start and finish,
  actions, group runs, notices, profile, guide, board. The document order is
  the order on screen at both widths (WCAG 1.3.2, 2.4.3), which is the order
  a keyboard and a screen reader follow: each block is a snippet in
  `[course]/+page.svelte`, placed once per arrangement, and one
  `MediaQuery('min-width: 72rem')` picks the arrangement and sets the
  `two-columns` class the styles follow (decisions § 3301).
  The styles never reorder
  (`order:`, `display: contents`, grid placement);
  `parks/course_page_order_guard.test.ts` holds both orders and that rule.
  Crossing 72rem (a tablet turned on its side) rebuilds the blocks in the
  other arrangement, so the map loads again. The title wraps inside a long
  unbroken word (`overflow-wrap: anywhere`), as the park page's does.
- **GPX file name** (`safeFileStem`, the `file_name` parity pair: web
  `routes/file_name.ts`, mobile `file_name.dart`): the course's name with
  only what a filesystem refuses taken out, so "Lac-Mégantic" saves as
  `Lac-Mégantic.gpx` and a name in Japanese keeps its letters. Path
  separators, the characters Windows reserves and control characters become
  a word break, runs of whitespace one underscore, dots and spaces at either
  end go, the name is cut between characters at 200 bytes of UTF-8, and a
  name with nothing left is `course.gpx`. Invisible format characters
  (bidi controls, zero-width marks) go too; a zero-width joiner or non-joiner
  stays only where the script or an emoji needs it. The route exports name
  their files the same way (decisions § 3434).
- **Start and finish boxes** (decisions § 2582): when the segment has both
  stored lines (`start_gate_*`, `end_gate_*`, the lines the matcher times),
  the map draws a green start box behind the start line and a red finish box
  past the finish line, each 10 m deep and the line's full width, so leaving
  the green box is crossing the start and entering the red box is crossing
  the finish. Each box carries a name tag at a fixed size ("Start" with a
  flag, "Finish" with a chequered flag), filled with the box's colour and
  inked in `mapBoxInk` (AA on both box colours), set at the box's far side
  and reaching toward the middle of the course so it never runs off the map,
  so the boxes are the most visible marks at the whole-course zoom; the tags replace the start and
  finish pins, and the key names the boxes ("Start", "Finish"). Where the
  lines share a spot (`gatesShareSpot`: centres within 10 m, facing within
  20° of the same or opposite way), most loops and every out-and-back, there is one
  box: the start colour, centred on the start line (5 m behind it, 5 m
  ahead), its line chequered like the finish edge, with one "Start and
  finish" tag in the same colour and one "Start and finish" key entry. Never
  a green half and a red half at one spot: a runner reads that as half start,
  half finish. The direction arrows say which way to run. The geometry is `gateBoxParts` in the `course_gates` pair, and the matcher times by the same boxes (`gateTimingEdges`, decisions § 2589); the
  colours are `mapStartZoneColour` / `mapFinishZoneColour` (measured in
  `basemap_contrast.test.ts` and `live_run_map_tile_url_test.dart`: each
  clears 3:1 on every ground of its basemap, the pair keeps a lightness gap
  to a deuteranope, the finish reads apart from the coral track). Hue is
  never the only cue: the names, the flags, and the finish edge chequered
  where the start's is solid. A segment missing either line keeps the pins.
- **Jump-to controls on the map**: the **Start** and **Finish** tags the map
  draws on its boxes (one **Start and finish** tag where the course draws one
  shared box) are buttons, named "Show the start on the map" and so on, and
  so are the Start and Finish entries in the map key under it (padded to a
  44 px (web) / 48 dp (mobile) hit area without looking bigger). A **Whole
  course** icon button sits in the map's controls: on web the round button at
  the top of the control stack, there once the camera has left the whole
  course (decisions § 3138); in the top corner on Android/iOS. There is no
  separate row of buttons. A start or finish jump fits its box with at least
  120 m of ground across and never past zoom 18; Whole course fits the line as
  the map does when it opens. A course without its stored lines has no tags,
  so its key entries jump to the line's ends. The choice of targets and the
  bounds are `courseJumps` in the `course_jump` pair
  (`fixtures/course_jump_cases.json`). Web eases the camera (`RunMap.jumpTo`,
  which waits for the entrance fit so it never undoes a jump) and makes the
  key entries buttons once the map is loaded; Android/iOS tween the camera,
  which still does not pan or pinch. Both jump instead under reduced motion.
- **Where I am on the web course and park pages** (issue #1584, decisions
  § 2938): a **Show my location** button on both maps, the round button of
  the shared control stack on each: on the course page `RunMap`'s
  `whereIAm` (a catalogue segment's page passes it too, with its own note
  under the map, `segment-locate-note`), whose map has drawn the
  stack since issue #1558's tool-map line (decisions § 2956), and on the
  park page `ParkCoursesMap`'s. The click asks the browser through the one flow
  Explore's locate uses (`locateReader` in `lib/explore/map_browse.ts`: a
  refusal already recorded never asks again, and the answer is the place or
  the `mapBrowse.*` note saying why not). The fix leaves a blue dot
  (`readerPlaceElement`: `MAP_READER_PLACE`, ringed white and edged navy so
  it reads on water) over the browser's accuracy radius as a ring in metres,
  resized on every zoom (`readerPlace`, decisions § 2978), and the camera eases there without zooming out from a
  closer view (`LOCATE_ZOOM`, 12, at least). The move counts as the reader's
  own, so a line or a course landing later does not re-frame; Whole course
  on the course page, or a pick on the park page, frames again with the dot
  kept. A refused, unsupported or failed location is a note in the page,
  never a toast over the map: under the map on the course page
  (`park-course-locate-note`), and above the map on the park page
  (`park-locate-note`), because below 64rem a picked course's card floats
  over everything under the map (decisions § 2934). The park page scrolls
  the note into view and drops it when the picked course changes, so every
  pick still measures the map against the card without it. The phone has
  the same on its park page and its full-screen course map (Look around);
  its inline course map stays fixed by decisions § 2920. The share page's
  map does not have it. Pinned in
  `tests-e2e/parks/park-course-where-i-am.spec.ts`, `map_browse.test.ts`
  (the flow) and `basemap_contrast.test.ts` (the dot's contrast).
- **The walk to the start** (web, the share page, and the phone's course
  page, Run tab and recording map; issue #1584, decisions § 2928, § 2931,
  § 2932, § 2936):
  when the course stores a `walk_in` (see Model), the web course map draws it
  as a dashed line from where the runner arrives to the start, under the solid
  course line and in the same colour, so it reads apart by its dashes and not
  by colour (`RunMap`'s `walkIn`); the entrance fit and the Whole course jump
  both keep it in view (`boundsWithWalk`), and the key gains "Walk to the
  start" with a dashed swatch (`courseKeyKinds`' `walkIn`). Under Getting
  there, `CourseEndsBlock` adds one sentence, with the distance in the
  reader's unit: "Park in the car park, then walk 270 m along the trail from
  where it begins to the start." when the walk has a car park, else "From
  where the trail begins, walk 270 m along it to the start." The directions
  button then ends at the car park ("Get directions to the car
  park") or at the walk's first point ("Get directions to the trail") in
  place of the start line. `parseWalkIn` (`apps/web/src/lib/parks/walk_in.ts`)
  reads the stored value and returns null for anything malformed, so the page
  falls back to what it showed before. A closed course shows none of it, as
  it shows no Getting there. The `/share/course` page shows the same to a
  visitor with no account, with the directions button outlined because See
  the boards is that page's one filled button (issue #1631 rule 6): `share_course_lookup.ts` selects `walk_in` with the
  course row and hands the page `parseWalkIn`'s reading, and the page gives it
  to the same `RunMap`, `ParkMapLegend` and `CourseEndsBlock`, so the dashed
  line, the key entry, the sentence and the directions button cannot differ
  between the two pages. Its served text carries the sentence too (see SEO).
  The phone's course page (Android and iOS) does the same from the same
  reading, the `walk_in` parity pair
  (`apps/mobile_android/lib/walk_in.dart`): `courseWalkInLayer` draws the
  dashed line under the course on the page's map and on the full-screen map
  Look around opens, both of which open with the walk in view and return to
  it on Whole course; `ParkCourseMapLegend` gains "Walk to the start" with a
  dashed swatch; and `CourseEndsCard` says the same sentence
  (`UnitFormat.shortDistance`, the twin of web's `formatShortDistance`) and
  sends its button, relabelled the same way, to the car park or the walk's
  first point. The wording is the web catalogues' in all seven locales.
  **One rule for every directions button** (decisions § 2937):
  `courseDirections(start, walkIn)` in the `walk_in` pair answers where
  directions to a course end and which of three places that is (`start`,
  `carPark`, `trail`), and every button that offers them reads it instead of
  working it out: web's `CourseEndsBlock` (course page and share page) and the
  park page's picked-course card; the phone's `CourseEndsCard`, the park
  page's picked-course card (`ParkPickedCourseCard`) and the full-screen
  map's Directions button. Where directions end at a car park or the trail,
  each says "Get directions to the car park" or "Get directions to the trail"
  (`WALK_DIRECTIONS_LABEL` on web, `courseDirectionsLabel` on the phone); a
  course with no walk keeps each place's own words for the start line
  ("Get directions to the start" in Getting there, "Directions to the start"
  on web's card, "Directions" on the phone's card and full-screen map). The
  caller decides whether there are directions at all, so a closed course
  still has none anywhere. Before this the two picked-course cards sent a
  runner to the start line of a course whose own page sent them to the car
  park.
  The phone's Run tab and recording map draw it too
  (decisions § 2936). The course read with the followed route
  (`fetchParkCourseForRoute`, the read live timing already makes) carries
  the walk beside the timing geometry as a `FollowedCourse`
  (`followedCourseWalk` in `live_course_timing.dart`: `parseWalkIn`'s line,
  and none for a closed course, as on its page), and both of the recorder's
  maps hand it to `LiveRunMap.courseWalkIn`, which draws the same
  `courseWalkInLayer` under the course line. Before Start, with the runner
  outside the start box and within 5 km, the walk takes the place of the
  straight dashed pointer and the frame holds the runner, the start box and
  the whole walk; in the box the map returns to the runner and the walk
  stays drawn. After Start it stays on the recording map for the whole run,
  as the course line and the boxes do: a runner who pressed Start at the car
  park follows it in, and it is the way back afterwards. It is no part of the
  timing geometry or the followed route, so the run's distance, the clock, the
  tracker, the off-course and off-route warnings and the turn cues never read
  it, and the follow camera is not held on it once the run is recording. A walk that cannot be
  read or drawn leaves both maps as they were (L4). No wording was added.
  Only the distance to the start does: the chip on the idle map and the top
  chip while recording say what is left **along the walk** once the runner is
  within 40 m of it (`CourseWalkLeft`, `apps/mobile_android/lib/course_walk_left.dart`:
  the way to the walk plus the walk from there, never less than the straight
  line), and go back to the straight line past 60 m, so jitter at the edge
  does not flick between the two. It follows the runner from fix to fix, so a
  walk that comes back beside itself is counted round and not skipped. The
  page before Start and the recording share one follower, so Start keeps the
  runner's place, and a resumed run walks its recorded line through it first.
  A first fix joins the nearest stretch; where two far apart along the walk
  are within 10 m of equally near (5 m of GPS error, against legs never
  nearer than 24 m) it says the straight line until one is plainly nearer.
  A runner in the car park but over 40 m from where the walk begins still
  reads the straight line: the lot's stored point can be nearer the start
  than the trailhead is, so a wider reach would overstate some starts. Both
  of the recorder's maps and the full-screen map also name the dashed line
  on it, "Walk to the start" (`CourseWalkTag`), since they carry no key. The
  tag is not a button; it stands where it is whole and clear of the start
  tag, the checkpoints, the route's pins, the runner's dot and the map
  controls and the cards over them, and is left
  off when the map has no such place or the walk is too short on screen.
- **Start and finish points** (decisions § 2551, § 2582): a block on the
  course page (web `CourseEndsBlock`, at the top of the notices column;
  mobile `CourseEndsCard`, under the map). When the course has its boxes it
  leads with one sentence (`courseBoxInstruction`): "Start recording in the
  green box. Follow the arrows to the red box." (on a lapped course "…round
  the loop 2 times and finish in the red box."); for one shared box, "Start
  recording in the start box. Follow the arrows and finish back in it." (with its laps when it has
  them), and with a turn-around "…Follow the arrows to the Turn around mark,
  then back to the box." It names the map's direction arrows, not a
  rotation, and a "mark", since nothing on the ground is signed or
  marshalled. That sentence sits directly under the map it describes. On
  web, which records no runs, the line under it says where recording happens
  and links the stores (`RecordInAppNote`, decisions § 2923): "To start
  recording, use the Threkir app on your phone or watch. Get the app:" with
  one link per public store listing, read from the platform registry
  (`storeListings` in `marketing/platforms.ts`), so a listing appears there
  when the landing page links it and no page writes a store URL. The
  block under it is headed **Getting there** (decisions § 2889): the route
  guide's own getting-there note when it has one (the guide no longer repeats
  it), a "Get directions to the start" button, and the coordinates in sight,
  never folded. On mobile Run this course is pinned under the page. The coordinates give the start and the finish as
  "lat, lng" to five decimals (about 1 m), the order Google and Apple Maps
  read when it is pasted, e.g. `37.39124, -77.57620`. Each row has a copy
  button named for its point ("Copy start coordinates"; web shows "Coordinates
  copied" under the row, or a failure message when the browser refuses, and
  the coordinates stay selectable; mobile copies with `Clipboard.setData` and
  says so in a top banner); a separate finish also has a Directions action
  that opens the maps app at the point, as the block's button does for the
  start, through the Drive this course hand-off's `mapsStartUrl` (Google
  Maps on web and Android, Apple Maps on iOS). There is one "Start and finish"
  row exactly when the map draws one box, or one pin, for both: one rule,
  `startFinishShareSpot` in the `course_gates` pair, decides it for the
  boxes, the key, the jump controls and this block (decisions § 2926). With
  both lines it is `gatesShareSpot`, the rule the matcher times by; without
  them, the drawn line's ends within 30 m. A loop whose two lines meet at one
  centre more than 20° apart is drawn and timed as two boxes, so it has a
  Start row and a Finish row with the same coordinates (four catalogue loops
  today, named in `course_map.test.ts`). The points come from `courseEnds` in
  the `park_courses` parity pair: the centres of the segment's start and end
  lines when it has both, the points the matcher times from, else the first
  and last point of the drawn line. A web race page with a linked course shows
  the same block from the line it already draws (`fetchPublicRoute`, the
  privacy-clipped line for anyone but the route's owner), so it gives no point
  the map does not show. The mobile race page draws no course line, so it
  has no block; its Drive this course screen remains the way to the start.
- **Before you run** (`ParkCourseNotices` / `_CourseNotices`, decisions
  § 2582): a few plain lines, safety first: "Follow the course line on the
  map and pass every checkpoint in order, or your time won't count.", the
  give-way note when an organised group shares the paths, then only the
  lines the course's data supports (`courseNotices` in the `park_courses`
  pair): a ford in its route guide ("The course crosses a stream with no
  bridge…"); on a trail (`parks.kind = 'trail'`, from #1435) a paved surface
  gets "Shared with cyclists. Keep right and carry water: there may be few
  fountains." and a long unpaved one "Long course: carry water and food.",
  and a trail names no closing time; in a park, "Finish before the park
  closes.", or on a course over 15 km "Long course: start early enough to
  finish before the park closes." Nothing about bikes, horses or water
  crossings is said unless the data holds it. Until `parks.kind` exists the
  clients read every catalogue entry as a park (web `parkKindOf`, mobile
  `ParkListing.kind`). The required notices follow as one smaller line: a
  time trial on open trails, not a race, and nobody marshals it; the times
  are not event results; not affiliated with the park.
- **Empty board:** the page asks the all-time completions board for one row
  first (it throws on a failed read, so a failure is not read as empty).
  With no time at all, the board kinds, seasons, Compare and the filters are
  hidden and an `EmptyState` says, in one line, "No times yet. Run it with
  Threkir and yours shows up here." They appear
  once there is one; a filtered or this-year board that is empty still says so
  inline.
- **`/share/course/…`** takes the same distance label, laps chip, credit line,
  map key (without checkpoints, which the public lookup does not carry),
  walk to the start, elevation profile and notices callout.

**Phone map markers (issue #1508, decisions § 2663; retired with the phone's
parks map in decisions § 2965, kept here as the record of the design).** On mobile the parks
map's markers are design B's one chip family (`ParksMap` in
`widgets/park_course_map.dart`): each marker is a 48 dp pill chip on the
surface (hairline edge, soft shadow) over a 2 x 8 dp stem and a 10 dp dot on
the exact spot. A park's chip holds its name on one line, cut with an
ellipsis, and a "{n} courses" tag in a soft success tint (success at 12 %
over the surface, `AppSemanticColors.success` ink); it is at most 168 dp wide
at 1.0x text and grows with the text size only up to the map's width less
8 dp each side, so at 2x the name gives way first and the chip never leaves
the screen; the tag shrinks only once the name is gone. A crowd is a count
bubble, the count in a primary disc on a 48 dp chip, whose semantics label
names the place it stands for, on the park nearest its middle (issues #1548,
#1556). Each chip slides sideways
to stay 8 dp inside the map's edges while its stem and dot stay on the
point, never more than half the chip less a third of its height (16 dp on
the 48 dp chip; `parkChipShift`, the twin of web's `chipEdgeShift`), so a
park off screen keeps its chip off screen and the stem meets the chip near
flat at any text size; the marker box is only as wide as that slide, so the
map culls a marker whose chip could not reach the screen. Grouping runs on
where the chips are drawn (each slid as the widest chip would be), in a box
the widest chip plus 8 dp wide and as tall as the chip really lays out
(`parkChipHeight`: the 48 dp floor until a line of its 14 dp text outgrows
it, as the web's box follows its 2.5rem content) plus the stem and dot, and
feeds those slid points to `groupByPlace`, whose markers all sit on real
parks, so no regrouping pass is needed. There is no selected look: a park opens
as a full page, so an inverted chip would only flash through the
transition. A pressed chip scales to 0.97 and a keyboard-focused one wears
a 2 dp surface gap and 2 dp primary ring. The list sheet replaced the dark
List pill (issue #1548). `park_course_map_test.dart` pins the ellipsis at
168 dp, "1 course", the group chip, no overflow at 1.0x and 2.0x on a 360 dp
screen, the clamp and its cap, the stem inset growing with the chip, the
grouping box's height matching the laid-out chip at 1x, 2x and 3.5x, the
off-screen cull, grouping on clamped chips, and a 2x crowd beside an
edge-clamped chip.

**Phone map framing (issue #1598, decisions § 2916; retired with the phone's
parks map in decisions § 2965).** The phone's parks map
opens on a fixed view of the eastern US (38, -78 at zoom 5) and frames its
pins once the map has its size: one frame after flutter_map's `onMapReady`,
not in it. flutter_map tells its layers the map's size in a callback after
`onMapReady`, carrying the camera the map was built at, and the tile layer
loads that report's view and prunes the tiles of any move made before it, so
a frame made in `onMapReady` left the framed view without a basemap until
the reader panned or zoomed (Android 1.39.0). Pins that arrive later are
framed as they arrive unless the reader has moved the map. A widget test
with a recording tile provider fails when a tile of the framed view was never
asked for (`park_course_map_test.dart`).

**The course page's map on the phone (issue #1601, decisions § 2920).** The
course page keeps its one-finger scroll, so its map (`ParkCourseMap`) still
takes no gesture; it draws the course first and opens a movable copy on
request:

- **A line to follow, not a filled shape.** The course is a 3.5 dp line in the
  track colour over a 6 dp near-black casing (`mapCourseLineCasing`, the same
  on both basemaps), growing to 6 dp two zoom levels in from the framed zoom
  (`courseLineWidth`). Where the course doubles back or runs both ways on one
  path the two passes stay two lines at the framed zoom, where the old 7 dp
  line over an 11 dp white casing read as one filled band.
- **Direction and distance.** White chevrons with a dark edge every 90 dp of
  drawn line, none within 24 dp of one already placed (a switchback), and
  small white pills every kilometre or mile of the course in the reader's
  unit (`activeDistanceUnit`), dropped where they would sit within 48 dp of
  one (`placeCourseChevrons`, `placeCourseDistanceMarks`). Both are measured
  in screen pixels at the camera's zoom, so they never crowd at any zoom and
  are recomputed on every camera change. A pill taller than 18 dp, at the
  reader's larger text, takes the size it needs and stands beside the line,
  9 to 20 dp off its point on a side where it covers neither the line nor another
  pill, and the gap between marks grows with it; one with no free side is
  left out until the reader zooms in (decisions § 3673). The marks cover one pass of the
  course as the web course page's badges do: one lap of a lapped course, the
  way out of an out-and-back. The maths lives in
  `lib/course_line_geometry.dart` with no Flutter; the web draws its line
  through MapLibre's own line symbols, so there is no TS twin.
- **Checkpoints never cover the line or each other.** At the framed zoom
  each checkpoint is a 5 dp white dot on the line; once the closest pair is
  24 dp apart on screen (`checkpointNumbersZoom`) the dots become the
  numbered tags (both numbers where two checkpoints share a marker), and
  they stay tags until the camera is half a zoom level further out than that
  (`checkpointNumbersShown`), so a pinch resting on the threshold does not
  flicker. A tag grows with the reader's text from the
  same zoom, as far as the closest two have room (`checkpointTagGrowth`), and
  stays centred on its checkpoint. Start keeps its marker; Finish has one only when apart from
  Start. The matcher is untouched: only the drawing changed.
- **Look around.** A chip at the map's bottom-right, and a tap anywhere else
  on the map, push `ParkCourseMapScreen` (`ScreenName.parkCourseMap`): the
  course's name and a distance · climb · surface line in the app bar, the map
  filling the body with the same line, chevrons, marks and checkpoints, the
  shared control stack on its trailing edge (zoom in and out, **Where I am**,
  which marks the reader's place with `ReaderPlaceDot` and its accuracy ring
  and centres on it without zooming out, as Explore's locate does; a refused
  location is a note under the map, never a toast) and a **Whole course**
  button at the bottom-left that frames the course again; under the map, Run
  this course and Directions as the course page offers them (to the car park
  or the trail and labelled so for a course with a stored walk, decisions
  § 2937; a course that offers no wayfinding shows no Directions; no route,
  no Run), running the
  page's own handlers. Once the reader has moved the map (drag, pinch, fling,
  a zoom button, Where I am) nothing re-frames it until Whole course; a line
  arriving later never moves the camera. North-up, like every map. Back
  returns to the page with nothing changed.
- **Shared widget.** `widgets/course_line.dart`'s `CourseLine` is the one
  drawing of a course for any `FlutterMap` (points, colour, checkpoints with
  their labels, a `picked` flag that turns the chevrons and marks on, the
  start and finish markers on request); the park page's picked course is
  owed the same treatment.
- Pinned by `course_line_geometry_test.dart` (width, chevron spacing and the
  switchback rule, mark spacing, unit, official distance, laps and
  out-and-back, the room-for-numbers zoom and its hysteresis),
  `park_course_map_test.dart` (the cased line and its widths, white chevrons,
  kilometre marks, dots that become tags and back with hysteresis, the chip
  and the map tap), `park_course_map_screen_test.dart` (framed opening, the
  actions and their handlers, no Directions without wayfinding, a drag then
  Whole course, the zoom buttons, the reader-moved latch against late data,
  Where I am and a refused location) and `park_courses_screen_test.dart`
  (Look around opens the screen and back returns).

## Route guide

Issue #1344, [decisions § 2448](../architecture/decisions.md). Each course has
a short guide a newcomer can follow: where to park, which way round, and every
turn in order by trail name, with the bridges, fords, roads to cross, surface
changes and climbs on the way, the checkpoints and the laps.

- **Structured, not prose.** `park_courses.route_guide` is
  `{ version: 1, lang, getting_there?, steps }`. A step is one of `start`
  (`name` or `way`), `direction` (`rotation`: `clockwise` /
  `counterclockwise`, with an optional `keep_on` + `landmark`), `lap` (`lap`,
  `of`), `junction` (`turn`: `left` / `right` / `straight`, and `name` or
  `way`: `fire_road` / `road` / `path`), `road` (`length_m`, optional
  `name`: a stretch of road the course follows between two pieces of trail,
  since migration `20280102001430`), `crossing` (`bridge` / `ford`, or
  `road` with an optional `name` and `signal: true`: a motor road crossed at
  grade, since migration `20280105001344`), `rail` (no other field: a
  railway crossed at grade, since migration `20280120100000`, decisions
  § 2827), `surface` (`paved` / `gravel` / `dirt` / `unpaved` / `boardwalk`), `climb`
  (`gain_m`, `length_m`), `checkpoint` (`order`, `of`), `turnaround`
  (an optional `landmark`: where an out-and-back stretch doubles back, since
  migration `20280113120000`, decisions § 2655) and `finish`, each with
  its whole-metre `at_m` along the course. The CHECK
  `private.park_course_route_guide_ok` holds that shape; the generator's
  `routeGuideRefusal` and the payload refuse the same before a release
  connects.
- **Rendered per locale.** Web `parks/route_guide.ts` and mobile
  `route_guide.dart` (a parity pair over `fixtures/route_guide_cases.json`)
  turn each step into one full-sentence template (`parks.guide.*` /
  `parkGuide*`) in all seven locales, so no course needs a translated copy.
  Trail names stay as OSM has them; `getting_there` is free text in the
  guide's `lang` (English today) and is shown with that `lang` attribute. A
  guide any step of which cannot be read is hidden whole, never shown with a
  step missing; a step of a kind the reader does not know (a newer
  generator's) is skipped and the rest shown, so a new kind does not hide
  every guide on builds that predate it (decisions § 2655; the release order
  is in [docs/ops/releasing.md](../ops/releasing.md#before-cutting-a-release)).
- **Generated, never invented.** `scripts/parks/lib/route_guide.mjs` derives
  the steps from the ordered OSM ways: a junction where the trail name changes
  (a short unnamed bridge or split inside one trail is not one), a road step
  for each stretch along a way the park's `trail_review.road_connectors` lists
  (at most 250 m each, or the build refuses the course; a `trail_review.joins`
  step across a near-miss junction is read as the trail either side and adds
  none; a `trail_review.land_manager_connectors` stretch is read as the trail
  the land manager's layer names, a junction onto it like any other, decisions
  § 2863), a junction
  between unnamed ways only where the snapshot shows a branch and the course
  turns, crossings from `bridge` / `ford` tags (and a ford wherever a way `trail_review.fords` lists crosses one of the snapshot's `waterways` and the stream carries on past it: no culvert, no stream that only ends on the trail; decisions § 2664), a road crossing for each motor
  road the course crosses at grade (from the snapshot's `road_crossings`, which
  `fetch_snapshot.mjs --road-crossings-only` adds without moving a course;
  named service roads only, no bridges or tunnels, the carriageways of one road
  merged; the rule is in
  [scripts/parks/README.md § Road crossings](../../scripts/parks/README.md#road-crossings)),
  a `rail` step for each railway the course crosses at grade (from the
  snapshot's `rail_crossings`, which `fetch_snapshot.mjs --rail-crossings-only`
  adds without moving a course; `railway=rail`, `light_rail` or
  `narrow_gauge` or `preserved` sharing a node with the course, not on a
  bridge or in a tunnel, parallel tracks crossed in one pass merged and a
  re-crossing of the same line kept; a kind of its own, so an app built
  before it skips the step and keeps the guide, decisions § 2827; read as
  "cross the railway. Stop, look and listen for trains" and kept in the short
  view beside the turns),
  a turnaround wherever the walked node sequence doubles back on itself
  (… A, B, A …) and retraces at least 60 m of the published course on both
  sides of the turn (`TURNAROUND_MIN_M`, so a stub of trace in and out of a
  junction, a turn in the start lead-in or the finish run-out, and a second
  reversal close to the first are none), except at a lap boundary, where a
  lollipop goes back out its start stub and the lap step says so; its
  landmark is the name of another named trail meeting the course at that
  node ("turn around at the Forestry Trail junction"), never one the runner
  is on, when there is one,
  surfaces from `surface` tags
  (stretches under 150 m ignored), climbs of at least 12 m at 3.5 %, the
  checkpoints where the build placed them, and the rotation of the loop. A
  lapped race writes lap 1 in full and then only its lap markers, checkpoints
  and what differs (the turn off the loop on the last lap). A landmark ("keep
  Swift Creek Lake on your right") appears only when the snapshot holds a named
  water feature inside the loop; `fetch_snapshot.mjs` does not fetch water
  yet, so today's guides say only which way round.
- **Draft until walked.** `route_guide_checked_at` is null until someone
  walks the guide at the park and sets `route_guide.ground_checked_at` in
  `park.json`. Nobody has to: a draft guide holds no park back (the go-live
  gate decides, decisions § 2600). Until then the course page and the share page show "Drafted
  from map data, not yet checked on the ground." above the steps, the share
  page's meta description says so, and the GPX `<desc>` opens with it. Once
  set, they say "Checked on the ground on <date>." How to check one is in
  [scripts/parks/README.md § Route guides](../../scripts/parks/README.md#route-guides).
- **Short first** (decisions § 2582). The course page and the share page
  show the short view from `routeGuideView` (the `route_guide` pair, case
  table `views`): the start, the direction, how many laps ("2 laps of the
  loop."), how many times the course crosses a road ("12 road crossings on
  this course. Watch for cars.", only when there is at least one; a crossing
  on the loop counts once a lap, and the full view names each road), the first lap's turnarounds ("1.3 km: turn
  around and come back the way you came.", decisions § 2655) and rail
  crossings ("1.4 km: cross the railway. Stop, look and listen for trains.",
  decisions § 2827), and turns where the trail changes (a left or right
  onto a different trail or kind of way; a straight-on or a turn that stays
  on the same trail is left out), where each later lap starts ("25.0 km:
  start lap 2 of 2 and repeat the loop.", so nobody stops at the box after
  the first) and the finish. Everything else sits under
  "Show all steps", collapsed: bridges, fords, road crossings, road stretches,
  surfaces and climbs grouped by
  lap (a lap after the first reads "Repeat the loop.", then only the steps
  that differ from lap 1 on it, such as the turn off the loop on the last lap,
  so nothing a runner needs is hidden) or, with no laps, by
  5 km stretch with a distance heading. Neither view lists checkpoints; the
  map marks them. The GPX `<desc>` and the share page's search text keep
  every line (`routeGuideLines`). The Swift Creek 50K's 68 steps read as 23
  lines: the start, the direction, "2 laps of the loop.", the 18 turns where
  the loop changes trail, the start of lap 2, and the finish.
- **Where it shows.** The course page (in the right-hand column on a wide
  screen, after the Before you run notice), the share page (the same component, `ParkCourseRouteGuide`),
  the share page's JSON-LD description in canonical English (`GUIDE_EN`, held
  to `locales/en.ts` by a test), the course GPX's track `<desc>` in the same
  English, mobile `ParkCourseScreen`, and a line in the `park-courses` help
  guide.
- **Not while closed.** A closed course shows no guide anywhere: not on the
  course page or the share page (web or mobile), not in the share page's
  JSON-LD, and not in its meta description (which already says "Currently
  closed."). The guide goes with Run this course / See the route and the GPX, all three gated by one
  predicate, `courseOffersWayfinding` (web `parks/park_courses.ts`, mobile
  `park_courses.dart`).

## Wording and safety

The surfaces say *course* and *time trial*, never *race*, *compete* or
*register*. Every course page carries the stay-on-trail notice and the
geometry attribution (`osm` credits OpenStreetMap contributors, `nps` the
National Park Service). A closed course shows a banner and hides "Run this
course" (web: "See the route"), the GPX and the route guide; its times and boards stay, and a run over it while it is closed
is not timed (see *Matching*).

These follow the owner-approved permit conditions (memo
`reviews/legal-park-course-permit.md`, items 5 and 8; decision on #1097):

- **Not affiliated.** Under the attribution, every park and course page
  (web and mobile) and the `/share/course` page say that Threkir publishes the
  courses and the park or its managing agency does not organise, sponsor or
  endorse them, and that park rules, hours, fees and closures apply
  (`parks.notAffiliated`).
- **Long course.** A course over 15 km (`isLongCourse` in the `park_courses`
  pair) adds `parks.longCourseNotice`: start early enough to finish before the
  park closes, shared trail with bikes and horses, water crossings that can be
  impassable after rain. It names no park hours, so no park's hours are
  hardcoded in copy.
- **Official label.** A park course's route is official (the official
  account's club is verified), but its badge reads "Official Threkir course",
  never just "Official", so it cannot read as the park's own. The route page,
  heatmap results and route explorer look the route up in `park_courses`
  (`ParkCourseRouteLookup` on both platforms); an official route shows no
  badge until the lookup answers, and a failed lookup falls back to the
  ordinary badge.
- **Times, not results.** Every course page and the `/share/course` page say,
  in the notices callout, that its times are Threkir times on these paths and
  not results of any event held on them (`parks.timesNotEventResults`). The
  course boards say *time*, *fastest* and *most completions*, never *results*,
  and a season's best reads "Fastest in 2027", never a *record*
  (`races.anyTimeFastest` / `racesAnyTimeFastest` on **Run any time** and the
  park page). `apps/web/src/lib/i18n/no_course_record_copy.test.ts` fails on
  any park, segment, share-course or Run-any-time string, web or ARB, in any
  locale, that calls a time a record (a runner's own *personal record* is
  stripped first, being a different claim).
- **Shared paths.** A course with `shared_use` adds a give-way note to the
  same callout, naming no one: `saturday_morning_group` reads "Organised groups
  use these paths on Saturday mornings. Give way, and avoid timing an effort
  through them." (`parks.sharedUseSaturdayMorningGroup`). It is a key, not
  text, so no organisation can be named through it.
- **Group permit.** Every course page and the `/share/course` page (in the
  notices callout) and every park page (under the not-affiliated line), web
  and mobile, say that park rules apply and that a group run or an event may
  need a permit from the park, so check with the park first
  (`parks.groupPermitNotice` / `parksGroupPermitNotice`). It is a notice to
  runners, not a pre-launch check (owner decision 2026-11-20, decisions
  § 2600).
- **No third-party event names** (decisions § 2460, memo
  `reviews/legal-parkrun-park-courses.md`). A course on paths a weekly
  community event uses is named after the park and its distance ("Deep Run
  Park, 5 km"). No surface (name, slug, description, route guide, share and SEO
  page, GPX / KML metadata) names parkrun, "(not)parkrun", "parkwalk" or
  "junior parkrun", links to parkrun, or uses its logo or colours; "official"
  always comes with "Threkir". `scripts/parks/lib/third_party_marks.mjs`
  enforces the words: the build and the payload check refuse any string in a
  park's spec or manifest naming parkrun or parkwalk (case-insensitive, after
  folding full-width and zero-width characters; spaced forms such as "park run"
  only as whole words), which covers its domains too. A sentence naming the event that shares a
  course's paths (even with a disclaimer) is held until parkrun answers the
  outreach on #1148.
- **Terms.** Terms § 8 Safety says courses, routes and park courses are
  planning information, not organised or supervised events; Threkir does not
  inspect, maintain or mark the trails; the runner follows the land's rules,
  hours, closures and fees and stays on designated trails.

## Reports and closures

**Closures.** A course is closed by the catalogue sync when a park's manifest
stops naming it (note "Removed from the park catalogue."), by a site admin
from `/admin/reports` with a note the course page shows beside the closed
banner, or by the runs people record on it. Courses go live on automated build
checks with nobody walking them (decisions § 2600), so real runs are the check
after launch: a daily sweep (`private.close_park_courses_failing_runs`, pg_cron
`close-park-courses-failing-runs`, migration `20280107001432`) looks at each
open course's newest 50 runs, timed or not, from the last 90 days and after its
last status change. If there are at least 10, and one failure (running it the
wrong way round, missing the same checkpoint, or leaving it in the same tenth
of its length) accounts for half or more of them and comes from at least five
different runners, it closes the course with a note such as "Closed
automatically: most recent runs on this course missed checkpoint 3. We are
checking the course." It logs the close with no actor, files a report so the
course is in the `/admin/reports` queue, and notifies every admin. Stopping
short and GPS gaps are the runner's or the device's and never close a course.
An admin reopens it from `/admin/reports` like any other closure, and the
reopen resets the evidence: only runs after it count. The sweep deletes
nothing. It is gated on the `park_course_attempt_closures` flag (seeded off by
its migration), which `apps/backend/ops/prod_config.json` turns on in
production from launch (owner decision 2026-11-20, decisions § 2602);
`select * from private.close_park_courses_failing_runs(true)` previews what it
would close. A report never closes or hides a course by itself. A
land-manager request is honoured by closing the course within two business
days (the condition recorded on #1097). The sync never touches an admin's
closure, and an admin cannot reopen a catalogue closure (it would be closed
again on the next release; put the course back in the manifest instead).

**Seasonal closures** (decisions § 2660, migration `20280114120000`). A
park's spec dates a closure in `trail_review.seasonal_closures`: beside its
prose (`trails`, `closure`, `source_urls`) a dated entry names the `courses`
it closes (`"all"` or slugs; `[]` for a section no course walks),
`closed_from` and `reopens_on`, both park-local, `MM-DD` for a season that
comes back every year (it may wrap the new year) or `YYYY-MM-DD` for a
one-off closure (`closed_from` may be left out when it is already in force).
`reopens_on` is the first open day, or `null` for a closure the land manager
gives no end date for (decisions § 2872, migration `20280121100000`): from
its `YYYY-MM-DD` `closed_from`, or now when that is left out, it closes the
course until someone sets a reopening date in the spec. `null` is written
out; an entry with `courses` and no `reopens_on` key is refused, so a
forgotten date never reads as closed until further notice. An entry without those fields stays prose
and closes nothing (dates that move each year; a season no source dates yet,
as at Lake Moomaw, whose course loads open until one is added). The build
(`scripts/parks/lib/seasonal_closures.mjs`) refuses a malformed entry and
copies a course's closures into its manifest entry, the payload checks them
again, and the load stores them on `park_courses.seasonal_closures`. The
database keeps the status true by its own clock, at season boundaries:
`private.sync_park_course_seasons` runs hourly (pg_cron
`sync-park-course-seasons`) and at the end of every load. On the park's
calendar day it works out the first open day after the course's closures
(closures that meet or overlap run on as one) and stores it in
`season_reopens_on`; inside an open-ended closure there is no such day, so it
stores null there and sets `season_open_ended`. An open course entering its
season becomes `seasonal`,
a seasonal one leaving it becomes `open`, and nothing else moves the status:
an admin's change between boundaries (a course opened early, or marked
seasonal out of season) holds until the next one, and a closed course stays
closed. Each change the sync makes is in the status history with no actor.
The build refuses more than 20 closures on a course and yearly seasons that
close it every day. A seasonal course still times runs. The web course page and the
phone course screen read "Seasonal closure. Reopens {date}." for it, with
any status note on its own line; an open-ended one has no date to show, so
they show the `Seasonal` status and its note, as for a course an operator
marked seasonal. Giving an open-ended closure a reopening date later stores
that day (the course stays seasonal) and reopens the course on it. Grant
Grove's two courses are closed this way under the prescribed-burn closure.

**Reporting.** Every course page has "Report a problem with this course" among
the page's own actions, away from Run this course / See the route (web: a row of the heading's
`ActionMenu`, `park-course-actions`; mobile: a row in `ParkCourseScreen`'s app-bar overflow menu, under
Share GPX), since an action about the page is a menu row (issue #1631 rule 5, decisions § 3290). It works signed out, so park staff need no
account. The reporter picks a reason (`course_hazard`, `course_closure`,
`course_off_trail`, `land_manager_request`, `rights_holder_request` or
`other`), writes a note of up to 1000 characters and may leave an email for a
reply; a rights-holder request must leave one.

- **One door.** The `park-course-report` Edge Function (`verify_jwt = false`)
  verifies a JWT when one is sent and files as that user, or signed out. It
  validates the body (8 KB cap), drops a filled honeypot with the same answer a
  filed report gets, rate-limits 10 an hour per user or per hashed client
  address (`check_rate_limit`, fail closed), and calls
  `submit_park_course_report`, which only the service role may execute.
- **The database's own caps,** which rotating addresses does not get round:
  25 pending reports per course (a land-manager or rights-holder request is
  never refused by, nor counted toward, this one) and, signed out, 60 ordinary
  reports an hour across all courses plus a separate 120 land-manager and
  rights-holder requests an hour, neither bucket counting the other, so a
  flood of one cannot lock the other out (SQLSTATE `PT429`, `20271224000600`);
  the Edge Function's per-address limit splits the same way, and a deadline
  request whose address it cannot establish spends a third bucket (10 an
  hour) shared only with other such requests, not the one every header-less
  ordinary report shares, so header-less callers can raise at most 10 admin
  notices an hour rather than the database's 120; one pending report per
  course per signed-in reporter, or per contact email when signed out; at
  most two links in a note.
- **The row** is a `reports` row (`target_kind = 'park_course'`) carrying
  `contact_email` and `signed_out`, so it shares the moderation queue, the
  legal hold and the retention purge. Anon and authenticated can neither write
  nor read anyone's report.
- **Notices.** Every app admin gets a `park_course_report` notice (in-app,
  email, push; it links to `/admin/reports`) on the first pending report on a
  course and on every land-manager or rights-holder request.
- **Review.** `/admin/reports` sorts land-manager and rights-holder targets
  after disputes, by their oldest request, with the request's age and its
  deadline (`landManagerDueAt`, "Close by"; `rightsHolderDueAt`, "Acknowledge
  by": both two business days, Monday to Friday in UTC, holidays not counted out). The
  detail says "Not signed in" for a signed-out reporter, links the contact
  email for a reply by hand, and opens a course panel that closes the course
  with its note (`admin_set_park_course_status`, which also marks the course's
  pending reports reviewed) or reopens it, logged in
  `park_course_status_actions` and read through `park_course_status_history`.
  Mark reviewed and Dismiss work on course reports as on any other.
- **Rights holders** (decisions § 2469, closing the gap § 2460 recorded). A
  trade-mark, event-name or course-data rights holder that is not a verified
  club picks "A request from a rights holder" (`rights_holder_request`). It is
  routed like a land-manager request: never refused by or counted toward the
  per-course cap, a notice to every admin on each one, and its own
  `rights_holder_since` on the queue, with an "Acknowledge by" date two
  business days on and a panel hint to acknowledge it by hand by that date
  (the full answer can follow) and close the course if the request needs it.
  The promise is an acknowledgement, not an answer or a resolution (owner,
  2026-11-11). Unlike every other reason it requires a contact email, in
  the form (Send stays disabled), the Edge Function (`email_required`) and
  `submit_park_course_report` (`22023`), because the acknowledgement and the answer are hand replies.
  Terms § 4 ("Copyright and trade mark complaints") names this form and
  `dmca@threkir.com` as the channel and promises to acknowledge a request within two business days;
  counsel reviews that text before the web release that carries it
  ([deployment.md](../ops/deployment.md)). `organiser_dispute` (#1363) stays
  the verified-club path and still does not target park courses.
- **Personal data.** The contact email goes with a signed-in reporter's
  account (a trigger clears it when `reporter_id` is set null) and 30 days
  after the report is resolved (`private.purge_stale_reports`), unless the
  report is on legal hold. A signed-in reporter's own reports, email included,
  are in their data export (`reports.json`). Threkir sends a reporter no email:
  the acknowledgement is the operator's hand reply.
- **The hand reply.** The contact email is unverified and may be somebody
  else's, so the operator replies only from the report on `/admin/reports`, to
  that one address, with an acknowledgement and the outcome and nothing about
  any account, other report or other person, and never puts the address on a
  list. The rule, step by step, is
  [deployment.md § Replying to a park course report](../ops/deployment.md#replying-to-a-park-course-report)
  (decisions § 3631).

**NPS alerts.** Phase 6 (decisions § 2454). `park-closures-sweep`, a daily
pg_cron Edge Function, reads `developer.nps.gov/api/v1/alerts` for every active
`nps` park with an `nps_park_code` and a course not closed (ten parks a request,
the key in the `X-Api-Key` header, a second between requests) and records each
alert that may affect a course as a row in `park_course_nps_alerts`. Alerts
are free text written for visitors, so nearly every one waits for a person. It
closes a course itself only for an alert that leaves nothing to weigh, behind
a flag that is off (*Closing with no review*, below), and it can reopen a
course that was closed for an alert (below).
Which other land managers publish closures a job could read, and what share
of the catalogue each covers, is researched in
[park_closure_feeds.md](park_closure_feeds.md) (issue #1647; a proposal,
decisions § 3144, with the order of work and the terms of each source in
decisions § 3199). Parks whose manager has no feed are covered by the closure
page check below.

- **The match** (`park-closures-sweep/lib.ts`): an alert *names* a course when
  its title or description holds the course name, or the name without a
  trailing Trail / Loop / Course / Path / Route ("Big Meadows" for "Big Meadows
  Loop"), on word boundaries; an `Information` alert must also say something is
  closed, rerouted or hazardous. An alert saying the whole park or every trail
  is closed flags every course (`park_wide`), the ones it names as `named`. NPS
  files partial closures (a parking lot, a climbing area) as `Park Closure` too,
  so the category alone flags nothing.
- **The match by trail** (`park-closures-sweep/trails.ts`, issue #1647,
  decisions § 3191): an alert also flags a course when it closes a
  trail the course walks (`trail_names`), whatever the course is called.
  `trail` is a closure of the trail; `trail_unclear` is one a person has to
  place: a section ("between X and Y", "from A to B", "a portion of"), a
  detour, a road (most often shut to cars only), a hazard short of a closure,
  a closure that only may happen, or a name that may be part of a longer one.
  Each place the alert writes the name is read on its own. A trail offered as
  the way round, said to be open, or only locating something ("the junction
  with the Huskey Gap Trail"), a closure to cars, bikes, stock or camping, and
  a parking lot or campground of the same name flag nothing, nor does a closure
  said to be over ("no longer closed", "has reopened", "has been lifted"). A
  list under "The following trails are closed:" and a headline that is only a
  trail's name both carry the closure, and Mt/Mount and St/Saint are one word. "Ridge Trail" is
  not found inside "Blue Ridge Trail", and a name of generic words only ("Loop
  Trail", "Main Trail", "Orange Trail") never matches. The flag keeps the
  trail and the sentence that matched (`matched_trail`, `matched_text`), which
  the review page shows. One alert flags a course once, by the first of
  `named`, `trail`, `park_wide`, `trail_unclear` that holds. Not matched: a
  closure named by area ("all trails at the Malvern Hill unit") or by an
  abbreviation ("the AT"), a trailhead, and a trail NPS calls something OSM
  does not.
- **The record** (`record_park_nps_alerts`, service role only): one row per
  course and alert; an alert whose text changed goes back to pending; one NPS
  stopped listing is stamped `gone_at` and kept. A park whose request failed
  is not recorded at all, so an outage never reads as an alert gone.
- **Closing with no review** (`park-closures-sweep/close.ts`,
  `close_park_courses_for_alerts`, migration `20280526100000`, decisions
  § 3268). After the record, the sweep sends the database the flags that pass
  all six of these, one per course:
  1. the match is `trail`: a trail the course walks is what a sentence closes,
     whole. `trail_unclear`, `park_wide` and `named` (the course's name with
     no sentence closing a trail) never pass;
  2. the alert's category is `Park Closure`, not `Caution`, `Danger` or
     `Information`;
  3. the sentence the trail was found closed in (`matched_text`, which is
     the title when the title is what closes the trail) gives a calendar
     date: a month with a day or a year, or a numeric date with its year. A
     date in the title of an alert whose body closes the trail, or elsewhere
     in the description, does not count;
  4. nothing in the title or the description speaks of a closure still to
     come ("will be closed", "closes", "closing", "starting", "scheduled",
     "weather permitting");
  5. nothing in them makes the closure part-time: a weekday, "nightly",
     "daily", "overnight", "weekends", an hour ("from 6 pm"), sunrise,
     sunset, dusk or dawn;
  6. the last date in that sentence written with its year is not already
     past on the day of the sweep (a month with no day runs to its end).

  NPS gives an alert no date fields, so the date is read from the words and
  a date with no year is never turned into a day. No reopening day is
  recorded either; the course reopens when the alert leaves the feed. The
  rule is strict on purpose and few alerts pass it. Of the 217 recorded alerts
  in the function's fixtures none does: against the live courses none is a
  whole-trail match at all, and of the nine read by hand as closing a trail
  outright, four are a `Park Closure` with no date and five are filed as
  `Information` or `Caution` (`close.test.ts` pins each). Every flag that
  does not pass stays in the queue exactly as before.

  The database checks what it can see again: the flag is this park's, a
  `trail` match, a `Park Closure`, pending, still listed, and has never closed
  the course; the course is `open` (a seasonal or closed course is left
  alone). It stamps `park_course_nps_alerts.close_ready_at`, and with the
  `park_course_alert_close` flag off (seeded off) does nothing more: the flag
  stays in the queue and the sweep's log counts it as `would_close`. With it
  on, the course is closed, the closure is logged in
  `park_course_status_actions` with no actor and tied to the alert
  (`park_course_alert_closures`), so *Reopening* below applies to it, and the
  flag is filed as reviewed by nobody. The course page shows the closure's
  note the way it shows an operator's: "Closed: the National Park Service
  lists the <trail> as closed. Source: National Park Service, <address>",
  where the address is the alert's own link or, when it has none or the link
  would take the note past its 500 characters, the park's conditions page on
  nps.gov, so an address is never cut short. The function locks and reads
  each flag again before its course, the order an admin's review takes them
  in, so a flag filed while the sweep runs is left as filed. The note is ours and never carries the alert's
  title or text ([park_closure_feeds.md](park_closure_feeds.md) § Needs
  counsel or an agreement); it is English, as every closure note is. On the
  web the course page and the park page's preview read the source back out of
  the note (`parks/closure_note.ts`: a note ending "Source: <name>,
  <address>" whose address is a plain http(s) one) and show it as a link,
  "Source: National Park Service" with the label translated, opening in a new
  tab with `rel="noopener noreferrer nofollow"`; any other note is shown
  whole, as text (decisions § 3344). The course panel at `/admin/reports` does
  the same for the course's note and for each note in its history (decisions
  § 3350). The phone's course page does the same (`closure_note.dart`, the
  Dart half of the pair, drawn by `ClosureNoteView`), opening the browser
  (decisions § 3383). An admin who reopens such a course is not overruled: the same alert
  never closes it again. `/admin/park-alerts/activity` lists these closures
  under the changes no person made, with the alert as their source, and with
  the flag off lists each flag stamped `close_ready_at` under *Would have
  closed*.
- **Review** at `/admin/park-alerts` (web, admins; linked from `/admin/reports`
  with the pending count): *Close course* closes it with the note the course
  page shows, through `admin_set_park_course_status` (logged in
  `park_course_status_actions`), and marks every pending flag on the course
  reviewed, in one call (`admin_review_park_nps_alert`); *Mark reviewed* and
  *Dismiss* file the flag. No admin notice is sent; the count on the reports
  queue is the signal. The page opens on the pending flags; the reviewed and
  dismissed history is a tab away. Each state is read whole: the history grows
  daily, so `fetchParkNpsAlerts` walks the queue by keyset on `id` (no 200-row
  cap in the RPC, no cut at `db.max-rows`), puts it back in queue order
  (`parks/nps_alert_queue.ts`) and fails on a walk that ends short.
- **Reopening** (issue #1647, decisions § 3207, migration `20280422140000`).
  *Close course* ties the closure to its alert (`park_course_alert_closures`,
  through `private.link_park_course_alert_closure`, which anything that later
  closes a course for an alert must also call) and takes an optional *Opens
  again on* day, the first open day on the park's calendar. After each park's
  read the sweep calls `settle_park_alert_closures`, which reopens the course
  when the alert is over: NPS has not listed it for three days and three
  complete reads (longer than a weekend, when an alert taken down by mistake
  has nobody at the park to put it back), or the recorded day has come. That
  day is dropped the moment the alert's stored text changes (a trigger), since
  it was read from the old text. The sweep hands over the text of every alert
  it read, so a change is seen even when the alert no longer names the course;
  the alert goes back to *To review*, where marking it reviewed takes the new
  day, or none, which keeps the course closed until the alert ends. A listed
  alert the sweep could not read may have changed, so the day waits. A failed
  request is not settled at all, and an answer that lists nothing, lists fewer alerts than its own total or
  holds an entry with no id only says which alerts are up, never that one is
  over. A park with no alerts of its own counts as read when the same answer
  listed another park's. The course stays closed while any other alert on it
  stands (one an admin dismissed does not count), it is in a season, a report
  waits on it or was open when it closed, an operator had marked it seasonal
  with no dates, or anyone or anything has closed or reopened it since. A
  closure made from `/admin/reports`, by the failing-runs sweep or by the
  catalogue is never tied to an alert, so it is never touched. The reopening is
  in the status history with no actor and the alert's title as its reason.
  Closed courses waiting on an alert stay in the sweep
  (`park_alert_watch_targets`), so a second alert on one is flagged. Gated on
  the `park_course_alert_reopen` flag, off: until it is on, the sweep records
  the day it would have reopened the course (`ready_at`) and leaves it closed.
- **Forest Service site status** (`park-closures-sweep/usfs.ts`, issue #1647,
  decisions § 3287, migration `20280607100000`): the same daily sweep reads
  the Forest Service's public Recreation Opportunities layer for each active
  `usfs` park, through the shared source shape in `source.ts`. A recreation
  area near the park that is marked closed is matched by the same course-name
  and trail rules, and when it is the park's own site (its name stands in the
  park's name) every course of the park is flagged `park_wide`. Flags sit in
  the same queue with ids `usfs-recarea-<id>`; the source never closes a
  course, and a failed or malformed read records nothing. A course an admin
  closes from one of its flags stays in the read and is reopened by the same
  settle step as an NPS one, under the same `park_course_alert_reopen` flag.
  It runs after the NPS half, in the time that half left. Off until
  the `park_closures_usfs_sites` flag is on. Detail in
  [park_closure_feeds.md](park_closure_feeds.md#built-forest-service-site-status-2026-12-24).
- **What the jobs did** at `/admin/park-alerts/activity` (web, admins; linked
  from `/admin/park-alerts`), over 7, 30, 90 or 365 days: every status change
  with no actor, with its source (an alert, failing runs, a season), note and
  alert link (the address in a sweep closure's note is never printed, and is
  the link only when the change is tied to no alert, decisions § 3361); the closures and the reopenings held back by their flags (each
  would-be closure with its alert, its course and the trail the alert closes,
  decisions § 3344), with a line saying whether each flag is on; and the
  alerts first seen
  in the period by where they stand. *Unclear* is a waiting alert that names
  neither the course nor a trail it walks for certain (any `match` but `named`
  and `trail`). An alert counts once per course it may affect. Read whole
  through `admin_park_alert_activity`.
- **Fail closed:** with `NPS_API_KEY` unset the function asks NPS nothing,
  records nothing, logs why and answers `{ "configured": false }`; with its
  Vault URL unset the schedule calls nothing.

## Loading courses

A course needs a route owned by an official publisher, which no migration can
create, and reviewed geometry, so real courses are not a migration. The
geometry is built and reviewed under `scripts/parks/` (its README has the
pipeline), and **every backend release loads it**: the "Sync production state"
step of `release-backend.yml` runs last, after the migrations and the Edge
Functions, and calls
`private.load_park_catalogue` (migration `20271126002425`, made idempotent by
`20271127002429` and last replaced by `20280101001431`; decisions § 2425,
§ 2429) once per committed
`scripts/parks/catalogue/<region>/<park>/manifest.json`. The club is
committed in `scripts/parks/publisher.json` (slug, with its id as a
cross-check); the author is resolved at run time by
`private.resolve_club_publisher` (migration `20271127100001`) as the club's
active owner, else its earliest-joined active admin, so a change of club
ownership never breaks a release. Only the service role can execute either
function. Nobody runs SQL in production to ship a course: merge the built
park, then publish a `backend@*` release.

The function refuses unless the author is an active owner or admin of the
verified, public club (`private.is_official_publisher`). In one transaction it
upserts the park by slug, with its centroid and bounding box taken from every
course line, and per course, keyed by park and course slug, the catalogue
segment, the `park_courses` row and the public official route. A re-run updates
all three in place, so their ids and every effort survive changed geometry; a
course whose route was deleted gets a new one. Every write is guarded by a
comparison with what is stored, so a course that already matches the manifest
writes nothing and reports `unchanged`, which is what makes the load safe on
every release. A course of the park the manifest no longer names is set
`status = 'closed'` with the note "Removed from the park catalogue.", never
deleted, so its segment and efforts stay; it is reported `closed` on the load
that closes it and not again. If the manifest names it again it reopens
(`updated`). Any other status, an operator's closure included, is never
written, and `is_active` is never written. The manifest's attribution goes to
`park_courses.attribution` and each course's laps to `park_courses.laps`; no
description carries the credit (decisions § 2438), and the first sync after
that change reports every earlier course `updated`, with no backfill. The
segment's start and end lines follow the manifest: an end the course carries a
curated `start_gate` / `end_gate` for is written as a curator line, on insert
and on every re-load (the build emits one where the derived line would face
more than 10 degrees off the course, decisions § 2424), and every other end is
written source `derived`, so the gates trigger derives it from the new line and
a curated line the manifest has dropped goes back to the derived one. For a
loaded course the manifest is the record: a line placed by hand is replaced by
the next load. It returns one row per course: slug, the
three ids, `created`, `updated`, `unchanged` or `closed`, and the backfill job.
With the backfill flag (the release sync always passes it) a backfill is queued
only for a `created` course or one whose matching geometry changed: the line,
a start or end line, or the checkpoints. A name, description, difficulty or
source change queues none, because every run would score the same.

Race courses (`race_courses` in the manifest, the Swift Creek 5K to 50K) load
as standing park courses with calendar-year boards, not as self-timed races.
Each is a `loop` course, because its start and finish are one line on the
lead-in: the start line faces out along the lead-in and the end line faces
back in (on the 10K both are curated, its line sitting 14 m before a bend), and every complete lap is timed with the fastest counting
(decisions § 2465). Its route carries the race distance as `official_distance_m`.
A linear race course on a rail trail (the Virginia Capital Trail's, decisions
§ 2581) loads as `point_to_point`, with separate start and finish lines, or
`out_and_back`, with one line at the start and its checkpoints on the way out
only, the last on the turn (the way back passes the same places, so a second
set would overlap the first). Neither has `laps`.
The race distances run from `5k` (with `15k` between `10k` and the half, for linear trails shorter than a half; decisions § 2943) to the ultra distances `50k`, `50mi`
(80,467.2 m) and `100k` (decisions § 2593); a 50 mile or 100K course is
expected to be a linear one on a long rail trail. The database stores only
the metres, so a new distance needs no migration.

On a local stack, `bin/seed-demo.sh` runs the same load over every committed park, staged ones too, as a local copy of the official club it creates (owned by `runner@test.com`); `scripts/parks/local_load.mjs` prints that SQL (decisions § 2590).

Shipping a park, or a change to one:

1. Build and review it under `scripts/parks/` and merge it. The official club
   (`threkir`) is committed in `scripts/parks/publisher.json`; the sync picks
   its active owner (else its earliest-joined active admin) as the author when
   it runs. It fails, rolled back, only when the club is not the committed id,
   is not verified, public and visible, or has no active owner or admin. A
   change of owner re-authors the official routes to the new account on the
   next release (`updated`, with no backfill), which keeps them official.
2. Preview it, optionally: run the Release Backend workflow by hand
   (`workflow_dispatch`) with `dry_run` left on. It runs only the sync, behind
   the `production` environment approval, and rolls every stage back after
   printing each course's action to the step summary.
3. Publish a `backend@*` release. After the migrations and functions, "Sync production
   state" loads every committed park, queues the backfills a created or
   redrawn course needs (existing runs show on its boards the day it opens; see
   *Matching*), and writes a created / updated / unchanged / closed table per
   course to the job summary. A dispatch with `dry_run` off does the same
   without a release, from `main` only.
4. Check each new course page and its GPX export for the attribution (the
   pre-deploy checklist below).

Fallback, only if the workflow cannot run: `node scripts/parks/sync.mjs >
sync.sql` prints the same transaction (`--dry-run` ends it in a rollback), to
run with `psql` on the service-role connection. `node scripts/parks/load.mjs
<park dir> --club-id … --author-id … [--enqueue-backfill]` still prints one
park's single call.

**Staged parks and the go-live gate** (decisions § 2460, § 2600). Committing a
park under `scripts/parks/catalogue/` would otherwise load it on the next
`backend@*` release, so every built `manifest.json` carries a `release`, and
the build derives it from the go-live gate (`scripts/parks/lib/golive_gate.mjs`)
rather than from anything a person writes:

```json
"release": { "status": "live" }
"release": { "status": "live", "held": [{ "course": "<slug>", "reason": "Go-live gate failed: <checks>. ..." }] }
"release": { "status": "staged", "reason": "Go-live gate failed: <course>: <checks>; ... Details in the manifest gate_failures." }
```

`park.json` carries no release (the build refuses one). Staging is per course
(decisions § 2602): a park is `live` when every course passes every check,
`live` with `held` courses when some pass, and `staged` when none pass or a
park-wide check (`join_gap`) fails. Each course's manifest entry lists its
`gate_failures` (check and detail) and `gate.park_failures` the park-wide ones.
A held course never reaches the load: the sync leaves it out of the payload's
`courses` and names it in the payload's `held`, which `load_park_catalogue`
reads so it never closes a held course by its absence (migration
`20280107011432`). So a course that was never loaded and fails is never
created and is reported `staged`, and a course already loaded that later
fails (or whose gate data goes missing) stays loaded exactly as it was and is
reported `held_live`, as § 2460 requires. The park's centroid and bounding box
are computed from the courses it loads.
A check whose data is missing fails (`source_data`), so a gap can only keep a
park out. The checks and their limits (`GATE_VERSION` 5):

| Check | A course fails when | Why this limit |
|---|---|---|
| `source_data` | the snapshot has no `road_crossings`, `rail_crossings` or `course_ends`, or none of its `course_ends` lies within 10 m of a start or finish; for the park, a `trail_review.joins` entry whose snapshot has no `join_roads` fetched for it | Fail closed: without the data the other checks cannot run |
| `foot_access` | its line walks a way OSM closes to people on foot (`foot=no/private`, `access=no/private` without a foot override, `informal=yes`, an unconfirmed bare cycleway, a mountain-bike-only trail) | The owner's rule: build unless OSM explicitly forbids foot. A bike-designated way with no foot tag stays a warning (§ 2593) |
| `major_road_crossing` | it crosses a motorway or trunk road (or a ramp of one) at grade, or a primary road at grade with no traffic signal on or within 15 m of the crossing | The route guide's own crossing rule (§ 2594) with OSM's road class; see § 2600 for the measured cases |
| `rail_crossing` | it crosses a running line (`rail`, `light_rail`, `narrow_gauge` or `preserved`) that is not a siding, yard or spur (`service=*`) and whose `usage` is `main` or unset, at grade, on a node OSM maps as no crossing (neither `railway=crossing` nor `railway=level_crossing`) | A runner is sent across the tracks only where someone mapped a crossing for people; an unknown line counts as main; a marked branch, industrial or tourist line, or a mapped crossing, is the route guide's `rail` step alone (§ 2827) |
| `road_connector` | one stretch along a road connector runs over 250 m | `ROAD_CONNECTOR_MAX_M` (§ 2592) |
| `road_share` | road stretches make up over 15 % of the course | The longest committed share is Cold Harbor's 10.1 % a lap |
| `join_gap` (park) | a `trail_review.joins` entry spans over 10 m, or a motor road (any class, named or not, open to motors, not on a bridge or in a tunnel) runs across its step between its two nodes; a `trail_review.land_manager_connectors` entry names no layer and feature or its line was not fetched, runs over 250 m, has an end node over 10 m from the cited line, or has a motor road across it; a `land_manager_realignments` entry has no fetched line, an end node over 10 m from the line, an OSM name not the line's trail name with no cited alias, a cited stretch over 25 % longer or shorter than the OSM one, a stretch over 1 km, a dropped junction (an inner node another way, the way itself, a join, a connector or a course pin uses), or a motor road across it | `JOIN_MAX_M` (§ 2592); a road across the step touches no course node, so no crossing read can see it (§ 2817); `LAND_MANAGER_CONNECTOR_MAX_M` and `ON_LINE_MAX_M` (§ 2863); `REALIGNMENT_LENGTH_TOLERANCE` and `REALIGNMENT_MAX_M` (§ 2871) |
| `join_gap` (course) | the course runs over 250 m on land-manager connectors in one go (two chained at a node, or one walked out and back, count as one stretch), over 1 km in one go on the land manager's line with a realigned stretch in it (adjacent realignments, or one chained to a connector, count as one stretch), or connectors and realigned stretches together make up over 5 % of it | `LAND_MANAGER_CONNECTOR_MAX_M`, measured per stretch as `ROAD_CONNECTOR_MAX_M` is; `LAND_MANAGER_SHARE_MAX`: OSM sees nothing of a connector's ground (§ 2863), and a realigned stretch's line is the land manager's, not OSM's (§ 2871) |
| `lead_in` | a lapped race course's start line sits on a lead-in edge its lap also walks, under 10 m up the lead-in, or within 10 m of any part of the lap in a straight line; out-and-back and point-to-point races are exempt | `LEAD_IN_MIN_M`, a phone's GPS error: a start nearer the lap than that is on the lap to a recorded run (§ 2817) |
| `backtrack` | a lap (for a loop or point-to-point course, the whole course) re-runs over 15 % of ground it already covered; an out-and-back is exempt | The owner's 15 % per-lap cap (#1430) |
| `stub` | a lap (for a course with no laps, the whole course) runs out to a node and straight back for under 60 m each way | The route guide gives a turnaround step only from 60 m (`TURNAROUND_MIN_M`, § 2655), so a shorter stub is one a runner skips and runs short; § 2735 refused it at Cades Cove by hand. A longer out-and-back is a guide turnaround and counts toward `backtrack` (§ 2827) |
| `laps` | a 5K takes over 1 lap, a 10K over 2, a half over 3, a marathon or longer over 3 or a lap under 14 km | The owner's caps (#1430); a 5K keeps every lap near 5 km like the rest |
| `parking` | no public car park lies within 800 m of the start, or of a point-to-point's finish. A car park (OSM `amenity=parking`) is public unless its `access` is `private`, `no`, `customers`, `delivery` or `employees`, or it lies inside grounds that serve their own (a school, college, university, kindergarten, hospital, clinic, prison or place of worship; a zoo or theme park; military, industrial, residential or retail land; or an area whose `access` refuses the public) and is not itself `access=yes`, `permissive` or `fee=yes`. Grounds that also hold the course end are ignored for it | Every course must be reachable; see § 2600, § 2819 |
| `end_runout` | the 30 m behind the start or past the finish comes within 3 m of a motor road's centre line | `lib/road_proximity.mjs`, the rule `course_end_roads.mjs` printed for review (PR #1435) |

A spec the build cannot build at all (a way missing from the snapshot, a traced
distance over 5 % off the published one, a way `trail_review` has not
designated, a designated way `motorRoadClass` counts as a road (a road open to
public motor traffic belongs in `road_connectors`; decisions § 2826), a parkrun
or parkwalk string) is still a build refusal: that is a
spec to fix, not a park to stage. `course_ends` comes from
`fetch_snapshot.mjs --course-ends-only` (one Overpass query a park: of the car
parks within 1.5 km, the three nearest of any access and the three nearest the
public may use (decisions § 2744), each with the grounds it lies inside
(`inside`, decisions § 2819), and the motor roads within 60 m of each end of
the built lines). A car park fetched before the grounds were has no `inside`
and is judged by its `access` alone until the park is refetched.
Every Overpass query fails over between public instances (`lib/overpass.mjs`,
`PARKS_OVERPASS_URL` to override, decisions § 2661), and `road_crossings` and
`course_ends` record which instance answered (`overpass_endpoint`) and its OSM
data date (`osm_base`).

The release sync validates every park, staged ones included, but calls the
load only for live parks; each course of a staged park and each held course is
a `staged` row (or `held_live`, when it is already loaded and open) in the
step summary and the dry run, and the summary's note names it and its reason. The stage SQL carries a staged park's slugs and nothing else.
`load.mjs` refuses a staged park. Staging holds a park out; it does not close
one that is already loaded (close it by dropping it from its manifest, or from
`/admin/reports`), and a loaded park the gate stages keeps its live courses as
they were until it passes again. A course unstages by passing the gate: fix
what its `gate_failures` name, rebuild, commit, and publish a `backend@*`
release (preview it first with a `dry_run` dispatch: the course moves from
`staged` to `created`, or from `held_live` to `updated` or `unchanged`).

Every held course, and every course scouted and never built because it would
fail a check, has an entry in the waits record (issue #1648, decisions
§ 3098): `scripts/parks/catalogue/<region>/<park>/waits.json` in the park's
folder, or `scripts/parks/unbuilt_parks.json` for a scouted park with no
folder yet (Pole Green Park, Bryan Park). An entry has a stable `id`, the
built `course` slug or `null`, the gate `checks` it fails, a `reason`, the day
it was `recorded_at`, its `source` (an issue or decision number) and
`cleared_at`, set on the day the course goes live. The manifest stays the
authority on what a built course fails; the record adds what the build cannot
know. To add an entry, copy a neighbour's and fill the fields
(`scripts/parks/README.md` § Held and unbuilt courses has the field table);
`scripts/parks/lib/course_waits.test.mjs`, in CI's globbed parks suites, fails
when a held course has no open entry, when an open entry names a course that
is now live, when an entry's checks are not the manifest's or not ones the
gate emits, and when an unbuilt park's entry outlives its folder being added.
`node scripts/parks/list_waits.mjs [--region <region>] [--park <slug>]` prints
every open wait across the catalogue as JSON, which the weekly re-check below
reads. A park's `manifest.json` or `waits.json` that cannot be read or parsed
is one of the problems it prints before exiting 1, and so is an
`unbuilt_parks.json`, that one whatever the narrowing; a problem
with one of that file's entries is printed only when `--region` and `--park`
take its park. The record
holds 37 held courses in 12 parks and 5 unbuilt ones (the Twin Lakes and
Grayson Highlands halves, the Pole Green 5 km and 10 km, the Bryan Park 5 km).

**The weekly re-check** (issue #1648, decisions § 3104, § 3134 and § 3139). The **Park
courses re-check** workflow (`.github/workflows/parks-recheck.yml`, Mondays
07:17 UTC and by hand) runs `scripts/parks/recheck.mjs`, which takes the
parks with a live failure already on record, then a window of the parks with
a built, held course from the waits record, then a window of the parks with
no held course, and, one park at a time, copies the
park to a temporary folder, re-fetches its snapshot there with
`fetch_snapshot.mjs` (the full fetch, then `--course-ends-only` once the
manifest is rebuilt), rebuilds and compares the gate's verdict with the
committed manifest. Each course of a rechecked park is one of three things:

- **Newly passes**: it was held, or its park staged, and the fresh build
  loads it. The run writes the rebuilt park (snapshot, manifest, GeoJSON) and
  sets `cleared_at` on its wait. A course of the same park that is still held
  on other checks gets those checks in its wait, since the guard compares
  them; its `reason` is left for a person to reword.
- **Still held**: nothing is written, however much the snapshot moved. A
  park is only rewritten when a wait clears.
- **A live course that would now fail** (a trail deleted or retagged, or a
  build the fresh snapshot refuses): the course stays live and none of its
  park's files are written, not even for another course of that park that
  now passes. It is recorded in `scripts/parks/recheck_live_failures.json`
  (region, park, course, checks, details, the day first seen), which exists
  only while one fails, and listed in the pull request under **Live courses
  that would now fail**. A failure already recorded on the same checks
  changes nothing, so it is raised once, not weekly; the entry goes when the
  course passes a later run over its park. Every run takes the parks named
  in that record first (decisions § 3139), up to 5 of them
  (`max_recorded_parks`; 0 takes none; past the cap they rotate by the week),
  on top of the two windows below and without moving either, so a failure
  the map has since fixed clears on the next run and one that lasts is
  confirmed weekly at no cost to the repository. A park taken first is
  visited once even when its window takes it too. The record a run reads is
  the one on the branch it runs from: the failure counts from the first run
  after its report pull request merges, and while that pull request is open
  the park waits for its turn or a manual run with `park` set to it. An
  entry for a park whose folder is gone cannot be rebuilt and has no course
  left to fail: the run removes it from the record, which is a change, so it
  reaches the default branch in the run's pull request, and the summary
  names the park under **Not visited**. A run narrowed with `park` does the
  same for every such entry, whichever park it names: the narrowing decides
  which parks are rebuilt, and an entry of another park that still exists is
  left as it is.

When a park was written or that record changed, the run opens one **draft**
pull request from a `parks-recheck/<run id>` branch with those files and the
report as its body. Mark it ready for review to start CI: a pull request
opened with the workflow's own token starts no workflow runs, and a draft's
gate is red by design. Merging it and publishing a `backend@*` release loads
the cleared courses. When nothing changed the run writes nothing and opens
nothing; its report is in the run summary and the `parks-recheck` artifact
(`report.json`, `report.md`). Merge or close a re-check pull request before
its parks come round again, or the next run over them opens a second one.

A run takes two windows, each with its own cap, so the parks with a held
course keep every one of their places: 5 of the parks with a held course
(`max_parks` on a manual run), then 10 of the parks with none
(`max_live_parks`; 0 takes none), whose courses are all live and are rebuilt
only to find one that would now fail. A park is in exactly one of the two
lists, and changes list when its last wait clears or its first is recorded.
Each park costs one OSM API request per way, at most five Overpass queries,
and elevation requests only for nodes that moved, all through the fetcher's
own retries and Overpass failover; parks run one after another, and two runs
never overlap. Each window moves through its sorted list by one cap each
week and wraps, so 12 parks with a held course are all reached in three
weeks and 119 with none in twelve. Nothing is stored between runs (decisions
§ 3134): the week number is the whole of the rotation's state, because a
recorded last-checked date would make every run a change to the repository,
and a run that finds nothing writes nothing. The price is that a window's
position shifts when a park joins or leaves its list, so those bounds hold
while a list stays the same and a park can wait longer across a change. A
park whose fetch fails is a skipped park: it is
named in the report under **Parks the run could not fetch**, is never read
as a course that would now fail, keeps any live failure already recorded
for it, and is taken again when its turn returns; the
run is red only when every park failed. Unbuilt courses are not rechecked:
there is no spec to rebuild until one is scouted, so the report lists them as
waiting. To run it by hand, dispatch the workflow from `main` (optionally
`park` = `<region>/<slug>` for one park). The smallest run is one park:
either `park` set to a park with a held course, or `max_parks` 1 with
`max_live_parks` 0 and `max_recorded_parks` 0, which takes this week's first
park with a held course and nothing else; that is the run to start with,
since the workflow has not yet run against the real services. Every run's
summary (and `report.md`) ends with **This run**: each park visited, in
order, with the reason it was taken, the seconds it took and what was found,
then the parks left out and why (past a cap, no catalogue folder, unbuilt,
or narrowed out by `park`). The summary is written even when every park
failed to fetch. The 150-minute timeout and the caps of 5, 10 and 5 are
estimates until those seconds exist: revise them from the first runs. The
script can be run locally with
`node scripts/parks/recheck.mjs --report-json <file> --report-md <file>
[--max-parks <n>] [--max-live-parks <n>] [--max-recorded-parks <n>]
[--park <region>/<slug>]`; it calls the public map services and writes the
catalogue in place, so keep the caps small and review the diff. The first pull request needs the repository setting that lets Actions
open pull requests (an owner step, [deployment.md](../ops/deployment.md), Scheduled park re-check).

**The weekly closure dates check** (issue #1647, decisions § 3206). The **Park
closure dates** workflow (`.github/workflows/parks-closure-dates.yml`,
Wednesdays 07:43 UTC and by hand) runs `scripts/parks/closure_dates.mjs`. It
lists the dated closures in the committed specs that need a fresh look, in
this order: no reopening date; a reopening date that has passed (the park's
own calendar day); one within 45 days; a yearly season last checked 180 days
ago or more, or starting within 45 days; then one-off closures that reopen
later, since those dates move too. It re-reads each closure's `source_urls`
and gives one of four answers:

- **Agrees**: a sentence naming the trail states the spec's own date, or, for
  a closure with no date, says there is none yet.
- **Moved**: the sentences that can be read state one new date, in full and in
  the future, for the closure's first-named trail. Only this edits a spec.
- **For a person**: everything else it read. No year, "until" a day (which may
  or may not be the last closed day), a hedge ("could", "by", "delayed"), only
  a section, a campground or another trail, two dates, or silence.
- **Not checked**: nothing usable was found and a source could not be read (an
  error, a PDF, a page drawn by script, robots.txt). Never read as agreeing.

When a date moved, the run sets that closure's `reopens_on`, rebuilds the park
offline, refuses if anything but closure dates changed, and opens one
**draft** pull request from a `parks-closure-dates/<run id>` branch quoting
the sentence. Nothing opens or closes until a person merges it and a
`backend@*` release loads it. Read the sentence on its page first, and correct
the entry's `closure` text and `checked_at`, which the job leaves alone. While
one of these pull requests is open a later run opens no second one; a proposal
closed without merging comes back the next week for as long as the page still
says it. Everything else is in the run summary and the `parks-closure-dates`
artifact, and is not raised anywhere else. The run is red when every source
failed or no proposed date could be written.

It reads the pages through the client it shares with the closure page check
(see *Reading park websites* below). A cited page that now redirects to
another page is not checked: put the new address in the spec. Page text is
only matched, never run: it reaches the pull request shortened, inside code
spans, and never a command.

The fixture park in `seed.sql` is fictional and exists only so local and CI
stacks have something to render.


### Closure pages of parks with no feed

The **Park closure pages** workflow (`.github/workflows/parks-closure-pages.yml`,
11:43 UTC daily and by hand, optionally with `park` = `<region>/<slug>`) runs
`scripts/parks/watch_closure_pages.mjs` (issue #1647, decisions § 3205). It
covers every live park that is not an NPS park: 56 parks and about 100 pages
on 2026-12-23. **It opens and closes nothing.** It tells a person that a
notice changed.

- **Pages.** A park's `website_url` and every page its `trail_review` cites
  (`source_urls`, and those of its seasonal closures), less map data, PDFs,
  archives and booking sites. A Forest Service page adds its forest's
  `/alerts` page. A site with a closures page of its own is read there alone.
- **What is compared.** For a Virginia State Parks page, its `#alert` box and
  the closure lines of the "know before you go" box beside it. For a page
  whose address says closures, detours, alerts or trail status, all of its
  main text. For any other page, only the lines that speak of a closure.
  Menus, footers, scripts, save dates ("Last updated ..."), a line that is
  only a temperature, tokens, letter case, punctuation and order are ignored;
  a date inside a notice is not. A
  notice that a general page splits over several lines is only seen in the
  lines that hold a closure word.
- **Baseline.** `closure_pages.json` in the park's catalogue folder: per page,
  a fingerprint and a short quote of each notice, the day it was read, and the
  validators for a conditional request. Nothing loads it into the database.
- **When something changed** the run opens one **draft** pull request with the
  new baselines and a report: each park, the page's link, and up to three
  quotes of what it now says and no longer says. Look at each notice; if it
  shuts a trail a course walks, date it in `trail_review.seasonal_closures`
  and rebuild the park on the same branch; then mark the pull request ready
  and merge. **Merging is what updates the baseline**, so an unread change
  stays flagged. While one is open, a run that finds something else adds its
  report as a comment and leaves the branch alone; whatever the branch does
  not hold is flagged again after the merge.
- **The first run** has no baselines, so its pull request lists every page
  under **Read for the first time**. Check those against the specs once: they
  are what changed since each park was built.
- **Not checked** is never "unchanged". A site that refuses (HTTP 401, 403 or
  451), robots.txt that disallows the page, a page that moved or is gone, a
  missing alert box, and a page with no readable text are recorded on the
  baseline and raised once, with the notices last read kept; every later
  run's report still lists them under **Still not checked**. A moved or
  missing page needs its new address in the spec. A timeout, a dead host name,
  HTTP 429 or a 5xx is only listed, and the next run tries again.
- **Raised again.** A page that moves or goes after a run has read it since
  the last time is raised again. So is any page, whatever the reason, that no
  run has read for 28 days, once per unbroken spell: that is how a page that
  always answers 500 reaches a person, and a site that refuses every other day
  does not come back each time.
- **History.** The day each page was last read and the first day of its
  failures since are in `history.json` in the run's `closure-pages` artifact,
  which the next run downloads. They change daily, so they are not in the
  baseline, which moves only when a pull request merges. With no earlier
  artifact (kept 90 days) the 28 days start again: a page is raised later,
  never forgotten.
- **Manners.** See *Reading park websites* below.
- **Safety.** Page text is data: it is reduced to plain text, quoted in code
  spans, and passed to `gh` only as a file. The job that reads the sites has a
  read-only token.

By hand, on one park, writing nothing to the catalogue:

```sh
node scripts/parks/watch_closure_pages.mjs --dry-run --report-json "$TMPDIR/pages.json" --report-md "$TMPDIR/pages.md" --park us-va/douthat
```

### Reading park websites

The closure page check and the weekly closure dates check read other people's
websites through one client, `scripts/parks/lib/page_client.mjs`, and turn a
page into text with one scanner, `lib/page_text.mjs` (decisions § 3205 and
§ 3206). A new job that reads a park website uses them too.

- One request at a time, 5 seconds between two to one host, or the host's own
  `Crawl-delay`. A host that asks for more than 30 seconds is not read.
- robots.txt is read first. A page it disallows is not requested, and no page
  is when the file itself answers 429 or 5xx, or is over 500 KB.
- One 30-second deadline covers the answer and its body, and a body stops at
  3 MB. Nothing is retried within a run.
- Only public https hosts are asked, with no port and no login, checked at
  every hop. A redirect is followed only to the same page (http to https,
  `www.`, a trailing slash, letter case); any other means the page moved.
- Each job has its own user agent (`park-closure-page-check`,
  `park-closure-dates`), which names no project, person or address, so a site
  can refuse one by name.

The two jobs read the text differently on purpose. The closure page check
compares a page with itself, so menus, footers and controls are left out. The
closure dates check looks for one sentence wherever it is, so it takes them
all, the title included, and ends a line at a line break.

### Land-manager connectors

Where OSM leaves a trail broken by more than a join may close (`JOIN_MAX_M`,
10 m), and the land manager's own trail layer draws the trail continuous
across the gap, the park may cross it on that layer's line instead of waiting
for the path to be mapped (decisions § 2863). OSM is never edited from here.

- **Spec.** `trail_review.land_manager_connectors`: a list of `{ nodes: [a, b],
  layer_url, feature_id, reason }`, the two OSM nodes either side of the gap,
  the ArcGIS FeatureServer layer (the NPS Public Trails layer,
  `NPS_PUBLIC_TRAILS_URL`, or a USFS or state equivalent) and the feature the
  trail is drawn on, and why. Code: `scripts/parks/lib/land_manager_connectors.mjs`.
- **Snapshot.** `fetch_snapshot.mjs` (or `--land-manager-lines-only`) writes
  each cited feature's line to `land_manager_lines`, keyed
  `<layer url>#<feature id>`, with its trail name and `queried_at` date, and
  fetches the motor roads around each connector into `join_roads`.
- **Geometry.** The build draws the connector from node `a`, along the cited
  line between the points nearest each node, to node `b`: the land manager's
  shape, never a straight step. Its inner nodes get negative ids and an
  elevation interpolated between the two end nodes. The scout, given the park
  folder, adds the connectors to its network.
- **Gate.** The park stages on `join_gap` for a connector with no source or no
  fetched line, one over 250 m (`LAND_MANAGER_CONNECTOR_MAX_M`, the same bound
  as a road connector: a connector links mapped trail, it does not stand in for
  a whole trail), one whose end node lies over 10 m from the cited line
  (`ON_LINE_MAX_M`, a phone's GPS error), or one a motor road crosses; on
  `source_data` when its `join_roads` were not fetched; and a course stages on
  `join_gap` when it runs over 250 m on connectors in one go (consecutive
  connector edges in its walked sequence are one stretch, as a road
  connector's are, so two connectors chained at a node cannot together bridge
  what neither may alone), or when connectors make up over 5 % of it (`LAND_MANAGER_SHARE_MAX`,
  a third of `ROAD_SHARE_MAX`, because OSM sees nothing of a connector's
  ground: no surface, access, crossing or stream).
- **Manifest, payload, guide.** Each course lists the connectors it walks as
  `land_manager_connectors` (nodes, length, layer, feature), its `source_ref`
  cites `land_manager/<layer url>#<feature id>` after its OSM ways, and the
  route guide reads the connector as the trail the layer names.

### Land-manager realignments

Where OSM maps a trail but draws a stretch of it off the land manager's line,
the park may walk that stretch on the land manager's line instead (decisions
§ 2871). It never bridges a gap: both ends are nodes of the named OSM way, and
the stretch replaces that way's own geometry between them.

- **Spec.** `trail_review.land_manager_realignments`: a list of `{ way, nodes:
  [a, b], layer_url, feature_id, reason, name_alias_source? }`, the OSM way,
  two of its nodes, the cited layer and feature, why, and (only when the OSM
  name and the layer's trail name differ) the https URL that documents the
  alias. The cited line is fetched into `land_manager_lines` and the motor
  roads around the stretch into `join_roads`, as for a connector.
- **Geometry.** The build walks the cited line between the points nearest the
  two nodes under the OSM way's id and tags, and keeps the OSM way's pieces
  outside the stretch, so distance, checkpoints, the route guide and the
  GeoJSON follow the land manager's line and the course still cites the OSM
  way. The drawn points take their elevation from the OSM stretch at the same
  fraction of its length.
- **Gate** (`join_gap`). The park stages for a realignment with no fetched
  line; an end node over 10 m from the line (`ON_LINE_MAX_M`); an OSM name
  that is not the line's trail name (case, punctuation and a trailing "Trail"
  ignored) with no `name_alias_source`; a cited stretch more than 25 % longer
  or shorter than the OSM one (`REALIGNMENT_LENGTH_TOLERANCE`: past that the
  two sources disagree about the trail's shape, not its place); a stretch over
  1 km (`REALIGNMENT_MAX_M`); an inner node used anywhere else (another
  way, the way itself passing it twice, a join or connector end, a course
  start or via pin: end the realignment there instead); or a motor road
  across it (`source_data` when its `join_roads` were not fetched). The build
  refuses a spec end the way passes twice (a closed or self-touching way). A
  realignment is not held to the 250 m connector cap, because OSM maps its
  ground, but a course stages on `join_gap` when it runs over 1 km in one go
  on the land manager's line with a realigned stretch in it (two realignments
  sharing an end node, or one chained to a connector, are one stretch); its
  metres count with connectors toward the course's 5 % `LAND_MANAGER_SHARE_MAX`.
- **Manifest.** Each course lists the stretches it walks as
  `land_manager_realignments` (way, nodes, both lengths, layer, feature), its
  `source_ref` cites `land_manager/<layer url>#<feature id>`, and the
  attribution credits the land manager for realigned trail.

## Line survey

A course line traced from OSM can sit metres off the ground (Cold Harbor's
5 km, 2026-12-08), and the runs recorded on a course show where. The rule all
of this follows, in one place: public runs only, five distinct runners per
station, a stretch flagged at a median offset of 4 m or more with a spread of
6 m or less held for 50 m, and OpenStreetMap fixed first (decisions § 2941). Issue
[#1588](https://github.com/jaredhoward-dev/threkir/issues/1588) measures
rather than corrects: `Survey` in
`apps/job_worker/internal/linesurvey/survey.go` walks a line in 10 m
stations and gives, per station, the distinct runners, the median sideways
offset (negative left, positive right of the drawn direction) and its
interquartile range, over one track per runner with fixes reported worse than
15 m dropped, fixes before the start or past the finish dropped (their distance
to the line is along the course, not across it) and a revisited stretch (a lap,
a lead-in run back) folded onto its first pass; `node scripts/parks/survey_report.mjs` reads the pulled
aggregates in `scripts/parks/catalogue/<region>/<park>/line_survey.json` and
lists the stretches of 50 m or more where five or more runners agree, within
6 m of each other, that the ground is 4 m or more to one side, with a map
link to each ([scripts/parks/README.md § Line survey](../../scripts/parks/README.md#line-survey),
decisions § 2893). The helper lives in the job worker alone: only the
`course_line_survey` job calls it. The privacy review gates the flag.

The operator pulls the stored aggregates into those files with
`node scripts/parks/survey_pull.mjs [--dry-run] [--region us-va] [--park <slug>]`,
on the operator's machine, with `SUPABASE_DB_URL` and `SUPABASE_DB_PASSWORD`
in the environment (the connection the release's database steps use; the
password goes to `psql` as `PGPASSWORD` and is never printed or written). It
runs one read-only transaction, writes one `line_survey.json` per park and
nothing else, commits nothing and prints counts only. Only a survey filed
under the course's current line version and matcher version is written; one
measured on an earlier line or matcher is skipped and counted, and a park
whose file no longer has a current survey is rewritten with no courses. The
file carries no time of the pull, so a second pull with nothing new is no
diff. `--local` reads the local stack instead
([scripts/parks/README.md § Pulling the surveys](../../scripts/parks/README.md#pulling-the-surveys)).

The stored half is migrations `20280131120000`, `20280131120100` and
`20280131120200` (decisions § 2925):

- **Public runs only.** `course_line_survey_source(course)` hands the worker
  one run per runner, their most recent effort that counts on a board, and
  only where the owner made the run public. A private run is never read. The
  worker cuts the owner's privacy zones out of the track before measuring.
- **A floor of five.** A station is stored only with five or more distinct
  runners. `record_course_line_survey` drops a station under that, and the
  table's own CHECK (`runners >= 5`) refuses one from any other writer. A
  course is not queued at all until five runners qualify.
- **Aggregates only.** `park_course_line_surveys` holds, per course, matcher
  version, line version (the md5 of the stored polyline) and station: the
  runner count, the median offset, the spread and when it was surveyed. No run
  id, no user id, no fix. RLS is on with no policy and no client grant: anon
  and signed-in callers cannot read the table. The one client read is
  `park_course_line_spread(course)` (migration `20280202110000`, decisions
  § 2952): station and spread only, for the course's current line, behind the
  same flag, and for signed-in callers only (anon is refused, so no survey
  data reaches the logged-out surface). Nothing in the apps shows it; the run screen uses it to widen
  its off-course warning (below).
- **Flag off.** Job kind `course_line_survey` (payload `{course_id}`) is
  queued by the weekly `enqueue-course-line-surveys` cron (Monday 05:17 UTC,
  every open course) and by a new board-counted effort on a public run, an
  hour later, one queued job per course. All of it reads `private.feature_flags` `park_course_line_survey`,
  seeded off and off in `apps/backend/ops/prod_config.json`: with it off
  nothing is queued, the source returns null and the write stores nothing.
  Turning it on is the pre-deploy item below.

pgTAP `park_course_line_surveys_test.sql` pins the gate, the floor, the
one-run-per-runner public source and the grants.

### Off-course warning where GPS spreads wide

While a park course is timing, the phone's "You're off the course" warning
speaks at 35 m from the line (the checkpoint tolerance) and clears under
25 m. Where the survey measured a wide spread at a station (trees, a canyon),
the warning allows that much more there: both thresholds widen by the spread
(IQR) of the nearest surveyed station within 5 m along the line, capped at
15 m (`CourseLineSpread`, `kLiveCourseSpreadCapM` in
`live_course_timing.dart`). A stretch, or a course, with no station keeps the
35 m warning exactly. The run screen reads the spread
(`ApiClient.fetchParkCourseLineSpread`) once a course is followed, as an L4 effect: offline, a failed read or no survey leaves the
warning as it was. The runner is never drawn onto the line while within GPS
error of it: that would hide the very case the survey looks for (#1588).
Recording is phone-only, so there is no web twin; the watches' course timers
carry no off-course warning (decisions § 2952).

### Line corrections

A flagged stretch is fixed in OpenStreetMap first, then the snapshot is
re-fetched and the park rebuilt. Where the way cannot be fixed in time, the
course's spec may carry `line_corrections` (decisions § 2921,
[scripts/parks/README.md § Line corrections](../../scripts/parks/README.md#line-corrections)):
a list of `{ from_m, to_m, shift_m, reason, surveyed_on, runners }`.

- **Frame and sign.** `from_m` and `to_m` are metres along the course line as
  built without any correction, the line the survey measured. `shift_m` takes
  the survey's sign: negative to the left of the direction of travel, positive
  to the right.
- **What is accepted.** Only what the report would flag from five runners: a
  stretch of 50 m or more, a shift of 4 m to 15 m, `runners` of 5 or more, a
  reason and a survey date. The 15 m cap is the survey's own accuracy limit.
  Anything else fails the build, naming the course and the entry.
- **How it is applied** (`correctGround` in `scripts/parks/lib/line_corrections.mjs`).
  The course gets its own corrected copy of the snapshot's nodes and ways:
  the vertices in the range move sideways by the shift, exact between
  `from_m` and `to_m`, and the shift runs out over a taper of five times
  itself (10 m at least) on each side so the line never jumps. The builder
  then traces the course over that ground, so the cut to race distance, the
  measured distance and gain, the start and finish lines, the checkpoints,
  the route guide and the go-live gate all come from the corrected line.
- **Laps and out-and-backs.** A stretch run more than once is named on its
  first pass and every pass moves with it. A correction cannot move a node
  the line passes again on another path (a lead-in's junction with its loop,
  a closed loop's start and finish).
- **What it may not move.** A node of a `trail_review` join, a land-manager
  connector or a realigned stretch (the park-level gate checks read those
  from the snapshot, so with the refusal they see what every course runs),
  or a vertex where the line turns more than 120 degrees (a switchback
  cannot be carried the full shift on both legs). A course end moved more
  than 10 m from its fetched `course_ends` entry holds the course on
  `source_data` until the ends are fetched again.
- **Credit.** `geometry_source` stays `osm`; the course's manifest entry
  lists the applied corrections, and the park's `attribution` gains "some
  course lines adjusted using runs recorded on the course". The clients
  already show a park's `attribution` text wherever they credit its geometry
  (the course page, the share page, GPX and other exports), so no schema or
  client change carries it. The wording waits on the licence review on #1588.
- **Rebuilding and loading** (decisions § 2942). Whatever changed the line
  (an OpenStreetMap fix and re-fetch, or a correction), the rebuild derives
  everything from the line as it now runs: distance, gain, the
  published-distance check, start and finish lines, checkpoints (curated
  `checkpoint_at_m` metres are read along the new line), route guide and
  walk-in, and the go-live gate checks that same line. On the next backend
  release the catalogue sync loads it: `load_park_catalogue` reports the
  course `updated`, files it under a new line version, keeps its stored
  efforts, and queues one `segment_match` backfill for its segment, which
  re-scores each run and removes an effort the new line no longer times.
  This is not `catalogue_effort_rescore`, the owner-approved one-off
  re-score of every catalogue effort. Every run holding an effort on the
  course is re-scored whatever the distance the line moved: the backfill
  admits it by its effort, and the re-score adds the segments it holds an
  effort on to its candidates (`global_segments_held_by_run`, decisions
  § 2944), so an OpenStreetMap fix that moves a line any distance removes the
  efforts the new line no longer times. The 50 m pads still decide which runs
  holding no effort the backfill reads; a correction's 15 m cap sits inside
  them (pinned by `line_corrections.test.mjs` and
  `park_course_line_correction_rescore_test.sql`).

No committed course carries a correction: no survey has been pulled yet.

## SEO

A course's indexable page is `/share/course/<region>/<park>/<course>`, served
by the `share-entity` Lambda (seo.md's dynamic-but-public path, decisions
§ 2394). The key is the in-app URL's own three slugs; the in-app course page
canonicals onto it, and the sitemap lists every course
(`courseEntries`, in the `courses-<hex>` children of `/sitemap.xml`). Its head is canonical English (`share_course_meta.ts`):
"<course> at <park> — Threkir", a description with distance, shape, park and
region that says *time trial* and never *race* (a closed course says so), and
a `SportsActivityLocation` JSON-LD placed at the course start and contained
in its `Park`. A course with a walk to its start says so in the JSON-LD
`description` and the served body's text, between the summary and the route
guide (`buildCourseWalkInText`, decisions § 2932): the English catalogue's
sentence with the distance in metric, "Park in the car park, then walk 270 m
along the trail from where it begins to the start." The meta description, the
line a search result shows, stays the course in a sentence. A closed course
carries no walk, as it carries no guide.

The page names the course and its park and never a runner.
`share_course_lookup.ts` reads `park_courses` (with its `walk_in`, catalogue
geometry like the line itself) inner-joined to its park and catalogue segment
and nothing else; the boards stay signed-in only, behind a
link to the in-app course. The course map waits for an explicit consent tap.

`/parks` and the park pages are anon-allowed (`+layout.svelte`) but stay CSR
and out of the sitemap; a `/share/park/<region>/<park>` page is the same
pattern if search data says park pages are where people land.

## Attribution

Every course page shows the geometry credit once, under its map (web and mobile):
the course's `attribution` text when it has one, else the label for its
`geometry_source` (`courseCredit` in `lib/parks/park_labels.ts`), never as part
of the description. Every exported file carries it too, because OpenStreetMap's licence asks
for the credit on the exported work (decisions § 2395).
`courseAttribution` (the `park_courses` parity pair) maps `geometry_source` to
a credit the `route_gpx` pair writes into GPX `<metadata>`:

| Source | `<copyright author>` | Licence | `<link>` |
|---|---|---|---|
| `osm` | OpenStreetMap contributors | ODbL 1.0 | openstreetmap.org/copyright |
| `nps` | National Park Service | none claimed | nps.gov |
| `agency` | the park | none claimed | the park's `website_url` (https only) |
| `traced` | none (drawn by us) | none | the park's `website_url` |

A course that crosses a land-manager connector (decisions § 2863) keeps
`geometry_source` `osm`; its `source_ref` adds `land_manager/<layer url>#<feature id>`
for each connector after its OSM ways, and the park manifest's `attribution`
adds "trail connectors: the land manager's trail map, cited per course". The
NPS Public Trails layer is public domain, so no licence changes.

The `<desc>` carries one English sentence ("Course line © OpenStreetMap
contributors, available under the Open Database License (ODbL)."); KML gets
it as the Document description. Exports of a course's official route (web
route detail GPX / GPX + markers / KML and the roadbook GPX; mobile share as
GPX / GPX + markers / KML) look the course up by `route_id` first and refuse
the export with a message when that read fails on an official route (course
routes are official); any other route exports as before, so an offline export
is never blocked. The course page's own GPX
(web download, mobile share; hidden on a closed course) carries the line, one
`<wpt>` per checkpoint in order, and the credit.

## Help and Learn

The in-app help guide `park-courses` (linked from the course page on web and
mobile) covers checkpoints, seasons in the park's timezone and both boards,
and says that today a time is recorded when the run is opened on the web; the
Phase 1 lane updates that sentence. The public Learn page
`/learn/park-courses-how-timing-works` explains the same timing without
naming the scoring path, and ends on a "Find a park course" CTA to `/parks`.

## Collections

Phase 5 (decisions § 2404 / § 2405). Everything here counts completions, never
rank, and a closed course drops out of the "every" counts while it is closed.

- **Badges** (`achievement_tiers_met`, catalogue `social/badges.ts` ↔
  `badges.dart`): `park_courses` for distinct courses (1 / 5 / 10 / 25),
  `park_complete` for parks where every course not closed is done (1 / 3 / 10;
  only parks with two or more such courses), `park_passport` for regions where
  a course is done in every active park holding one (1 / 3 / 10; only regions
  with three or more such parks). Awarded by statement triggers on
  `global_segment_efforts` insert and on `park_courses` insert / update, so a
  course loaded or closed re-derives for runners already there. The award
  stores a count with `source_id` null, so a public badge names no course or
  park. Private runs count, as for every family.
- **Passport challenge**: the `park_courses` challenge metric counts distinct
  courses (not closed, active park) completed inside the window, optionally
  narrowed by `challenges.park_region_code` (`US-VA`). The yearly official
  passport ("Run 10 Virginia park courses in 2027") is published by the
  official catalogue, whose challenge items carry `park_region_code`
  (migration `20271214131301`; [official_content.md § The catalogue](official_content.md#the-catalogue)).
  It is not committed yet: only six Virginia courses are loaded, so a goal of
  ten could not be met. Add it once enough are. The create forms offer the
  metric without a region. A new effort re-checks the runner's open park challenges, and the
  daily sweep is the backstop.
- **Parks challenge** (issue #1586 S3, migration `20280130110000`, [decisions
  § 2903](../architecture/decisions.md)): the `parks` metric counts distinct
  park units (the `nps:<code>` / `park:<id>` key of § 2890), so five
  Yellowstone courses are one park; `challenges.park_collection_id` narrows
  either park metric to one collection's units under its course rule, and
  `park_region_code` is accepted on both. Every reader of a runner's park
  efforts (`achievement_tiers_met`, `park_collection_ticks_for`,
  `park_courses_challenge_value`, the boards) goes through
  `private.park_efforts_for`, so a tick, a badge and a challenge never
  disagree about a run. Both create forms offer `parks` and, on either park
  metric, a collection picker over the active `park_collections` rows
  (optional, absent when none is active or the read fails); the detail page
  carries "N of M parks" for a joined runner with a goal and the collection's
  title, linked to `/collections/<slug>` on web and plain text on mobile until
  S5 ships its screen; a list row names the collection where it would name
  the metric ([decisions § 2907](../architecture/decisions.md)).
- **Recap**: the year and month recaps carry `parkCourseCount` and
  `parkCount` (`recapParkSummary` in the `park_courses` pair) and show a
  park courses card when there are any; the owner's page also lists the parks
  run with a course count each. A published recap snapshot holds the two
  counts and no park.
- **Run detail chips**: the owner's run detail shows a chip per park course
  the run completed (`RunParkCourseChips`, web and mobile): the course, the
  time and, when ranked, "#3 in 2027" (the season is the park's year of the
  effort, so a past season never reads as this one). The chip opens the course
  page. Nothing shows while loading or for a run with no course; a failed read
  is a quiet line with Retry, never a broken page. On web the chips read again
  once run detail's own scorer has run, so a course timed during that view
  appears.
- **Share image**: a run that completed a park course offers the **Park
  course** occasion sticker (photo and sticker styles): the course, its park,
  the time and, when the run is the runner's best this season and inside the
  top 100, its place on that season's fastest board (`run_park_course_times`,
  owner-only; `pickShareCourse` chooses among several, and never a time that
  does not count on the boards, issue #1494).

### Park collections (issue #1586, decisions § 2890)

A collection is a named list of parks a runner ticks off by running a course
in each: "US National Parks", "Virginia parks", "Virginia trails". The backend (S1), the badge
(S2), the web pages (S4) and the `parks` challenge metric with its collection
scope (S3, with the collection picker on both create forms and the "N of M
parks" detail line) and the mobile screens (S5, below) are built. S6 commits
the content (decisions § 2911): every `nps` park carries `designation` and,
where several areas share an `nps_park_code`, `unit_name`; the US National
Parks (32 live units) and Virginia parks (38 units) collections under
`scripts/official/catalogue/park_collections/`, and since issue #1629 a
Virginia trails collection (`rule_region_codes: ["US-VA"]`, `rule_kinds:
["trail"]`, beside Virginia parks, which keeps its no-trails rule: Fall Line,
Huckleberry, Mount Vernon, Virginia Creeper and Washington & Old Dominion
live, the Virginia Capital Trail joining by itself when it is released); the yearly "Run a course in
5 national parks" board on the `parks` metric, scoped to the collection
through the loader's new `park_collection_slug`; and the `park-collections`
help guide in seven languages ([official_content.md](official_content.md)
§ Seeded official content, [help.md](help.md)). Until the next backend
release loads them, the table is empty in every environment and every
surface below renders its empty state. What is left is in issue #1586.

**Web (S4).** `/collections` lists every active collection as a card: its
title, a rule summary (National parks, the regions, a course distance window),
how many units it has and, signed in, the reader's progress ("4 of 34" with a
bar). `/collections/[slug]` is the checklist: every unit, ticked or not, named
by `unit_name` where a multi-area unit carries one, sorted by name, the tick
linking the park the tick was earned in (else the unit's first park), with
"Closed for now" on a unit none of whose parks has an open course. Signed in
the ticks come from `park_collection_ticks()`; signed out the list is the
membership view `park_collection_units` with a sign-in line. The pure side is
`apps/web/src/lib/parks/park_collections.ts`: `checklistUnits` folds the
view's rows into units, `collectionProgress` / `progressFromRows` count done
over the units that count (a unit with no open course is outside the total
unless already done, matching the view's `has_open_course`), and
`partOfCollections` builds the "Part of" line. Races & courses carries a strip
of chips under *Run any time* (`CollectionsStrip`) with the same progress,
the park page's and the course page's header say "Part of: National parks,
4 of 34" with a link per collection (`ParkPartOf`, drawing
`CollectionsPartOf`), the public `/share/course/…` page says the same with
each collection's size instead of progress, from its anon lookup (decisions
§ 2946), and a park card on the
parks list and on Races & courses carries a tick when the signed-in reader
has done that park (`tickedParkIds` over `park_ticks()`, see *The done tick*
below), as does the park's pin on Explore (a check in the chip, "done" in its
name). Every one of these is an
auxiliary read: a failure leaves the line, strip, tick or progress out and
says so, never a broken page.
**Parks near you** sits at the foot of `/collections`: from the device's own
fix (`navigator.geolocation`, never sent anywhere) or from a town or postcode
the runner looks up and picks (decisions § 2940), a radius of 25 / 50 / 100 /
200 km (default 50) and `parksNear` over the park centroids, nearest first,
linking each park; nothing is stored and no badge reads it (the `near-you`
slug is reserved for it in § 2890). The lookup goes through the app's one
geocoder (`searchPlaces`) with `nearYouPlaceBias` (the parks' countries and
centre) and offers only `nearYouPlaces`, places with a park within the
largest radius (`NEAR_YOU_PLACE_REACH_M`, derived from `NEAR_YOU_RADII_KM`;
the Courses view's rule, § 2591, with this list's own reach); a failed lookup
says so with Retry. The picked place lives in the page's state only, and the
latest of Use my location, a pick and Clear wins: a late fix sets nothing, and
a failed locate says why above the list and keeps the place in use, as the
phone does (decisions § 3514). Still owed by S4: the "Part of"
line on the share-course page (SSR by the share-entity Lambda, which reads no
ticks) and a Playwright spec for the Explore pin tick.
`park-collections-pages.spec.ts` drives the list, the checklist, the line and
the strip against a planted collection; `park-collections-near-place.spec.ts`
drives the place search (offer and pick, no match, failure and Retry, a
failed locate after a pick, a late fix after a pick) against a planted park; the unit tests in `park_collections.test.ts` cover the helpers.

**Mobile (S5, both twins).** `CollectionsScreen` (`screens/collections_screen.dart`)
and `CollectionChecklistScreen` (`screens/collection_checklist_screen.dart`) are
the list and the checklist: `PushedPage` with a `PageHeader`, `ListCard.row`
per collection or unit, `AsyncView` states, an `EmptyState` naming Run any time
as the next step; the checklist's header carries the "N of M", a done unit a
check that opens the park the tick was earned in, a unit with no open course
"Closed for now", and signed out a sign-in line over the membership. The reads
are typed `api_client` methods (`fetchParkCollections`,
`fetchParkCollectionUnits`, `fetchParkCollectionTicks`, the last empty with no
signed-in user) over row types in `core_models` (`park_collections.dart`), and
the folding and counting is `lib/park_collections.dart`, the Dart twin of the
web helper (`park_collections` parity pair, nine cases each). Races & courses
carries `CollectionsStrip` under *Run any time* (a chip per collection with
progress, "All collections" opening the list) and the park and course pages
`ParkPartOf` under the hero; `ParkPartOf` owns its read, and the strip owns
its collections read and takes the ticks from the section (§ 2945); both
render nothing while loading, after a failure or with no collection. There is
no nav slot. A done park is ticked on Explore's park pins, sheet rows and card,
on the Parks map's sheet rows and pins, and on `ParkCard` in the full parks
list and on Races & courses (`tickedParkIds` over `fetchParkTicks`, the
owner-only `park_ticks()`, an auxiliary read that leaves the map and lists as
they were signed out or on failure; a check icon read as Done, never colour
alone; decisions § 2939, § 2945, § 2986). Races & courses makes two
independent reads in `RunAnyTimeSection`: the park ticks for its cards and the
collection ticks for `CollectionsStrip`, which shows its titles alone until
they are known; either failing leaves the other. `collections_screens_test.dart` and
`collections_strip_test.dart` cover the screens, the strip and the line, with
a `worstCaseTestWidgets` run for each screen; `explore_screen_test.dart`,
`park_courses_screen_test.dart` (`ParkCard`, and a done card in the park
cards' worst case) and `races_courses_screen_test.dart` cover the ticks.

- **A collection is a rule, not a list.** `park_collections` holds a slug, a
  title and the rule: `rule_agencies`, `rule_kinds`, `rule_region_codes`,
  `rule_designations`, `rule_park_slugs`. A list is ORed within itself, the
  lists are ANDed, and a null one does not constrain; at least one must be
  set. A park loaded later joins by itself. `min_course_distance_m` /
  `max_course_distance_m` narrow which courses count.
  `private.park_in_collection` is the one copy of the park rule and
  `private.park_collection_courses_in` the one copy of the course rule;
  `private.park_collection_courses` is that rule over the active collections.
  The catalogue check's `parkInCollection` mirrors the first for the committed
  parks.
- **What is ticked is a park unit, not a `parks` row.** Yellowstone is five
  rows, one per area. Rows that share an `nps_park_code` are one unit
  (`nps:yell`); any other park is its own (`park:<id>`).
- **Two columns on `parks` make the lists sayable.** `agency = 'nps'` is who
  runs a place, not what it is (a battlefield and Rock Creek Park are NPS
  units), so `designation` marks a designated National Park
  (`national_park`, else null). A row of a multi-area unit is named for its
  area, so `unit_name` holds the unit's own name ("Yellowstone National
  Park"); null when the row is its own unit. `park.json` sets both and the
  load writes them. No committed park carries either yet: the park sync
  prints a warning naming the units loaded as several parks with no shared
  `unit_name`, and the official catalogue check refuses a collection that
  lists one.
- **Members: `park_collection_units`** (a view, run as the caller): a row per
  member park with `collection_id`, `collection_slug`, `unit_key`, `park_id`
  and `has_open_course`. A park with no course inside the distance window is
  not a member. A park whose courses there are all closed is a member with
  `has_open_course` false; a checklist's total is the units with an open
  course in at least one park, so a unit whose courses are all closed leaves
  the total instead of blocking it. A `seasonal` course is open, as it is to the
  `park_complete` badge.
- **Ticks: `park_collection_ticks()`**, signed-in only, takes no user
  argument and returns the caller's own `(collection_id, unit_key, done_at,
  park_id)`. A unit is done by an effort the park badges would count: a run
  of a counted source that is not a DNF, an effort that counts on boards
  (`private.effort_counts_on_boards`: on foot, recorded, state `ok`), an
  active park, a course not closed and inside the window, in any park of the
  unit. `done_at` is the earliest such effort's start. It is computed on read
  from efforts that already exist, so nothing new is stored and a private run
  counts for its owner. `private.park_collection_ticks_for` is in
  `BOARD_READERS`.
- **The done tick: `park_ticks()`** (migration `20280214110000`, issue
  #1629, decisions § 2986). The check on a park card, list row and map pin
  says the reader has done the park, not that a collection counted it: a
  course time that counts on the boards on any course of the park that is not
  closed, by the same rule as the collection ticks and the park badges
  (`private.park_efforts_for`: a counted source, not a DNF,
  `private.effort_counts_on_boards`, an active park). Signed-in only, no user
  argument, `(park_id, done_at)` with the earliest such effort's start. A park
  in no collection (a rail trail before Virginia trails, or a park in a region
  no list names) ticks too; the collections keep their own ticks and counts.
  Web `fetchParkTicks` and mobile `fetchParkTicks` read it; a failed read
  leaves every tick off. pgTAP `park_ticks_test.sql`, Playwright
  `park-done-tick.spec.ts`.
- **Loading.** A collection is one JSON under
  `scripts/official/catalogue/park_collections/`; every backend release loads
  the list through `private.load_park_collections` before the rest of the
  official catalogue ([official_content.md § The catalogue](official_content.md#the-catalogue)).
  A collection the list drops is retired (`is_active` false), never deleted.
  It leaves the lists, the ticks and the challenge picker, but a challenge
  that already has it goes on counting its courses, new runs included
  (migration `20280723100000`, decisions § 3510). A new challenge cannot take
  it: the server refuses with `park_collection_retired` (migration
  `20280725700000`, decisions § 3528).
- **`near-you` is a reserved slug.** The "parks near you" list is computed on
  the device from a place the runner picks; nothing about it is stored, so no
  stored collection may take its slug (the table, the loader and the catalogue
  check each refuse it).
- **Badge: `park_collection`** (migration `20280129100000`, decisions
  § 2900). One ladder per collection on the percent of its units ticked:
  25 / 50 / 75 / 100 for bronze / silver / gold / platinum, graded only while
  the collection has three or more units with an open course (the total the
  checklist shows). The award names its collection: `badge_key` is
  `park_collection:<slug>` and `source_id` the collection's id; the catalogue
  (`badges.ts` ↔ `badges.dart`) resolves a stored key through `badgeFamily`,
  so the grid, the feed and `/share/badge/<id>` render it with the other park
  families. `value_num` is the percent. The awarder only inserts, so a park
  loaded later lowers the percent and takes no tier back, and a course that
  closes can raise it; a collection inserted or re-ruled by the loader
  re-derives for every runner with a park course effort
  (`park_collections_award_achievements`). The badge words name the share of
  a collection, not its title; showing the title (a join on `source_id`) is the
  mobile and web screens' slice. pgTAP `park_collection_badge_test.sql`.

### Saved place (issue #1586 S7, decisions § 2953)

Default off. A signed-in runner may keep the place "Parks near you" measures
from on their account, and the `park_local` badges count parks near it.

- **The gate.** The `saved_place` row of `private.feature_flags`, which no
  migration writes (seed opens it for local and CI; `prod_config.json` holds
  it `false`). `public.saved_place_enabled()` is the clients' reader; web
  `parks/saved_place.ts` and mobile `ApiClient.savedPlaceEnabled` read a
  failure as off. With the gate shut no saved-place control renders, no saved
  place is read, `set_saved_place` refuses (42501) and `park_local` grades
  nothing even for a row left behind. `clear_saved_place()` is never gated.
- **Storage.** `user_saved_places` (migration `20280202100000`), one row per
  user: `lat` / `lng` as `numeric(5,2)`, so the database keeps two decimals
  (about 1.1 km north-south) whatever a client sends, and `updated_at`.
  Coordinates only: there is no name or label column, because a looked-up
  place's name on web is a geocoded result that can be a street address, so
  nothing a runner types or looks up can be stored beside the point. RLS lets
  the owner read their own row; insert, update and delete are revoked from
  every client role, so `set_saved_place(p_lat, p_lng)` (SECURITY DEFINER,
  rounds, range check 22023) and `clear_saved_place()` are the only writers. No
  view, RPC, share page or other table returns the row to anyone else, and
  the badge stores only a count. `clear_saved_place()` also deletes the
  caller's `park_local` badges, since a public one hints where the place was;
  their other badges stay. It is a separate table from
  `user_settings.discoverable_area` (the runners-nearby area, decisions
  § 466), so saving a place for park badges never opts anyone into discovery.
- **Erasure and export.** The row cascades with `auth.users`, so account
  deletion removes it; both export paths (the `export-data` Edge Function's
  `backup_spec.ts` and the Go worker's `exportPersonalDataSpecs`) ship it as
  `user_saved_places.json`.
- **Badge: `park_local`.** Distinct parks with a counted effort (the same
  effort `park_courses` counts, through `private.park_efforts_for`) whose
  centroid is within 25 km of the saved place, by the haversine distance:
  1 / 3 / 5 for bronze / silver / gold. A save or move re-derives the owner's
  badges (`user_saved_places_award_achievements`). The awarder only inserts,
  so moving the place or shutting the gate takes no tier back; forgetting the
  place does (`clear_saved_place` deletes them).
- **Surfaces.** Web `/collections`: with the gate open the saved place is
  where the list starts ("From your saved place"), "Save this place"
  under a looked-up place or the device's fix, "Use my saved place" and
  "Forget saved place", with the note that it is kept to about 1 km and only
  the runner sees it. Mobile `CollectionsScreen` the same, plus "Use my
  location" to go back to `bestKnownPlace`; it has no place search, so it
  saves the place it measured from.
- pgTAP `saved_place_park_local_test.sql`; web `parks/saved_place.test.ts`
  (the gate is the server row and every control sits under it, and the save
  sends coordinates only), `social/badges.test.ts`, Playwright
  `parks/saved-place.spec.ts` (a looked-up street address saves coarse and
  without its name; save the fix, come back to it, forget it); mobile `collections_screens_test.dart`,
  `badges_test.dart`.

## Pre-deploy checklist

These gate going live, not the code:

- [x] Owner sign-off (legal-researcher memo) that a passive leaderboard on public
      trails needs no Virginia State Parks special-use permit or NPS special
      event / commercial use authorisation. Recorded on #1097
      (`reviews/legal-park-course-permit.md`), conditional on the notices
      and Terms wording under *Wording and safety*.
- [ ] Attribution checked on each loaded course's page and GPX export.
- [ ] Line survey (issue #1588, decisions § 2925): privacy review with the
      CISO or security analyst, and counsel, of deriving a course line from
      members' public tracks (public runs only, privacy zones cut, five-runner
      floor, aggregates only, one sentence in the privacy policy), then
      `park_course_line_survey` on in `apps/backend/ops/prod_config.json`
      with the sign-off link.
- [ ] Saved place and `park_local` (issue #1586 S7, decisions § 2953): privacy
      review with the CISO or security analyst, and counsel, of keeping a
      runner's coarse home area (two decimals, owner-only, exported and
      erased with the account, a separate store from the runners-nearby
      area), of what a public `park_local` badge says about where a runner
      lives, and of the one sentence the privacy policy needs; then
      `saved_place` on in `apps/backend/ops/prod_config.json` with the
      sign-off link.
      Answered in code for that review: a public `park_local` badge said
      roughly where its holder lives even after they forgot the place, so
      `clear_saved_place` now deletes the caller's `park_local` badges with
      it; and no client stores a label, so a looked-up street address never
      reaches the table. Still for the review: moving the place keeps tiers
      earned at the old one, and the badge is public by default while held.
      The help guide for the saved place ships with the flag.
- [ ] Owner check of the park course report defaults (decisions § 2449): the
      30-day contact-email retention, the hand reply in place of an
      acknowledgement email, and the caps (10 an hour per user or address,
      25 pending a course, 60 ordinary and 120 deadline signed-out reports
      an hour), and that
      `TRUSTED_CLIENT_IP_HEADER` is right for the production edge, or every
      signed-out reporter shares one bucket.
- [ ] Written terms from Virginia DCR before any DCR geometry is loaded.
- [x] **No park waits on a person** (owner decision 2026-11-20, decisions
      § 2600). Whether a park loads is the go-live gate's call
      (`scripts/parks/lib/golive_gate.mjs`, the checks under *Loading
      courses*): a park is `live` when every course passes every machine
      check and `staged` with the failing checks as its reason otherwise.
      The owner walks no course, checks no permit and records no brand
      outcome first; real runs check each course after it opens (the
      attempts sweep under *Reports and closures*). Route guides still ship
      marked as a draft until someone sets `route_guide.ground_checked_at`,
      which holds nothing back. Permits are a notice on every course and park
      page (*Wording and safety*), not a check. Deep Run Park and Rockwood
      Park go through the same gate; the third-party-marks refusal and the
      `shared_use` give-way note still apply to them.
- [ ] NPS Data API key provisioned and set as the `NPS_API_KEY` function
      secret, and `park_closures_sweep` added to `cron_urls`, before the
      closures sweep goes live ([deployment.md § NPS park closures](../ops/deployment.md)).
      The code is built and fail-closed: without the key it asks NPS nothing
      and logs why. Respect the NPS API terms (key in a header, one request per
      ten parks a day).
- [x] The run-based closure sweep is live from launch (owner decision
      2026-11-20, decisions § 2602): `park_course_attempt_closures` is
      `"enabled": true` in `apps/backend/ops/prod_config.json`, so the backend
      release that loads the gate-passed parks turns it on in its "Sync
      production state" step. It is a pure-SQL pg_cron job, so it needs no
      Vault URL or `cron_urls` entry.
- [x] The one-off backfill over every active segment (decisions § 2403) is no
      longer a hand step: the ops task
      `20271219001313_rematch_segments_matcher_v3` queues that backfill (minus
      closed courses) in the release that ships matcher version 3, after the
      functions deploy (decisions § 2465). Until it has run, boards may still
      show the "measured the old way" note.
- [ ] Matcher version 4 (the boxes, decisions § 2589) re-matches old efforts
      through the ops task `20280102001446_rematch_segments_matcher_v4` in the
      backend release that ships it. Don't dispatch a committing production
      sync from `main` between the merge and that release expecting it to run:
      the task stays pending until the release's migration creates
      `private.segment_matcher_version()`.

## Tests

- The weekly re-check (issue #1648, decisions § 3104 and § 3134): `scripts/parks/lib/course_recheck.test.mjs`
  (38 tests): which parks a run takes under each cap and how the two windows
  move each week (a park with no held course is in the live window only, and
  every built park of the committed catalogue is in exactly one), the parks
  with a live failure on record taken first, once each and on top of both
  windows, a recorded failure that clears or lasts, the summary's visited
  and not-visited lists with each park's seconds, a park with
  no waits record whose live course would now fail, a failed fetch as a
  skipped park, a held course that now passes, one still held on the same or
  other checks, a live course that would now fail, a refused build, the
  waits record after a write, the live-failures record (kept byte for byte
  while a failure lasts, cleared when it passes), `recheckPark` against an
  injected fetch and build (the committed park is never written), and the
  pull request body. Nothing in it reaches a network.
- The closure page check (issue #1647, decisions § 3205):
  `scripts/parks/lib/closure_pages.test.mjs` on three trimmed real pages (two
  Virginia State Parks pages, one with an alert and one without, and
  Portland's closures page): unchanged, a changed alert, a moved date, noise
  only, an alert taken down, a missing alert box, a refused, moved and removed
  page, page text that tries to be markup, the baseline's checked parse, and
  the pages each live park is read from. Nothing in them reaches a network.
- Reading park websites, for both closure jobs: `page_client.test.mjs`
  (robots.txt, spacing, redirects, refused addresses, caps, and the deadline
  against a loopback server that stalls mid-body) and `page_text.test.mjs`
  (broken and hostile markup, and what each job's text keeps).
- The waits record (issue #1648, decisions § 3098): `scripts/parks/lib/course_waits.test.mjs`
  (19 tests): the checked parse of a park's `waits.json` and of
  `unbuilt_parks.json`, the reconcile against a manifest (a held course with
  no entry, an open entry for a live course, checks that differ), the
  listing, and the committed catalogue's own record.
- The chosen-course rule (decisions § 3095): `supabase/tests/park_course_unclaimed_effort_test.sql`
  (54 assertions): the matcher's write is `unclaimed` for a plain run and
  `ok` for a run on the course's route, for a going attendee in the group
  run's window and for a segment that is no park course; a re-score keeps
  either state; `effort_counts_on_boards` refuses `unclaimed`; attempts are
  kept only for a chosen course; the claim moves only the caller's own
  `unclaimed` time, is refused on a closed course, awards as a new time does
  and writes no decision; the effort-state writer and the admin RPC refuse
  an `unclaimed` time and leave its state and the log alone; a run holding
  an `unclaimed` time deletes cleanly; a claim outlives a re-score that
  deletes the time and puts it back, is read by its owner only and goes with
  the run; an attempt is read against the group-run window by its own start.
- A choice made after scoring, and the review of a late time (decisions
  § 3419): `supabase/tests/park_course_time_later_choice_test.sql` (38
  assertions): a route or event the runner links moves the time to `ok` and
  queues no scoring pass; a rewritten, excluded, removed, out-of-date or
  closed-course time stays off the board through every link, as does one the
  server or a connected app linked; a flagged run's claim and later link are
  held with one report, a restored time is not held again, and a deleted
  run's decision comes back with the time.
- Add to board on the phone's finished-run summary (issue #1661):
  `test/finished_course_claims_test.dart` (18 tests, both twins): the line
  from the phone before the upload, nothing for a run that covered no course,
  the server's time replacing the phone's and the claim, a press before the
  upload claiming when the effort lands, a failed claim kept and retried, a
  closed course, a press on a failed upload uploading again (failing in words
  each time it fails, claiming when it works, and asking the server when
  there is no upload to retry), a time the server already counts reading as
  on the board, a P0002 refusal re-reading the times, the short name on both
  the phone's and the server's line, reads that give up, a course the server
  did not time, signed out, and the pane at 2x text;
  `test/run_screen_live_course_test.dart` (4 added): a plain recording over a
  nearby course ends on the line with no cue, one stopped short of it and a
  chosen-course run show none, and a run that followed a course's route with
  the course unread is not offered that course.
- Add to board on web (issue #1661): `apps/web/src/lib/parks/course_claim.test.ts`
  (10 tests): which times are offered and which are chips, the three states a
  claim answers, the time leaving the line before the reload, and the wording
  key for a closed course, a time that is gone and any other failure;
  `segments/effort_state.test.ts` (the "Not on the board" standing) and
  `routes/admin/reports/segment_effort.test.ts` (no action on an unclaimed
  time, its own label). `tests-e2e/parks/run-course-claim.spec.ts` (5 tests):
  a run that followed no route is scored `unclaimed` by the real
  `segment-match`, the owner sees the line, Add to board is the real
  `claim_park_course_effort` call and the chip then shows "#1 in May, #1 in
  2026"; leaving the line changes nothing; the Segments list says "Not on the
  board"; a closed-course refusal (the RPC's answer mocked) stays under the
  time; another runner sees neither the line nor the time.
- Group runs in the discovery reads (decisions § 3053): `supabase/tests/event_discovery_park_course_test.sql`.
- Group runs on a course (decisions § 3023): `supabase/tests/event_park_course_test.sql`
  (24 assertions): an open or seasonal course can be chosen and a closed or
  staged one cannot, on insert and on update; a course that closes later
  keeps its event and a deleted one detaches it; the distance comes from the
  course only when the event gives none and is not copied; course times list
  the going runners' visible, counted times that started in the window, and
  leave out a later solo lap, a private run, an excluded or under-review
  effort, a non-attendee, a blocked pair, another week of the same series
  and a members-only event's attendees; a signed-out visitor reads a public
  event's.

- Map first (decisions § 2612): the `park_map` pair's shared table
  `fixtures/park_map_cases.json` (`parks/park_map.test.ts`, 65 tests;
  `test/park_map_test.dart` reads its marker and preview tables only, 14
  tests, since the phone's parks map was retired and the rest became
  web-only, decisions § 2972: centroid, course-box fallback, an
  unusable centroid, skipped points, no point; edges and the antimeridian for
  the view count; apart, overlapping, touching, order and no-snowball for
  `groupOverlapping`; place grouping (regions only for the US, partial
  merges as "+N", a state kept whole beside another state's marker, the
  lead's tie-break, every marker on a member and outranking the rest), the
  census regions, the sheet's place summary, `fitView`'s cameras and four
  taps replayed end to end: the tapped group's fit is strictly closer and
  splits it, reaches zoom 14, or, on one spot, has no fit);
  `park_courses_screen_test.dart` pins the state pill and its zoom-in, the
  sheet's state rows and their fit, and the one-spot list; `parks/park_course_colours.test.ts` holds the web course
  colours to app.css's `--kind-*` marks; `parks/map_marker_clamp.test.ts`
  the edge clamp and `components/parks/parks_map_overlays.test.ts` the
  opaque chips and the one-line name (§ 2663). Playwright
  `parks/parks-map-first.spec.ts` at 390 px: the index is a map with its
  list sheet, Full list (or a drag up on the grip) opens `?view=list` and
  back returns to the map, a pin names its park and course count and opens
  it with a "2 courses" tag, two crowded parks share one "Virginia" chip
  that zooms in until each has its own pin, the sheet's state rows fit the
  map to a state and follow it, a zoomed-out "South" marker fits exactly its
  parks until they part (both landing above the sheet), parks on one spot
  list in the sheet, a long park name
  ellipsizes and its chip stays inside the viewport with its point dragged
  near the right edge (§ 2663), a park opens on its map with the whole long name on
  its card, a card previews with Directions to the start and Course details
  (no directions for a closed course), About this park holds the description, website and
  notices, and nothing scrolls sideways at 320 px. Flutter
  `park_courses_screen_test.dart`: pins and the List count, a centroid pin,
  How park courses work, a pin opens its park, the search filters the pins,
  Where I am (the dot, never zooming out), the zoom pair and Show all parks,
  the list page and its shared search, the park page's single
  spoken title with the map above the cards and the sheet's peek under the
  zoom, Where I am and Whole course controls, a drag then Whole course and
  the zoom pair stepping one level, Where I am marking the place and a
  refused location as a sheet note (no toast), a long name whole at 1.3x
  through the sheet, About this park, picking a course (framed alone, Start
  here, Run this course, Directions to the start, Course details, Close back
  to every course in view), a tap on the picked card opening the course, a
  tap on another course's line picking it, back closing the card, the whole
  trip from a pick to a loaded run at 1x and 1.5x text with the directions
  checked against the picked course's start, Run this course from the picked
  card, and 320 x 640 at 2x with a course picked through the sheet, and with
  a course picked at five sizes, two of them on the side, at 1x, 1.5x and 2x
  text (the sheet over at most half the map, the line and the stack in what is
  left, both buttons reached) and through a turn of the phone;
  worst-case harness runs for the map, the sheet and the list page.
  `park_picked_course_directions_test.dart` pins where the picked card's
  directions go (decisions § 2937): the car park and its label, the trail
  and its label, the start line under the short word for a course with no
  walk or an unreadable one, none when the page withholds the start, and the
  full-screen map's three labels. Web: `park-preview-directions.spec.ts`
  plants a park with a car-park walk, a trail walk, no walk and a closed
  course with a walk, and checks the picked card's link and label for each,
  and that the card's link is the course page's.
  `park_course_map_test.dart` pins the park map's camera (decisions § 2919):
  opening frames every course above the cover, a pick frames one alone and
  an unpick every course, Whole course after a drag, a late line framing only
  while the reader has not moved, the zoom steps and Where I am centred above
  the cover, and a tap on a start marker picking its course.

- Why no time (issue #1446): the shared fixture `fixtures/park_course_runs.json`
  records every case's attempts on every course, asserted exactly by
  `parks/park_course_runs.test.ts`, its Dart twin and the segment-match
  `park_course_runs.test.ts` (what reaches `record_park_course_attempts`);
  `beaver_shortcut` / `beaver_cut` are `skipped_checkpoint` 2, `beaver_wrong_way`
  `wrong_direction`, `beaver_short` `stopped_short` 150 m short, `beaver_detour`
  `off_course`, and no timed run has an attempt. The two synthetic courses
  (below) add the shapes Pocahontas lacks: on the out-and-back, whose
  checkpoints do not mirror, `oab_clean` is timed with no attempt,
  `oab_stopped_at_turn` is `stopped_short` at the turn (not `wrong_direction`,
  although every forward start there also opens a reverse attempt) and
  `oab_turned_early` is `skipped_checkpoint` 2; on the point to point,
  `ptp_clean` is timed, `ptp_stopped_short` is `stopped_short` 400 m out and
  `ptp_dropout_at_finish` (no fix from 60 m short of the line, through a stop,
  to 6 m past it, about 260 s refused at a tenth of the runner's pace) is
  `gps_gap` at the full length. Eight synthetic `attempt:` cases in
  `segments.test.ts` / `segments_test.dart`, among them a 200 s dropout into
  the finish box then a cool-down and a 400 s dropout ending 3 m short of it
  (each `gps_gap`), a dropout mid-course and a stop (still `stopped_short`),
  and an out-and-back with mirrored checkpoints (timed out and back,
  `stopped_short` at the turn). pgTAP
  `park_course_attempts_test.sql` (the write, its stale and missing refusals,
  the replace, the CHECKs, owner-only reads of the table and the RPC, anon
  refused both, no client write, the cascade on a run delete). The Art 20
  export: Go `park_course_attempts_export_test.go` (one spec, the subject's
  own rows by `user_id`, every column). Row readers:
  `park_courses.test.ts` (`parkCourseAttemptFromRow`) and core_models
  `park_course_attempt_test.dart`.
- Reports and closures: pgTAP
  `apps/backend/supabase/tests/park_course_reports_test.sql` (anon and
  authenticated refused the filing RPC and the table, the insert path signed
  out and in, validation, the per-course and signed-out caps, the admin notices,
  a report never closing a course, the admin close and reopen and their log,
  the contact email cleared on account deletion and 30 days after resolution)
  and `park_course_rights_holder_test.sql` (the reason a park course's only,
  its required email, its notice, its exemption from the per-course cap, its
  age and order on the queue);
  Deno `apps/backend/supabase/functions/park-course-report/handler.test.ts`
  (validation before any rate-limit spend, a rights-holder request with no
  email, the honeypot, the two buckets, the reporter passed through, each
  refusal mapped); web unit `apps/web/src/lib/parks/course_report.test.ts`
  (the two deadlines, the email check and when it is required, the refusal
  copy); Playwright
  `apps/web/tests-e2e/parks/park-course-report.spec.ts` (a signed-out
  land-manager request, a signed-in hazard report and its duplicate refusal,
  a signed-out rights-holder request held until it has an address and its
  "Acknowledge by" row on the queue,
  the admin closing the course from the queue); Flutter
  `apps/mobile_android/test/park_courses_screen_test.dart` group *report a
  problem with this course* (placement, a filed land-manager request, a
  rights-holder request held until it has an address, worded refusals).

- One rule for a start and finish at one spot (decisions § 2926):
  `startFinishShareSpot` over `fixtures/course_ends_cases.json` in
  `course_gates.test.ts` and its Dart twin, and
  `apps/web/src/lib/parks/course_map.test.ts`, which walks every course in
  `scripts/parks/catalogue/` and fails when its boxes, key, jumps and ends
  rows are not one place together or two together.
- Start and finish points: `apps/web/src/lib/parks/park_courses.test.ts`
  (`courseEnds`: line ends, line centres, one place exactly where the map
  draws one box or one pin, nothing to give; `formatLatLng`'s order, decimals and
  no negative zero) and its Dart twin; Playwright
  `apps/web/tests-e2e/parks/park-course-pages.spec.ts` (the block, a copy and
  its confirmation, the directions link, two boxes' two rows, a shared box's
  one row, a refused copy);
  Flutter `apps/mobile_android/test/park_courses_screen_test.dart` (a loop's
  one row copied to the clipboard with its banner and named copy button, a
  point-to-point course's two rows and its directions hand-off).
- Run any time: `apps/web/src/lib/parks/any_time_courses.test.ts` (stable
  order, nearest first with the distance away, unmeasured courses after
  measured ones, closed courses last, the parks' order by their nearest
  course start or centroid with all-closed parks last, the search's folded
  words, its every-word match over course, park and place, and which parks
  and courses a search lists) and its Dart twin;
  Flutter `apps/mobile_android/test/races_courses_screen_test.dart` groups
  *the search* (the field and both actions on one FilterBar row in every
  view, the debounced match of parks by name and place and of courses by
  their own name, the Courses view following it, no match with Clear
  search) and *All park
  courses* (the index's search and the query the heading's Map carries), and
  *RunAnyTimeSection* (the parks in stable and nearest-first order, a park
  opening its page, Map in the heading whenever a park is listed, cut short
  or whole, read aloud as the map of park courses; a far park in whole grouped kilometres), and the parks
  listed without their courses; pgTAP
  `apps/backend/supabase/tests/park_course_records_test.sql` (this season's
  fastest visible effort, the park's season, no row for a quiet course, a
  pulled park hidden, the caller's own private effort, anon refused);
  Playwright `apps/web/tests-e2e/races/races-and-courses.spec.ts` (the five-tab
  strip, both sections, the park listed without its courses and its page
  holding the season record, no time yet on the park page, each section's
  error leaving the other standing, the empty state, failed records on a
  searched course, the nearest park first from the granted location, `/parks`
  from Run any time, Segments and directly, the Show switch and its `?show=`
  links, every park in the Courses view against eight in All, back from a park
  to the Courses view, Use my location inside it, a searched course's park
  link, the search finding parks and courses, Segments' Park courses opening
  the Courses view);
- Course filters (issue #1556): `any_time_courses.test.ts` and its Dart twin
  (the length bands and their edges, every facet against
  `fixtures/course_filter_cases.json`, the badge count);
  `packages/core_models/test/park_course_summary_test.dart` (the surface read);
  Playwright `apps/web/tests-e2e/races/course-filters.spec.ts` (each facet
  narrowing a planted park, its chip, the no-match state and its Clear course
  filters, hiding a closed course) and `races-filter-sheet.spec.ts` (the
  Courses sheet holding the course facets and not the race ones, All holding
  both, each view counting its own); Flutter
  `races_courses_screen_test.dart` group *the course filters* (a band and its
  removable chip, surface and shape together, the empty state's Clear, hiding
  closed, All against Races) and the worst-case Filters sheet;
  `apps/web/src/lib/races/races_show.test.ts`
  (parsing, the query string, the course limit per view); Flutter
  `apps/mobile_android/test/races_courses_screen_test.dart` (the switch hides
  either section and Courses lists every course without reloading, the park
  row and park links, a host notifier choosing the view); the hub, segments
  and course-screen tests pin the Segments action landing on Courses, the
  segment-to-course link and the course screen's link back to its park.
- Collections (decisions § 2890): pgTAP `park_collections_test.sql` (the rule
  to its members, two areas of one NPS unit as one unit, the distance window,
  a closed-only unit out of the total, a retired collection with no members;
  ticks dated by the earliest counted effort, with an excluded effort, an
  effort under review, a DNF, a ride and a closed course ticking nothing until
  each counts; another runner's ticks never returned, a signed-out caller
  refused, no client write, a newly loaded park joining) and
  `park_collections_load_test.sql` (created, unchanged with no write, updated,
  retired once and brought back, `near-you` and a malformed rule refused, no
  client role may call it); `scripts/official/lib/official_catalogue.test.mjs`
  for the catalogue check, and `catalogue_payload.test.mjs` for the two park
  columns.
- Load: pgTAP `apps/backend/supabase/tests/park_catalogue_load_test.sql`
  (creation, an unchanged re-run, changed geometry in place with efforts
  kept, status untouched, a deleted route recreated, the backfill flag, the
  derived lines, curated lines stored as curator lines on insert and update,
  kept across a re-load and a redraw, reset to derived when dropped, the
  official route, every refusal); `node --test
  scripts/parks/lib/catalogue_payload.test.mjs` (the Pocahontas manifest maps
  to six courses, validation, the printed SQL).
- Author resolution: pgTAP `apps/backend/supabase/tests/resolve_club_publisher_test.sql`
  (owner over an earlier admin, earliest admin without an owner, a tie by
  user id, each refusal, no client role can call it).
- Release sync: pgTAP `apps/backend/supabase/tests/park_catalogue_sync_test.sql`
  (a second identical load is `unchanged` and rewrites no row, measured by
  xmin; a backfill on create, a redrawn line, a turned curated line and new
  checkpoints, none on a rename; a dropped course closed once with its effort
  kept, reopened when re-added; an operator's closure untouched; the refusal);
  `node --test scripts/parks/lib/catalogue_sync.test.mjs
  scripts/prod_sync/lib/stages.test.mjs` (the publisher config, the stage SQL,
  the transaction and dry-run rollback, the step summary, and the entry point
  against a stub psql: the password never on psql's command line or in any
  output).
- pgTAP `apps/backend/supabase/tests/park_courses_test.sql`: catalogue RLS,
  admin-only writes, timezone and vocabulary refusals, the season boundary in
  the park's timezone, completions counting days, block and private-run rules.
- Matcher: the `checkpoints:` cases in `segments.test.ts` ↔ `segments_test.dart`, and the shared line cases `fixtures/segments_gate_cases.json` (parallel path, hairpin, wrong direction, two passes, loops, interpolation, off-track fixes, the circle fallback).
- A run over a real course reaches its board (#1342 step 5c, the automated
  form of the hand test): `fixtures/park_course_runs.json`, seeded 1 Hz runs
  with about 5 m RMS of correlated GPS error over the six committed
  Pocahontas lines and two synthetic courses (a minute in the lot, a lead-in,
  the course, a cool-down). The synthetic courses are the shapes the park
  lacks, an out-and-back and a point to point, cut from Beaver Lake Trail's
  line and moved 6 km south of the park (`syntheticCourses`), their GeoJSON
  generated into `fixtures/park_course_runs/` and their runs left out of the
  pgTAP block (no catalogue row exists for them);
  generated by `parks/course_run_fixture.ts` with `pnpm gen:park-course-runs`
  (`parks/course_run_fixture.test.ts` fails when it, or the generated block of
  the pgTAP test below, is stale). Cases: a clean run of every course within
  `2 × 8 m / pace` of its true elapsed time, a stop with sparse fixes under the
  trees, a shortcut that skips a checkpoint, the loop the wrong way, stopping
  short, passing nearby, three laps, two 5K passes either way round, one
  lap of each two-lap course, and on the synthetic courses a clean run, a stop
  short (at the turn of the out-and-back) and an early turn and a GPS dropout
  at the finish. Read by `parks/park_course_runs.test.ts` ↔
  `test/park_course_runs_test.dart` (every case scored on all eight courses,
  to the millisecond), by Deno `segment-match/park_course_runs.test.ts` (the
  function's `scoreRun` sends exactly those efforts) and by pgTAP
  `park_course_boards_test.sql`, which loads the real catalogue through
  `private.load_park_catalogue`, checks the database's lines are the
  fixture's, lands each run as a phone sync does and records its efforts,
  then reads the season board, completions, `park_course_records()` and
  `run_park_course_times` back (with a private run, a 23:30 31 December run
  and a closed course: a closed course times no new run, from the scorer, a
  payload naming it or the owner's insert, keeps the effort it has through a
  re-match, and times again once seasonal). Playwright `tests-e2e/parks/park-course-real-run.spec.ts`
  plants the real Beaver Lake line, uploads the clean run and calls the
  `segment-match` function as the job worker does; the course board shows the
  time and the share page names nobody. `park_courses_screen_test.dart` shows
  that time as a board row on the phone. What these cannot see: whether the
  production job worker is draining `segment_match`, whether the deployed
  function carries the current bundle, and whether production's rows match the
  manifest.
- Boxes (#1446, decisions § 2589): `parks/course_box_timing.test.ts` (seeded
  runs over every catalogue course, from `parks/course_box_timing_sim.ts`: the
  timed rate for each way of starting and stopping, sparse fixes, a gap at the
  finish and a 50K, and no time for stopping halfway or a cut), the box cases
  of `fixtures/segments_gate_cases.json` and the `timingEdges` section of
  `fixtures/course_gates_cases.json`, read by both twins.
- Lines: pgTAP `global_segment_gates_test.sql` (derivation, curator override and reset, `matched_by`, the owner's delete-then-insert re-match); Playwright `tests-e2e/routes/global-segment-gates.spec.ts`.
- Server matching: pgTAP `segment_match_jobs_test.sql` (enqueue triggers, the
  bbox lookup, the write and its refusal for replaced bytes, the backfill, grants);
  `supabase/functions/segment-match/*.test.ts`; the Go worker's
  `handler_segment_match_test.go`; `segments/edge_matcher_bundle.test.ts` and
  `segments/track_extent.test.ts` on web.
- Parity pair: `parks/park_courses.test.ts` ↔ `test/park_courses_test.dart`.
- Route guide (#1344): `node --test scripts/parks/lib/route_guide.test.mjs`
  (turns, surfaces, climbs, landmarks, junction rules, laps, offsets,
  determinism, the validator, every committed guide);
  `parks/route_guide.test.ts` ↔ `test/route_guide_test.dart` over
  `fixtures/route_guide_cases.json` (template per step, fail-closed reading,
  `GUIDE_EN` against the English catalogue); pgTAP
  `park_course_route_guide_test.sql` (the shape predicate, the CHECKs, the load
  writing the guide and its date with no backfill, each refusal) and
  `park_course_route_guide_road_test.sql` (the road step, #1430) and
  `park_course_route_guide_road_crossing_test.sql` (the road crossing);
  `node --test scripts/parks/lib/road_crossings.test.mjs` (the crossing rule,
  signals, the Overpass parser); road
  connectors in `course_geometry.test.mjs` (the trail review, the 250 m cap);
  Playwright
  `tests-e2e/parks/park-course-route-guide.spec.ts` (the list and the draft
  note on the course and share pages, the checked date, the GPX `<desc>`);
  a widget test in `test/park_courses_screen_test.dart`.
- Pages (#1352): `parks/park_course_distance.test.ts` ↔
  `test/park_course_distance_test.dart` (labels, range, order, shape, laps);
  `parks/course_map.test.ts` (shared starts, a closing loop); Playwright
  `tests-e2e/parks/park-course-pages.spec.ts` (the index card's count and
  range, distance order and labels, one laps chip and no Loop, the meta line,
  the record line, the map key, one credit line from the column and the
  fallback label, the notices callout, one primary action, the empty-board
  invitation with its controls hidden, and the share page).
- Attribution: the `courseAttribution` / `parkCourseGpx` cases in the
  `park_courses` pair and the attribution cases in `route_gpx.test.ts` ↔
  `route_gpx_test.dart`; `gpx.test.ts` (web `toGpx` / `toKml`) and
  `route_gpx_share_test.dart` (mobile plain GPX, GPX + markers, KML).
- SEO: `share/share_course_meta.test.ts`, the course cases in
  `share_lookups_public.test.ts`, `sitemap.test.ts` and
  `share_entity_handler.test.ts`, and Playwright
  `tests-e2e/share/course.spec.ts` (share page head and JSON-LD, the walk to
  the start from a car park and from where the trail begins, the not-found
  head, the in-app canonical, the course GPX download).
- Web: `data.test.ts` pins the scorer's fail-closed checkpoint read;
  Playwright `tests-e2e/parks/park-courses.spec.ts` covers the three pages, both
  boards and seasons, the signed-out view, a run that skips a checkpoint, the
  non-affiliation note and the long-course notice either side of 15 km; the
  share spec pins both notices on `/share/course`;
  `tests-e2e/parks/park-course-in-place.spec.ts` pins a same-route link from
  one course or park to another, a board answer that lands after a later
  filter's, and the canonical's lower-cased region.
- Mobile: `test/park_courses_screen_test.dart` (incl. both notices).
- Official label: Playwright `tests-e2e/routes/official-content.spec.ts` (a
  park course route reads "Official Threkir course" in the heatmap results and
  on the route page); mobile `test/park_course_routes_test.dart` (the phone's
  routes heatmap screen, which carried a park course case, is retired onto
  Explore, decisions § 2966).
- Collections: pgTAP `park_course_badges_test.sql` (each family, the floors,
  the closed-course rule, the course-update trigger, DNF runs, notifications,
  the challenge metric and its region, `run_park_course_times` and its grants);
  the park cases in `badges.test.ts` ↔ `badges_test.dart`,
  `challenge_goal` / `challenge_progress`, `recap.test.ts` ↔ `recap_test.dart`,
  `share_look` and `run_sticker_canvas.test.ts`, the `recapParkSummary` /
  `pickShareCourse` cases in the `park_courses` pair; Playwright
  `parks/park-course-collections.spec.ts` (badge, recap card, regional
  challenge) and the course case in `runs/share-image-editor.spec.ts`; mobile
  `recap_screen_test.dart`, `run_share_card_test.dart`,
  `challenge_detail_screen_test.dart` and `api_client`
  `park_course_reads_test.dart`.

- The weekly closure dates check: `scripts/parks/lib/closure_dates.test.mjs`
  (priority order, date phrasings, the park's day, the four answers, the edit,
  a source read once a run), in CI's globbed parks suites.
- NPS closures: Deno `supabase/functions/park-closures-sweep/lib.test.ts`
  (the match against a recorded NPS answer, `fixtures/nps_alerts_2026-11-10.json`,
  and written alerts, and in `trails.test.ts` the trail match against the 206
  alerts nps.gov showed for the catalogue's NPS parks on 2026-12-23, notices
  from parks' conditions pages, and the live courses' `trail_names` of that
  day, each reading checked by hand, with the written cases marked synthetic:
  named and short names, Information without a closure,
  partial closures filed as Park Closure, whole-park closures, word
  boundaries, clipping, no key in the URL) and `handler.test.ts` (the cron
  gate, no key asking nothing, one request per ten parks with a pause, paging,
  a failed chunk recording nothing, the schedule and the gate); pgTAP
  `park_course_trail_names_test.sql` (the load of `trail_names`) and
  `park_course_nps_alerts_test.sql` (a trail match and its evidence, the code's CHECK and its load, grants, the
  targets, created / seen / changed / gone, each refusal, the admin queue,
  close from a flag and dismiss, 250 flags in one state all returned with the
  gone one last); web `parks/nps_alert_queue.test.ts` (the queue order) and
  `core/keyset_readers.test.ts` (the whole-queue walk); `node --test
  scripts/parks/lib/catalogue_payload.test.mjs` (the code required for an
  `nps` park and refused for any other); Playwright
  `parks/park-nps-alerts.spec.ts` (a runner refused, the link from the reports
  queue, close with a note, dismiss).
- Months: pgTAP `park_course_months_test.sql` (52: 23:30 on 31 October in
  New York is October, February and March across the DST change and the
  repeated hour on 1 November, the 22023 refusals, every older call shape,
  distinct local days, shadow-hidden, block and private-run rules, anon
  refused, `month_rank` owner-only, and the close job: gated off, one notice
  per runner, best time and no rank, mute, empty month, idempotent, the late
  import inside the window, nothing after it, the window in the park's zone,
  ledger sweep; then the `park_months` tiers, the badge awarded by the effort
  trigger, the month read in the park's zone, private runs counted and DNF
  runs not; then the runner counts: distinct runners, blocks, private runs,
  last month, a pulled park, anon and a subject-less caller refused); Go
  `notification_park_course_month_test.go` (bell-only by default, the mute,
  the deep link resolving against the web routes, copy in every locale
  without a rank). Parity: `park_courses.test.ts` / `park_courses_test.dart`
  (`pickShareCourse` by month place, `shareCoursePlaces`, `parseBoardPeriod`,
  `boardPeriodParam`, `boardPeriodArgs`, `stepBoardMonth`), `badges.test.ts` /
  `badges_test.dart` (the `park_months` ladder), `notification_groups`
  (month-close notices never collapse). Web: `park_month_notice_copy.test.ts`,
  `calendar.test.ts` (`monthYearLabel`); Playwright
  `parks/park-course-monthly.spec.ts` (the control, the arrows and the
  address, a `?period=` deep link and a future month, the runner counts and
  their failed read, the bell notice opening its month, signed out asking
  nothing), the month case in `runs/share-image-editor.spec.ts` and the mute
  in `settings/preferences.spec.ts`. Flutter: `park_courses_screen_test.dart`
  (the month board and arrows, opening on a notice's month, runner counts and
  their failed read, worst-case runs of the month board and the park cards),
  `run_share_card_test.dart` (the month place, the top-10 year place),
  `run_park_course_chips_test.dart`, `park_month_notice_copy_test.dart`,
  `settings_park_course_month_mute_test.dart`; `api_client`
  `park_course_month_reads_test.dart`.
- Run detail chips: Playwright `parks/run-park-course-chips.spec.ts` (time,
  month and season places and the month board link; a failed read with Retry; no chips for a run with no
  course; never asked for by anyone else); Flutter
  `test/run_park_course_chips_test.dart`; `api_client`
  `park_course_reads_test.dart` (`fetchParkCourseBySlugs`).
- Run detail attempts (web): `src/lib/parks/park_course_attempts.test.ts`
  (each outcome's sentence, the link, the bar and the unit); Playwright
  `parks/run-park-course-attempts.spec.ts` (the card, its bar and link, a
  skipped checkpoint, a failed read leaving the page standing, no card for a
  run with no attempt, never asked for by anyone else).
- Board prompt (issue #1588, decisions § 2973): the `board_prompt` pair
  (`parks/board_prompt.test.ts` ↔ `test/board_prompt_test.dart`, 10 mirrored:
  owner only, private only, not after Not now, no time, an off-board time of
  any kind, an unclaimed time ignored, the stored list's parsing and its cap; web has 1 more for the
  storage key); Playwright `parks/run-board-prompt.spec.ts` (the prompt and
  its sentence, Make public through the share confirm, Cancel keeping the
  run private, Not now surviving a reload, an off-board time and a public
  run not asked about); Flutter `run_board_prompt_test.dart` (the card, both
  buttons, each reason for no prompt, German, the preference across a cold
  start) and three cases in `run_detail_screen_test.dart` (the consent
  dialog from the prompt, Not now stored, a public run).
- Official passport board: `node --test scripts/official/lib/official_catalogue.test.mjs`
  (the region required and validated for `park_courses`, refused elsewhere,
  the fixture `fixtures/virginia-park-passport.json`); pgTAP
  `official_catalogue_park_region_test.sql`.

## Owner decisions taken as the issue's recommended default

1. Season boundary: calendar year.
2. Boards first: fastest this year plus completions.
3. Gender split: the existing filter is kept on the fastest board.
4. Pilot breadth: load ten, keep the rest staged.
5. Brand name: "Park courses".
