# Turn-by-turn offline trail navigation + condition reports — implementation plan

> **Status:** Shipped 2026-06-19 (backlog row #5). All three pieces landed: community **condition reports** (web canonical + mobile, migration `20270215_001`, privacy-redacting `route_conditions_for_viewer` RPC, `decisions.md § 171`); **offline tile packs** (mobile, sibling on-disk cache + read-through live map, `decisions.md § 170`; the read-through provider was never connected to a map until 2026-10-05, so packs downloaded but were not drawn. It now reaches the recorder and route detail through `basemapTileLayer(offlinePackRouteId:)`, `decisions.md § 1748`); **turn-by-turn voice cues** (mobile, self-contained geometric generator over the route polyline — open question #1 resolved in favour of the geometric generator, no external routing engine, `decisions.md § 169`). The rest of this doc is the original implementation plan, kept for reference. **Prod gates** (code shipped, deploy-gated): `/audit/privacy-zones` on the conditions surface; MapTiler-ToS confirmation for bulk tile persistence (open question #3) before offline packs ship against the prod tile source (else use self-hosted Protomaps). Tracked in [roadmap.md § Planned features](../product/roadmap.md#planned-features--specced-2026-06-15).

## Goal & user value
Three deferred pieces of parity backlog #5 ("Trail / offline navigation"). For a
runner heading out on a saved route, especially on trail with no signal:
1. **Route condition reports** — community-sourced notes ("creek crossing flooded",
   "trail closed for logging", "ice on the north face") attached to a route, with a
   freshness/severity signal, so a runner knows what they'll hit before they go.
2. **Offline tile packs** — download the map tiles covering a route's bounding box
   to disk so the live map renders with zero connectivity (today only the route JSON
   is pinned via "Save for offline", decisions §64 — the map itself goes blank offline).
3. **Turn-by-turn voice cues** — spoken "in 200 m, turn left" cues generated from the
   route polyline, layered onto the existing TTS audio-cue stack while following a route.

"Save for offline" (per-route pin) + the phone→Wear OS DataLayer push of starred
routes already ship (decisions §64). This plan adds the three remaining capabilities.

## What already exists to build on (verified)
- **Route-attached table + RLS pattern to copy:** `route_reviews` —
  `apps/backend/supabase/migrations/20260414_001_route_reviews.sql` +
  `20260627_001_route_reviews_insert_gate.sql` (the visibility-gated INSERT: `auth.uid() = user_id and exists (select 1 from routes where routes.id = <table>.route_id)`; owner-self read; owner-only update/delete). The newest route-attached table is
  `route_markers` (`20270129_001_route_markers.sql`) — copy its shape for: own table (not a `routes.*` jsonb field), `route_id`/`user_id` FKs with `on delete cascade`, a `kind` narrow union via CHECK + TS union + `check_constraint_unions.mjs` PAIRS entry, a `meta jsonb`, visibility via `private.is_route_visible_to`, and a `*_for_viewer()` SECURITY DEFINER read RPC that redacts in-privacy-zone points (decisions §33).
- **Web data helpers to mirror:** `apps/web/src/lib/core/data.ts` — `fetchRouteMarkers` (line ~7232, calls the `route_markers_for_viewer` RPC as a GET and throws on a failed read rather than answering `[]` — decisions §1703), `addRouteMarker` (~7242), `asRouteMarker` (~7215). `route_reviews` has the analogous review CRUD in the same file.
- **types.ts overlay pattern:** `apps/web/src/lib/types.ts` — `RouteMarkerKind` union (line 84), `RouteMarker = Omit<RouteMarkerRow, 'kind' | 'meta'> & { kind; meta }` (line 93). Copy for `RouteConditionRow` → `RouteCondition`.
- **Web route-detail surface:** `apps/web/src/routes/routes/[id]/+page.svelte` (+ `+page.ts`, + a `roadbook/` child) — where a conditions panel mounts on web.
- **Mobile route-detail surface:** `apps/mobile_android/lib/screens/route_detail_screen.dart` + `public_route_screen.dart` (read-only mirror). Reviews/segments/photos panels already mount here (`widgets/segments_panel.dart`, `widgets/route_photos.dart`) — a `widgets/route_conditions.dart` follows the same shape.
- **Offline pin store (decisions §64):** `apps/mobile_android/lib/local_route_store.dart` — `pinOffline` / `unpinOffline` / `isOfflinePinned`, sidecar `offline_pinned_route_ids.json`, `offlinePinnedRoutes` getter (lines 27–61). The tile-pack download hooks onto the existing pin toggle.
- **Tile cache (disk):** `apps/mobile_android/lib/tile_cache.dart` — `FileCacheStore` over `${cacheRoot}/map_tiles` (lines 47–51), shared by every `flutter_map` via `flutter_map_cache` + `dio_cache_interceptor`. The offline pack writes into a *sibling* directory so it isn't LRU-evicted with the general cache.
- **Tile format:** PMTiles via tileserver-gl (`docs/ops/protomaps_local_setup.md`); prod tiles are MapTiler raster. A tile pack is the set of `{z}/{x}/{y}` raster tiles along the route's line, at zoom 16 and every zoom above it up to the one that shows the whole route.
- **Turn-cue geometry foundation (parity pair already exists):** `apps/web/src/lib/routes/route_geometry.ts` ↔ `apps/mobile_android/lib/route_geometry.dart` — `interpolateAlongRoute`, `progressAlongRoute` (projects a live GPS fix onto the polyline → cumulative distance, searching around the previous match so a loop or out-and-back is followed rather than snapped to whichever pass is nearest), `polylineLengthMetres`. The turn-cue generator consumes these; on the run screen the live "distance to next turn" reads the recorder's own match, `RunSnapshot.routeAlongMetres` (the same matcher, ported into `packages/run_recorder`).
- **TTS stack to layer onto:** `apps/mobile_android/lib/audio_cues.dart` — locale-aware (`tts*` ARB keys, `setLanguage(ttsLanguageTag(...))`), already wired into `run_screen.dart` for split/pace/off-route cues with `_ttsCue('name', () => ...)` best-effort wrappers. Off-route detection already runs in `packages/run_recorder` while following a route.
- **Course-marker pin vocabulary to reuse on the conditions UI:** `apps/web/src/lib/routes/route_markers.ts` ↔ `apps/mobile_android/lib/route_markers.dart` (`ROUTE_MARKER_KINDS`, pin colour + i18n label key per kind). The conditions feature gets its own narrow-union kind set in the same style.

## Data model / migrations
One migration: `route_conditions`. Walk to a fresh date (CLI parses version as
`YYYYMMDD`; same-day collides) — use the next free date after the latest
(`20270202_001_search_clubs_club_links.sql`), e.g. `20270203_001_route_conditions.sql`.

```sql
create table route_conditions (
  id          uuid primary key default gen_random_uuid(),
  route_id    uuid references routes(id) on delete cascade not null,
  user_id     uuid references auth.users(id) on delete cascade not null,
  condition   text not null
              check (condition in ('clear','muddy','flooded','snow_ice',
                                   'overgrown','closed','hazard','other')),
  severity    text not null default 'info'
              check (severity in ('info','caution','impassable')),
  note        text check (note is null or length(note) between 1 and 500),
  -- optional anchor point along the route (e.g. "creek crossing at 4.2 km").
  lat         double precision check (lat is null or lat between -90 and 90),
  lng         double precision check (lng is null or lng between -180 and 180),
  position_m  numeric(10,2),                 -- derived from route geom by trigger
  created_at  timestamptz not null default now()
);
create index route_conditions_route_recent on route_conditions (route_id, created_at desc);
```
- **`position_m` trigger:** copy `route_markers_set_position()` from `20270129_001` verbatim (ST_LineLocatePoint × geography length), guarded for null lat/lng (a condition without an anchor leaves `position_m` null).
- **RLS (copy `route_reviews` insert-gate exactly):**
  - SELECT: public via `private.is_route_visible_to(route_id, auth.uid())` (owner/public/club) + owner-self read of own conditions.
  - INSERT: `to authenticated with check (auth.uid() = user_id and exists (select 1 from routes where routes.id = route_conditions.route_id))` — gates on route visibility, blocks planting rows on enumerated private route ids.
  - UPDATE/DELETE: owner only (`auth.uid() = user_id`). Add a route-owner DELETE so an owner can clean up spam on their own route (mirror the rationale in `20260627_001`'s header).
- **`*_for_viewer()` read RPC:** `route_conditions_for_viewer(p_route_id uuid)` SECURITY DEFINER — returns visible conditions and **redacts the lat/lng of any condition anchored inside one of the route owner's privacy zones for non-owner viewers** (decisions §33; mirror `route_markers_for_viewer`). The web/mobile read goes through this RPC, not a raw select.
- **Narrow unions in lockstep:** add `condition` + `severity` to `apps/web/src/lib/types.ts` as TS unions (`RouteConditionKind`, `RouteConditionSeverity`) overlaid via `Omit & {...}`, and append both `(route_conditions, condition)` and `(route_conditions, severity)` to the `PAIRS` array in `apps/web/scripts/check_constraint_unions.mjs` so `parity-types` guards drift. Dart treats both as raw `String`.
- **Two codegen passes (mandatory, both committed in the migration commit):**
  - `cd apps/backend && npm run gen:types` → `apps/web/src/lib/database.types.ts`
  - `cd ../.. && dart run scripts/gen_dart_models.dart` → `packages/core_models/lib/src/generated/db_rows.dart`
  - Verify locally with `cd apps/backend && supabase db reset` first (CI's `parity-types` + `schema-codegen-drift` gate it).
- **Offline tile packs + turn cues need NO schema** — tile packs are an on-disk cache (a sibling-file concern like the offline pin, decisions §64); turn cues are derived pure logic.

## Web implementation (canonical)
Web is canonical for **condition reports** (a feature surface — build here first,
mirror to mobile). Offline tile packs + turn-by-turn voice are device-led
(physical-exception list, §24) and are **mobile-only** — web gets neither.
- `apps/web/src/lib/core/data.ts`: `fetchRouteConditions(routeId)` (calls `route_conditions_for_viewer`, fails closed to `[]`), `addRouteCondition(input)`, `deleteRouteCondition(id)`, `asRouteCondition(row)` — copy the `route_markers` helpers (lines 5200–5260).
- `apps/web/src/lib/types.ts`: `RouteConditionKind`, `RouteConditionSeverity`, `RouteCondition` overlay (copy the `RouteMarker` block at lines 83–95).
- `apps/web/src/lib/components/RouteConditions.svelte`: a panel listing conditions newest-first (condition chip + severity colour + relative age + note + optional "at X km"), with a "Report condition" composer (kind dropdown + severity + note + optional drop-a-point-on-the-map anchor) for signed-in users who can see the route. Mirror `RouteReviews`/`SegmentsPanel.svelte`. Severity colour + age decay (a 30-day-old "muddy" report is faded vs a 1-day-old one) computed by the parity helper below.
- Mount `RouteConditions.svelte` in `apps/web/src/routes/routes/[id]/+page.svelte` (and the shared/public route view) below the existing reviews/segments panels.

## Mobile implementation (Android + iOS twin)
All `lib/`+`test/` edits mirrored byte-identical to `apps/mobile_ios/` per commit
(decisions §39). No new nav destination (the bottom nav's four tabs — Home /
Fitness / Social / You, plus the docked centre button — stay untouched; everything
hangs off route-detail and the run screen).

### A. Condition reports (mirror web)
- `apps/api_client` (`packages/api_client`): typed `fetchRouteConditions` / `addRouteCondition` / `deleteRouteCondition` (route through `ApiClient`, not raw Supabase — mobile rule).
- `packages/core_models`: `RouteCondition` domain model if the row shape isn't 1:1 (it is close — likely just the generated row + the two raw-string union fields).
- `apps/mobile_android/lib/widgets/route_conditions.dart`: panel + report composer, sibling of `widgets/route_photos.dart` / `widgets/segments_panel.dart`. Owner + route-visibility gate the report affordance; report sheet uses `showFullScreenForm` / the modal idiom. Self-fetches on mount; failures fall back to an empty state (L4). Mounted on `route_detail_screen.dart` (full controls) + `public_route_screen.dart` (read-only).

### B. Offline tile packs
- `apps/mobile_android/lib/offline_tile_pack.dart`: a `ChangeNotifier`-style store + downloader. On "Save for offline" (the existing `LocalRouteStore.pinOffline` toggle on `route_detail_screen`), choose the `{z}/{x}/{y}` tiles along the route's line (`tilesForRoute`: half a zoom 16 tile each side, 150 to 300 m, with a per-pack tile-count ceiling), fetch each tile via the existing tile HTTP path, and write to `${documents}/offline_packs/<routeId>/{z}/{x}/{y}.png` (beside the route files, so neither the general LRU cache nor the OS clearing the app's cache can remove a pinned pack; packs an older build left in the cache directory move over at launch). iOS keeps the documents directory out of iCloud and device backups, and Android backup is off. Removing the pin or deleting the route deletes the pack dir. `pack.json` in the pack lists every tile it should hold and the map style, so a download cut short is known as partial after a restart. At launch `OfflineTilePackStore.reconcile` finishes those one at a time, stops when a run starts, and deletes the packs of routes no longer pinned. Progress (`downloaded/total`) is on the one shared store.
  - **Layered resilience:** the pack downloader is an L4 auxiliary effect — wrap each tile fetch in its own try/catch, never let a failed tile abort the whole pack or the pin toggle; surface "N of M tiles cached, retry" rather than a hard failure. A failed/partial pack must never break the online map path.
- Wire the live map (`widgets/live_run_map.dart` / `tile_cache.dart`) to **check the offline pack dir first** for a route being followed, then fall through to the network/LRU cache. The pack is read-through: present → serve from disk; absent → normal path, and with no signal (or 150 ms into a slow request) the nearest stored tile above is enlarged, since the recorder follows at zoom 19 and packs stop at 16. This is the only `tile_cache.dart` change.
- Pure helper for tile enumeration goes in the parity pair below (testable without I/O).

### C. Turn-by-turn voice cues
- Generate cues from the polyline via the new parity helper (below), at run start when following a route.
- `route_voice.dart` decides the cues from the route model and `TurnGuide`; `run_screen.dart` speaks them through `_ttsCue` and the cue queue, so a speech failure never disturbs the recording ([run_recording.md § Following a route](run_recording.md#following-a-route)). Gated on `Preferences.turnByTurnCues`, with the other voice cues in Settings, beside the chosen route on the Run tab, and in the route's options mid-run.

## Where the runner is

Issue #1636 § 2, § 3 and § 8; decisions § 3006 and § 3009. One model places a runner on the line they follow, and one reads the turns for them. Both are pure logic with a TS and a Dart copy held together by `fixtures/route_follow_cases.json`.

| | Web | Phone |
|---|---|---|
| The place on the line | `apps/web/src/lib/routes/route_follow.ts` | `packages/core_models/lib/src/route_follow.dart` |
| The next turn | `apps/web/src/lib/routes/turn_guide.ts` | `apps/mobile_android/lib/turn_guide.dart` (+ iOS twin) |
| The turns of a line | `apps/web/src/lib/routes/turn_cues.ts` | `apps/mobile_android/lib/turn_cues.dart` (+ iOS twin) |

`packages/run_recorder` holds a `RouteFollower` and publishes its answer as `RunSnapshot.routeProgress`. Wear OS (`recording/RouteFollower.kt`) and the Apple Watch (`RouteFollower.swift`) run one-way ports that replay the same fixture; neither watch has turn cues. The custom watch ports only the turns of a line and keeps its own follower (decisions § 3016). On the phone the voice (`route_voice.dart`), the top chip, the next-turn pill and the lock screen all read that one answer ([run_recording.md § Following a route](run_recording.md#following-a-route)).

**`RouteFollower`.** `update(fix)` for every fix the recording trusts for position, `credit(metres)` for distance counted from a fix it does not (weak GPS), `replay(track)` after a restart, `reset()`. Each returns a `RouteProgress`:

| Field | Meaning |
|---|---|
| `state` | `approaching` (not on the route yet: show only the way to it), `following`, `off_route` (past 40 m, until back within 20 m), `complete` (the end was reached: "to go" and every off-route warning retire). Dart: `RouteState.offRoute`. |
| `offRouteM` | Distance to the nearest point of the line. The one distance for "X to the route" and "X off route". |
| `alongM`, `remainingM` | Place on the line from its first point, and line left to the end being headed for. Null until joined; remaining is 0 once complete. |
| `basis` | How far `remainingM` can be trusted: `matched`, `estimated` (advanced by 20 m or more of credited distance: show as approximate), `held` (off the route, or weak GPS before the direction is known: show as on hold). |
| `direction` | `forward`, `reverse` or `unknown` along the line as drawn. |
| `lap`, `lapsDone`, `complete` | The lap being run (while complete, the one just finished), and the count of finishes. "Route complete" belongs to the fix on which `lapsDone` rises. A closed line clears `complete` 100 m into its next lap. |
| `headingDeg` | Direction of travel over the ground from the runner's last 10 m or more. Null until they have moved. |
| `back` | While `approaching` or `off_route`: `alongM` (the point to make for), `remainingM` (what is left from there), `bearingDeg` (compass), `turnDeg` (the same from the direction of travel: 0 ahead, 90 right, -90 left, 180 behind; null until moving). |
| `joined`, `held` | The raw facts `state` and `basis` are read from. |

**`TurnGuide(line, generateTurnCues(points))`.** `update(progress, fix)` after every follower answer; `next` is the turn ahead or null:

| Field | Meaning |
|---|---|
| `direction` | The side as the runner will meet it: swapped when the line is run in reverse, and worked out from where they are coming when `returning`. |
| `distanceM` | Distance to it now. Every turn has one, slight turns and U-turns included. |
| `then`, `thenDistanceM` | The turn after it and the gap between them, when that gap is 30 m or less: one instruction, "left, then right". |
| `returning` | The runner missed it and is on the way back. A turn counts as missed only once the route model says `off_route` beside it, so fixes 25 to 40 m out at a corner that is being taken change nothing. |
| `positionM`, `lap` | Together, the identity of the turn: what a cue already given is remembered by, so a second lap's turns are spoken again. |

`distanceTo(turn)` is the distance to a turn taken from an earlier `next`, worked out at the moment it is asked: a cue that waited behind another says a true distance, and a null answer means the turn is passed and the cue is dropped. Nothing is due before the route is joined, while the runner is off it (unless returning to a missed turn), or after the end of an open line.

**On the recording map.** Issue #1636 § 4, § 5 and § 9; decisions § 3014.

- **The next-turn pill** (`widgets/next_turn_pill.dart`, the `nextTurn` slot of `RunTopOverlay`) is at the top left, level with the "to go" chip at the top right. It shows `RouteVoice.guide.next`, the state the cues are spoken from, so the two cannot disagree, and it shows with voice cues off. An arrow and the distance count down, in the tens of yards or metres the voice uses; a smaller second arrow is the turn in `then`. At large text, where the pill and the chip cannot share a row, the pill takes its own.
- **Off the route** the pill is the way back: the warning colour, an arrow turned by `back.turnDeg`, and the same distance as the chip. It is the only off-route warning on the map, so it is pinned at the top of the column and always whole. With `returning` set, the missed turn is its second arrow. It stands down while a park course is timed, whose own warning names the checkpoint.
- **Screen readers** find the cue's own sentence on the pill ("In 120 yards, turn left, then right"). It is not a live region: the voice cue and the off-route announcement already say it.
- **The way ahead** (`RouteAheadLayer`) and **the start and finish** (`RouteEndsLayer`, the course maps' markers) follow `direction`: run in reverse, the arrows point down the line towards its first point and the two ends swap. A course's own lines or boxes take the ends' place.
- **Course markers** (aid stations, cut-offs and the rest) are the pins the route page draws, from the markers `CutoffPlan` holds, so they stay on the map out of signal.

**The fixture.** `fixtures/route_follow_cases.json`, written by `pnpm gen:route-follow` from `apps/web/src/lib/routes/route_follow_fixture.ts` and checked current by the web unit suite. `origin` is the lat/lng that `[0, 0]` stands for; every point is `[metres east, metres north]` of it (latitude adds `north / 111194.93`, longitude `east / (111194.93 * cos(10°))`). Each of the 22 `cases` has:

| Key | Content |
|---|---|
| `key`, `about` | Name and one line on what the run is. |
| `line` | The route. |
| `fixes` | The run, one fix per row, in order. |
| `credit` | `[from, to)` ranges of fix indexes that are weak: each goes to `credit` with its distance from the fix before it, not to `update`. |
| `answers` | Per fix: `[joined, along, remaining, off route, direction f/r/?, lap, complete, held]`. |
| `more` | Per fix: `[state a/f/o/c, basis m/e/h, laps done, heading, way back along, way back remaining, way back bearing, way back turn]`. |
| `turns` | The line's turns: `[position, direction]`. |
| `next` | `[fix, direction, then, returning, distance, lap]` at each fix where the next turn changes; a null direction is none. |
| `checks` | What is true of the runner by construction, with the fix index: the web suite holds the model to these. |

Metres are to 0.1 and compared within 0.2; angles within 0.2 degrees, round the compass. The runs: a loop, two laps, a start 70 m from the first leg and 10 m from the last, a walk to the start across the route, joining mid-loop, the loop reversed, an out-and-back, one turned early, a spur reversed, turning back, a missed turn and return, two corners taken with fixes 27 to 38 m out, rejoining ahead and behind, three close turns (17 m and 14 m apart), an out-and-back run from its finish, running on past the end, leaving a finished loop, weak GPS on a straight and round a corner, weak GPS from the first steps, a noisy straight line (no turns), a noisy line with one corner, and gaps in the fixes.

## TS↔Dart parity helpers
Two new pure pairs (kept in lockstep, matching test counts; the
`shared-library-syncer` agent flags divergence):
1. **`turn_cues`** — `apps/web/src/lib/routes/turn_cues.ts` ↔ `apps/mobile_android/lib/turn_cues.dart`.
   `generateTurnCues(waypoints, {minTurnAngleDeg, mergeWithinM})` → ordered
   `TurnCue { positionM, bearingInDeg, bearingOutDeg, direction: 'left'|'right'|'slight_left'|'slight_right'|'straight'|'uturn', distanceFromStartM }`.
   Pure geometry over the polyline (bearing deltas at each vertex, threshold to
   suppress noise, merge near-coincident vertices). Builds on `route_geometry`'s
   bearing/length primitives. Even though it's consumed mobile-only today, keeping
   it a parity pair lets web later surface a printable cue sheet and keeps the math
   reviewable on web. (If the user picks an external routing engine — see Open
   questions — this helper instead *consumes* the engine's returned turn list; the
   geometric generator stays as the offline fallback.)
2. **`tile_pack`** — `apps/web/src/lib/routes/tile_pack.ts` ↔ `apps/mobile_android/lib/tile_pack.dart`.
   `tilesForRoute(line)` → list of `{z,x,y}` along the line (slippy-map math),
   refusing a route over the cap. Pure — the actual fetch/write stays in
   `offline_tile_pack.dart`. Web side exists for testability + a future
   "download size" preview if web ever offers pack management.

## Tests (same commit as the piece)
- **Backend (pgtap):** `apps/backend/supabase/tests/rls_route_conditions_test.sql` (mirror the existing `rls_route_markers_test.sql` / `rls_route_reviews_test.sql` naming) — RLS: owner reads own on a private route, non-owner can't INSERT on an enumerated private route id (the insert-gate), public route is reportable by any signed-in user, owner can delete a foreign condition on their route, `position_m` derived, `route_conditions_for_viewer` redacts an anchor inside an owner privacy zone for a non-owner. (Remember: `runs` fixtures need `metadata.activity_type`; `"request.jwt.claims"` double-quoted; valid hex UUIDs.)
- **Web (Playwright):** `apps/web/tests-e2e/routes/route-conditions.spec.ts` (matching the existing `tests-e2e/clubs|social|messages` layout) — report a condition, see it in the panel, delete own; severity/age rendering; private-route negative (no report affordance when not visible).
- **Parity unit tests (matching counts both sides):**
  - `apps/web/src/lib/routes/turn_cues.test.ts` ↔ `apps/mobile_android/test/turn_cues_test.dart` (+ iOS twin): straight line → no cues, a 90° left → one `left` cue at the vertex, sub-threshold wiggle suppressed, U-turn detected, coincident-vertex merge, empty/1-point input, plus the densely-sampled group (a 90° corner sampled every 10 m → exactly one `left` cue at the corner; a 40° bend that used to vanish → its slight cue; a corner rounded over several vertices → one cue at its full angle; the same corner at five samplings → one cue each), then a 14 m stagger → a left and a right, a 5 m jog → nothing, and a recorded line with 2 m of wobble → its one corner and no turn on its straight. 17 each, identical cases.
  - `apps/web/src/lib/routes/tile_pack.test.ts` ↔ `apps/mobile_android/test/tile_pack_test.dart` (+ twin): every point of the line covered at every zoom, the box around it left out, counts for a 5 km, a marathon and a 100-mile route, count cap triggers, antimeridian. 11 each.
- **Mobile widget tests:**
  - `apps/mobile_android/test/route_conditions_test.dart` (+ twin): empty state, a seeded condition renders chip + age + note, report composer writes via the api stub, read-only on `public_route_screen`. Bake in the mobile-test gotchas (store I/O `tester.runAsync`, no `pumpAndSettle` on map animations, `showTopBanner` timer).
  - `apps/mobile_android/test/offline_tile_pack_test.dart` (+ twin): downloader with an injected fetcher (mirror `routing.dart`'s `OsrmFetcher` seam) — happy path writes N files, a failing tile is isolated (pack still partially completes), pin-removal deletes the dir, the count cap is enforced.

## i18n keys to add
**Every web locale** (`apps/web/src/lib/i18n/` — the dotted-key catalogues) AND
**all mobile ARBs** (`app_{en,de,fr,es,ja,pt_BR}.arb` + `pt` base, both twins),
real translations, then `flutter gen-l10n` + mirror `lib/l10n/gen/`. Representative:
- `routeConditions.title` / `routeConditionsTitle` → "Conditions"
- `routeConditions.report` / `routeConditionsReport` → "Report condition"
- condition labels: `routeConditionMuddy`, `routeConditionFlooded`, `routeConditionSnowIce`, `routeConditionOvergrown`, `routeConditionClosed`, `routeConditionHazard`, `routeConditionClear`, `routeConditionOther`
- severity labels: `routeConditionSeverityInfo` / `Caution` / `Impassable`
- `routeConditionsAtKm` (placeholder `{distance}`) → "at {distance}"
- `routeOfflinePackDownloading` (`{done}`/`{total}`), `routeOfflinePackReady`, `routeOfflinePackPartial`, `routeOfflinePackSize` (`{size}`)
- turn cues (TTS, mobile-only `tts*`): `ttsTurnLeftIn` / `ttsTurnRightIn` (`{distance}`), `ttsTurnLeftNow` / `ttsTurnRightNow`, `ttsSlightLeft` / `ttsSlightRight`, `ttsUturn`; settings toggle `prefTurnByTurnCues` → "Turn-by-turn voice cues"

## Docs to update
- `docs/product/roadmap.md` item 5: tick the now-shipped sub-features (conditions, offline tile packs, turn cues); update the "still deferred" clause. Record the routing-engine decision once made.
- `docs/product/parity.md`: add/flip a Trail-navigation row's Web (conditions ✓) and Android/iOS (✓) cells; note web is N/A for tile packs + voice.
- `docs/features/integrations.md` or a feature doc: the offline tile-pack design (sibling cache dir, read-through, zoom/count caps) belongs alongside the map-cache notes; the conditions table belongs in `docs/backend/api_database.md` (new table + RLS + the `_for_viewer` RPC).
- `docs/backend/metadata.md`: no change (no `runs.metadata` key added).
- `docs/architecture/decisions.md`: **append three short ADR entries** — (1) the routing-engine choice for turn cues (the open question, once answered); (2) offline tile packs are a sibling on-disk cache (not LRU-evicted, not in Supabase), extending the §64 offline-pin reasoning; (3) `route_conditions` is a `route_reviews`-shaped own table with a privacy-zone-redacting `_for_viewer` RPC.
- `apps/mobile_android/CLAUDE.md` + `apps/mobile_ios/CLAUDE.md`: add the new files (`widgets/route_conditions.dart`, `offline_tile_pack.dart`, `turn_cues.dart`, `tile_pack.dart`) + the new parity pairs to the lockstep list in the root `CLAUDE.md`.
- `apps/web/CLAUDE.md`: note `RouteConditions.svelte` + the new data.ts helpers + the two parity pairs.

## Gating / compliance
- **No paywall.** All three are free capabilities.
- **Privacy (must be fail-closed):** condition anchors can leak location, so the
  read path MUST go through `route_conditions_for_viewer` (SECURITY DEFINER,
  privacy-zone-redacting for non-owners) — the same §33 contract as
  `route_markers_for_viewer` / `clip_track_for_user`. On an RPC error no row
  reaches the panel: mobile's `fetchRouteConditions` throws and web reads
  `fetchRouteConditionsWithError`, and both panels show an error with Retry,
  never "No condition reports yet" (decisions § 2483). This is a privacy-boundary surface; flag it
  for the privacy reviewer at PR time (a `/audit/privacy-zones` run) — but write
  the whole code path now behind the fail-closed RPC; the review is a pre-deploy
  gate, not a reason to stub (CLAUDE.md "Compliance sign-offs gate prod, not code").
- **No third-party credential gate** unless an external routing engine is chosen
  for turn cues (see Open questions) — the offline geometric generator needs no
  key, so the feature ships fully without one; an external engine would be an
  additive enhancement behind its own key.

## Commit plan (ordered, path-scoped)
1. **Migration + codegen + pgtap** — `apps/backend/supabase/migrations/20270203_001_route_conditions.sql`, `apps/web/src/lib/database.types.ts`, `packages/core_models/lib/src/generated/db_rows.dart`, `apps/web/scripts/check_constraint_unions.mjs`, `apps/backend/supabase/tests/rls_route_conditions_test.sql`. (Run `supabase db reset` + both generators first.)
2. **Web conditions** — `apps/web/src/lib/types.ts`, `apps/web/src/lib/core/data.ts`, `apps/web/src/lib/components/RouteConditions.svelte`, `apps/web/src/routes/routes/[id]/+page.svelte`, web i18n catalogues, `apps/web/tests-e2e/routes/route-conditions.spec.ts`.
3. **`turn_cues` parity pair + tests** — `apps/web/src/lib/routes/turn_cues.ts` + `.test.ts`, `apps/mobile_android/lib/turn_cues.dart` + `apps/mobile_android/test/turn_cues_test.dart`, iOS twins.
4. **`tile_pack` parity pair + tests** — `apps/web/src/lib/routes/tile_pack.ts` + `.test.ts`, `apps/mobile_android/lib/tile_pack.dart` + test, iOS twins.
5. **Mobile conditions** — `packages/api_client`, `packages/core_models` (if a model is needed), `apps/mobile_android/lib/widgets/route_conditions.dart`, mounts in `route_detail_screen.dart` + `public_route_screen.dart`, mobile ARBs (both twins) + gen-l10n output, `apps/mobile_android/test/route_conditions_test.dart`, iOS twins.
6. **Offline tile packs** — `apps/mobile_android/lib/offline_tile_pack.dart`, the `tile_cache.dart` / `live_run_map.dart` read-through change, pin-toggle wiring in `route_detail_screen.dart`, ARBs, `apps/mobile_android/test/offline_tile_pack_test.dart`, iOS twins.
7. **Turn-by-turn voice** — `run_screen.dart` cue firing, `audio_cues.dart` phrases, `Preferences.turnByTurnCues` + Settings toggle, ARBs, tests, iOS twins.
8. **Docs sweep** — roadmap, parity, api_database, decisions (×3), the CLAUDE.md files.

Path-scope every commit (shared tree). Run the relevant test suite + `dart analyze` / web lint per commit.

## Open questions / decisions owed by the user
1. **Routing engine for turn cues (the flagged decision).** Three options:
   - **(a) Pure geometric generator (recommended default).** Derive turns from the
     saved polyline (the `turn_cues` parity helper). Zero dependency, fully offline,
     works on any route. Limitation: it announces *geometric* bends, not
     road/trail-name-aware instructions ("turn onto Oak St") — fine for following a
     known line, weaker than a true nav engine.
   - **(b) OSRM (already in the stack).** `apps/mobile_android/lib/routing.dart` +
     `apps/web/.../routing.ts` already speak to OSRM for the route builder; OSRM's
     route response includes turn-by-turn `steps`. Reuse it to get named-road cues
     — but it needs connectivity at *cue-generation* time (do it at route-save /
     pin time, cache the cue list on disk for offline playback). The public demo
     server has quota limits (already noted in `routing.dart`).
   - **(c) A dedicated nav SDK (Mapbox Nav / Valhalla / GraphHopper).** Richest, but
     a new dependency + likely a key + cost.
   **Recommendation:** ship (a) as the always-works offline baseline now (it
   unblocks the feature with no external dependency, matching the L1 "basics always
   work" contract), and layer (b) as an opt-in enhancement that pre-computes
   named-road cues at pin time and caches them — falling back to (a) offline. Confirm
   this before building, since it shapes whether `turn_cues` *generates* or *parses*.
2. **Offline tile-pack zoom range + size cap.** What max zoom + per-pack tile
   ceiling (disk budget)? Proposal: z10–z16 for the route bbox, hard cap ~5,000
   tiles/pack with a warning, packs counted against a global offline budget shown in
   Settings. Needs a number.
3. **Tile licensing for offline storage.** Confirm the MapTiler (prod) ToS permits
   bulk-downloading + persisting tiles for offline use; if not, the offline pack
   must use the self-hosted Protomaps/PMTiles path (`docs/ops/protomaps_local_setup.md`)
   for prod. This is a hard external gate on shipping tile packs — flag to the user.
4. **Condition freshness/expiry.** Should stale conditions auto-expire (e.g. a
   "flooded" report older than 30 days stops showing) or just fade? Proposal: never
   delete; the parity helper fades by age and the UI lets the reporter/owner delete.
   Confirm the decay policy.

## Sequencing for the implementer
1. Read `route_reviews` (`20260414_001` + the `20260627_001` insert-gate) and `route_markers` (`20270129_001`, incl. `route_markers_for_viewer` + the `position_m` trigger) — these are the templates for the table, RLS, and the privacy-redacting read RPC.
2. Resolve **Open question #1** (routing engine) and **#3** (tile licensing) with the user — both change what gets built. #2 + #4 can default per the proposals.
3. Write the `route_conditions` migration (copy the trigger + RLS + `_for_viewer` RPC), `supabase db reset`, run both codegen passes, add the `check_constraint_unions.mjs` pairs, write the pgtap. Commit (piece 1).
4. Build web conditions end-to-end (types → data.ts → `RouteConditions.svelte` → mount → i18n → Playwright). Commit (piece 2).
5. Build the `turn_cues` then `tile_pack` parity pairs with matching tests both sides + iOS twins. Commits (pieces 3, 4).
6. Mirror conditions to mobile (api_client → widget → mounts → ARBs → tests → twin). Commit (piece 5).
7. Build offline tile packs (downloader + read-through + pin wiring + tests + twin). Commit (piece 6).
8. Build turn-by-turn voice (cue firing + phrases + Settings toggle + tests + twin). Commit (piece 7).
9. `diff -rq apps/mobile_android/lib apps/mobile_ios/lib` (and `test/`) empty after each mobile commit. Run the privacy-zones audit on the conditions surface.
10. Docs sweep (piece 8): roadmap, parity, api_database, three decisions entries, the CLAUDE.md files.
