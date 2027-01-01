# Park course geometry

Phase 3 of the park courses plan ([#1313](https://github.com/jaredhoward-dev/threkir/issues/1313)): the committed, reviewable pipeline that turns trails in a park into course lines for the `parks` / `park_courses` / `global_segments` tables.

## Layout

```
scripts/parks/
  lib/course_geometry.mjs        pure geometry: trace, measure, simplify, checkpoints
  lib/route_guide.mjs            pure: the course's route guide steps, and their validator
  lib/road_crossings.mjs         pure: where a course crosses a motor road at grade
  lib/rail_crossings.mjs         pure: where a course crosses a railway at grade
  lib/join_roads.mjs             pure: whether a trail_review join's step crosses a motor road
  lib/land_manager_connectors.mjs pure: land-manager connectors and realignments: specs, the cited line's geometry, and their gate checks
  lib/course_ends.mjs            pure: the car parks (nearest three of any access, nearest three public), the grounds each lies inside, and motor roads around each course end
  lib/compact_json.mjs           pure: the compact one-point-per-line layout of course GeoJSON and snapshots
  lib/golive_gate.mjs            pure: the go-live gate, whose checks decide a park's release
  lib/survey_report.mjs          pure: the line survey report: the pulled file's checked parse and the flagged-stretch rule
  lib/survey_pull.mjs            pure: the line survey pull: the read-only query, the checked rows, the staleness rule, the file per park
  lib/scout_network.mjs          pure: a park's OSM foot network as the scout's junction graph
  lib/scout_routes.mjs           pure: the scout's lap search and Build / Maybe / Drop rating
  scout.mjs                      network step: one Overpass query -> the scouting table and way ids
  fetch_snapshot.mjs             network step: OSM ways + USGS elevations + road crossings + course ends -> snapshot.json
  build.mjs                      offline step: spec + snapshot -> <course>.geojson + manifest.json (and the snapshot's compact layout)
  lib/catalogue_payload.mjs      pure: manifest + GeoJSON -> the load payload and its SQL
  lib/catalogue_sync.mjs         pure: every park + the publisher -> the release sync's SQL
  lib/catalogue_release.mjs      pure: a manifest's release (live, or staged with a reason)
  lib/third_party_marks.mjs      pure: refuses parkrun / parkwalk in any spec or manifest string
  lib/fetch_retry.mjs            the network steps' retried JSON request (backoff, jitter, Retry-After)
  lib/overpass.mjs               the network steps' Overpass query, failing over between public instances
  lib/elevation_cache.mjs        fetch_snapshot's resumable elevation progress (snapshot.elevations.partial.jsonl)
  lib/elevation_3dep.mjs         fetch_snapshot's batched USGS 3DEP getSamples elevations, EPQS for any point it lacks
  sync.mjs                       the release sync's park stage (and its manual fallback)
  load.mjs                       fallback: one built park -> one SQL statement on stdout
  local_load.mjs                 local stacks only: every park, staged too, for bin/seed-demo.sh
  lib/catalogue_local.mjs        pure: that load's SQL (seed guard + local official club + the sync)
  survey_pull.mjs                operator step: the stored line surveys -> each park's line_survey.json (reads production, writes only those files)
  survey_report.mjs              offline step: every pulled line_survey.json -> where each course line looks wrong
  lib/course_waits.mjs           pure: the record of held and unbuilt courses: the checked parse, the reconcile against a manifest, the listing
  list_waits.mjs                 offline step: every held or unbuilt course across the catalogue -> JSON on stdout
  unbuilt_parks.json             the waits of scouted parks with no catalogue folder yet, written by hand
  lib/course_recheck.mjs         pure: the weekly re-check: which parks a run takes, what a fresh rebuild means for each course, what is written, the report
  recheck.mjs                    scheduled step (calls the map services): re-fetch and rebuild a window of the parks with a held course, then a window of the parks with none, in a temporary copy -> rebuilt parks and cleared waits where a course now passes, live courses that would now fail, and a report
  lib/closure_dates.mjs          pure: which dated closures need a fresh look, what a cited page's sentences state, the verdict, the edit and the report
  closure_dates.mjs              scheduled step (calls the cited websites): do the specs' closure dates still match their sources -> a new `reopens_on` where a source clearly states one, and a report
  recheck_live_failures.json     live courses that fail the gate on fresh map data, written by recheck.mjs (only while there is one)
  lib/page_text.mjs              pure: an untrusted web page -> its visible text, block by block
  lib/closure_pages.mjs          pure: which pages a park's closures are read from, the notices on one, the comparison with the baseline, the report
  lib/page_client.mjs            the requests of the two jobs that read park websites (closure_dates.mjs, watch_closure_pages.mjs): robots.txt, spacing, a deadline, a size cap, redirects
  watch_closure_pages.mjs        scheduled step (reads park websites): each live park with no closure feed -> its closure_pages.json when a notice changed or a page stopped being readable, and a report; `--history` carries how long each page has failed from run to run
  publisher.json                 the official club the courses publish as (slug + id)
  catalogue/<region>/<park>/
    park.json                    the spec, written by hand
    snapshot.json                source data, written by fetch_snapshot.mjs (layout kept by build.mjs)
    <course>.geojson             one per course, written by build.mjs
    manifest.json                what the load reads, written by build.mjs
    line_survey.json             aggregates of the runs recorded on each course, written by survey_pull.mjs
    waits.json                   the park's held and unbuilt courses and the check each failed, written by hand (only where there is one)
    closure_pages.json           the notices last reviewed on the park's closure pages, written by watch_closure_pages.mjs (parks with no closure feed)
```

Course GeoJSON and `snapshot.json` are written by `lib/compact_json.mjs`: one-space indent, but an array of scalars or an object of only numbers sits on one line, so each position (`[lng,lat,ele]`), each snapshot node (`{"lat":…,"lon":…,"ele":…}`) and each way's node list is one line, and a moved point shows as one changed line in a diff. Numbers are written exactly as `JSON.stringify` writes them (the build already rounds positions to 6 decimal places, about 0.1 m, and elevations to 0.1 m), so nothing the matcher, gate or tests read changes. Tags and every other object with a string in it stay one key per line. `build.mjs` rewrites a snapshot in this layout without changing its value, and `--check` refuses one that is not in it, so a park folder made with an older layout only needs a plain build (decisions § 2738). `manifest.json` keeps its two-space layout: it is the route guide and gate result a reviewer reads line by line, and it is a small share of a park's bytes.

## Overpass instances

`scout.mjs` and every Overpass query in `fetch_snapshot.mjs` go through `lib/overpass.mjs`, which tries public Overpass instances in order and moves to the next on a 429, a 5xx, a connection error, a timeout, an HTML error page or a partial answer (a `remark` reporting a runtime error), with `lib/fetch_retry.mjs`'s backoff between passes. An instance that sent `Retry-After`, or a 429 (at least the 30 s the Overpass usage policy asks for), is not asked again before that wait is over. Any other 4xx (401, 403, 404: the instance refused this client, or moved) also moves to the next, and that instance is not asked again this run; when every instance refuses, the run stops at once with each one's answer. Only a 400 is thrown straight away, since a bad query fails everywhere. Each failover is logged with the instance tried next; the last failure is reported by the final error instead. The default list is VK Maps then Private.coffee, the two public instances whose terms allow use in any project; overpass-api.de is left out because its policy asks commercial users for a self-hosted or paid server. The policies and their sources are in the file's header comment (decisions § 2661).

To use another instance for one run (a keyed or self-hosted one, or overpass-api.de by hand), set `PARKS_OVERPASS_URL` to its interpreter URL, or several comma-separated, which replace the list:

```
PARKS_OVERPASS_URL=https://overpass.example/api/interpreter node scripts/parks/fetch_snapshot.mjs --road-crossings-only scripts/parks/catalogue/<region>/<park>
```

Each instance holds its own copy of the same OSM planet, so the one thing that depends on which answered is the data date. `road_crossings` and `course_ends` record both: `overpass_endpoint` (the instance) and `osm_base` (its `osm3s.timestamp_osm_base`, null when it sends none). `scout.mjs` prints them.

## Scouting a park

`scout.mjs` finds which race distances a park's trails can carry before anyone writes a `park.json` (issue #1431; the method is #1430 § "How the routes were found", decisions § 2618). It makes one Overpass query, so run it by hand, not in a loop:

```
node scripts/parks/scout.mjs scripts/parks/catalogue/us-va/deep-run       # a park.json's osm_boundary
node scripts/parks/scout.mjs --boundary relation/11623997 --name "Deep Run Park"
node scripts/parks/scout.mjs --around 37.6466,-77.5762 --radius-m 1500 --name "Deep Run Park"
```

`--raw > <file>` keeps the Overpass response (it prints it and stops) and `--from <file>` scouts it again offline; keep that file out of the repo (the park's reviewed `snapshot.json` is the committed copy of OSM). `--exclude-ways 1,2` leaves out ways known to be closed, `--distances 5k,10k` narrows the search, and `--json` prints the picks as data (progress goes to stderr, so the JSON stays clean). Three options tune the search:

- `--join-max <m>`: how far apart a trail dead end and another trail node may be for the scout to join them. It defaults to the gate's `JOIN_MAX_M` (10 m), so every join a pick leans on can be a `trail_review.joins` entry. A wider search shows what mapping a gap would open up: a pick that needs a join over 10 m rates **Drop** ("(Drop: join over 10 m)", with the join named), and a lap count that needs none is preferred to it.
- `--budget <steps>`: the loop search's step budget per lap length (`CYCLE_SEARCH_BUDGET`, 20,000,000 by default), shared evenly between start nodes. Raise it to search a dense network harder; lower it to cut a big one short. Each lap length searched prints a line with its time, and says "budget exhausted" when a start node used up its share (a longer loop may then exist); a search still running prints how far through its start nodes it is every 15 s.
- `--lead-in <m>`: how far up its lead-in a pick's start sits (`LEAD_IN_M`, 25 m by default; see *Laps* below). Under the gate's 10 m `LEAD_IN_MIN_M` it warns, since an exactly fitting lap then puts the start too near the lap and rates Drop. `0` plans laps of the whole distance with no lead-in, as the scout did before, and rates them on backtracking alone; it says so, since each start then lands on its lap and the gate's `lead_in` check holds every such pick until it is given a lead-in.

- **Network** (`lib/scout_network.mjs`): footway, path, track, cycleway, bridleway and pedestrian ways, and any motor road `motorRoadClass` finds closed to public motor traffic (a car-free park drive tagged `highway=service` with `motor_vehicle=no`, or a park road with `motor_vehicle=private`, authorised vehicles only; decisions § 2826), less every way the build's `footAccessRefusal` refuses, so a pick never walks a way the gate would stage. `highway=pedestrian` is a car-free park drive or a pedestrian street (most of Central Park's and Prospect Park's drives), which the build and the gate treat as non-motor when car-free: it is not among the `MOTOR_ROADS`, and a guide reads an unnamed one as a path. One open to motor traffic counts as a motor road of the lowest class (`motorRoadClass` in `lib/course_geometry.mjs`, decisions § 2812): see `road_connectors` below. So it goes in `trail_review.designated` only when its motor access is `no` or `private` (or untagged, OSM's default for the highway): the most specific of `motorcar`, `motor_vehicle`, `vehicle` and `access` that is set, and no motor mode (`bus`, `psv`, `taxi`, `hgv`, `goods`, `motorcycle`, `moped`) open on its own. One open to traffic (`motor_vehicle=yes`, `destination`, `delivery`, `bus`, …) is a street a runner shares with vehicles: list it in `road_connectors`, where the road connector and road share checks apply, or refuse it. The scout lists each such picked way apart, and the build refuses one listed as `designated` (`pedestrianMotorAccess` in `lib/course_geometry.mjs`, decisions § 2807). A pedestrian plaza drawn as an area (`area=yes`) is skipped, since its outline is not a line anyone walks. A bare `highway=cycleway` is kept (it is the one refusal `trail_review.foot_confirmed` can lift) and listed with the `footAccessWarning` ways as "foot access to confirm". Sidewalks (`footway=sidewalk` or `crossing`) are not trail: a run of 400 m or less is used only to link two trail nodes the trail joins only the long way round (over twice as far) or not at all. A trail dead end within the join distance (the gate's 10 m `JOIN_MAX_M`, or `--join-max`) of another trail node is joined, node to node: a dead end that stops beside the middle of a long OSM segment, with no node near, is not joined. Two ways over the same pair of nodes are one piece of trail, as the gate's edge key counts them, so a duplicated way never turns an out-and-back into a loop. Each join and link is listed as a check: a likely OSM fix. A join over 10 m (only with a wider `--join-max`) can never be a `trail_review.joins` entry, so it needs the path mapped.
- **Laps** (`lib/scout_routes.mjs`): for each distance it tries 1 lap up to the gate's `MAX_LAPS` (1 for a 5K, 2 for a 10K, 3 for a half or marathon), each lap at least `LONG_LAP_MIN_M` from the marathon up. A lap is the longest loop with no node twice that fits, plus an out-and-back spur for the rest (turning mid-trail if it must), or two loops that share no trail joined by the shortest stem between them, plus a spur. Where no spur on new trail reaches far enough, one of the 40 longest loops may take a spur that runs out of new trail and carries on over the loop's own trail; the lap re-runs that part both ways, and its backtracking is the gate's `backtrackShare` of the walk (Deep Run's half: a 6.0 km loop and a 493 m spur, 3 × 7.0 km at 9 %). It keeps the fewest laps that rate Build, or else the lap count with the least backtracking; a lap that needs a join over 10 m is kept only when no lap count has any other lap, rated Drop. Each lap is planned `2 × LEAD_IN_M` (50 m) short of its share of the distance, and given a lead-in: an out-and-back of at least 50 m from the lap, on trail the lap (loop and spur) does not walk. The build's cut puts the start (distance - laps x lap) / 2 up the lead-in, about 25 m for a lap that fits its share exactly and more for a shorter one, so the lead-in is asked to reach that far and 25 m beyond, and a refetch moving a node cannot push the start onto the loop. The lap's walk and pins start where the lead-in meets it. A pick the build would refuse or the gate hold rates Drop with the reason, and another lap count is preferred to it: no trail off the lap reaches far enough for a lead-in (choose a start on a way the lap does not walk), the start would sit under 10 m up the lead-in or past its end, or it would sit within 10 m of any part of the lap in a straight line (a lead-in that runs beside the lap). The report says how far up its lead-in each pick's start sits.
- **Rating**: backtracking is the share of one lap that re-runs trail the same lap already ran, as the gate's `backtrackShare` measures it on a built course. **Build** at `BACKTRACK_MAX` (15 %) or less, **Maybe** at 30 % or less, **Drop** above.
- **Car parks** (issue #1431, decisions § 2899): the same query fetches the public car parks in the scope (`nwr[amenity=parking]`, kept by the gate's `publicParking` on the lot's own tags, at its centre), and each pick with a lead-in says how far the start the build's cut would place sits from the nearest one ("start 456 m from public car park way/264554721"), with a note when that is over the gate's 800 m `PARKING_MAX_M`. A race starts at a lot where the trail allows, so a pick hundreds of metres from every lot is one to re-plan from the lot's own trail with `--lot` (next). A response saved with `--save` before the scout asked for car parks holds none, and the report says the distance is unknown.
- **Starting at a lot is the default** (decisions § 2905): for each distance the scout plans the free search (`planDistance`), then plans **from** each public car park that has a trail of its own into the network (the network node nearest the lot's centre within 100 m, `LOT_TRAIL_MAX_M`), nearest first, up to `LOT_TRIES` (3) of them (`planPreferringLot`), and takes the first lot start that rates Build over the free pick, whatever that rates. A lot start rated Maybe or Drop is never taken: the preference is a start the gate will pass, not a start at any price. The report says which it chose and why ("start at lot way/264554721 (Build) over the free search's one 5.0 km lap (Build, start 559 m from a lot)", or "free search kept, ...: no lot start rates Build (way/264554720: Drop; way/264554025: no pick, ...)"). `--no-lot` skips the preference. A lot's nearest junction is not always the right one: at Poor Farm every lot's nearest junction is a 0.6 km loop beside the park road (Drop at 43 to 45 % backtracking), so the default keeps the free pick and `--lot` with `--lot-junction` is how its courses were found.
- `--lot way/<id>` (with `--lot-junction <node>` to name the junction): plan every distance **from** that one public car park (`planFromLot`), in place of the preference. The lead-in is fixed to the lot's own trail, from the network node nearest the lot's centre to the nearest junction a loop can use (or the junction named), and laps are searched through that junction only (`findCycles`' `through` keeps the loops through one node out of the pruned search; a search seeded from the node alone with the prune off walked every path through it and found nothing in 20 M steps at Poor Farm). Each lap is planned `(distance - 2 (S - LOT_START_IN_M)) / laps` long, so the build's equal cut puts the start `LOT_START_IN_M` (60 m, twice the gate's 30 m runout) in from the lot end for every lap count, and the 30 m behind the start ends 30 m short of the lot and the road that serves it; a lead-in shorter than that keeps the start the gate's 10 m from the junction instead. The lead-in's edges stay out of the lap, loop and spur alike (the first lot 5K at Poor Farm turned back down its start trail for 170 m at the junction before that held for the loop too), and a lap too short for its lead-in (the start would fall past the lot) rates Drop with the reason. Rated as any pick. At Poor Farm the nearest junction to either lot is a 0.6 km loop beside them (every distance Drop, 43 to 45 % backtracking); named junction 6116970541, where lot way/264554721's trail meets the singletrack, gave Build laps at every distance (§ 2899, § 2905).
- **Output**: a table row in the issues' form ("one 5.0 km lap, 1% (Build)", "2 × 10.6 km, 0% (Build)"), then for each pick its `osm_ways`, the node where the lap and lead-in meet, its `lead_in_via` and its `loop_via` pins to seed the course in `park.json`. The pins are in the form *Race courses* asks for (the start and the node after it, every junction and the node after it, every turn and the node after it, a node at least every 400 m), taken from the lap's own walk, so `traceVia` reproduces it; the printed walked length can run a few metres over the lap, because a spur turns at the first node at or past its length, and the checks it uses.

The loop search only follows junctions that can lie on a loop, stops a path once the graph distance home no longer fits, and splits its step budget (`--budget`) evenly between start nodes. In a dense network it hits that budget and says so; a longer loop may then exist. Deep Run (9 km of trail) takes about 10 s. A scout is not a course: every pick still goes through `trail_review` against the land manager's map and the steps below.

One thing the scout does not do for you, learned on the big-city parks of issue #1546 (decisions § 2801-2816):

- **Big networks.** Over a large park with thousands of unnamed footways a full search takes many minutes, and Overpass can time out (Golden Gate Park, § 2811). `--budget` cuts each lap length's search short, but the cure is a smaller input: narrow it to the named trails and car-free drives, and scout the 5K and 10K first.

The scout plans each lap 50 m short of its share and seeds a lead-in off the loop (`--lead-in`), because the gate's `lead_in` check holds a lapped course whose start line sits on the lap's own trail, under 10 m up its lead-in, or within 10 m of any part of the lap in a straight line (decisions § 2817, § 2818). A hand-picked loop needs the same room: at least 20 m / laps under the distance's share. Lengthening the lead-in does not help, since the lead-in run is (distance - laps x lap) / 2 whatever its length.

## Adding a course

1. Find the trail's OSM way ids (the OSM website's "Query features" tool, or an Overpass query on the park boundary) and the node where the course starts. Use OSM or NPS data only. Never trace from AllTrails, Strava, Garmin or another app's routes (their terms forbid it), and use Virginia DCR data only once DCR has confirmed the terms in writing.
2. Prefer a start at a public car park: the scout does by default (above), a race course's `lead_in_via` runs from the lot's own trail to the loop where the trail allows, and the `start_parking` note (*The go-live gate*) says when a lap passes a lot the start does not use. Add the course to the park's `park.json`: `osm_ways` lists the ways of ONE loop (dead-end spurs such as piers are pruned automatically), `start_node` is where timing starts, and `published` is the park's own distance with its source URL.
   Use only ways that are open to people on foot. A park's rules usually keep visitors to its designated trails (Virginia state parks: 4VAC5-30-274), so a course over a social trail or a bike-only trail sends runners where they are not allowed. The go-live gate stages a park whose course line uses a way tagged `informal=yes`, `foot=no` or `foot=private`, `access=no` or `access=private` (unless `foot=yes` or `foot=designated` overrides it, as on a foot-only trail), `highway=cycleway` without `foot=yes|designated`, or a mountain-bike trail (`mtb=designated` without foot access, or `bicycle=designated` with `foot=no`). Only ways the line walks are checked, so a pruned spur does not count. It also warns, without refusing, on a walked way tagged `bicycle=designated` with no `foot=yes|designated` or tagged `foot=discouraged`: OSM maps a shared-use path and a bike-only trail the same way (York River State Park's John Blair Trail and Bobcat Run are bike-only on the park's map and carry exactly those tags). Check each warned way against the land manager's map; refuse it in `trail_review` if the map says bike-only, or record the land manager's word in `trail_review.foot_confirmed`, which silences the warning. Prefer named trails and fire roads (`highway=track` with `foot=yes|designated`), and check every unnamed `path` or `footway` against the park's own trail map: OSM often leaves a park's bike-only trails untagged.
3. Check every way the course walks against the land manager's own trail map and record it in the park's `trail_review`: `checked_at`, the `source_urls` checked, `designated` (way ids confirmed as designated trails or open fire roads), `refused` (way id to the reason), and `fords` (designated ways that cross water with no bridge). The build refuses a course whose line walks a refused way, or any way `designated` does not list, naming the way, so a reroute cannot add an unchecked path. A walked way tagged `ford=yes` must be in `fords`, and each course's walked fords go into its `manifest.json` entry as `fords`.
   Where the trail itself is broken at a road (a battlefield's tour road between two trail pieces, with no foot link mapped or built), list the road's way in `road_connectors` (way id to why the course uses it, citing the owner's decision) instead of `designated`. The course may then follow that road, but the gate stages the park if any stretch runs over 250 m in one go (`ROAD_CONNECTOR_MAX_M` in `lib/course_geometry.mjs`) or all of them together make up over 15 % of the course (`ROAD_SHARE_MAX`), and its route guide gets a `road` step with the stretch's length, so the runner is told plainly where they leave the trail and for how far. Any way `motorRoadClass` counts as a motor road is always a road connector here, never designated: a `service`, `residential` or other road open to cars as much as a `highway=pedestrian` way open to motor traffic (`pedestrianMotorAccess`); the build refuses one listed as `designated` (decisions § 2826), and a road closed to public motor traffic (Percy Warner's paved loops, `highway=service` with `motor_vehicle=no`, or Mount Rainier's old Campground Trail, an unpaved `highway=service` with `motor_vehicle=private`) may be designated like any trail. The road checks count a pedestrian way open to motors as a motor road of the lowest class, below `service` (`PEDESTRIAN_MOTOR_CLASS`, `motorRoadClass` in `lib/course_geometry.mjs`, decisions § 2812): a course crossing one gets a road crossing step, an end beside one is held to `end_runout`, an unnamed one reads as a road in the guide, and it is never a class `major_road_crossing` bans or wants a signal at. `fetch_snapshot.mjs` asks Overpass for pedestrian ways alongside the motor roads (`ROAD_FETCH_PATTERN`) for both `road_crossings` and `course_ends`, and keeps only those open to motors, as it keeps only the motor roads open to cars. A way cannot be both a road connector and designated or refused. Cold Harbor was the first park to use it; `grep -l road_connectors scripts/parks/catalogue/*/*/park.json` lists the parks that do now, and each course's route guide in its `manifest.json` records every `road` stretch with its `length_m`. A course that is all road (the Chincoteague Wildlife Loop, a refuge road cars use from 3 pm) is still listed here rather than as `designated`, so the gate stages it on `road_connector` and `road_share` (decisions § 2692).
   Where OSM draws two trail pieces that meet as two dead ends a few metres apart (a near-miss junction, often where a trail crosses a park road on two separate road nodes), list the pair in `joins`: `{ "nodes": [a, b], "reason": "..." }`. The build walks each join as a synthetic step, the gate stages a park with one over 10 m (`JOIN_MAX_M` in `lib/course_geometry.mjs`, inside a phone's GPS error; a wider gap can hide a real obstacle and needs the path mapped) or one a motor road runs across between its two nodes (`lib/join_roads.mjs`, any class, named or not: the trail is not continuous there, and OSM maps no crossing for the route guide or `major_road_crossing` to read; decisions § 2817), and writes each walked join with its measured `gap_m` into the course's `manifest.json` entry as `joins`. The route guide reads a join as the trail either side of it, never as a step. The roads around each join are the snapshot's `join_roads`, fetched with the rest of the snapshot or alone by `node scripts/parks/fetch_snapshot.mjs --join-roads-only <dir>` (one Overpass query); run it after adding or changing a join, since a park whose `join_roads` does not cover every join stages on `source_data`. Fixing the junction in OSM and dropping the entry on the next snapshot is better still. Poor Farm Park was the first park to use it; `grep -l '"joins"' scripts/parks/catalogue/*/*/park.json` lists the parks that do now. A near-miss over 10 m, or one only a route the owner skipped would need, stays an OSM edit for a mapper: issue #1430 keeps that list, since nothing here can make the edit.
   Where OSM leaves a gap in a trail that the land manager's own trail layer (the NPS Public Trails layer, or the agency's equivalent) draws continuous, list it in `land_manager_connectors`: `{ "nodes": [a, b], "layer_url": "...", "feature_id": 123, "reason": "..." }` (`lib/land_manager_connectors.mjs`, decisions § 2863). `fetch_snapshot.mjs` saves each cited feature's line to the snapshot's `land_manager_lines` with its name and query date (alone: `--land-manager-lines-only <dir>`), and fetches the roads around each connector into `join_roads` as for joins. The build walks the connector along that line from one OSM node to the other, never a straight step; each course lists the connectors it walks in its manifest entry, `source_ref` cites `land_manager/<layer>#<feature>`, and the attribution credits the land manager. Given a park folder, `scout.mjs` adds the park's connectors to its network. The gate fails `join_gap` on a connector with no fetched line, an end node over 10 m from the cited line (`ON_LINE_MAX_M`), a motor road across it, a stretch over 250 m in one go (`LAND_MANAGER_CONNECTOR_MAX_M`; chained connectors, or one walked out and back, are one stretch), or connectors over 5 % of a course (`LAND_MANAGER_SHARE_MAX`). It bridges only what a land-manager source draws: a gap no source draws stays unbuilt.

   Where OSM maps a trail but draws a stretch of it off the land manager's line, list it in `land_manager_realignments`: `{ "way": 123, "nodes": [a, b], "layer_url": "...", "feature_id": 456, "reason": "..." }`, with `"name_alias_source": "https://..."` only when the OSM name and the layer's trail name differ (decisions § 2871). The line is fetched as for a connector; the build walks it between the two nodes in place of the OSM way's geometry, under the OSM way's id and tags, so the course still cites the way, and lists the stretch per course as `land_manager_realignments`. The gate fails `join_gap` on one with no fetched line, an end node over 10 m from the line, a name that does not match with no alias source, a cited stretch over 25 % longer or shorter than OSM's (`REALIGNMENT_LENGTH_TOLERANCE`), over 1 km (`REALIGNMENT_MAX_M`), an inner node used anywhere else (another way, the way itself passing it twice, a join or connector end, a course start or via pin), or a motor road across it, and the build refuses a spec end the way passes twice; it is not held to the 250 m connector cap, but a course is held to 1 km on realignments in one go (two sharing an end node, or one chained to a connector, are one stretch), and its metres count toward the 5 % share. Both ends are nodes of the OSM way, so it never bridges a gap.
   Where the land manager's map is too coarse to check way by way, or cannot be fetched, its published GIS trail layer can stand in: keep only the OSM ways that follow a layer line (the parks that did this kept a way with at least 80 % of its length within 25 m of one; Middlesex Fells asked 90 % within 25 m and the whole way within 40 m), exclude the rest before scouting, and cite the layer's URL in `source_urls` (Rock Creek, Wissahickon, Middlesex Fells and Frick Park, § 2803, § 2809, § 2814, § 2815).
4. `node scripts/parks/fetch_snapshot.mjs scripts/parks/catalogue/<region>/<park>` (network: one OSM request per way, one USGS request per 500 new or moved nodes, one Overpass query; a 200-node park's elevations take under 10 s).
   Elevations come from the USGS 3DEP Elevation ImageServer's `getSamples` (`lib/elevation_3dep.mjs`): a multipoint of up to 500 nodes per request (the service caps a request at about 1,000 samples), sampled nearest-neighbour, which returns the same 3DEP value the Elevation Point Query Service (EPQS) does for the same point, rounded to 0.1 m as before. EPQS answers one point per request in 10-17 s, which put a 4,000-node park at five hours. A point `getSamples` has no data for is asked of EPQS on its own, and a point EPQS has no data for either (it answers -1000000) stops the run naming it; `sources.elevation` names EPQS too when a run used it. Re-fetching a park whose snapshot is older can still move a few elevations by a few tenths of a metre: that is USGS revising 3DEP, and EPQS returns the moved value too.
   Every request is retried on its own when the failure is transient (HTTP 5xx, 408 or 429, a 200 with an empty body, a reset connection, no answer within the timeout), with a jittered exponential backoff from about 2 s up to 2 min, honouring a `Retry-After` of up to 5 min; after 8 attempts the run stops with an error naming the request (`lib/fetch_retry.mjs`). Any other 4xx, or a body that is not JSON, stops it at once. Each batch of elevations is appended to `snapshot.elevations.partial.jsonl` in the park folder as it arrives (gitignored), so after a failure just run the same command again: it re-fetches the ways, reads the saved elevations back, fetches only the points still missing and says how many it resumed (`lib/elevation_cache.mjs`). Entries are keyed on the point, so a node that moved in OSM meanwhile is fetched again, and a file older than 7 days is treated as abandoned and discarded. `snapshot.json` is written once, whole (through a temporary file renamed into place), and the partial file is deleted after it; a failed run leaves the previous `snapshot.json` untouched. A resumed run writes the same snapshot a clean one would.
5. `node scripts/parks/build.mjs scripts/parks/catalogue/<region>/<park>`. The build refuses a course whose traced distance is more than 5 % off the published figure.
6. Review the `.geojson` on a map (geojson.io, or drop it into QGIS) against the park's trail map before committing.
7. `node scripts/parks/fetch_snapshot.mjs --course-ends-only scripts/parks/catalogue/<region>/<park>` (network: one Overpass query per park), then build again. It records the car parks within 1.5 km (the three nearest of any access, and the three nearest the public may use, so a public lot is never lost behind closer private or customers-only ones; decisions § 2744), the grounds each of those lies inside, and the motor roads within 60 m of every start and finish in the built manifest, as the snapshot's `course_ends`, which the gate reads. Each road keeps the access tags `motorRoadClass` reads (its `access` object), so the gate decides it again from the snapshot; a road closed to cars is left out, and one fetched before those tags were kept counts (decisions § 2826). Re-run it whenever a course end moves more than 10 m, or the gate stages the park on `source_data`. (`course_end_roads.mjs` still prints the per-end road report as a review aid; the gate now enforces the same runout rule.)
   A car park counts as public only when its own `access` does not refuse the public (`private`, `no`, `customers`, `delivery`, `employees`) and it does not lie inside grounds that serve their own: a school, college, university, kindergarten, hospital, clinic, prison or place of worship (`amenity`), a zoo or theme park (`tourism`), military, industrial, residential or retail land (`landuse`; not commercial, where a city's paid public garages stand), or any area whose `access` refuses the public (`ENCLOSING_AREA_TAGS` in `lib/course_ends.mjs`, decisions § 2819). A lot inside such grounds counts only if it is itself tagged `access=yes` or `permissive`, or `fee=yes` (a pay lot is run for whoever pays); grounds that also hold the course end are ignored for it (a campus trail, a park inside a coarse residential outline). Each kept lot's `inside` lists the grounds it lies in, so a reviewer sees why a near lot was passed over. A snapshot fetched before the grounds were (its lots have no `inside`) is judged by `access` alone, as it was then; refetch the course ends to bring it under the rule. The rule only sees grounds OSM draws around the lot: a lot mapped beside its school rather than inside it (Van Cortlandt's Horace Mann lots, § 2808) or in a block with no landuse (Central Park's church lot, § 2807) still counts, so `getting_there` names a lot the land manager's map marks, not merely the nearest one the gate counts.

### The go-live gate

No person walks a course before it opens (decisions § 2600). The build holds every course to the machine checks in `lib/golive_gate.mjs` and writes the park's `release` into `manifest.json` from the result, per course (decisions § 2602): `{ "status": "live" }` when every course passes every check; `{ "status": "live", "held": [{ "course": "...", "reason": "..." }] }` when some fail, so the sync loads the rest and holds those out (never created, and never closed if already loaded: reported `held_live`); `{ "status": "staged", "reason": "Go-live gate failed: <course>: <checks>; ..." }` when none pass or a park-wide check fails. Each course's manifest entry lists its `gate_failures` (check and detail), and `gate.park_failures` holds the park-wide ones. `park.json` carries no `release`; the build refuses one that does. Real runs check the course after it opens (the attempts sweep, `docs/features/park_courses.md` § Reports and closures).

| Check | A course fails when |
|---|---|
| `source_data` | the snapshot has no `road_crossings`, `rail_crossings` or `course_ends`, or no `course_ends` entry lies within 10 m of a start or finish (fail closed: missing data stages) |
| `foot_access` | its line walks a way closed to people on foot (`footAccessRefusal`: `foot=no/private`, `access=no/private` without a foot override, `informal=yes`, an unconfirmed bare cycleway, a mountain-bike-only trail) |
| `major_road_crossing` | it crosses a motorway or trunk road (or their ramps) at grade, or a primary road at grade with no traffic signal (a `highway=pedestrian` way open to motors is a road of the lowest class, never one of these) |
| `rail_crossing` | it crosses a running line (`rail`, `light_rail`, `narrow_gauge` or `preserved`) that is not `service=*` and whose `usage` is `main` or unset, at grade, on a node OSM maps as neither `railway=crossing` nor `railway=level_crossing` (decisions § 2827) |
| `road_connector` | one road stretch runs over 250 m |
| `road_share` | road stretches make up over 15 % of the course |
| `join_gap` (park) | any `trail_review.joins` entry spans over 10 m, or a motor road (`motorRoadClass`, any class, named or not, not on a bridge or in a tunnel) runs across its step; a park with joins and no `join_roads` for each fails `source_data`; a `land_manager_connectors` entry has no fetched line, runs over 250 m, has an end node over 10 m from the cited line, or has a motor road across it; a `land_manager_realignments` entry has no fetched line, an end over 10 m from the line, a name unlike the line's with no alias source, a length over 25 % off the OSM stretch's, over 1 km, a dropped junction (any inner node another way, the way itself, a join, a connector or a course pin uses), or a motor road across it |
| `join_gap` (course) | it runs over 250 m on land-manager connectors in one go (chained connectors, or one walked out and back, are one stretch), runs over 1 km in one go on the land manager's line with a realigned stretch in it (adjacent realignments, or one chained to a connector, are one stretch), or connectors and realigned stretches together make up over 5 % of it |
| `lead_in` | a lapped race course's start line sits on a lead-in edge its lap also walks, under `LEAD_IN_MIN_M` (10 m) up the lead-in, or within 10 m of any part of the lap in a straight line (a lap that bends back past the start); out-and-back and point-to-point races are exempt |
| `backtrack` | a lap (a loop or point-to-point course: the whole course) re-runs over 15 % of itself; an out-and-back is exempt |
| `stub` | a lap (a course with no laps: the whole course) runs out to a node and straight back for under 60 m each way, the route guide's `TURNAROUND_MIN_M`, so no turnaround step tells a runner to turn there (`deadEndReversals`; § 2735, decisions § 2827). A longer out-and-back is the guide's turnaround and counts toward `backtrack` |
| `laps` | a 5K takes over 1 lap, a 10K over 2, a half over 3, a marathon or longer over 3 or a lap under 14 km |
| `parking` | no public car park (OSM `amenity=parking`, not `access` private, no, customers, delivery or employees, and not inside a school's, zoo's, hospital's or other grounds that serve their own unless tagged `access=yes`, `permissive` or `fee=yes`; step 7) lies within 800 m of the start, or of a point-to-point's finish |
| `end_runout` | the 30 m behind the start or past the finish comes within 3 m of a motor road's centre line, a `highway=pedestrian` way open to motors included (`motorRoadClass`, `lib/road_proximity.mjs`) |

A course the build cannot build at all (a way missing from the snapshot, a traced distance over 5 % off the published one, a way `trail_review` has not designated, a parkrun or parkwalk string) is still a build refusal: that is a spec to fix, not a park to stage. A bike-designated way with no foot tag stays a warning (decisions § 2593). See *Loading a park* for what staging does.

The gate also has one **note** that holds nothing (`gateCourseNotes`, decisions § 2899): `start_parking`, when a loop course's lap passes within 100 m (`START_PARKING_LAP_M`, measured to the lot's centroid, all `course_ends` keeps of it) of a public car park while the start sits over 150 m (`START_PARKING_START_M`) from every public car park `course_ends` lists. The build prints it as a `WARN` beside the bike-only warnings, naming the lot, how far the lap passes from it and how far the start is: "the lap passes 55 m from public car park way/264554025, which the start does not use: the start is 303 m from it, the nearest public car park". A race starts at a lot when the trail allows (the owner's rule, issue #1431), so a note is a course to look at, not a course to hold: the lot may have no trail of its own to the loop (Poor Farm, § 2899). Out-and-back and point-to-point courses are not noted, since their start moves only with the course. `node scripts/parks/build.mjs --check scripts/parks/catalogue/*/*` lists every note in the catalogue.

Name a course after the park and its distance ("Deep Run Park, 5 km", "Swift Creek Loop, 5 km"). Never after an event that uses the same paths: the build and the payload check refuse any string in the spec or manifest that says parkrun or parkwalk in any spelling, or links to its site (`lib/third_party_marks.mjs`). Where an organised group regularly uses the paths, set the course's `shared_use` (today only `saturday_morning_group`); the clients show a give-way note that names no one.

`node scripts/parks/build.mjs --check <dir>` fails when a committed output no longer matches its spec and snapshot, or the snapshot is not in the compact layout.

Every `park.json` `park` names its `kind`: `park`, or `trail` for a long trail through several parks that belongs to none (the Virginia Capital Trail). `agency` still says who runs it (`other` for the Capital Trail, a VDOT trail). The payload check refuses a missing or unknown kind, and the clients label a trail "Trail" in place of its agency.

A National Park Service unit (`"agency": "nps"` in `park.json`'s `park`) also needs its `nps_park_code`, the NPS Data API `parkCode` (`shen` for Shenandoah, the code in the unit's nps.gov URL). The payload check refuses an `nps` park without one and any other park with one. The daily closures sweep reads the unit's NPS alerts by that code and flags its courses for review (decisions § 2454).

A park's `park` may also carry `designation` and `unit_name` (decisions § 2890), which park collections read. `"designation": "national_park"` marks a unit designated a National Park; leave it out for every other park, an NPS battlefield or parkway included. `unit_name` is the name of the whole unit ("Yellowstone National Park") on a park that is one of several areas sharing an `nps_park_code`, the same text on each; leave it out when the park is its own unit. The payload check refuses a designation outside `PARK_DESIGNATIONS` and a `unit_name` over 120 characters. Until every area of a unit carries the name, the sync prints a warning naming the unit, and the official catalogue check refuses a collection that lists it.

A national forest (George Washington & Jefferson National Forests) is `"agency": "usfs"` and a national wildlife refuge `"agency": "usfws"` (decisions § 2593). Neither takes an `nps_park_code`, and the closures sweep does not read them: no feed of theirs is wired in, so their courses' closure, permit and seasonal-access notes come from the forest or refuge's own pages, recorded in `trail_review` with the URL and checked date. A refuge often limits hours or closes trails for hunts or nesting seasons; say so in the park's `trail_review`. Any park records such notes as `trail_review.seasonal_closures`: a list of `{ "trails", "closure", "source_urls" }`, one per closure, saying which courses it touches (Caledon State Park's eagle-nesting and resource-management closures are the first). A closure with dates a source gives also carries `courses` (`"all"` or the slugs it closes, `[]` for none), `closed_from` and `reopens_on` (park-local, `MM-DD` for a yearly season, `YYYY-MM-DD` for a one-off; `closed_from` may be left out of a one-off already in force), and then the build refuses it malformed, copies it onto each course's manifest entry, and the load stores it so the database shows the course `seasonal` while inside it (decisions § 2660; the Virginia Creeper Trail's Helene closure is dated and closes its Abingdon 50K, which turns on Trestle 16, and the five Whitetop courses, built ahead of the reopening, decisions § 2981). Without those fields the entry is prose for the reviewer and closes nothing. Other access notes (permits, hours, event rules, an unbridged crossing's season) go in `trail_review.access_notes`, a list of plain sentences each naming its source and checked date (Elizabeth Furnace has one). The build refuses one that is not a list of non-empty strings (a single string slipped through review once, issue #1542), and otherwise neither the build nor the payload reads it.

A trail course (`courses`) is a loop. A point-to-point or out-and-back course on a rail trail is a race course (see *Linear race courses*).

### Held and unbuilt courses: the waits record

A course that is waiting on something has an entry in a record a job can read without opening an issue (issue #1648, decisions § 3098). There are two kinds of wait: a course the build built and the gate holds out (every `held` course of a live park, every course of a staged one), and a course that was scouted and never built because it would fail a check. A park's waits are in `catalogue/<region>/<park>/waits.json`; a scouted park with no catalogue folder has its waits in `scripts/parks/unbuilt_parks.json`, because every folder under a region is a built park.

```json
{
  "waits": [
    {
      "id": "twin-lakes-half",
      "course": null,
      "race_distance": "half",
      "checks": ["backtrack"],
      "reason": "On the named trails the best half is three 7.0 km laps that each re-run 16 % of themselves, over the 15 % cap.",
      "recorded_at": "2026-11-30",
      "source": { "issue": 1595, "decision": 2855 },
      "cleared_at": null
    }
  ]
}
```

| Field | Meaning |
|---|---|
| `id` | a slug that never changes, unique in the file. A built course's id is its slug |
| `course` | the built course's slug, or `null` while it is unbuilt |
| `race_distance` | the distance of an unbuilt course (`5k` to `100k`); `null` for a built one, whose manifest has it |
| `checks` | the gate checks it fails, from the table above and nothing else. For a built course, exactly the checks in its manifest `gate_failures` |
| `reason` | what it waits on, for a person, 1 to 500 characters. No private name or path |
| `recorded_at` | the day the wait was first written down |
| `source` | where it came from: `issue`, `decision` or both, as numbers |
| `cleared_at` | `null` while it waits; the day the course went live once it has |

An `unbuilt_parks.json` entry is always unbuilt and adds `"park": { "region": "us-va", "slug": "<the folder it will get>", "name": "...", "osm_boundary": "way/<id>" }` (`osm_boundary` may be `null` when the scout did not record one).

The manifest stays the authority on what a built course fails: the build writes it and `--check` compares it byte for byte, so the record only adds what the build cannot know. `lib/course_waits.test.mjs` keeps the two in step on the committed catalogue and fails when:

- a course the gate holds has no open entry (add one when a build first holds a course);
- an open entry names a course that is now live (set its `cleared_at`, which is the tick), or a cleared one names a course still held;
- an entry's checks differ from the manifest's, or name a check the gate cannot emit;
- an unbuilt entry's id is a course the manifest now has (set its `course`), or an `unbuilt_parks.json` entry's park now has a folder (move the entry into that folder's `waits.json`).

`node scripts/parks/list_waits.mjs [--region us-va] [--park <slug>]` prints every open wait as `{ "waits": [...] }`: each entry's fields plus `region`, `park`, `park_built`, `park_name`, `osm_boundary`, `state` (`held` or `unbuilt`) and, for a held course, the manifest's `details` and `race_distance`. It exits 1, printing each disagreement, when a record is out of step. A park's `manifest.json` or `waits.json` that cannot be read or parsed is one of those lines, and so is an `unbuilt_parks.json`, that one printed whatever the narrowing; a problem with one of its entries is printed only when `--region` and `--park` take that entry's park, as for a park folder's. It reads files only; nothing re-checks a wait yet (the scheduled job is the rest of #1648).

### The weekly re-check

`recheck.mjs` is what clears a wait without a person rebuilding the park, and what notices a live course that fresh map data would now fail (issue #1648, decisions § 3104, § 3134 and § 3139). The **Park courses re-check** workflow runs it every Monday; `docs/features/park_courses.md` (The weekly re-check) has the rules and what its pull request contains. It works on a temporary copy of each park, so the committed folder changes only when a held course now passes: the rebuilt `snapshot.json`, `manifest.json` and GeoJSON, and `cleared_at` on the wait. A live course that would now fail is never touched: it goes into `recheck_live_failures.json` and the report.

A run takes two windows of parks, each sorted and moved on by the week number so nothing is stored between runs: up to `--max-parks` (5) of the parks with a held course, then up to `--max-live-parks` (10, or 0 for none) of the parks with none, whose courses are all live. `--park` narrows both to one park, whichever list it is in. A park whose fetch fails is skipped and named in the report; it is never read as a failing course.

Ahead of both windows go the parks named in the committed `recheck_live_failures.json`, up to `--max-recorded-parks` (5, or 0 for none), on top of the two caps and without moving either window. A recorded failure is therefore looked at again on every run: fixed on the map, its entry goes that week; still failing, its entry stays byte for byte and the run writes nothing. A park taken first is visited once, even when its window also takes it. The record a run reads is the one on the branch it runs from, so a failure counts from the run after its report pull request merges. An entry for a park whose catalogue folder has been removed is dropped from the record by the run, which names the park in the report. `--park` narrows which recorded parks are rebuilt and not this: a narrowed run drops every such entry as a weekly run does, and leaves the entries of the other parks that still exist as they are.

The report (`--report-md`, which the workflow also writes to the run summary) ends with **This run**: each park visited, in order, with why it was taken, the seconds it took and what was found, then the parks left out and why (past a cap, no catalogue folder, unbuilt). The smallest run that still does the whole job is one park:

```sh
node scripts/parks/recheck.mjs --report-json "$TMPDIR/recheck.json" --report-md "$TMPDIR/recheck.md" --max-parks 1 --max-live-parks 0 --max-recorded-parks 0 --park us-va/pocahontas
```

That command calls the OSM API, Overpass and USGS 3DEP. The tests (`lib/course_recheck.test.mjs`) inject the fetch and the build and reach nothing.

### The weekly closure dates check

`closure_dates.mjs` re-reads the pages each dated closure cites and says whether its dates still agree (issue #1647, decisions § 3206). The **Park closure dates** workflow runs it every Wednesday; `docs/features/park_courses.md` (The weekly closure dates check) has the rules. It edits only `reopens_on` in `park.json` and the same date in the rebuilt `manifest.json`. When you merge its pull request, or act on a closure it lists, also bring the entry's `closure` text and the review's `checked_at` up to date by hand.

```sh
node scripts/parks/closure_dates.mjs --list
node scripts/parks/closure_dates.mjs --dry-run --report-json "$TMPDIR/dates.json" --report-md "$TMPDIR/dates.md"
```

`--list` reads files only and prints the closures due, in order. `--dry-run` calls the cited websites and writes nothing but the report. `--park <region>/<slug>` narrows either to one park, and `--max-closures` (40) caps a run. The tests inject the fetch and reach nothing.

To let the job read a closure, start its `trails` text with the trail's own name as the land manager writes it (`East Rim Trail, from ...`): a new date is only taken from a sentence that has that first name in it.

### The closure page check

`watch_closure_pages.mjs` re-reads the pages a park's spec cites and flags the park when a closure notice on one changed (issue #1647, decisions § 3205). The **Park closure pages** workflow runs it daily; `docs/features/park_courses.md` (Closure pages of parks with no feed) has the rules, what to do with its pull request, and the command to try one park. It never touches a course: it writes only `closure_pages.json`, and only through a pull request a person merges. Do not edit that file by hand.

It reads whatever `trail_review.source_urls` names, so when a manager has a closures or alerts page, cite it there: a page like that is read whole, and other pages only for their closure lines. Cite an event or programme page in the access note that uses it, not there: it says nothing of closures, and its address changes with each season. A page reported as moved or gone is fixed the same way, by its new address in the spec. A site whose alerts sit in one stable element, as Virginia's do, can get its own reader in `lib/closure_pages.mjs`; raise the reader's number when its output changes, so the next read is a first read and not a false change.

## Route guides

Every course's manifest entry carries a `route_guide` the build generates
(`lib/route_guide.mjs`, decisions § 2448): ordered steps (start, direction,
lap, junction, road, crossing, surface, climb, checkpoint, turnaround, finish)
from the ways the
course walks, their OSM names and tags, the snapshot's elevations and the
checkpoints. Clients render the steps in each locale, so nothing in it is
prose except the course's `getting_there` note. `--check` covers it like the
rest of the manifest.

Per course in `park.json`:

```json
"route_guide": {
  "getting_there": "Park at the boat-ramp lot. The start line is on ...",
  "ground_checked_at": null
}
```

- `getting_there` is free text in English (the guide's `lang`), at most 500
  characters: where to park and how to reach the start line. Write only what
  the park's own map or the spec's `start_note` supports.
- A course's `start_note` in `park.json` is the reviewer's summary of the
  course, read by no build, payload or client: nothing in it reaches a
  runner. Anything a runner must know before setting out goes in
  `getting_there` or comes from the data as a step (a ford, a road crossing),
  never only in `start_note` (decisions § 2664).
- `ground_checked_at` stays `null` until a person has walked the guide at the
  park. While it is null, every surface says the guide is drafted from map
  data and not yet checked on the ground.

A `climb` step is an up-leg of the snapshot's elevations that gains at
least 12 m at an average grade of 3.5 % or more, a dip under 4 m not ending
it (`climbs`). A climb that begins on the lead-in is given at 0 m and
measured from the start line, and one that tops out past the finish is
measured to the finish line; either is kept only if the part on the course
alone clears the same thresholds (`climbOnCourse`, decisions § 2858): the
runner is told about the climb they run, not the metres behind the start
or past the finish.

A `turnaround` step marks where an out-and-back stretch doubles back: the
walked node sequence reverses (… A, B, A …) and retraces at least 60 m of
the published course either side, and is not within 15 m of the start of
lap 2 or a later lap, where the lap step already says to go back out
(decisions § 2655). Lap 1's start is not such a boundary: a course whose
lead-in turns where lap 1 begins (Poor Farm's half at 173 m, Caledon's half
at 372 m) keeps that turnaround. It carries a
`landmark` only when another named way the runner is not on meets the course
at that node. When
you check a guide on the ground, check the turn is where the course really
turns; an out-and-back that turns at no node (a turn in the open) is placed
at the nearest node the trace used.

### Road crossings

A `crossing` step of `road` tells a runner where the course crosses a motor
road at grade: `{ "kind": "crossing", "crossing": "road", "name": "Hunter Mill Road", "signal": true, "at_m": 820 }`,
read as "0.8 km: cross Hunter Mill Road at the traffic light." (or "cross the
road. Watch for cars." when OSM gives no name and no signal). It is not the
`road` step kind, which is a stretch the course runs along a road.

The course ways alone cannot show a crossing, because the road through a
shared node is not in them, so the snapshot carries `road_crossings`: for
each course node a motor road passes through, the road's tags and its two
neighbouring nodes, and how far along each a traffic signal sits. A full
`fetch_snapshot.mjs` run fetches it (one Overpass query per park). For a park
whose snapshot is already committed, fetch it alone, which leaves the ways,
nodes and elevations exactly as they are, so no course line moves:

```
node scripts/parks/fetch_snapshot.mjs --road-crossings-only scripts/parks/catalogue/<region>/<park>
node scripts/parks/build.mjs scripts/parks/catalogue/<region>/<park>
```

A snapshot without `road_crossings` builds as it did before, with no road
crossings. The rule (`lib/road_crossings.mjs`):

- A road counts when `motorRoadClass` (`lib/course_geometry.mjs`) gives it a
  class: its `highway` is a motor road (`MOTOR_ROADS`, `_link` included) that
  `motorTrafficBarred` does not close, or it is a `highway=pedestrian` line
  open to motor traffic (`pedestrianMotorAccess`, not `area=yes`), named or
  not, as the lowest road class. A motor road is closed to cars when the most
  specific of `motorcar`, `motor_vehicle`, `vehicle` and `access` that is set
  is `no` or `private` and no motor mode (`bus`, `psv`, `taxi`, `hgv`,
  `goods`, `motorcycle`, `moped`) is open on its own; a road with none of
  these tags counts. `private` is one rule across classes (the same closed set
  `pedestrianMotorAccess` reads): authorised vehicles only, the class of a
  car-free park drive, so a driveway marked private is no crossing either. This one rule
  decides every road read: crossings, joins, course ends and `end_runout`,
  `course_end_roads.mjs`, the route guide (an unnamed car-free drive reads as
  a path), the scout and the trail review (decisions § 2826). A `service` road counts only when it has a name and is
  not a driveway, parking aisle, drive-through, alley or emergency access: an
  unnamed driveway is nothing a runner can look for, and naming every one would
  bury the roads that matter.
- It must be at grade: a road tagged `bridge` or `tunnel` does not count, and
  neither does a node where the course is on a bridge or in a tunnel on both
  sides.
- The course must cross it: the road's arms lie on both sides of the course's
  path through the node. A road that ends at the trail, or one the course turns
  onto, off or along (a `road_connectors` stretch), is no crossing.
- `signal` is set when OSM puts a traffic signal on the crossing node
  (`crossing=traffic_signals`, `crossing:signals=yes` or
  `highway=traffic_signals`) or on the road within 15 m of it
  (`ROAD_SIGNAL_NEAR_M`, a signal mapped on the junction beside the crosswalk).
  Marked and unmarked crossings read the same.
- A `trail_review` join is read as one point (`crossingNeighbours`): where
  OSM ends a trail on two nodes of the road it crosses, joined across it, the
  course comes in from before the join and leaves past it, so the crossing is
  still seen, by the guide and by the gate's `major_road_crossing`, and counted
  once (Shenandoah's Skyline Drive crossing at Big Meadows). A crossing read
  across a join counts an unnamed service road too (`crossableRoad`'s
  `overJoin`): there the runner steps off the trail over a lot drive or park
  road where OSM maps no path, so the guide says so (Frick Park's Lower Frick
  lot drive, Poor Farm's park road; decisions § 2817). A road running across a
  join's step between its two nodes touches no course node, so nothing can
  read it: the gate stages the park (`join_gap`) until the crossing is mapped.
- Crossings within 40 m along the course (`ROAD_CROSSING_MERGE_M`) are one
  when they share a name or one has none: the two carriageways of a divided
  road, or a road and the unnamed turn lane beside it.

Checking a guide (an owner step, done at the park):

1. `node scripts/parks/build.mjs scripts/parks/catalogue/<region>/<park>` and
   read the course's `route_guide.steps` in `manifest.json`, or open the
   course page on a preview deploy.
2. Walk or run the course with the steps in hand. At each junction check the
   turn and the trail name against the signs; check each bridge, ford, road
   crossing (its name and whether it has a traffic light) and surface change,
   and that each climb is where it says.
3. If a step is wrong, the cause is the data: fix the OSM way (name, `surface`,
   `bridge`, `ford`) or crossing node (`crossing=traffic_signals`) upstream and
   re-run `fetch_snapshot.mjs` (`--road-crossings-only` for a road crossing), or change the
   course's ways in `park.json`. Never edit `manifest.json` by hand; `--check`
   would fail it.
   Where OSM draws a bridge the land manager's map shows as a wet crossing,
   list the way in `trail_review.fords`: the guide follows that list over
   OSM's `bridge` tag, as the review does, and calls the crossing a ford.
   Where a listed ford way carries no `bridge` or `ford` tag (a long trail
   that crosses a stream through a shared node, or simply over it), the guide
   places a ford step wherever the walked line crosses one of the snapshot's
   `waterways`: the streams and rivers within 25 m of the listed ways
   (`lib/waterways.mjs`), which `fetch_snapshot.mjs` fetches whenever
   `trail_review.fords` lists a way, and `--waterways-only` adds to an
   existing snapshot without moving a course. A stream under a way the list
   does not name gives no step (OSM may simply not draw its culvert or
   bridge), and a listed way no waterway crosses gives none. Only a real
   crossing counts: a stream that starts or ends on the trail, or touches it
   and bends back, gives nothing, and a culvert (`tunnel=*`) passes under the
   trail. An intermittent stream is still a ford. A side channel that leaves
   and rejoins a stream of the same name, crossed within 60 m of the main
   channel, is one ford with it. The build refuses a park whose snapshot's
   `waterways.ford_ways` misses a way `trail_review.fords` lists, naming the
   `--waterways-only` run that fixes it. Shenandoah's Elkwallow half is the
   first (decisions § 2664).
4. When every step matches, set `ground_checked_at` to the date you walked it
   (`YYYY-MM-DD`), rebuild, and commit `park.json` with `manifest.json`. The
   next backend release writes it as `park_courses.route_guide_checked_at`.
5. A later rebuild that changes the course's steps means the check no longer
   covers them: walk the changed steps again before keeping the date.

What the generator will not do: name a landmark the snapshot does not hold
(`loopLandmark` needs a named water feature inside the loop, and
`fetch_snapshot.mjs` does not fetch water yet), or call a split between two
unnamed ways a junction unless the snapshot shows a branch there. Thresholds
(`SHORT_RUN_M`, `SURFACE_MIN_RUN_M`, `CLIMB_MIN_GAIN_M`, `CLIMB_MIN_GRADE`) are
at the top of `lib/route_guide.mjs`.

### Rail crossings

A `rail` step tells a runner where the course crosses a railway at grade:
`{ "kind": "rail", "at_m": 1446 }`, read as "1.4 km: cross the railway. Stop,
look and listen for trains." It has no other field, and it is a step kind of
its own rather than a `crossing` value: a client skips a step of a kind it
does not know but refuses a whole guide whose `crossing` it cannot read
(decisions § 2655), so a new value would have hidden every guide with one on
the installed apps (decisions § 2827).

The snapshot carries `rail_crossings`, like `road_crossings`: for each course
node a running railway (`railway=rail`, `light_rail`, `narrow_gauge` or
`preserved`, not `bridge` or `tunnel`) passes through, the node's crossing tags and each line's
tags and two neighbouring nodes, with the instance and its `osm_base`. A full
fetch writes it; for committed snapshots fetch it alone, then build. It takes
any number of parks and asks one Overpass query for all of them (the running
railways in each park's node bounding box, padded about 110 m), so the whole
catalogue is one request:

```
node scripts/parks/fetch_snapshot.mjs --rail-crossings-only scripts/parks/catalogue/*/*/
node scripts/parks/build.mjs scripts/parks/catalogue/<region>/<park>
```

`--rail-crossings-only --report` prints the crossings and writes nothing. A
snapshot without the field stages its park on `source_data`. The rule (`lib/rail_crossings.mjs`): the course crosses the
line when the line's arms lie on both sides of its path through the shared
node (a line split into two ways there is read as one), it is at grade unless
the course is on a bridge or in a tunnel on both sides, both ends of a
`trail_review` join on one line are one crossing, and parallel tracks
(different railway ways within 30 m, crossed in one pass) are one step, while
a second crossing of the same line (an out-and-back turning just past the
tracks) is a step of its own. A railway the course passes over or under without sharing
a node is no crossing, and neither is one OSM draws across the trail with no
shared node (a mapping gap the build cannot see).

Every committed snapshot's `rail_crossings` was fetched in one query on 2026-12-04 UTC (`fetched_at`; the evening of 2026-12-03 in the US; decisions § 2827). Four
parks have a course node on a running railway. Denali's courses and the
Huckleberry Trail's York Drive to Merrimac 5K cross one. The High Bridge
Trail's node is an unmarked spur meeting the trail about 80 m from the
Pamplin courses' start, and the Virginia Capital Trail's is a marked crossing
of the Richmond District line (`usage=branch`) about 26 m from the Shiplock
courses' start; neither is on a course, so neither gets a step.

## Race courses

A park course is the trail as it is, whatever its length. A race course must measure exactly a race distance (`5k`, `10k`, `15k`, `half`, `marathon`, `50k`, `50mi` = 80,467.2 m, `100k`), so it is built differently, under `race_courses` in `park.json`:

- `lead_in_via` runs from the start area to the loop, and `loop_via` goes once around the loop and back to where the lead-in meets it. Each is a list of OSM node ids walked in order along `osm_ways`. A race reuses parts of long, branching ways, so the via list is what pins the route: a junction and the node after it for every junction, plus a node about every 400 m. Without the extra pins, a hop several kilometres long along fire roads can be cut short by another part of the listed ways (the half-marathon loop traced 515 m short that way).
- `laps` repeats the loop. Marathon and ultra distances are laps of a shorter loop.
- The build cuts the same length off both ends of lead-in + laps + lead-in, so the course measures exactly the race distance. That puts the shared start/finish line on the lead-in. It refuses a course that comes up short, or one where the start line would land past the lead-in onto the loop. The start sits (distance - laps x lap) / 2 up the lead-in whatever the lead-in's length, so for either refusal lengthen the lead-in or pick a longer loop; shortening the lead-in never helps. A course that builds but whose start line sits on a lead-in edge its lap also walks, under 10 m up the lead-in, or within 10 m of the lap in a straight line, is held by the gate's `lead_in` check: the build refuses only what it cannot build, and a start this close to the loop is a fragile pick, not a spec error (decisions § 2817). It also refuses a lead-in whose traced path comes back through a node it has already passed, naming the course and the node: a lead-in runs out and back, so one that doubles back on itself covers that stretch four times while its distance can still look right.
- Each course's manifest entry lists `trail_names`, the OSM `name` of every way its line walks, sorted and each once (`lib/trail_names.mjs`, decisions § 3191). The load stores them in `park_courses.trail_names`, where the closures sweep looks up a trail an alert names. Nothing to write in `park.json`: a missing or wrong name is an OSM edit and a new snapshot.
- The stretch of the lead-in the cut removes, from its first node (the trailhead) to the start line, is the walk to the start (`lib/walk_in.mjs`, issue #1584). When it is 20 m or more (`WALK_IN_MIN_M`) the build writes it into the course's GeoJSON as a second feature, `kind: walk_in`, after the course line: a `[lng, lat]` LineString simplified like the course, ending exactly on the start line, with `distance_m` (the manifest's `start_line_from_lead_in_start_m`, rounded) and, when a public car park `course_ends` lists has its centroid within 150 m of the trailhead (`WALK_IN_CAR_PARK_MAX_M`, the gate's `START_PARKING_START_M`), that lot as `car_park`. `manifest.json` does not change. The load reads the feature into the payload's `walk_in` (`courseWalkIn`), refusing one that does not end on the start line or whose line and stated distance disagree, and `park_courses.walk_in` stores it. A reader that wants the course line must skip the `walk_in` feature; one that takes the first LineString already does. Out-and-back and point-to-point courses have no lead-in and carry no walk.
- The line follows the route, never the other way round. The database trigger that places a course's start and end lines aims each at the point 25 m along the course (`GATE_BEARING_LOOK_AHEAD_M`, mirroring `c_along` in `private.course_end_bearing`; a unit test reads the migration), so a bend within 25 m of an end skews its line. The build derives each bearing from the built points the same way and compares it with the course's direction over its first and last 5 m. Where the two are more than 10 degrees apart, the course's `manifest.json` entry gets a curated `start_gate` / `end_gate` (`lat`, `lng`, `bearing_deg`, `half_width_m`) for that end: on the course's end point, facing the course's direction over those 5 m, with the trigger's 15 m half-width (`GATE_HALF_WIDTH_SEGMENT_M`, mirroring `c_half_width`). The load writes it as a curator line, which the trigger never re-derives. An end within 10 degrees gets no curated line, so the trigger stays its only source. The build still refuses an end with under 10 m of line (`GATE_BEARING_MIN_LINE_M`, `c_min`): the trigger would place no line there at all. The Swift Creek 10K is the one curated course today: its line sits 14 m before the turn off the service road and derives 36.2 degrees off, so both its ends carry a curated line at 68.4 and 248.4 degrees.

Every race course names its `course_shape`: `loop` (above), or `point_to_point` / `out_and_back` (below).

Finding a loop that fits is a search over the park's trail graph. For L the loop length, N the laps, D the race distance and S the lead-in length, a loop fits when (D - 2S) / N <= L <= (D - 20 m) / N, the 20 m keeping the start at least the gate's 10 m up the lead-in, and the start must also lie at least 10 m from every part of the loop.

The loop need not be one ring. Deep Run Park's `loop_via` goes twice round the ponds, out and back on the woods path, and once more round, with `laps` 1 (it is not N identical laps). Where part of a loop repeats, the length guard cannot catch a skipped repeat (one pond lap is 13 % of the course, under its 25 %), so space the checkpoints closer than the repeated part's length: then each repeat holds a checkpoint earlier in the ring than the one before it, which only another pass reaches. Deep Run Park has 13 (`checkpoints_per_lap` with `laps` 1), and `park_course_real_geometry.test.ts` fails if a run that leaves out any pond lap is timed.

### Linear race courses

A rail trail gives runs no park loop can: a marathon with no laps. A `point_to_point` or `out_and_back` race course replaces `lead_in_via` / `loop_via` / `laps` with:

- `via`: OSM node ids along `osm_ways`, in running order, the same way the loop pins work. On a trail with no branches two nodes are enough.
- `anchor` and `offset_m`: which end of the via path the course is measured from (`via_start` or `via_end`) and how far in from that end it starts or finishes. A `point_to_point` anchored at `via_start` starts `offset_m` along the via path and runs exactly the race distance; anchored at `via_end` it finishes `offset_m` before the via path's last node (the Jamestown marathon finishes at the trail's mile 0). An `out_and_back` is anchored at `via_start`, which is its start and finish, and turns at half the distance.
- `via_ends_at_trail_end` (optional, `true`): the via path ends at the trail's end, and the build refuses it unless the via's last node is a dead end of `osm_ways`. Set it whenever a course is measured from the trail's end; picking that node by eye (the most easterly one) once put a finish 250 m short of the end, across a highway. Pair it with `offset_m` when the trail ends at a road: the Jamestown marathon finishes 50 m before the end so the finish line and the runout stay on the trail, clear of Colonial Parkway.
- A `point_to_point` via may double back to make up distance between two car parks: the Virginia Creeper Trail's Whitetop courses list the start node, a turn node about 1.4 km up the trail and then the finish end, so the course runs out, turns and comes back through its own start (decisions § 2981). Anchor it at `via_start` with `offset_m` 0, so the start is an OSM node and the cut adds no synthetic node to an edge the course walks twice; pick the turn node to place the finish, which moves two metres for each metre the turn does. The guide gives the turn a `turnaround` step, the gate counts the re-run toward `backtrack`, and `checkpoint_count` should put the first checkpoint within the matcher's 35 m of the turn (distance / (count + 1) close to the turn's distance), or a run that skips the out and back is still timed.
- `checkpoint_count`: evenly spaced. On an `out_and_back` they sit on the way out only, the last exactly on the turn, so none lands on top of another (the way back passes the same places) and a runner who turns early is never timed.

Where a cut falls between two OSM nodes, the build adds a synthetic node there (a negative id, never an OSM one; `cutSequence` in `lib/course_geometry.mjs`), so the foot-access and trail-review checks, and the route guide, see exactly the course and no more of the via path. A linear course's guide has no direction step. Its manifest entry carries `start` and `finish` (point to point) or `start_finish` and `turn_at_m` (out and back) instead of the loop fields.

OSM often maps a paved multi-use trail as `highway=cycleway` with no foot tag, which the build refuses. Where the land manager says the path is open on foot, record each such way in `trail_review.foot_confirmed` (way id to the land manager's word, with its source in `source_urls`). It lifts only that one refusal; any other reason on the way still refuses. Better still, fix the tag on OSM and drop the entry on the next snapshot.

## Loading a park

Every backend release loads the catalogue; nobody runs SQL in production. The
"Sync production state" step of `.github/workflows/release-backend.yml` runs
last, after the migrations and the Edge Functions (`apps/backend/scripts/sync-production-state.sh`, stages in
`scripts/prod_sync/run.mjs`, decisions § 2429). Its park stage, `sync.mjs`,
finds every `catalogue/<region>/<park>/manifest.json`, validates it as below,
and calls `private.load_park_catalogue` (migrations `20271126002425` +
`20271127002429` + `20271130002438`, decisions § 2425) once per park as the official club in
`publisher.json`, with the backfill flag on, in one transaction. The job's step
summary lists every course as `created`, `updated`, `unchanged` or `closed`.

- **Idempotent.** A course that already matches its manifest writes nothing and
  reports `unchanged`, so an unchanged catalogue is safe on every release.
- **Backfill only where it changes a result.** A backfill is queued for a
  `created` course, or when the line, a start or end line, or the checkpoints
  changed. A name, description, difficulty or source change queues none.
- **Staged parks are held out.** A park whose manifest `release` is `staged`
  is validated like the rest and never loaded: each of its courses is a
  `staged` row in the step summary and the dry run, and the summary's note
  names the park and its reason. `load.mjs` refuses one too. Staging does not
  close a park that is already loaded. A held course of a live park is left
  out of the load and named in the payload's `held`, so the load neither
  creates nor closes it; the summary reports it `held_live` when it is
  already loaded and open, else `staged`. A park or course unstages by passing the gate:
  fix what its `gate_failures` name (reroute, move an end, refetch the
  snapshot), rebuild, commit `park.json` with the outputs, preview with a
  `dry_run` dispatch (its courses move from `staged` to `created`), and
  publish a `backend@*` release.
- **Never deletes.** A course its park's manifest no longer names is set
  `closed` ("Removed from the park catalogue."), keeping its segment and every
  effort, and reopens if the manifest names it again. A closure an operator
  set is never touched.
- `publisher.json` holds the official club only: `club_slug`, and `club_id` as
  a cross-check (a public id, not a secret). No author is committed. The stage
  first calls `private.resolve_club_publisher` (migration `20271127100001`),
  which returns the club's active owner, else its active admin with the
  earliest `joined_at` (then the lowest user id), so an ownership change never
  breaks a release. It fails the stage, rolled back, when the slug's club is
  not the committed id, is not verified, public and visible, or has no active
  owner or admin. The account it picks is one `load_park_catalogue` accepts,
  so the routes it writes are official; after an ownership change they are
  re-authored to the new account (`updated`, no backfill). The summary's
  `published_by` column names it.
- Every `courses` entry and every `race_courses` entry becomes a park course. A
  race course is a `loop` (its start and finish are one line on the lead-in),
  and its route's `official_distance_m` is the race distance.
- `park_courses.laps` is a race course's `laps`. A trail course takes its
  entry's `laps` if it has one, else 1 for a `loop` and null for an
  `out_and_back` or `point_to_point` course (decisions § 2438).
- Each course's `shared_use` is written to `park_courses.shared_use`
  (migration `20271215120001`); a change reports it `updated` with no backfill.
- Each course's `route_guide` and `route_guide_checked_at` are written to the
  `park_courses` columns of those names (migration `20271212001344`). A change
  to either reports the course `updated` with no backfill.
- The manifest's `attribution` is written to `park_courses.attribution` on
  every course, and only there: the segment's and route's description is the
  course's own text. The first sync after migration `20271130002438` reports
  every course loaded before it `updated` (the credit leaves the description,
  laps and attribution are written), with no backfill.
- It refuses what the database would, before connecting: a bad slug or
  vocabulary value, more than 50 checkpoints, a coordinate out of range, a
  GeoJSON whose line no longer matches the manifest (point count, or length
  more than 1 % off), a loop whose ends are more than 25 m apart, a race course
  that does not measure its race distance, laps that are not a whole number
  from 1 to 1000, an attribution over 300 characters, a `shared_use` outside
  its vocabulary, and any string naming parkrun or parkwalk.

To preview a change against production, run the Release Backend workflow by
hand with `dry_run` on (the default): it runs only the sync, behind the
`production` environment approval, and rolls it back after writing the table.
With `dry_run` off, from `main`, it syncs without a release.

### Fallback: the SQL by hand

Only when the workflow cannot run. Both commands print SQL and connect to
nothing; run the output with `psql` on the service-role connection.

```
node scripts/parks/sync.mjs [--dry-run] > sync.sql
node scripts/parks/load.mjs scripts/parks/catalogue/us-va/pocahontas \
  --club-id <official club uuid> --author-id <owner/admin uuid> [--enqueue-backfill] > pocahontas.sql
```

`sync.mjs` prints the whole release transaction (`--dry-run` ends it in a
rollback). `load.mjs` prints one park's call; with `--enqueue-backfill` it has
the same backfill rule as the sync.

The steps around a load are in [park_courses.md § Loading courses](../../docs/features/park_courses.md#loading-courses).

## Line survey

Issue [#1588](https://github.com/jaredhoward-dev/threkir/issues/1588): a course
line traced from OSM can sit metres off the ground, and the public runs
recorded on a course show where. The measurement is
`apps/job_worker/internal/linesurvey/survey.go` (`Survey`): the
line is walked in `StationM` (10 m) stations, a fix projects onto the nearest
point of the line, fixes reported worse than `MaxAccuracyM` (15 m) or
further than `MaxOffsetM` (50 m) from the line are dropped, each runner
counts once per station (their fixes averaged first), and a stretch the line
revisits (a lap, a lead-in run back) folds onto its first pass. Per station it
gives the distinct runners, the median sideways offset in metres (negative
left, positive right of the drawn direction) and the interquartile range.

An operator pulls the aggregates to `catalogue/<region>/<park>/line_survey.json`
(§ Pulling the surveys below); no run, runner id or fix leaves production. The
file's shape:

```
{
  "station_length_m": 10,
  "courses": [
    {
      "course": "beaver-lake-trail",
      "matcher_version": 4,
      "line_version": "<the line's version as the table records it>",
      "surveyed_at": "2026-12-07T03:00:00Z",
      "stations": [
        { "station_m": 0, "runners": 7, "median_offset_m": -4.6, "iqr_m": 1.2 },
        { "station_m": 30, "runners": 5, "median_offset_m": 0.8, "iqr_m": 3.1 }
      ]
    }
  ]
}
```

`station_m` is where the station's stretch starts and must increase along the
course; a station with runners carries both offsets; `station_length_m` is the
spacing the pull was made at, so the report shares no constant with the
worker. The table stores only stations with five or more runners, so a pulled
file has gaps where fewer passed, and a gap ends a flagged stretch. The file's
only time is each course's `surveyed_at`: there is no time of the pull, so
pulling twice with nothing new changes no byte. The report:

```
node scripts/parks/survey_report.mjs [--region us-va] [--park <slug>]
```

It connects to nothing and exits 0. For each surveyed course it lists the
stretches where the line looks wrong: runs of adjacent stations, each with
`MIN_RUNNERS` (5, the vetted-runner floor) or more runners, a median offset of
`FLAG_OFFSET_M` (4 m) or more to one side and a spread (`iqr_m`) of
`FLAG_MAX_IQR_M` (6 m) or less, held for `FLAG_MIN_LENGTH_M` (50 m) or more,
each with from and to in metres, the mean offset and side, the fewest runners
of its stations, and an OpenStreetMap link to its middle from the course's
built GeoJSON (`lib/survey_report.mjs`). A wide spread is trees or a canyon
and is not flagged. A course with nothing flagged says so; one with fewer than
five runners at every station says how many it has; with no `line_survey.json`
anywhere it says no survey has been pulled. What a flagged stretch leads to is
Slice 3 of the issue: fix the OSM way first, else a `line_corrections` entry
(§ Line corrections below).

### Pulling the surveys

`survey_pull.mjs` is the operator's step, run on the operator's machine and
never in a review session or in CI. It needs `psql` on `PATH` and takes the
connection the release's own database steps take
(`apps/backend/scripts/lib/db_url.sh`), from the environment:

| Variable | What |
|---|---|
| `SUPABASE_DB_URL` | the production connection string. A password inside it is dropped when `SUPABASE_DB_PASSWORD` is set, and refused when it is not, because the URL is on `psql`'s command line |
| `SUPABASE_DB_PASSWORD` | the database password. It reaches `psql` as `PGPASSWORD` and is never printed, logged or written |

```
node scripts/parks/survey_pull.mjs --dry-run
node scripts/parks/survey_pull.mjs [--region us-va] [--park <slug>]
node scripts/parks/survey_report.mjs
```

Export the two variables in the shell that runs it, from wherever the operator
keeps them. The script reads no secrets file and calls neither `aws` nor
`sops`; an operator who decrypts the values with `sops` names the profile on
that command (`AWS_PROFILE=<profile> sops ...`), as every operator command in
this repo does. Do not paste either value into a session, a commit or an
issue.

What it does:

- **One read-only query.** `SURVEY_PULL_SCRIPT` in `lib/survey_pull.mjs` is one
  transaction that starts `set transaction read only` and ends in `rollback`,
  so the database refuses a write whatever role connected. It selects the
  aggregates, each course's park and slug, and the versions the course is on
  now (`private.segment_matcher_version()`,
  `private.course_line_version(waypoints)`). It reads no run, user or track;
  the table has none to read.
- **Current surveys only.** The table keeps a survey under the matcher version
  and line version it was measured on. Only the one filed under the course's
  current pair is written. A survey of a line the course no longer has, or
  under an earlier matcher version, is skipped and counted: its metres are
  along a line the catalogue no longer draws. The worker's next survey of the
  course (weekly, or an hour after a new effort) files a current one.
- **One file per park**, for the parks and courses the committed manifests
  name (a park is found by its manifest's `park.slug`). Courses are sorted by
  slug and stations by `station_m`, in the catalogue's compact JSON layout. A
  survey of a park or course the catalogue does not name is skipped and
  counted. A park that already has a `line_survey.json` and no current survey
  left is rewritten with no courses, so an old line's figures do not stay in
  the tree.
- **Nothing else.** It writes no file but those, commits nothing, and prints
  counts only: surveys and stations written, files changed or already up to
  date, and each kind of survey skipped. `--dry-run` runs the query and prints
  the same counts without writing. `--region` and `--park` narrow the pull to
  one region or one park directory.
- **`--local`** reads the local stack's database (port 24322) instead of the
  environment, for trying it against a seeded stack.

A row out of shape (a station off the 10 m grid because the worker's `StationM`
changed, a station stored twice, a column missing) stops the pull with nothing
written. Review the diff and commit the files in a PR like any catalogue
change. The report cannot tell that a course was rebuilt and loaded after the
pull: pull again after a release that changes a line.

The table, the `course_line_survey` job kind and its default-off flag are in
(decisions § 2925); until the flag is on the table is empty and a pull writes
nothing.

## Line corrections

A stretch the survey report flags is fixed in OpenStreetMap first: redraw the
way where its trace is wrong (checked against imagery and the land manager's
own trail layer, not against runners' tracks alone), re-fetch the snapshot and
rebuild. The course stays plain OSM and the map improves for everyone. Where
that cannot be done in time, the course's entry in `park.json` (under
`courses` or `race_courses`) may carry `line_corrections` (decisions § 2921):

```json
"line_corrections": [
  {
    "from_m": 1500,
    "to_m": 1800,
    "shift_m": -4.6,
    "reason": "the way is traced from 2014 imagery under canopy; OSM changeset pending review",
    "surveyed_on": "2026-12-07",
    "runners": 7
  }
]
```

| field | meaning | refused when |
|---|---|---|
| `from_m`, `to_m` | the stretch, in metres along the course line **as built without any correction** (the line the survey measured, and the figures the report prints) | missing, `from_m` not before `to_m`, under 50 m long (`CORRECTION_MIN_LENGTH_M`, the report's `FLAG_MIN_LENGTH_M`), `to_m` past the end of the line's first pass over its ground, or two ranges overlapping or closer than both their tapers |
| `shift_m` | how far the stretch moves sideways, with the survey's sign: **negative to the left of the direction of travel, positive to the right**. The report's offset for the stretch is the shift that puts the line under the runners | under 4 m (`CORRECTION_MIN_SHIFT_M`, the report's `FLAG_OFFSET_M`) or over 15 m (`CORRECTION_MAX_SHIFT_M`: the survey drops every fix reported worse than 15 m, so it cannot place the ground further off than that; a trail drawn further away is a different trail, which is an OSM fix or a `realignments` entry) |
| `reason` | why OSM was not fixed instead | empty |
| `surveyed_on` | the date of the survey the figures come from, `YYYY-MM-DD` | not a date |
| `runners` | the fewest distinct runners at any station of the stretch, as the report prints it | under 5 (`CORRECTION_MIN_RUNNERS`, the report's `MIN_RUNNERS`) |

An unknown field, an empty list or anything else that cannot be applied as
written fails the build, naming the course and the entry. The spread threshold
(6 m) is the report's to apply; an entry does not record it.

**What the build does** (`lib/line_corrections.mjs`, `correctGround`). The
correction moves the course's ground, not its drawn points: the course gets
its own copy of the snapshot's node table and of its ways, with every vertex
in the range moved `shift_m` across the direction of travel (at a bend, along
the bisector, so both legs sit the shift from where they were) and a
synthetic node (a negative id) where the range begins and ends, so the shift
is exact from `from_m` to `to_m` to within a centimetre. Outside the range the
shift runs out in a straight line over a taper of five times the shift and
never less than 10 m (`taperM`): the line turns by at most about 11 degrees
where the taper meets it and never jumps. A range that starts at 0 or ends at
the end of the line has no taper there and moves the end itself. The builder
then traces the course again over that ground and runs every later step as
for any course: a race course is cut to its exact distance after the
correction (so its start line gives way by the metres the correction adds),
and the distance, gain, start and finish lines, checkpoints, route guide and
go-live gate are all measured from the corrected line. Another course over the
same ways is not touched: a correction is one course's own, because the
survey that justifies it is.

**Ground passed more than once.** A lap, a lead-in run back and the way back
of an out-and-back are named once, on the first pass, as the survey folds
them; every pass moves with it because they share the nodes. `to_m` cannot
reach past the first pass (the turn of an out-and-back; the end of a lapped
course's first lap). A correction and its tapers cannot move a node the line
passes again on another path: the junction where a lead-in meets its loop, a
crossing, or a closed loop's own start and finish. End the range short of it.

**What a correction may not move.** Each of these fails the build, naming the
node and its place on the line:

- a node of a `trail_review` join, a land-manager connector or a realigned
  stretch. Its place comes from that entry, not from the OSM trace the survey
  measured, and the park-level gate checks (`gateParkJoins`,
  `gateParkConnectors`, `gateParkRealignments`: the gap, the motor roads
  across it, the distance to the cited line) read it from the snapshot. With
  the refusal, no course's corrected ground differs from the snapshot where
  those checks look;
- a vertex where the line turns more than 120 degrees (`MITER_LIMIT`), a
  switchback: carrying both legs the full shift round it would throw the
  corner more than twice the shift out along the bisector, and stopping it
  short would leave both legs under the shift the entry claims.

**The gate on a corrected course.** Every per-course check (`gateCourse`,
`gateCourseNotes`) reads the course's corrected nodes, ways and drawn line.
The snapshot data it reads beside them is keyed by node id (road and rail
crossings), which a correction does not change, or by place (`course_ends`):
an end a correction moves more than 10 m (`END_MATCH_M`) from the fetched
entry holds the course on `source_data` until
`fetch_snapshot.mjs --course-ends-only` is run again, the same rule as for any
course whose end moves.

**What the manifest records.** The course's entry carries the applied
`line_corrections` (each with its `taper_m`); `geometry_source` stays `osm`
and `source_ref` still cites the ways. The park's `attribution` gains "some
course lines adjusted using runs recorded on the course", which is the credit
every course page and export of that park shows. That wording is not final:
the licence review on #1588 (OSM geometry under ODbL mixed with our own
measurements) confirms it before any course carries a correction.

After a corrected course is surveyed again, the new report's metres are along
the corrected line. Revise the entry rather than adding to it, and prefer
getting the OSM way fixed and deleting the entry.

No committed course carries a correction yet: no survey has been pulled.

## Licence

Everything under `catalogue/` that comes from OpenStreetMap (`snapshot.json`, the `.geojson` files and the geometry in `manifest.json`) is © OpenStreetMap contributors and available under the [Open Database License 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Elevations are from the USGS 3D Elevation Program (public domain). Course pages and GPX exports must credit "© OpenStreetMap contributors".
