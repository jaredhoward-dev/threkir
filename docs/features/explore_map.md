# Explore map and the shared browse-map template

Issue #1558. Owner decision 2026-12-05: map pages follow **direction C**, one
Explore map with layers, the layer choices **inside Filters**, built as **one
template** every similar page reuses ([decisions § 2876](../architecture/decisions.md)).

## Why

A UX critique of Explore routes, Races & courses and the parks map found the
three map pages opening, locating, filtering and handling empty results three
different ways, covering the map with notes, and showing a park course as an
anonymous public route.

## The template contract (`MapBrowsePage`)

Web: `apps/web/src/lib/components/MapBrowsePage.svelte`, with
`MapLayersSection.svelte` for the layer switches. Its pure rules are in
`apps/web/src/lib/explore/map_browse.ts` (unit tests beside it). The mobile
twin is `ui_kit`'s `MapBrowsePage` over `MapFirstPage` (the floating search
bar with the layer line and the badged Filters button, the locate + zoom
stack, the peek / list / card sheet, and `MapLayersSection` for the Filters
sheet) with `apps/mobile_android/lib/map_browse.dart` as its pure half;
`map_browse` is a declared parity pair in
[parity_pairs.md](../architecture/parity_pairs.md) (decisions § 2886).

| Part | Contract |
|---|---|
| Search bar | Floats on the map's top edge. A query of two letters or more also lists, at the top of the sheet, routes anywhere (`public_routes`) and places (the geocoder); a pick flies there and opens the route's card. On the phone the same holds in the search sheet: named hits first, then Places (decisions § 2969). The bar's label names no layer ("Search by name or place"), since every layer and the geocoder are searched. The query, one line naming the layers that are on (`layerSummary`: "Routes · Park courses", or "Nothing shown"), and one Filters button. It is `FilterBar`, so the button, its badge and the sheet are the list pages' own. On the phone the Routes chips sit in the hub's control row, not in the map's search bar (decisions § 3162). |
| Filters badge | Counts the page's facets narrowed away from "any" (`filtersBadgeCount`): distance, surface, a lens other than Popular. Layers, the heat source and club pins are never counted: they choose what is drawn rather than narrow it. |
| Filters sheet | "Show on the map" first: a switch per layer (`ListRow` toggle), its colour as a dot that matches the map (`mapLayerColour`), and a one-line note. The page's facets follow. Every change applies at once. |
| Controls | One stack on the map's trailing edge: zoom + and − (WCAG 2.5.7's single-pointer zoom; decisions § 2881) above the round locate button. |
| Locate | One round button. It goes to the reader's place at a nearby zoom (12, the `openCamera` 'here' zoom) and never zooms out: a closer view keeps its zoom (web's `focus` takes the larger of the two). On the phone the fix also draws the reader's place as a blue dot (`ReaderPlaceDot`) with its accuracy as a ring in metres, above the layer pins, kept while the place is known (issue #1584). On the phone every map's button is called Locate me and spins until the fix lands (decisions § 3001). A refused or impossible location (`locateAction`) is a note at the top of the sheet saying how to allow it, never a toast or a card over the map. On web every locate, Explore's and the park course maps', is `locateReader` in `lib/explore/map_browse.ts` (`LOCATE_ZOOM` 12; a refusal already recorded never asks again); every web map that locates (Explore's `ParksMap`, the course page's `RunMap`, the park page's `ParkCoursesMap`) draws the reader's place through `readerPlace` in `lib/routes/reader_place.ts`: the same blue dot over a ring of the browser's accuracy radius in metres, resized on every zoom and capped at 4096 px across, none when the browser gives no accuracy, as the phone's ring (decisions § 2938, § 2978). On Explore the dot sits above the pins and under a focused one. |
| Opening camera | `openCamera`: the last view this browser kept, else the reader's place when location is already granted (opening never asks), else a frame round everything shown. A search handed over with the page outranks all three (`searchOpening`, decisions § 2971), on web (`?q=` in the link) and on the phone (`ExploreScreen.initialQuery`): once the catalogues have loaded the map frames the parks and segments the search names, or centres on the one it names at zoom 13, and no later kept view or fix moves it. It answers once: a search naming nothing in the catalogues opens as above, a search typed inside the page narrows in place, and a map the reader has moved is left alone. |
| Bottom sheet | Everything that is not the map. Collapsed (the peek): the count in view and, on web, the layer line; the phone shows the count alone (decisions § 3001). On the phone the sheet rests at the peek's own measured height above the system bar, and returns there when a card it rose for closes (decisions § 2998). Expanded: the list of what the view holds, per layer, and under it one "Show all" row per layer that has a full catalogue (parks: the list grouped by region), so the catalogue is one step further and the list never stops following the map (issue #1584). A tapped pin or line turns it into that item's card, with at most two actions. Every-layer-off, error and empty notes (with the closest item) are sheet content (`sheetState`). From 64rem the sheet stands beside the map with the list open. On a phone on its side it takes the start half of the screen, the list open and nothing to drag (see "A phone on its side" below). |
| Back | A selected card is a pushed history entry (`page.state.exploreSel`), so back closes the card before it leaves the page. |
| Credit | The locate button and the basemap credit sit above the sheet on a phone. |
| Announce | One aria-live line: the count in view and the layers. |

### Under the Routes tab on a wide screen (issue #1642)

Opened from the Routes tab (`?under=routes`, decisions § 3026) at 64rem or
wider, the template is `headed`: the run surface's header, its tab strip and
`RoutesViewNav` (Mine · Explore, Routes · Segments) stand above it, the search
bar is a toolbar row across the list and the map instead of floating on the
map, the map's name is an h2, and the list's rows are cards. Segments in the
switch is this same page with the Segments layer on, with a link to the
`/segments` catalogue. Below 64rem, and for Explore opened any other way, the
contract above is unchanged.

**Back from a route.** The route page's back link goes where the browser's
Back goes. Inside the app that is the page the reader left, as the address bar
read it (`referrerBack`, from the departure the root layout records): the
Segments view with its search, one route page from another, a club, a run. A
click goes back in history, so the filters and the open card are kept. The
link says "Routes" for `/routes` and for Explore under the Routes tab
(whichever of its views is open, since that is the Routes page, header and
tabs), "Explore" for plain Explore, and "Back" for anything else
(`routeBackPlace`). Each route page keeps its own target in its history entry,
so Back, Forward, a reload and Reverse all leave it right, and the roadbook's
link to its route goes back to that entry instead of adding a second one.

Opened cold (a shared link, a new tab), a route page has no page before it, and
the link is one of three fixed paths (`routeBackLink`, decisions § 3627):
`/explore?show=routes&under=routes` for `from=explore&under=routes`,
`/explore?show=routes` for `from=explore` with no or any other `under`, and
`/routes` for anything else. Explore's own route links carry those two
parameters (`routeHrefFromExplore`), which are read as an allow-list and never
copied into the link. With no `from`, a same-origin `/explore` referrer is read
the same way, on the first page of a visit only. A route reached through a page
the reader only passes through (signing in, a course alert, the builder it was
just saved from) uses these paths too. The helpers are in
`apps/web/src/lib/explore/legacy_redirects.ts` and
`apps/web/src/lib/util/back_target.ts`, tested beside them; the journeys are in
`tests-e2e/routes/heatmap-filters.spec.ts`.

**The list column.** The list beside the map is the page's content there, not
a sheet over a map, so each item in view is a `ListCard` (the layer's colour
dot, the name, the row's meta line); picking one does what the row does:
the card for that item, its pin and line marked on the map, back closing it.
The search's results in that column (Routes anywhere, Places) and the
"Which one?" list a tap on overlapping pins opens are the same cards: a place
carries the place glyph where a layer's row has its dot, and each card does
what its row did (a found route flies there and opens its card, a place moves
the map and lets the search go, a "Which one?" card opens that item). All four
lists are drawn by one component, `ExploreRows`
(`apps/web/src/lib/components/ExploreRows.svelte`), which takes the rows as
data and one `cards` switch: a `ListCard` per row when it is on, the sheet's
plain row when it is off. The page passes `cards={headed}` to every one, so a
list cannot be cards in one place and rows in another.
An empty view is one short `EmptyState` in place of the sheet's closest list:
"No routes in this part of the map" (or segments, in the Segments view), the
closest item of the view's own layer with its distance, **Show it on the map**
(the one filled button; it moves the map there at zoom 13, as the sheet's
closest row does) and **Build a route here** (`/routes/new?at=lat,lng,zoom`,
the map's centre). The closest route is the same `explore_nearest` read the
sheet's empty view makes, and the closest segment comes from the loaded
catalogue; another layer's closest item is never offered in its place, and a
read that failed or found nothing leaves the plain hint with Build a route
here, no filled button. The two rules are `listColumnView` and
`closestForView` in `apps/web/src/lib/explore/explore_list.ts`. A phone keeps
the sheet's rows and closest list: `listColumnView` is null below 64rem
whatever the link says, and `explore_list.test.ts` fails a pickable list the
page draws itself or without `cards={headed}`, a `ListCard` in `ExploreRows`
outside its `cards` branch, and the column's empty state rendered outside
that gate.

## Map page layout rules (issue #1631)

Part of the template contract (owner decision 2026-12-14, [decisions § 2989](../architecture/decisions.md)), written out in full in
[conventions.md § Map pages — seven layout rules](../architecture/conventions.md#map-pages--seven-layout-rules-issue-1631).
Every map page, browse or tool, web or phone, meets all seven; the baseline
below is what the map does, these are where its parts sit.

| Rule | The phone (`MapFirstPage`, `MapBrowsePage`) | Web (`MapControlStack`, `MapSheet`) |
|---|---|---|
| 1. Nothing under the system bars | The sheet's scroll view ends above the nav bar and its surface runs under it; the panel's content ends above the bar as the sheet's does, its surface running on under it (decisions § 3253), and the floating column stands on the bar. | `MapSheet` and a floating card pad `--safe-area-bottom`, the one read of `env(safe-area-inset-bottom)` (`app.css`); the credit stays above the sheet (`--sheet-cover`). |
| 2. Title in the app bar | The page's name is the `AppBar` title (`MapBarTitle`), whole in its tooltip, also when Explore is pushed on its own (decisions § 2997); the subtitle opens the sheet. No `header` holding a hero over the map. | One heading row with the back link; the meta line opens the list beside or under the map. |
| 3. Only the round stack on the map | `controls` are `MapRoundButton`s: Locate me or Re-centre, Whole course (shown once the reader has moved the map), the zoom pair. No labelled button in `controls`, `footer` or `overlays`. | `MapControlStack`: the zoom pair, the round locate, and the round Whole course (`onwhole`) at its top while `wholeShown`. No `wholeViewControl` on a stack map. |
| 4. Content in the sheet | A picked item is the sheet's card: at most two buttons, its title opens the details. | The same on the picked card. |
| 5. Page actions in the overflow | The app bar's ⋮ (website, open in Explore, show or hide layers); actions only. | The page header's `ActionMenu`. |
| 6. One filled primary | One `FilledButton` on the page. | One `btn-primary`. |
| 7. One seat for the stack | `MapControlSeat`: `end` in from the end edge, `gap` above the resting sheet, the panel or the bar, riding up with the sheet; a map's own stack reads it through `MapChromeInsets`. Where `MapFirstSheet.sideWidth` stands the sheet beside the map (a phone on its side), the stack stands on the bar, under the search bar where there is one, and the buttons that do not fit in one column go on in a second toward the sheet. | The bottom seat over `--sheet-cover` and `--credit-clear`; no `edge="top"`. The buttons are 52 px whatever the text size. On every map the stack is laid out in the part of the map a reader can see, above the sheet and the credit and under a bar on the map's top edge (`--bar-clear`): where that is shorter than the column the buttons wrap into further columns, Whole course first, and a map too narrow for that leaves out Whole course, then locate, never the zoom pair (decisions § 3666, § 3673). Only a sheet (or an open result list) that leaves less map than the zoom pair is tall hides the stack, until it is lowered; a hidden button that held focus hands it to the zoom pair, or the pair to the map. Where the cards leave less than the zoom pair needs, they give way: the live page's stats stand beside the map on a phone on its side whose screen is under 23rem tall (`MapSheet`'s `turns`), and Explore's search card drops its layer line on a screen under 19rem tall, which the sheet's peek repeats, and then the page grows taller than the screen, as the route builder's map does. |

**A phone on its side (the phone app).** Every map page with a sheet (Explore,
the park page, the full-screen Run page map) stands it at the map's start edge,
half the map wide, by one rule: `mapSheetSideWidth` in
`widgets/run_side_panel.dart`, on the screens where the recording page stands
its stats beside the map. `MapFirstPage` does the rest:

- The map is laid out in the half beside the sheet (running on only under the
  sheet's rounded corners, which `MapChromeInsets` names), so its centre, its
  bounds, "in view" and a follow are those of the map a reader sees.
- `MapSheetController.coveredPx` is 0, since the sheet covers none of the foot.
  `raiseTo` shows the top of the list instead of raising; `settle` has nothing
  to lower. Turned upright again, a sheet that was asked for a height opens at
  it, and closing the card returns it to its peek.
- Explore's search bar and Filters keep to the map's half, and a picked pin is
  brought back into sight when the phone is turned, unless the reader has moved
  the map since the pick.
- A keyboard over a tablet's map does not count as a short screen.
- Under the Training tab the shell gives the map its height back. The hub's tab
  strip is its one bar, with the tab's buttons and ⋮ at its end and the title
  read out as the strip's heading (`RootPage.tabbed(titleInStrip:)`, asked for
  by `isShortScreen`). The view chips stand at the top of the sheet
  (`MapFirstSheet.sideHeader`) instead of across the map. The bottom bar grows
  by its label's line alone (`bottomNavMetrics(shortScreen:)`). Only the credit
  keeps clear of the docked button, at its side
  (`MapFirstPage.bottomClearanceSpan`). On 640 x 360 dp that leaves 224 dp of
  map at 1x and 214 dp at 1.5x with the system bar at the side, 200 and 190 dp
  over a 24 dp gesture bar.
- Explore opened on its own has a 48 dp app bar there, which is what lets Locate
  me and the zoom pair fit at 568 x 320 dp and 2x text.
- Two cases still have too little map for the stack under the tab: 2x text, and
  a screen whose width beside a side bar is under 560 dp (568 x 320), where the
  sheet stays over the map's foot.

Guards: `apps/mobile_android/test/map_first_page_guard_test.dart` and
`apps/web/src/lib/map_control_stack_guard.test.ts`, each with an allowance for
a page still owed that may only shrink; the pages are measured by their own
widget and e2e tests (the stack's seat above the sheet, the sheet's last line
above the nav bar).

Phone, measured so far: the recording map with its stats panel open and
collapsed (the full-screen map), upright and on its side
(`run_screen_recording_flow_test.dart`); the spectator map over a 3-button
bar, beside one and over a gesture bar (`live_spectator_screen_test.dart`);
route detail, the public route page, run detail, the public run page and the
route builder in their own tests.
The recording page is on ui_kit's `MapUnderPanel` (decisions § 3192),
which adds the system bar and the host's clearance to the foot when the panel
stands beside the map; it is measured over a 3-button and a gesture bar, open
and collapsed, at 2x text on 320 dp and on its side
(`run_screen_recording_flow_test.dart`), and inside the app's shell, which is
the only place the app shows it, recording, paused, counting down and finished:
over the bottom bar and beside the rail, panel under the map and beside it,
each over both bars (`shell_recording_bottom_inset_test.dart`).

Web, swept 2026-12-17 (decisions § 3025, § 3029). `MapSheet` itself pads the
system bar on a phone, so Explore and the live tracker end above it as the park
page's floating card does. The inset has one owner: `--safe-area-bottom` in
`app.css` is the only read of `env(safe-area-inset-bottom)`, and the sheet pads
the token. The guard fails on a sheet, or a card fixed to the viewport foot of
a map page, that does not pad it, and on a component that reads `env()` itself
(`READS_THE_INSET_ITSELF` is empty and may only stay so).
Every web stack is measured by `expectStackSeat`
(`apps/web/tests-e2e/fixtures/map-seat.ts`): 1rem in from its map's end edge,
over the credit, at least 1rem above the map's foot (in its lower half where no sheet lifts it), and
on a sheet page above the sheet, whose foot ends inside the screen with its
inset. A browser tab reports no inset, so on a sheet page the helper measures a
second time with a 34 px system bar written to `--safe-area-bottom`: the
sheet's bottom padding grows by it, its last line (the sheet scrolled to its
end) clears it, and the stack keeps its gap above the sheet. A sheet that does
not pad the token fails there. It runs on Explore, the Routes view of it
reached from My routes (`explore/map-first.spec.ts`), the live tracker (all at
390 px), the live event
hub, the course page, the route builder, the privacy-zone picker, the group-run
meeting point, the course lines editor and the 3D preview; the park page keeps
its own measurements in `parks-map-first.spec.ts`.

### Web map pages (swept 2026-12-21, decisions § 3138)

Every page that reaches a MapLibre map. `MAP_PAGES` in
`apps/web/src/lib/map_control_stack_guard.test.ts` is this table, and the
guard derives it rather than trusting it:

- **Which pages.** It starts at every `+page.svelte` and `+layout.svelte` and
  follows their imports (static, dynamic, side-effect; `#lib/` and relative;
  with or without the `.ts` / `.svelte.ts` ending) through components and
  `.ts` modules alike, to every file that constructs a map; a type-only
  import is not followed. A page or layout that reaches a map and is not in
  the table fails, as does an entry that no longer reaches the map it names.
  The one map no reader sees (the flyover video export's offscreen renderer)
  is in `OFFSCREEN` with its reason.
- **The seat.** A page with a stack names the spec that measures it, and the
  rule is: one `test(` in that spec both opens the page (a `goto` whose path
  matches the page's route, a `[param]` matching any one segment, the query
  dropped, a constant path looked up) and measures that page's stack (the
  stack's test id with `expectStackSeat(` or a measured foot), in its own
  body or in a helper function it calls by name. The id and the call
  appearing somewhere else in the spec do not count. A page reached only by
  clicking through from another route needs its own `goto`, or says why it
  is unmeasured.
- **The corner.** No positioned block in a stack map's file is pinned into
  the bottom end corner, the credit's and the stack's: a foot edge and an end
  edge given any value but `auto` (a length, `0`, a custom property,
  `calc()`), as `bottom` / `inset-block-end` / `right` / `inset-inline-end`
  or through `inset`, `inset-block`, `inset-inline`. A block covering its
  whole container, and one centred along the foot by `margin-inline: auto`,
  are not in the corner. It reads one rule at a time, so a `position` set in
  one rule and the edges in another (a media query) is not seen.
- **What is owed.** `OWED` holds each remaining break with the source line
  that shows it is still there, so a fix must drop its entry and nothing
  joins.

Each of the three has a self-test on constructed cases (a synthetic import
graph, a synthetic spec, a list of declarations) beside the check on the
tree.

Columns: **On** is the shared part the page's map is built from. **Floats**
is rule 3 (only the round stack over the map). **Seat** is rule 7 with the
spec that measures it. **Bars** is rule 1. **Card / actions / primary** is
rules 4 to 6. "met (guard)" is held by a source guard, "met (e2e)" by a
Playwright spec; "not read" means this sweep did not open the page against
that rule, so nothing is claimed.

| Page | On | Floats (3) | Seat (7) | Bars (1) | Card / actions / primary (4-6) |
|---|---|---|---|---|---|
| `/explore` | `MapBrowsePage` template (`ParksMap` canvas) | met (guard, and e2e with a park picked: `explore/page.spec.ts`): `MapSearchBar`, the stack and `MapSheet` only | met (e2e): `explore/page.spec.ts` (the guard's seat spec: it opens `/explore`), and `explore/map-first.spec.ts`, which reaches the Routes view from My routes; under the Routes tab on a wide screen the map stands beside the list (issue #1642), where the sheet covers nothing | met (guard + e2e): `MapSheet` pads `--safe-area-bottom` | card and layers in the sheet. Read 2026-12-23: rule 4, the picked card has two buttons (Save to library or Zoom to it, and Open) and its name is now a link to the same page (guard); rule 6, the card's Open, the empty view's Show on map and the all-layers-off Reset stand in the sheet one at a time, so one is filled (read in source, `MapBrowsePage`'s `sheet` states; e2e for the picked park: its two buttons, Park page the filled one, its name a link, `explore/page.spec.ts`); rule 5 n/a: the page has no actions of its own beyond Filters, which is the search bar's |
| `/parks/[region]/[park]` | `ParkCoursesMap` on `MapControlStack` | met (e2e): only round buttons, Whole course in the stack once moved | met (e2e): `parks/parks-map-first.spec.ts`, its own measurement; with a course picked, small and turned phones in `parks/park-preview-small-phone.spec.ts` | met (guard, and e2e: `parks/parks-map-first.spec.ts` measures the picked card's foot under a 34 px bar) | the picked card's name opens the course and its one button is Directions; the website is in the header's `ActionMenu` (issue #1631's first pass, `parks/parks-map-first.spec.ts`; the card's shape is held by the guard since 2026-12-23); rule 6 met (e2e, the same spec): with a course picked, Directions is the page's one filled button |
| `/parks/[region]/[park]/[course]` | `RunMap` given `courseJump`, the stack inside the map | met since this sweep: Whole course is the stack's round button, shown once the camera has left the whole course; the start and finish tags are markers on their points, not chrome | met (e2e): `parks/park-course-where-i-am.spec.ts`, and again with Whole course showing in `parks/park-course-pages.spec.ts` | n/a: the map is framed in the page, nothing fixed to the viewport foot | rule 4 n/a: nothing is picked on this map. Rule 5 met since 2026-12-31 (guard; e2e `parks/park-course-dialogs-in-flight.spec.ts`): Report a problem with this course is a row of the heading's `ActionMenu` (`park-course-actions`), as on the phone; it was a link among the notices. Download GPX stays beside See the route, as something to do with the course. Rule 6 met (e2e, `parks/park-course-pages.spec.ts`): Get directions to the start is the one filled button, and See the route or the download takes it only where there is no Getting there block (read in source) |
| `/routes/new` | `RouteBuilder` on the stack, `MapSearchBar` | met since this sweep for the corner: the keyboard hint is off the canvas (the panel's Tips & shortcuts list has the same shortcuts), and, since 2026-12-21, for the status pills: Calculating route and the freehand hint are one polite status line under the panel's heading, so only the search bar and the stack stand over the canvas (`map_control_stack_guard.test.ts`; e2e at rest, `routes/builder.spec.ts`) | met (e2e): `routes/builder.spec.ts`, which also checks nothing but the credit or the map is in the canvas's end corner | met (guard): no block is pinned to a stack map's bottom end corner | met (rule 4, 2026-12-21): the "click anywhere to start" card and the routing notice (an alert, scrolled into view, with its dismiss and loop choices) stand under the panel's heading, and the map pane holds `RouteBuilder` alone (guard; e2e for the card, `routes/builder.spec.ts`); rule 6 met (guard since 2026-12-25): Save Route is the one filled button in the panel, the notice's largest-loop action is tonal, and the save dialog fills its own Save while it covers the panel; rule 5 read 2026-12-25: the page's actions are the GPX and KML exports, two outline buttons beside Save Route in the panel, none over the map, and a third would make them an `ActionMenu` (guard). The row of Add point, Undo, Out and back and Clear is the editor's tools (`role="toolbar"`), not page actions. At rest both are seen in a browser (e2e, `routes/builder.spec.ts`): Save Route alone is filled, with GPX and KML beside it |
| `/live/[id]` | `MapControlStack` + `MapSheet` | met since 2026-12-24 (guard): MapLibre's `GeolocateControl` is gone; the viewer's own place is the stack's round locate (`live-locate`, the shared reader dot, never zooming out, a refusal as a note at the top of the sheet), and Re-centre is the stack's round button at its top (`live-whole`), shown once the reader has moved the map | met (e2e): `live/recenter.spec.ts` | met (guard + e2e): the sheet pads the token | rule 4, stats and cards are the sheet's content (guard). Rules 5 and 6 read 2026-12-31 and met (e2e `live/page-rules.spec.ts`, at 390 px): the page has no actions of its own; with the map loaded a viewer of a run in progress sees no filled button, a finished run fills View full run alone, and the runner's own view fills the expected return's button alone. Until the map is loaded the consent card's Load map is filled too, the open choice named under this table |
| `/live/event/[id]/[instance]` | `MapControlStack` (zoom pair, Show everyone) | met (guard): the map card holds the map and the stack alone | met (e2e): `live/event-zoom.spec.ts` | n/a (read 2026-12-25): the map is a card in a scrolling page, beside the leaderboard on a wide screen and under it on a phone; nothing is fixed to the viewport foot | read 2026-12-25 in source (guard): rule 4 n/a, no picked card, the runners are the leaderboard's rows; rule 5 met, the page has no actions of its own (Help is the hero's link, Retry stands in the failed-read banner); rule 6 met, Load map is the one filled button and is on the page only before the map is. On the rendered page since 2026-12-31 (e2e `live/event-zoom.spec.ts`): the stack's buttons are the only ones on the map card, and with the map loaded nothing is filled |
| `/settings/privacy` | `MapPointPicker` (in `PrivacyZonePicker`) | met: nothing floats, the form's rows are under the map (`NO_SHEET`) | met (e2e): `settings/privacy-zones-picker.spec.ts` | n/a: a map framed in a form | rules 4 and 5 n/a (read 2026-12-31): the map picks a point for the form and the page has no actions about itself. Rule 6 met since 2026-12-31 (guard; e2e `settings/privacy-zones-picker.spec.ts`): Add a zone is the page's one filled button, the stream overlay card's Create and Copy are tonal, and the dialog fills its own Add zone |
| `/group-runs/new` | `MapPointPicker` (in `GroupRunForm`) | as above | met (e2e): `social/group-runs.spec.ts` | n/a | rules 4 and 5 n/a (read 2026-12-31): the map picks a point for the form and the page has no actions about itself. Rule 6 met (e2e, `social/group-runs.spec.ts`): Post is the one filled button, Find is tonal |
| `/events/[id]` (a group run's edit form) | `MapPointPicker` (in `GroupRunForm`) | as above | met (e2e): `social/group-runs.spec.ts`, in the edit dialog | n/a | rule 6 read 2026-12-25 (guard): I'm going is the one filled button until it is answered and tonal after, and a signed-out reader has Sign in to go in its place; Edit is a row of the page menu and the edit form's Save is the one filled button of its dialog (e2e, `social/group-runs.spec.ts`). Web offers no Run this course (the phone records). Rule 4 n/a: the meeting point is a still picture that opens a maps app, and nothing is picked. Rule 5 met (e2e, the same spec): Edit and Delete for the host, Report for anyone else, are rows of one `ActionMenu` (`group-run-actions`) |
| `/clubs/[slug]/events/[id]` | `CourseLinesMap` (the hero's course lines, and the editor in the edit dialog) | met (guard; e2e for both maps, `clubs/event-course-lines.spec.ts`): the stack with its Whole course | met (e2e): `clubs/event-course-lines.spec.ts`, the editor's and the hero's | n/a: framed in the page and in the editor | rule 6 read 2026-12-25 (guard; `event_primary.test.ts`; e2e at 390 px since 2026-12-31: `clubs/event-page-rules.spec.ts` for a free event at rest, Arm race, Fire GO and a class's Log as workout, `clubs/event-paid-register.spec.ts` for Register), in step with the phone (decisions § 3313): the race director's next control is the one filled button while it is the thing to do (Fire GO while a host-started race is armed; Arm race from two hours before the occurrence on screen until two hours after it), and Register, Claim or the sign-in on a paid event is outlined beside it. Otherwise a paid event fills Register, and a class with a template fills Log as workout unless Register is drawn. End race keeps its danger style and its confirm and is never the filled one. Arm race outside the window, Arm early, the self-timed Join and each inline form's submit (post an update, save an edited result, import results) are tonal; Add checkpoint, Open the board, Submit my time and Retry refunds are outlined. On purpose web differs from the phone in one place: the answer is a three-way control (I'm in, Maybe, Can't make it) that tints the chosen answer and fills none, so a free event at rest fills nothing; whether I'm in should be filled until it is answered, as on the phone, is an owner choice. Rule 5 met since 2026-12-30 (guard; decisions § 3606; e2e `clubs/event-page-rules.spec.ts`): the actions about the event are rows of one `ActionMenu` in the hero (`event-actions`, always a menu so every role opens it the same way): Add to calendar (Add this occurrence and Add whole series on a series), Edit event, then, set apart, Cancel event or Cancel this occurrence, Cancel the whole series, Report this event and Delete event, each still behind its dialog; the rows that write are held while the event cannot be read. The reader's answer (Register, the three-way answer, a held place) and the race controls stay on the page. The specs open the menu through `fixtures/event-actions.ts`. Rule 4 read 2026-12-30 (guard): the page has no picked card, since the course lines map and the meeting point in the hero pick nothing |
| `/clubs/[slug]/events/new`, `/clubs/[slug]` | `CourseLinesMap` through `EventEditor`, never drawn | n/a: no map. The editor shows the course lines for a saved event only, and both pages open it on a new one (guard; e2e `clubs/club-page-rules.spec.ts`, with a course added) | n/a: no stack | n/a | rule 4 n/a. Rule 5 met (e2e, the same spec): the club's actions are its header's `ActionMenu` (`club-actions`); deleting the club stays in its danger zone at the page's foot. Rule 6 met since 2026-12-31 (guard; e2e on every tab at 390 px, as owner, as member and signed out): Join for a visitor, New event for who runs events, else a member's Post on the feed; Approve, the tabs' own actions, Adopt, the verification card and the photo Upload stepped down to tonal, and a failed read's Retry is outlined. A new event fills its Create alone |
| `/routes/[id]` | `RunMap` (recorded track) and the `CoursePreview3D` dialog | the track map keeps MapLibre's group and `wholeViewControl` (a recorded track is not a tool map); no Replay, no chip | 3D dialog met (e2e): `routes/course-preview-3d.spec.ts`; the track map has no stack | n/a | met (rule 6, 2026-12-21) in the 3D dialog: Play is the one filled button and Save video is tonal (`btn-secondary`) once a video is ready (guard). On the page, rule 5 met since 2026-12-24 (guard; decisions § 3275): the heading holds the 3D preview, Drive this course where it is offered, and one `ActionMenu` (`route-actions`) whose rows are Share, Send to a follower, the audience (or the Public / Private switch), Compare, GPX, KML and GPX with markers, then, set apart, Report as your organisation, Report and Delete, which keeps its confirm; the Shared with you chip stays beside it as a statement. Rule 6 met on the whole page since 2026-12-25 (guard), read at rest, with either form or both open, as owner, as a signed-in reader, signed out and as an organiser: the 3D preview is the one filled button, and gives the fill up while the details editor or the review form is open, whose Save or Submit is then the one filled button; with both open the details Save keeps it and the review Submit is tonal. Every panel below the heading steps down: the course alerts Post is outlined, and the conditions composer's Report, the marker form's Save, the photo Upload and the segment Create are tonal (`btn-secondary`) beside an outlined Cancel. The guard reads every component the page draws and fails when one fills a button outside a dialog. Open: a reader who has not accepted map tiles sees `RunMap`'s filled Load map on the consent card beside the filled 3D preview; which of the two is that reader's primary is an owner choice. The specs under `tests-e2e/routes` open the menu through `fixtures/route-actions.ts`, all run by 2027-01-01. `routes/page-rules.spec.ts` (e2e, run 2026-12-31) reads rules 5 and 6 on the rendered page at 390 px: one filled button at rest, with the details editor open and with the review form open, Report inside the menu, and the menu's panel inside the screen |
| `/share/route/[id]` | the same two | as `/routes/[id]` | 3D dialog met (e2e, 2026-12-31): `routes/preview-dialog-seat.spec.ts`, at 390 and 1280 px, before and after a zoom; the track map has no stack | n/a | met (rule 6, 2026-12-21): the sign-up ask under the stats is the one filled button and the card at the foot repeats it outlined (guard, `share/route.spec.ts`). Read 2026-12-25: rule 4 n/a; rule 5 met, 3D preview is one outline button under the map, not over it; the map waits as a sketch whose Load map is outlined (`sketchBeforeLoad`). A signed-in reader has no sign-up ask, so nothing is filled before or after the map loads, and the 3D preview stands outlined under the map (e2e `share/route.spec.ts`, at 390 px, 2026-12-31); the conditions composer's submit is tonal (guard) |
| `/runs/[id]` | `RunMap` (recorded track, `animatable`, pace colours) and the 3D dialog | met since 2026-12-23 (decisions § 3252): Replay and Pace colours with its key are a row under the map (`run-map-tools`), inside `RunMap` and outside its map container, so nothing labelled stands over the track (guard; e2e `runs/track-map-tools.spec.ts`, at 390 and 1280 px) | 3D dialog met (e2e, 2026-12-31): `routes/preview-dialog-seat.spec.ts`; the track map has no stack | n/a | met (rule 4, 2026-12-21): the map-match status with Re-match is a line under the key stats in the info pane, and the picked stretch's stats card opens at the top of the pane's Preview section, scrolled into view on a pick, with its Close button; nothing stands over the track (`map_control_stack_guard.test.ts`). Rule 5 met since 2026-12-31 (guard; e2e `runs/actions-menu-fit.spec.ts`): the heading's row of up to eight icon buttons is one `ActionMenu` (`run-actions`, always a menu), whose rows are Edit, Share link, Who can see this, Make private, Share image, Save as route and Download GPX, then, set apart, Delete behind its dialog. Save as route and Download GPX stay in the menu, unavailable and saying why, on a run with no track. The specs open it through `fixtures/run-actions.ts`. Rule 6 read and not met: the comment Post is filled beside the edit form's Save, a suggested route's Link and a pending photo's Upload; which of them is the page's primary is an open owner choice, so nothing was changed |
| `/races/[id]` | the `CoursePreview3D` dialog (the page's own course is a still `RouteTrackPreview`, so the page itself has no map and no stack) | met (guard) in the dialog; nothing floats on the page | dialog met (e2e, 2026-12-31): `routes/preview-dialog-seat.spec.ts`, which also finds no map on the page itself | n/a: no sheet, nothing fixed to the viewport foot | read 2026-12-25 against all seven. Rule 2 n/a (no map under the title). Rule 4 n/a (no picked card). Rule 5 met (guard; e2e `races/race-detail.spec.ts`, which also counts the one filled button): the race's own page, View results and Share are the header's `ActionMenu` ("Race actions") beside the title, two labelled buttons while there are two and a menu from three; the row under the title keeps only what a runner does with the race (Add to season, Build a plan, Tailor it with AI, Import result). Rule 6 met on that row since 2026-12-23 (guard): one button is filled (Add to season, else Build a plan, else Import result). "Report as your organisation" is the menu's last row, set apart, for the owner or admin of a verified club other than the race's (guard; `organiserDisputeMenuItems`), and with it there the page actions are always the menu; the same row is in the More actions menu of `/plans/library/[id]`, `/gym/routines/library/[id]` and `/challenges/[id]` (e2e `challenges/organiser-dispute-menu.spec.ts`, written and not yet run), and is still the component's own button on `/clubs/[slug]` and `/routes/[id]`. The component withdraws the row when it is destroyed or its target changes, so moving from one race, plan, challenge or routine to another never leaves a row that opens nothing (guard). Rule 6 also met for an organiser (guard): `CourseAlerts`' Post and `RaceCourseTools`' Approve are outlined, so nothing outside the row is filled (decisions § 3311). `RaceCourseTools` takes a `placement`: `page` (the default) keeps Approve outlined here, and `queue` fills it on `/races/course-suggestions`, where Approve is each row's answer, nothing else on the page is filled and an outlined Approve read the same as Reject (guard) |
| `/segments/[id]` | `RunMap` given `courseJump` (a catalogue line is a course, not a recorded track), the stack inside the map | met since 2026-12-25 (guard): the stack's zoom pair and its round Whole route, shown once the reader has moved the map; no MapLibre group, no compass, no Replay, no chip. Show my location since 2026-12-25 (guard; e2e, run 2026-12-31): the stack's round locate button, `RunMap`'s `whereIAm` as on the park course page, through the one flow `locateReader` and the one dot `readerPlace`; the place is read on the reader's tap, used in the browser and neither sent nor stored. A refused, unsupported or failed location is a `role="status"` note under the map (`segment-locate-note`) in the shared `mapBrowse.location*` sentences, never a toast over it | met (e2e, run 2026-12-31): `routes/segment-catalogue-browse.spec.ts` | n/a: the map is framed in the page, nothing fixed to the viewport foot | read 2026-12-25. Rule 2: the name, region and stats head the page above the framed map, as on the course page. Rule 4 n/a (no picked card). Rule 5 met: the page has no actions of its own (Compare belongs to the leaderboard's heading, the park course link and How this works are links). Rule 6 met (guard, and counted in the seat's e2e test): nothing is filled; the retries and Compare are outlined |
| `/share/course/[region]/[park]/[course]` | `RunMap` (recorded track; no `courseJump`) | MapLibre's group and `wholeViewControl`, kept; no Replay, no chip | no stack | n/a | met (rule 6, 2026-12-21): See the boards is the one filled button and the sign-up card at the foot is outlined (guard, `share/course.spec.ts`); since 2026-12-25 Get directions in Getting there is outlined here too, where it was a second filled button (guard, e2e). Read 2026-12-25: rule 4 n/a, no picked card; rule 5 met, the page has no actions beyond its links. Owed: the map's Load map card fills its button beside See the boards until the visitor loads the map (`RunMap`'s consent card, a shared part; a product choice) |
| `/share/run/[id]`, `/u/[id]` (a run opened on a profile) | `RunMap` through `RunShareView` | met since 2026-12-23 in source (decisions § 3252): Pace colours is the row under the map, as on `/runs/[id]`; no Replay. Measured on both pages behind their Load map since 2026-12-31 (e2e `runs/track-map-tools.spec.ts`, at 390 and 1280 px) | no stack | n/a | read 2026-12-25: rule 4 n/a, no picked card; rule 6 met on `/share/run/[id]` since 2026-12-25 (guard; e2e `share/run.spec.ts`): Watch live is the one filled button while the run is being run, with the sign-up card at the foot outlined, and the sign-up card's button is the filled one otherwise (it used to be filled beside Watch live). Rule 5: Report this run is one icon button in the stats row, not over the map; it is hand-built, not an `ActionMenu` (an open owner choice). In the profile's dialog a signed-in reader has one filled button once the map is loaded, the comment Post (e2e `runs/track-map-tools.spec.ts`). Owed on both pages: the map's Load map card fills its button beside the sign-up button until the visitor loads the map (`RunMap`'s consent card; a product choice) |

Not map pages: the thumbnails on `/routes`, `/runs`, `/segments`, `/races`,
the feed, a profile and a club are `TrackPreview` drawings or
`StaticMapImage` stills, with no MapLibre map behind them.

Left for the next round: the Load map card's filled button on a page that
already fills one (`RunMap`'s consent card on `/share/run/[id]`, `/u/[id]` and
`/share/course/…`; a product choice between outlining it everywhere, as the
sketch's strip on `/share/route/[id]` already is, and counting a consent card
as its own surface); and every cell above that still says "not read", which
claims nothing. Done 2026-12-24 and run in a browser 2026-12-31: the
live tracker's own-location control is the stack's round locate, with
Re-centre at the stack's top (`live/recenter.spec.ts`), and the route page's
heading actions are one `ActionMenu` (`routes/page-rules.spec.ts`; decisions
§ 3275).

A recorded track's labelled controls (2026-12-23, decisions § 3252): `RunMap`
is a column, the map over a tools row that shows only when there is a Replay
or a pace key to offer, so the row takes its height from the block the page
gives the map and the map keeps the rest. The guard fails on a button, link
or text inside the map container, and on any rule of `RunMap`'s own that is
positioned, other than a marker's label on its own point. On the share
pages the action under the title leads and the sign-up card at the foot is
outlined (decisions § 3147). A recorded track's
`RunMap` staying off the stack is the recorded exemption in § Page list, not
an item.

### Phone map pages (swept 2026-12-21, decisions § 3141; template pages measured 2026-12-23, decisions § 3253)

Every phone screen that shows a map, read from the source: a file under
`apps/mobile_android/lib` that builds `MapBrowsePage` or `MapFirstPage`, a
`FlutterMap` in a screen, or one of the map widgets the baseline guard
registers (`LiveRunMap`, `ParkCourseMap`, `ParkCoursesOverviewMap`,
`CourseLinesMap`). `_mapPages` in
`apps/mobile_android/test/map_baseline_guard_test.dart` is this table: a
screen that shows a map and is not in it fails, as does an entry that no
longer shows one, an entry not built on what it says, a page on the template with no seat test (a reason in place of one is
accepted only for a still glance, which has no stack), and a seat test file in
which no single widget test both names the page's widget and measures the seat:
`MapControlSeat.end` in its body or in a helper of the file it calls, or the
shared `expectMapPageSeat` (`test/map_page_seat.dart`: the end inset, the gap
under the stack, the floating column standing on the resting sheet, the panel
or the bar, the sheet's or panel's scroll view ending above a 3-button bar and
the credit above the map's foot), which the guard also reads so it cannot stop
measuring them (`measuresSeatOn`, the phone twin of the web guard's rule, with
its own self-test). The four framed pages are `LiveRunMap`'s own stack inside
a scrolling page, so they share `expectFramedMapSeat` in the same file: the
end inset, the gap above the credit as it is drawn, every round button 48 dp
and reached by a tap, and the map's frame above the 3-button bar. The guard
requires it of every `framed` page. What a page still owes is the guard's `_owed`, each
entry with the source text that shows it is still there, so a fix must drop
its entry; only a break the sweep finds in code that was already there joins, dated. The counted allowances in
`map_first_page_guard_test.dart` (`_handPlaced`, `_barWithoutTitle`,
`_readsInset`, `_unseated`) stay where they are and are named below.

Columns as the web table, with **Title** for rule 2. "met (guard)" is held by
a source guard, "met (test)" by a widget test that measures it; "not read"
means this sweep did not open the page against that rule, so nothing is
claimed. Nothing here was seen on a device.

| Screen | On | Floats (3) | Seat (7) | Bars (1) | Title (2) | Card / actions / primary (4-6) |
|---|---|---|---|---|---|---|
| Explore (`explore_screen.dart`) | `MapBrowsePage` | met (guard): no labelled button in `controls`, `footer` or `overlays` | met (test): `explore_screen_test.dart`, `expectMapPageSeat` above the resting sheet over a 3-button bar, and at 320 dp and 2x text in all seven languages; on its side at 640 and 800 x 360, 1x and 1.5x text and both reading directions, and at 568 x 320 and 2x text in all seven languages; under the Training tab in the real shell, on its side at 640 x 360 at 1x and 1.5x, and 800 x 360 and 844 x 390 at 1.5x (group `under the Training tab`) | met (guard + test): the template owns the inset, the screen reads none; the sheet's list ends above the bar, same test | met (guard): `MapBarTitle` | met (guard, decisions § 3253): the picked card has at most two buttons, one filled, for every kind of item (`cardActionsIn` in `map_first_page_guard_test.dart`, read in source), and measured on the rendered page through `expectMapPageActions` (`explore_screen_test.dart`): nothing is filled at rest, and a picked route's Run this route is the one filled button, in the sheet; rule 5 met (test, same cases): Explore has no page action of its own, its bar holds the title alone, no labelled button floats and there is no floating action button. Search, Filters (which holds the layers) and Where I am are the template's |
| Park page (`park_courses_screen.dart`, `ParkScreen`) | `MapFirstPage` + `MapFirstSheet` | met (guard) | met (test): `park_courses_screen_test.dart`, with a course picked also on small phones and on the side at 1x to 2x text (decisions § 3666) | met (guard + test): the template owns the inset; `expectMapPageSeat` over a 3-button bar at rest, with a course picked and after closing it, the picked card's buttons above the bar (`park_courses_screen_test.dart`). The file's one inset read is `ParkCourseScreen`'s action bar (`_readsInset`) | met (guard + test): the name is the bar's `MapBarTitle` and the map starts at the bar's foot | re-read 2026-12-25 after the picked card and the focus move, met (test): `park_courses_screen_test.dart` through `expectMapPageActions`. At rest nothing is filled (the failed-read retries are outlined, a refused location's Open settings a text button, all in the sheet); a picked course's card has two labelled buttons at most, Run this course filled and Directions outlined (Directions filled when there is no route to run), its name opens the course and its close is an icon button (rules 4 and 6). The park's website is a row of the bar's ⋮ menu, the bar's one action; nothing labelled floats or sits in the bar (rule 5). With no course to draw the park has no map and is a plain detail page |
| Course page (`park_courses_screen.dart`, `ParkCourseScreen` → `ParkCourseMap`) | a still map in a scrolling page | owed: the labelled Look around chip, the baseline's opener (a product choice) | no stack | met (test, `park_courses_screen_test.dart`, over a 3-button bar): `DetailPage` owns the inset. Run this course is pinned above the bar with the page ending above it; with nothing pinned the page ends above the bar, scrolled to its last line | met (test): the name is the bar's title (`DetailPage`), shown there once the page's heading has scrolled away. The heading (the name, the park link, the fact pills) is above the still map, as on the web course page, not under it as on the route and run pages; no labelled button is in the bar | met (test): `park_courses_screen_test.dart`. No picked card (rule 4 n/a). Share GPX and Report a problem with this course are rows in the bar's ⋮ menu (`park-course-menu`), no longer buttons in the page; Help stays the bar's icon (rule 5, decisions § 3290). One filled button: Run this course, pinned under the page, or Get directions to the start when there is no route to run (rule 6, decisions § 2889) |
| Full-screen course map (`park_course_map_screen.dart`) | `MapFirstPage` | met (guard) | met (test): `park_course_map_screen_test.dart`, and by `expectMapPageSeat` at 320 dp and 2x text in all seven languages (decisions § 3253) | met (guard + test), same test | met (guard) | met (test + guard): `park_course_map_screen_test.dart` through `expectMapPageActions`. No picked card; the panel holds two buttons, Run this course filled and Directions outlined (rule 4's count, rule 6). The page has no action of its own, so the bar has none and nothing labelled floats (rule 5). With nothing to run it has no filled button: Directions stays outlined and a refused location's Open settings is a text button in the panel. Source: `panelFilledIn` in the guard |
| Full-screen course lines (`course_lines_map_screen.dart`) | `MapFirstPage` | met (guard) | met (test): `course_lines_map_test.dart` | met (guard) | met (guard) | met (test + guard): `course_lines_map_test.dart` through `expectMapPageActions`. A map to look at: no card, no page action, no filled or labelled button; the round stack is all it has |
| Event page (`event_detail_screen.dart` → `CourseLinesMap`, 160 dp) | a still glance in a scrolling page | owed: the labelled Look around chip (a product choice) | no stack | n/a: framed in the page | n/a | read 2026-12-25, met (test): `event_detail_screen_test.dart` through `filledPrimaries` and `pageControlsOver` under `AppTheme.light`. Rule 4 n/a (no picked card). Rule 5: edit is the bar's action, Report a row of its ⋮ menu, Help the bar's icon; no labelled button is in the bar, none of the page's buttons is over the glance, and nothing floats. Rule 6: I'm in, in the hero, is the one filled button until the reader answers, and nothing is filled after. Since 2026-12-25 an open self-timed race's Join is tonal, where it was a second filled button beside I'm in, and the organiser's race control follows what there is to do (decisions § 3313): while a host-started race is armed, Fire GO is the one filled button, and from two hours before the occurrence on screen until two hours after it, while the race is not armed yet (or was cancelled), Arm race is; I'm in and Run this course are outlined beside either, answered or not. At any other time Arm race is tonal, and End race, Arm early and the rest of the control always are, so an organiser's page then reads as everyone else's does (test, one case per organiser state and three for a runner who is not the organiser). When the event names a park course, Run this course is the filled button while it is offered and I'm in is outlined beside it, also on a repeating event whose occurrence has started, where I'm in answers the next one (test; it was a second filled button). Not measured: the held waitlist place's Claim card, read in source as the one filled button, since a waitlisted reader's I'm in is outlined. The posted group run page (`group_run_screen.dart`; a still picture of the meeting point, not a map, so no row of its own) is held to rules 5 and 6 the same way (test, `group_run_screens_test.dart`): I'm going is the one filled button, outlined once answered or while Run this course is offered; Edit, Delete and Report are rows of the bar's ⋮ menu |
| Route builder (`route_builder_screen.dart`) | `MapFirstPage` | met (test, decisions § 3146): the distance and climb, the next-tap hint and a picked point's Delete and Cancel are the status row in the pinned panel under the map, above the location note, and a text Cancel takes that row's place while a loop is generated; no labelled button (guard); the place search is a field along the map's top edge, where Explore's is, clear of the stack's column (§ 3190) | met (test, § 3190): `route_builder_screen_test.dart`, the credit standing on the panel; the draw toggle tops the stack in the template's `controls`, and on a map too short for the column the four buttons are one row; measured at 320 dp upright and sideways beside a side bar and over a gesture bar, at 2x text in every locale | met (guard) | met (guard and test, § 3190): Build a route | rule 5 owed (guard, `_labelledInBar`): Save is a labelled button in the bar beside Undo and the ⋮ menu. In the panel it fits upright but not on a phone on its side at 2x text (decisions § 3297); an owner choice. Rule 6 met (test, `route_builder_screen_test.dart`): the page fills no button, the Generate loop and Save dialogs fill their own confirm, and Save in the bar is the only labelled button outside the panel. Rule 4: no picked card; a picked point's Delete and Cancel are two icon buttons in the status row (read in source) |
| Group run meeting point (`group_run_pin_screen.dart`) | `MapFirstPage` | met (guard) | met (test): `group_run_pin_screen_test.dart`, `expectMapPageSeat` over a 3-button bar, and at 320 dp and 2x text in all seven languages | met (guard + test): the panel ends above the bar at rest; at 320 dp and 2x it rested with its lines under the bar until the template's panel was fixed (decisions § 3253) | met (guard) | met (test + guard): `group_run_pin_screen_test.dart` through `expectMapPageActions`, with a pin dropped and with none. No picked card; the panel has one button, Use this pin, the page's one filled button (disabled until a pin is dropped); the bar holds the title alone and nothing labelled floats (rules 4 to 6) |
| Privacy zones (`privacy_zones_screen.dart`) | `MapFirstPage` | met (guard) | met (test): `privacy_zones_screen_test.dart`, `expectMapPageSeat` over a 3-button bar, and at 320 dp and 2x text in all seven languages | met (guard + test), same tests | met (guard) | met (test + guard, decisions § 3297): `privacy_zones_screen_test.dart` through `expectMapPageActions`. No picked card. Save is the page's one filled button, the first row of the panel, above the location note and the zone count, so it is in view without scrolling upright at 320 dp and 2x text and on a phone on its side in all seven languages (test), and shown with no zone drawn too; the bar holds the page's name alone (rules 5 and 6). Clear all and a refused location's Open settings are text buttons in the panel |
| Spectator (`live_spectator_screen.dart`) | `MapFirstPage` + `LiveRunMap(controlStack: true)` | met (guard); the status badge in the top start corner is a note, not a button | met (test): `live_spectator_screen_test.dart`, over a 3-button bar, beside one and over a gesture bar | met (guard + test) | met (guard) | met (test + guard): `live_spectator_screen_test.dart` through `expectMapPageActions`. No picked card; the finished run's conclusion card has one button, View the full run, the page's one filled button, in the panel. Help is the bar's only action (rule 5). A run in progress has no filled button; a failed load's one is Retry, in the panel |
| Full-screen Run page map (`run_glance_map_screen.dart`) | `MapFirstPage` + `MapFirstSheet` | met (guard) | met (test): `run_glance_map_insets_test.dart`, and with the courses' sheet beside the map on its side `run_glance_map_courses_test.dart` | met (guard) | met (guard) | met (test): `run_glance_map_courses_test.dart` through `expectMapPageActions`. Show course markers and Open in Explore are rows of the ⋮ menu, the bar's one action (rule 5, decisions § 2988); a picked course's card has at most two buttons and Run this course is the one filled button, in the sheet (rules 4 and 6); at rest nothing is filled, and a failed read's Retry is a text button in the sheet |
| Route detail (`route_detail_screen.dart`) | `LiveRunMap`, framed in the scrolling page; the map seats its own stack (decisions § 3146) | met (test): the map draws nothing to press but its round stack (`controlsOnMapBesidesTheStack` in `test/screen_rules.dart`), and no page control is over it (`route_detail_screen_test.dart`) | met (test): `route_detail_screen_test.dart`, `expectFramedMapSeat` over a 3-button bar | met (test), same test: Start run is pinned above the bar | the name is the hero under the map | rule 4 not a picked-card page (no sheet, no card: the page scrolls under the map); rule 5 met: share, save, Drive this course, report and delete are `AppBarAction`s in the bar and its menu (read in source), and none of the page's buttons or chips is drawn over the map (test: `route_detail_screen_test.dart`, a signed-in owner with the photo, conditions and segment sections on the page); rule 6 met since this sweep (test, same case): Start run, pinned, is the one filled button at rest and with the conditions, the segment and the photo composer each opened in turn, whose submit buttons are tonal, under `AppTheme.light` and `AppTheme.dark`; and (test, same file) with the course-alert Post a club admin gets on a club route (`course_alerts_section.dart`, shared with the race page), tonal since 2026-12-24. True under the app's own theme since the same day (test; not seen on a device): the theme no longer gives `filledButtonTheme` a fill, so a tonal button draws the scheme's `secondaryContainer` pair (decisions § 3289, § 3296) |
| Public route (`public_route_screen.dart`) | the same | met (test): as route detail (`public_route_screen_test.dart`) | met (test): `public_route_screen_test.dart`, `expectFramedMapSeat` over a 3-button bar | met (test): Start run is pinned above the navigation bar | the hero under the map | rule 4 as route detail; rule 5 met (test): Save is an action in the app bar and nothing of the page is drawn over the map (`public_route_screen_test.dart`); rule 6 met since this sweep (test): Start run, pinned, is the one filled button, with the conditions composer open too, measured under `AppTheme.light`, where a tonal button draws the scheme's `secondaryContainer` pair and not the primary fill (decisions § 3289, § 3296) |
| Run detail (`run_detail_screen.dart`) | the same | met (test, decisions § 3146): only the round stack floats. Replay is the stack's top round button, drawn by `LiveRunMap` (`onReplay`, `replaying`), and the Pace colours chip with its legend is in the row under the map beside the match status, one tap as before | met (test): `run_detail_map_controls_test.dart`, `expectFramedMapSeat` over a 3-button bar, Replay in the stack's column, or in its row on a map too short for the column | met (test): the page's last line ends above a 3-button bar | the hero under the map | met since this sweep (rule 4, test): the map-match status with its Re-match button is a row under the map at every map height, and under the map pane on a wide screen, never over it (`run_detail_screen_test.dart`; the wide layout is not measured); rule 5 met: edit, share, save as route, visibility and delete are `AppBarAction`s (read in source), and none of the page's buttons is drawn over the map (test, same file; the loading and no-GPS status chips over it are not buttons); rule 6 met (test) only for a plain run, which fills at most one button (the comment Post); **not met** when a prompt card shows: the plan-link, race-match and board prompts, the fundraiser's Donate, the blocked-upload card, a pending photo and a reply composer each fill their own button beside Post. Which of them, if any, is the page's primary is an owner choice (followups) |
| Public run (`public_run_screen.dart`) | the same | met: nothing but the stack over the map (read in source) | met (test): `public_run_screen_test.dart`, `expectFramedMapSeat` over a 3-button bar | met (test): the page's last line ends above the navigation bar | the hero under the map | rule 4 as route detail; rule 5 met (test): Report is a row of the app bar's menu and nothing of the page is drawn over the map (`public_run_screen_test.dart`); rule 6 met (test) signed out: nothing is filled on a finished run and Watch live is the one filled button on a live one; **not met** for a signed-in reader of a live run, who gets the comment Post filled as well (`run_social_section.dart`, shared with run detail, the same owner choice) |
| Run page idle (`run_screen.dart` before a run, and its glance in `pre_run_status.dart`) | a still `LiveRunMap` in the Run page's scroll, under the setup row and over the pinned Start | met 2026-12-31 (test, `pre_run_status_test.dart`, decisions § 3668): the course offer is a row above the map, a map that cannot load is the page's centred message in the map's place with Try again (a row above the map when a route or course is chosen, whose line still draws), and Look around is a round button. The GPS status and the distance to the start stay on the map as notes | no stack; the one round Look around button takes the stack's seat (`MapControlSeat.end`, `LiveRunMap.controlStackBase`; test, same file) | read 2026-12-25, met (test): `run_screen_idle_start_pinned_test.dart`, over a status bar and a 3-button bar (48 dp) at 360 x 640. In the shell the setup row, the GPS status and Start all sit between the status bar and the bottom bar; mounted without the shell the page's own `SafeArea` ends the scroll and Start above the navigation bar. The status stage with its warnings at 320 dp and 2x text over a 3-button bar was already measured in `pre_run_status_test.dart` | read 2026-12-25, met (test, same file): the page has no app bar and no header, the tab names it, and the setup row is the first thing under the status bar | read 2026-12-25. Rule 6 met since this sweep (test): Start, the accent circle or the shell's docked button, is the one filled button. Turn on Location, Allow location and Open settings, shown when location stands in the way, were filled beside it and are tonal now (`pre_run_status_test.dart`, under `AppTheme.light` and `AppTheme.dark`), and so is a self-timed race's This is my attempt in the race banner (`race_banner_test.dart`). Rule 5 met (test): no app bar, no floating button of the page's own, and at rest no labelled button; the activity, the route and Options are the setup row's chips and icon, and Options opens a sheet. Rule 4: the page has no picked card of the map's; its own cards hold at most two buttons: the armed indoor line (Allow or Open settings, and Undo; test), the race banner (the attempt switch and the guide link; test), the loaded course note (one) and the loaded workout card (one), those two read in source. The sheets the page opens (Options, the route and activity pickers, the limits list, the course picker) are sheets, which rule 6 does not count. Opened and measured 2026-12-31 (test): at 320 dp and 2x text in all seven languages the surface of each runs on under a 3-button bar and its last line scrolls clear of it. The activity picker, Options, the guided run picker and the race strategy sheet are in `run_screen_idle_setup_test.dart`, the limits list and the course picker in `pre_run_status_test.dart`, the route picker in `route_picker_sheet_test.dart`. Only the race strategy sheet fills a button, its OK |
| Recording page (`run_screen.dart`) | `LiveRunMap(controlStack: !isCountdown)` on `MapUnderPanel`, which places the stats panel and the cards and seats the stack over them (decisions § 3192) | read 2026-12-25, measured (test, `run_screen_recording_flow_test.dart`): the map draws only its round stack with the treadmill toggle showing and with the "Not finished?" card showing; the cards are `MapUnderPanel`'s, stood over the panel (the to-the-start-line and phase chips, which are notes, the cutoff card, the treadmill toggle, and after a line finish the "Not finished?" card with a filled Resume). Whether a button may ride in a card there is the owner's choice | recording map met (test): `run_screen_recording_flow_test.dart`; the finished run's map takes the seat on the finished screen itself (test, `expectFramedMapSeat`, same file, and in the shell in all eight cases of `shell_recording_bottom_inset_test.dart`) | met (test): the panel and the cards are `MapUnderPanel`'s; measured with the stats panel open and collapsed over a system bar, and inside the shell (`shell_recording_bottom_inset_test.dart`). Three bottom placements are left in the file (`_handPlaced`) and none is a control of the recording map: the idle page's Start area and the button in it, and the hold-to-stop caption | n/a: the page has no app bar and no header over the map (read in source) | read 2026-12-25, met while a run records (test, `run_screen_recording_flow_test.dart`): nothing is filled, the map carries only its round stack, every other control is in the stats panel, and there is no app bar and no floating action button (rules 5 and 6; pause and stop are the panel's hold controls). Rule 4 n/a: no picked card. The cards over the panel, measured 2026-12-25 against rules 4 and 6, each in the state that shows it: the cutoff card is a note with nothing to press in any of its four states (`cutoff_card_test.dart`), and on the recording page (`run_screen_recording_flow_test.dart`): between the status bar and the credit at 360 x 800, at 800 x 400 beside the panel, and at 320 x 640 with 2x text, where it is taller than its room and scrolls; the treadmill toggle is a switch, with no button in its card and nothing filled (test, on the page with a belt paired); the "Not finished?" card has one button, Resume, which is filled and is then the page's one filled button (test, on the page after a line finish; whether it may ride there is the owner's rule 3 choice). The finished-run screen, measured the same day (test, same file, over a status bar and a 3-button bar): Done is the one filled button and ends above the navigation bar; there is no app bar, header or floating button; the map carries nothing to press and no button of the page is over it; Add to board is outlined and the heart-rate consent link is a text button (read in source, with `finished_course_claims_test.dart`). Rule 4 n/a there: no picked card. The countdown and a paused run, measured 2026-12-31 in the shell (test, `shell_recording_bottom_inset_test.dart`): nothing is filled and there is no app bar in either; the countdown draws no stack, and its Tap to cancel and the map credit are clear of the system bar, of each other, of the digit and of the docked Cancel; paused, the map carries only its round stack, and Resume and Lap in the panel and the Stop take a tap above the bar |

Still owed on the phone (2026-12-31), honestly: the two labelled Look around
chips on the still glances of the event page and the course page (`_owed`, a
product choice; the idle Run page's became a round button, decisions § 3668);
rule 6 on run detail and on a signed-in
reader's live public run, where the comment Post is filled beside Watch live
or a prompt card's own button (an owner choice, followups); the labelled
Save in the route builder's app bar, which fits in the panel upright but not
on a phone on its side at 2x text (an owner choice, followups; the guard
holds it in `_labelledInBar`); on the recording page, whether the filled
Resume may ride in a card over the map after a line finish (an owner
choice). Nothing else is unread on the phone, and no cell above is marked "not
read".
Rules 5 and 6 are measured on the rendered page
by `test/screen_rules.dart` (framed pages, which since 2026-12-25 also reads
rule 3 on the map itself) and `test/map_page_actions.dart`
(Explore, the full-screen course map, the course lines map, the spectator
page, privacy zones, the group run meeting point and the full-screen Run page
map),
and `panelFilledIn` in `map_first_page_guard_test.dart`
holds every template page's panel to one filled button in source, counting
only the buttons written in the screen's own file and its builders, not one a
child widget class draws (decisions § 3289, § 3290). `labelledInBarIn` in the
same guard reads every template page's `appBar` for a labelled button (rule
5, decisions § 3297): the `AppBar(` written in the page call or in a local of
the same file, through the file's own builders and the same-file locals an
action is held in, one level deep; any other bar (another widget class's, a
field's) fails as unread. It cannot see a bar a child widget class draws, an
action reached through a second local or another file, nor an action
floating in the page's body, which the rendered measure covers; the privacy
zones page, whose Save was a labelled button in the bar, now opens its panel
with it. Nothing here was seen on a
device.

Not map pages: the share cards (`RouteShareCard`, `RunShareCard`) are
rasterised to a PNG, and list thumbnails are drawings with no map behind them.

Left for the owner: the Look
around chip on the three still maps, which is the baseline's one-tap opener
and so a choice for the owner (keep it as the recorded exception to rule 3, or
let the tap on the map be the only opener). Since decisions § 3146 every
`LiveRunMap` seats its own stack, so no page wraps it in `MapChromeInsets` to
ask for the seat.

## The "Every map" baseline

Part of the template contract (issue #1601, [decisions § 2915](../architecture/decisions.md)).
Every map on every platform is checked against these six items; a gap is
fixed, or recorded in the inventory below with its reason and the issue line
that owes it. Two registries make a new map answer on the day it is written:
`apps/mobile_android/test/map_baseline_guard_test.dart` (every `FlutterMap(`
build site under `lib/` and `ui_kit`, keyed by file and the class that builds
it) and `apps/web/src/lib/map_baseline_guard.test.ts` (every `maplibregl.Map(`
site under `src/`). An unregistered site fails; a site built without gestures
is registered with the one-tap way to a movable map or the issue line that owes
one, and that entry fails when the flag goes. The behaviours (the tap back,
the latch) are pinned in each map's own suite, since a scanner cannot see them.

| Item | Met by | Not met by |
|---|---|---|
| Pan | One finger (web: the pointer) drags the map. A mode that takes the drag (the route builder's drawing) is the reader's own switch and switches back. | A map the page scrolls under, with no way to a movable one. |
| Zoom | A pinch (web: the wheel or a pinch) and the + / − pair on the control stack (WCAG 2.5.7's single-pointer zoom, decisions § 2881). On the phone a zoom button steps through `mapZoomStep` (`lib/map_zoom_step.dart`, decisions § 2968): one step inside the map's own `MapOptions` zoom range, and never the wrong way for a camera a pinch has taken past it. On web every stack's button steps through `zoomStep` (`lib/routes/map_whole_view.ts`), which hands MapLibre the press as `originalEvent` the way its NavigationControl does, so each map's `if (e.originalEvent)` latch counts the buttons as the reader's move (2026-12-13); a bare `map.zoomIn()` carries no event and reads as the page's own move. | A pinch alone; a lone Zoom out button in an empty-state overlay. |
| Open larger | A map built without gestures opens a movable one in one tap (the whole map is the tap, not a corner glyph). | A glance with nothing to tap. |
| Back to the framed view | A map that opens framed on something (a course, a run, all the pins) has one tap back to that frame once the reader has moved it: a Whole course / Whole route button, or the follow map's Re-centre. A browse map with no framed subject has nothing to go back to and records `n/a`. | Only a reload or a re-pick re-frames. |
| Locate me | A map the reader uses to find or follow something now (browse, build, record, place a zone) has the template's one round Locate: it marks the reader's place and never zooms out from a closer view. A park course is a thing the reader goes and finds, so its maps have it too (issue #1584, decisions § 2938): on web's course page and park page it is the control stack's round button. A catalogue segment is the same kind of thing, so `/segments/[id]` has the same button with its note under the map (issue #1631 rule 3). Every web locate is one flow, `locateReader` in `lib/explore/map_browse.ts`, and one dot with its accuracy ring in metres, `readerPlace` (decisions § 2978). A map of a recorded thing (a finished run, a saved route) records `n/a`. | A Locate that moves the camera and draws no dot. |
| The camera never moves on its own | Once the reader has dragged, pinched, wheeled or zoomed the map with a button, nothing that lands later re-frames it: a catalogue, a fix, the map-matched line, a run finishing, a reconnect. A move the reader asked for (a row tap, Near me, a pick, a jump) may. The latch is one boolean set on a gesture: `_readerMoved`, `_userPanned`, `_moved`, `_cameraClaimed` on the phone; `readerMoved`, `userPanned`, `OverlayDrawState.readerMoved` on web. | A fit on data arrival with no latch. |

### Inventory

Each cell was verified by reading the build site on 2026-12-10: **met**,
**gap** (reason; owner) or **n/a** (reason). An owner is a line of #1601 in its
own words, or "#1558 owed": the Owed list in § Page list (the mobile tool
maps, the web tool maps' stack and sheet), which is empty since
decisions § 2972. None of the old mobile browse maps
remains: the parks map, the segments map and the two heatmap screens are
retired onto Explore (decisions § 2965, § 2966, § 2967), as § Page list's
Mobile row records. Mobile is `apps/mobile_android`, mirrored to iOS.

| Mobile map | Pan | Zoom | Open larger | Back to the framed view | Locate me | Camera stays |
|---|---|---|---|---|---|---|
| Explore (`explore_screen.dart`, `MapBrowsePage`) | met | met: pinch + pair | n/a | n/a: a browse map; a picked line frames on the reader's tap | met | met: `_moved`, `opensOn`, `_fitAll` gated |
| Route builder (`route_builder_screen.dart`, `MapFirstPage`) | met: drawing takes the drag while on | met: pinch + the stack's round pair | n/a | n/a: nothing framed while a route is drawn; a generated loop is framed once inside the clear map (decisions § 3258) | met: the round Locate marks the place with `ReaderPlaceDot` and never zooms out; a refused location is a note in the pinned panel under the map with Open settings, so no labelled button floats over the map (rule 3) | met: `_cameraClaimed`, set by a gesture, a zoom button, Locate or a search pick; any of them, and any edit, also ends `_framingLoop`, which holds a generated loop in view while its card is measured (test, decisions § 3258) |
| Group run meeting point (`group_run_pin_screen.dart`, `MapFirstPage`, issue #1623) | met | met: pinch + the stack's round pair | n/a | n/a: nothing framed, a pin is being dropped | met: the round Locate marks the place with `ReaderPlaceDot` and never zooms out; a refused location is the panel's note | met: `_moved`, set by a gesture, a zoom button or Locate, so the looked-up start never moves the camera after |
| Privacy zones (`privacy_zones_screen.dart`, `MapFirstPage`) | met | met: pinch + the stack's round pair | n/a | n/a | met: the round Locate marks the place with `ReaderPlaceDot` and never zooms out; a refused location is a note under the map with Open settings | met: `_centeredOnce` set on a gesture, a zoom button or Locate |
| Recording map (`run_screen.dart` → `LiveRunMap(controlStack: true)`, following) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat, filled with an empty crosshair while the follow is stopped; a tap on heading-up goes back too | met: the runner is the reader | met: `_userPanned`, set by a gesture (a zoom button keeps the follow at its new zoom) |
| Spectator (`live_spectator_screen.dart` → `LiveRunMap(controlStack: true)`, following) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat, filled with an empty crosshair while the follow is stopped | n/a: following someone else | met: `_userPanned`, set by a gesture (a zoom button keeps the follow at its new zoom) |
| Finished run, run detail, route detail, public run, public route (`LiveRunMap`, framed) | met | met: pinch + the stack's round pair, which every `LiveRunMap` with `followRunner: false` and gestures draws without a flag (decisions § 2960); north-up, rotation off | n/a | met: the round Show the whole route beside the zoom pair after a pan, a pinch or a zoom button (#1601, 2026-12-10) | n/a: a recorded line | met: the fit is the opening camera; a zoom button is the reader's move like a gesture (`_userPanned`), and the matched line landing later does not re-frame |
| Run page idle glance (`pre_run_status.dart` → `LiveRunMap`, `interactive: false`) | n/a: the page scrolls under it | n/a | met: the round Look around button, and a tap on the glance above its credit line, open the full-screen map (decisions § 2961) | n/a | met: the fix is drawn | n/a: no gesture to latch on |
| Full-screen Run page map (`run_glance_map_screen.dart` → `LiveRunMap(controlStack: true)` on `MapFirstPage`, following; since #1630 the nearby park courses as Explore's Park courses pins (`pinLayers`), their list and card in a `MapFirstSheet`, and Show course markers and Open in Explore in the ⋮ menu, decisions § 2988; the stack and credit ride the sheet through `MapChromeInsets`) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat | met: the Run page's fix, drawn as the glance draws it and followed as new fixes land | met: `_userPanned`, set by a gesture |
| Event course lines (`course_lines_map.dart`, 160 dp) | n/a: the event page scrolls under it | n/a | met: the Look around chip, and a tap anywhere on the map, open the full-screen map (decisions § 2961) | n/a | n/a | n/a: no gesture to latch on |
| Full-screen course lines map (`course_lines_map_screen.dart`, `MapFirstPage`) | met | met: pinch + the stack's round pair | n/a | met: the round Whole course at the stack's top, shown once the reader has moved the map, frames the lines again (issue #1631) | n/a: two timing lines, not a place to find yourself on | met: framed once on opening; nothing arrives later |
| Park page courses map (`park_courses_screen.dart` → `ParkCoursesOverviewMap`, on `MapFirstPage`) | met | met: pinch + pair | n/a | met: the round Whole course at the stack's top, shown once the reader has moved the map (issue #1631), frames the picked course, or every course with none picked, above the sheet | met: Locate me marks the place with `ReaderPlaceDot` and the accuracy ring and never zooms out; a refused location is a note at the top of the sheet | met: `_readerMoved`; a line landing later never re-frames once the reader has moved, zoomed or located (decisions § 2919) |
| Course page map (`ParkCourseMap`) | n/a: the page scrolls under it | n/a | met: the Look around chip, and a tap anywhere on the map, open the full-screen map (#1601, decisions § 2920) | met: Show the whole course after a jump | n/a | met: moves only on the reader's taps |
| Full-screen course map (`park_course_map_screen.dart`, `MapFirstPage`) | met | met: pinch + pair | n/a | met: the round Whole course at the stack's top once the reader has moved the map (issue #1631) | met: Locate me, the dot and ring, never out | met: `_readerMoved`; a line landing later never re-frames |
| Share cards (`route_share_card.dart`, `run_share_card.dart`) | exempt: rasterised to a PNG, never a map on screen | | | | | |

| Web map | Pan | Zoom | Open larger | Back to the framed view | Locate me | Camera stays |
|---|---|---|---|---|---|---|
| Explore (`MapBrowsePage` + `parks/ParksMap.svelte`) | met | met: wheel + stack pair | n/a | n/a: browse | met: moves there and marks the place with the dot and its accuracy ring (decisions § 2978) | met: `readerMoved` |
| Park page courses map (`parks/ParkCoursesMap.svelte`) | met | met: stack pair | n/a | met: Show every course (Show the whole course with one picked), the stack's round button at its top, appears once the reader has moved the map, and a press is the reader's own move (`FramedView`, `MapControlStack`'s `onwhole`, issue #1631) | met: Show my location in the stack marks the place with the course page's dot and never zooms out; a refused location is a note above the map, clear of the floating card (issue #1584, 2026-12-11, decisions § 2938) | met: `FramedView.claimed`, set by a drag, a zoom button, a locate and the tap back; courses landing later no longer re-frame a map the reader has moved |
| Course page map (`RunMap` with `courseJump` and `whereIAm`) | met | met: the stack's pair (decisions § 2956) | n/a | met: Whole course | met: Show my location, the stack's round button, marks the place with a dot and never zooms out; a refused location is a note under the map (issue #1584, 2026-12-11) | met: a locate counts as the reader's move |
| Share course page (`RunMap`) | met | met: NavigationControl | n/a | met: Show the whole route, the shared `wholeViewControl` shown from the start (decisions § 2968) | n/a: a signed-out landing page whose map waits for consent; the course page it opens has it | met |
| Run detail, route detail, share pages (`RunMap`) | met | met: NavigationControl | n/a | met: Show the whole route (#1601, 2026-12-10), the shared `wholeViewControl` shown from the start (decisions § 2968) | n/a | met: the matched line landing after a drag or wheel no longer re-fits (`OverlayDrawState.readerMoved`, 2026-12-10) |
| Route builder (`RouteBuilder.svelte`) | met: drawing takes the drag while on | met: stack pair | n/a | n/a: the fit after a drawn match is the reader's own action | met | met |
| Privacy zone picker (`PrivacyZonePicker.svelte`) | met | met: stack pair | n/a | n/a | met | met: moves only on the reader's Locate |
| Course lines editor (`CourseLinesMap.svelte`, in a dialog) | met | met: stack pair, north-up (MapLibre's NavigationControl is gone) | n/a | met: Show the whole course, the stack's round button at its top, appears once the organiser has moved the map and frames the lines and the route again (`FramedView`, `onwhole`, issue #1631) | n/a | met: `FramedView.claimed`; a route landing after the organiser has moved the map no longer re-frames it |
| 3D course preview (`CoursePreview3D.svelte`) | met | met: stack pair; a press pauses the flight first, so its next frame does not take the zoom back | n/a | met: Show the whole course, the stack's round button at its top (issue #1631), offered whenever the camera is off the whole course (after the viewer's drag, pinch or zoom button, and while the flight is out on the course); a press pauses the flight and goes north-up to the ending's overview, or to the opening frame of a still preview (`wholeCourseView`). The map turns and tilts, so it is not held north-up: the same button is the way back | n/a | met: `viewerDrove` stops the flight's camera, and both buttons set it |
| Live run tracker (`routes/live/[id]`) | met | met: stack pair | n/a | met: Re-centre, the stack's round button at its top, appears once the reader has moved the map (`onwhole`) | met: the stack's round locate marks the viewer's place with the shared dot and never zooms out | met: `userPanned` stops the follow and, since 2026-12-10, the frame when the run finishes |
| Live event hub (`routes/live/event/[id]/[instance]`) | met | met: stack pair | n/a | met: Show everyone, the stack's round button at its top, appears once the reader has moved the map and frames every runner's pings again (`FramedView`, `onwhole`, issue #1631) | n/a | met: `didFitBounds` once, and never after the reader has claimed the camera |
| Flyover video export (`course_preview/flyover_video_export.ts`) | exempt: an offscreen renderer the export records | | | | | |

## Explore (`/explore`)

`apps/web/src/routes/explore/+page.svelte`, anon-reachable (every layer's read
admits anon).

| Layer | Source | Drawn as | Card opens |
|---|---|---|---|
| Routes | `discoverable_routes_in_bbox` per view, with the lens and the distance range, at most 100 ("100+" when full) | coral start pins, clustered | `/routes/[id]`; signed in, the card saves the route |
| Park courses | `fetchParks` + `fetchAllParkCourses` once | the parks map's own markers: grouped by place, count bubbles (`groupByPlace`, decisions § 2875) | the park page |
| Races | `upcoming_races_in_bbox` per view | violet pins, clustered | `/races/[id]` |
| Club events | `public_events_in_bbox` per view (security invoker, anon-safe; issue #1596) | magenta pins at the **club's** public point, one per club, clustered; grouped by `groupClubEvents` (`lib/explore/club_events.ts`), a series as its next occurrence on its own clock, skipping an occurrence called off (`cancelled_starts`) | the card lists the club's upcoming public events, soonest first (at most five), each opening `/clubs/[slug]/events/[id]` and saying "Runs <course>" when the event names a park course (the read's `park_course`, issue #1627); the card's button opens the club page |
| Segments | `fetchGlobalSegmentSummaries` once (previews only) | cyan start pins; the selected one's preview line | `/segments/[id]` |
| Heat | `heatmap_points_in_bbox` per view, or signed in "Where you've run" (the runner's own tracks, `lib/explore/personal_heat.ts`); club pins (`clubs_in_bbox`) when on | a heatmap layer on the personal-heatmap ramp; own tracks fade into lines close in; club pins in the Heat colour | a club's page |

A park course is never an anonymous route: an official route whose id is a
`park_courses.route_id` (`ParkCourseRouteLookup`) is left out of Routes (an
official route is held back until that check answers), and a catalogue
segment that is a park course is left out of Segments.

The map is `ParksMap` (`memoryKey` gives it the shared opening and leaves zoom to
the template's control stack; `onparkpick` opens a park's card instead of following its
link; `onready` hands the map over), with the other layers painted onto it by
`lib/explore/explore_overlays.ts`.

**Facets.** Routes: the lens (`?route_lens=`, not `?lens=` because the icon-font scanner reads a quoted `'lens'` as an icon; Popular by default; Friends only signed in), distance (`?distance=`) and surface (`?surface=`), the last two also narrowing Segments. Heat: the source (`?heat=mine`, signed in only) and club pins (`?clubs=1`). Each group shows only while its layer is on. The list sorts by nearest to the map's centre, most run or name (`?sort=`).

**Empty view.** The closest item per layer with its distance: parks and segments from the loaded catalogues, routes, races and club events from `explore_nearest` (migration `20280126100000`, same visibility and lens as the viewport reads; the events arm since `20280202130000`, asked for only while the Events layer is on, names the closest public club with an upcoming public event not called off, at the club's public point), and "Build a route here", which opens `/routes/new?at=lat,lng,zoom`. With the Events layer on, the phone sheet's empty view also offers **Post a group run** (`/group-runs/new`) while `clubless_group_runs` is on ([clubless_group_runs.md](clubless_group_runs.md), issue #1623).

**Club events (issue #1596, decisions § 2955).** Off by default: club supply is thin today (most views would hold no event), and the default map stays Routes and Park courses. A meeting point is never read; the pin, the bbox test and any distance are the club's public `location_point`. Public, not shadow-hidden clubs and public events only, and the read works signed out. The search narrows the layer by club name or event title. The phone draws the same layer (`explore_screen.dart`, `club_events_layer.dart`), with the event time on the reader's clock where web shows it on the event's own.

**URL.** `?show=` the layers (`routes,parks` is the default and is left out; `events` turns on Club events;
`none` is every layer off), `?distance=` and `?surface=` the facets, `?q=` the
search (it filters every layer by name; parks also by place and course name;
a link that arrives with it opens the map on what it names, decisions § 2971),
`?view=list` the expanded list. `browseHref` writes it, so back, forward and a
shared link reopen the same map. The param is `show`, not `layers`, because
the icon-font scanner reads any quoted bare word in the ligature vocabulary as
an icon.

**Entry points.** Races & courses' **Map** opens `/explore?show=parks,races`
(with its course search as `q`). Routes' Explore view, the run list's
heatmap link and the learn pages open Explore with their layers; the old URLs
redirect (Page list below). A link that carries `q` opens the map on what the
search names rather than on the kept view (`searchOpening`, decisions § 2971).

## Page list

| Page | Status |
|---|---|
| `/explore` | On the template. |
| `/routes?tab=explore`, `/routes/heatmap`, `/runs/heatmap`, `/parks` | Redirect to Explore with the layers and facets each showed (`lib/explore/legacy_redirects.ts`, decisions § 2881): `?show=routes&under=routes`, Explore's routes view under the Routes tab, where the Routes tab's own Explore link goes (decisions § 3026, § 3639); `?show=routes,races,heat&clubs=1`; `?show=heat&heat=mine`; `?show=parks`, keeping `q` and `view=list`. |
| `/segments`, `/parks?view=list` | Lists (the catalogue is in the sitemap); their Map opens Explore. Routes' `Routes · Segments` row shows under Mine too, since Explore's map carries no copy of that nav: it is the wide screen's door to `/segments` from the run surface (decisions § 677), as the phone view menu's Segments entry is. |
| Render | `/explore` and `/segments` set `ssr = false` (production serves both as the app shell); the redirecting `+page.ts` loads set `prerender = false`. |
| Tool maps: route builder, privacy zones, live tracking, course pages | On the shared control stack (`MapControlStack`, decisions § 2887): the route builder's locate button and the privacy-zone picker's "Use current location" are its round button, the live page's locate seat is the viewer's own place and its re-centre is the round button at the stack's top, the live event hub takes the zoom pair alone, the course lines editor (`CourseLinesMap`) and the 3D course preview take the pair in place of MapLibre's NavigationControl and of gestures alone, and the park courses map and the park course page's map (`RunMap` given `courseJump`, decisions § 2956) take the pair and the round Show my location. The course page's map draws the stack inside its map element, held north-up with no compass (MapLibre's NavigationControl, and with it the compass, is not added there; e2e `park-course-where-i-am.spec.ts` checks the zoom pair, the missing compass and the busy locate); Whole course is the stack's round button at its top, shown once the camera has left the whole course (a jump to the start or finish, or the reader's own move; decisions § 3138); a run's or a route's Show the whole route is still the shared `wholeViewControl` in MapLibre's top-right corner (decisions § 2968). A run's or a route's `RunMap` keeps MapLibre's group and its compass: a recorded track is not a tool map. One tap back to the framed view is one button on every map that opens framed: on a stack map the stack's round Whole course (`onwhole`, `wholeLabel`, `wholeShown`, issue #1631), and on a recorded track's `RunMap` `wholeViewControl` from `lib/routes/map_whole_view.svelte.ts`, built by `buildWholeViewControl` beside the `FramedView` latch in `lib/routes/map_whole_view.ts`: its name is a function read in an effect, so a language switch renames it where it stands (decisions § 2968). On the tool maps it shows only once the reader has moved the map, and a press is the reader's own move, so nothing landing later re-frames; `RunMap` draws the same button from the start. The park courses map (Show every course, or Show the whole course with one picked), the park course page's map, the live event hub (Show everyone), the course lines editor and the 3D preview have it as the stack's round button at its top (issue #1631); the 3D preview's stack sits beside its map, whose container is hidden from assistive technology, and also offers it while the flight is out on the course (decisions § 2963). Every one of them, and Explore, stays north-up through `lockNorthUp` (decisions § 2891): the stack has no compass, so rotation and pitch are off. The floating search bar is `MapSearchBar`, which the route builder draws its place search in (an `AppSearchField` now). The sheet frame is `MapSheet`, which the template renders, and each tool map is decided (decisions § 2964, `ON_THE_SHEET` and `NO_SHEET` in `map_control_stack_guard.test.ts`). **Live run tracker: on the sheet.** The runner, the stats, the stopped note, the course progress and the finished, cutoff and expected-return cards are `MapSheet`'s content (`live-sheet`), no longer blocks above the map: on a phone the sheet lies over the map's foot at the height of its content, up to 45% of the map (`MapSheet`'s `peekMax`, where the template's list peeks at 30%), the grip opens it to 75% and is named for what a tap does, "Show the stats" / "Hide the stats" (`live.showStats`, `live.hideStats`, decisions § 2972; `live.liveStatsAria` names the stats group inside the sheet), the stack and the credit stand above it at every height (`--sheet-cover`), and every move to the runner centres them in the map still showing (`aboveSheet`), as the finished run's frame is padded by the same cover; from 64rem it is the column beside the map, as on Explore. The safety notice stays above the map, since it is about the page, not the run, and the consent card stays in the map pane it stands in for, padded clear of the sheet. **Route builder: not on the sheet.** Its panel is the `/routes/new` form column (name, the draw and generate controls, start and end coordinates, the point list, Save), beside the map in a resizable split pane and under it on a phone (up to 60vh), never over it, so nothing covers the line being drawn; a sheet at its peek would hide Save and the distance behind a drag, and the builder's notes (the draw hint, the routing note and notice, the empty-canvas card) stand at the top of that column, not over the canvas (decisions § 3147). A sheet version is a redesign of what shows at the peek, for the owner to choose from a mockup. **Privacy-zone picker: not on the sheet.** Its map is a frame inside the settings form, with the radius, the error line and Save as form rows under it; nothing floats over it. **Run heatmap:** `/runs/heatmap` redirects to Explore, which is on the sheet. **Live event hub and park courses map:** the hub's runner list is a page section, and the park course list a column beside a map that scrolls with the page under a viewport-fixed preview. Since issue #1631 the park courses map keeps MapLibre's bottom-right credit with the stack over it, as every map does: a pick brings the map into the space above the preview (`revealMap`), so neither sits under the card, and the stack's `--credit-clear` is the credit's measured height, since MapLibre's compact credit opens over two or three lines on a phone. **Search bar:** only the route builder searches for a place, in `MapSearchBar`; the picker moves by Locate and a tap, and the live maps follow runners, so none of them has anything to search. **Credit:** every tool map keeps MapLibre's bottom-right credit, the stack standing above it (`--credit-clear`, which `MapControlStack` measures from the credit itself), and on the live tracker the credit rises with the sheet. The course page has nothing to search (one course) and no sheet: its map is a block in a scrolling page, with the key, the guide and the actions below it. The mobile tool maps (route builder, privacy zones, the live spectator map) are on ui_kit's round stack: see the Mobile row. |
| Mobile | `MapBrowsePage` in `ui_kit` and the `map_browse` pair are in (decisions § 2886). The Explore screen (`apps/mobile_android/lib/screens/explore_screen.dart`, decisions § 2892) is the Routes tab's Explore view, with the Routes, Park courses, Races, Segments and Heat layers, the layer switches in Filters (each with its colour and web's one-line note), the sheet's peek / list / card and its every-layer-off, failed, empty-with-closest (`fetchExploreNearest`) and refused-location notes, and back closing a card. The locate button zooms in to the reader's place and never out, and marks it with `ReaderPlaceDot` and an accuracy ring; the list is what the view holds, with Show all parks (`ParksListScreen`) at its end (issue #1584, decisions § 2894). A park the signed-in reader has a collection tick in carries a check in its pin, a Done mark at the end of its row and a Done line on its card (decisions § 2939), as web's Explore pin does. Races are read per view (`fetchUpcomingRacesInBbox`, the Official lens narrowing them to official organisers), drawn as violet pins with a flag in the dot, a card with Race page and Zoom to it, and the closest race in the empty view (decisions § 2948). Club events (issue #1596, decisions § 2955) are read per view (`fetchPublicEventsInBbox`), one magenta pin with an event glyph per club at its public point, a card listing the club's upcoming events, each opening `EventDetailScreen`, and Zoom to it; off by default. Heat (decisions § 2966, `widgets/explore_heat.dart`) is off by default and draws under the pins: everyone's public routes per view (`fetchHeatmapPoints`) or, chosen by Heat from in Filters, "Where you've run" (`personal_heat.dart`, the twin of web's `personal_heat.ts`): the runner's own tracks, read once per visit, at most 250, as a heat grid that crossfades into the track lines between zoom 13 and 15.5, and framed the first time they arrive. The phone adds one source web has not: the runs on this device, which carry their tracks inline, so the choice is offered to a signed-in reader and to a signed-out one with a recorded track (issue #239); with neither, Filters offers no source and Heat is everyone's. The Heat group shows only while Heat is on and also holds the Clubs switch (`fetchClubsInBbox`, pins in the Heat colour, a verified club carrying the verified glyph). Heat's club pins are pins like any other layer's ([decisions § 2970](../architecture/decisions.md)): a tap opens a card with the member count and place, Club page and Zoom to it; a club the Club events layer already shows is that one pin, whose card has Club page too. Each Heat read fails on its own and keeps what it last drew: a failed popular or club read is logged and every other layer keeps drawing and counting; "Where you've run" says its progress, its failure (with Retry), an empty history or the number of runs drawn in a note at the top of the sheet, raised into view when it failed or is empty. Neither facet counts on the Filters badge. The two heatmap screens are retired onto it (decisions § 2966): `routes_heatmap_screen.dart`, `run_heatmap_screen.dart` and `last_map_view.dart` are gone, with the Routes tab's two map buttons that opened them. The park page (`ParkScreen` in `park_courses_screen.dart`, decisions § 2919) is on `MapFirstPage`: the park's name in the app bar and its website in the bar's ⋮, the park's courses on a map that pans and zooms, with only the round stack over it (Whole course once the reader has moved the map, Locate me, the zoom pair), the region and type at the top of the sheet over the course cards, and a pick that frames the course alone and turns the sheet into its card, whose name opens the course and whose two buttons are Run this course and Directions (issue #1631, decisions § 2989). The search is kept and narrows every layer that is on, as web's `?q=` does (decisions § 2965): `ExploreScreen.initialQuery` opens the map on one, the bar shows it and ends in a clear button (`MapBrowsePage.onClearQuery`), and the search sheet opens on it and narrows the map behind it as the reader types; the keyboard's search key or a swipe down keeps the text, and picking a hit flies to it and lets the search go. Routes, races and segments match by name, a park by its name, place or any course's name (`parkSearchTerms` / `parkSearchMatches`, the `any_time_courses` pair, and `fold`), a club's events by the club's name or an event's title. Show all parks opens `ParksListScreen` on the same search and writes it back. The phone's own parks map (`ParksScreen` over `ParksMap`) is retired onto Explore (decisions § 2965): Races & courses' Map pushes Explore with Park courses and Races on and the course search as the query. The old Explore routes screen and its map are gone (decisions § 2962): nothing opened them, and `bestKnownPlace` reads the Explore map's remembered view. The segments view (`GlobalSegmentsScreen`, decisions § 2967) is a list, as web's `/segments` is: the whole catalogue with a folded search, the four sorts, and region and surface filters through the `catalogue_browse` pair, the tab's view chips on top (decisions § 3162), and a Map row in the ⋮ that pushes Explore with the Segments layer on and the list's search text as its query (`initialQuery`) and its surface filter as the map's (`initialFacets`, decisions § 2971), as web's `/segments` Map link does. The phone's own segments map (`ExploreSegmentsMap`) was deleted in decisions § 2967. The search sheet also looks the text up as a place (`searchPlaces`, the geocoder the route builder and privacy zones use) and lists the answers after the named hits under Places; a pick moves the map there at zoom 13 as the reader's own move and lets the search go, and a failed lookup is its own row with Try again while the named hits stay (decisions § 2969). `ExploreScreen` takes `initialQuery` and `initialFacets`; Races & courses' Map and the segments list's Map hand over their search, and the segments list its surface filter, and the map opens framed on what the search names (decisions § 2971). Owed: nothing on this row. What decisions § 2965 to § 2967 left is in: the place search and a search hint that names no layer (§ 2969), club pins that open a card (§ 2970), the surface filter carried from the segments list's Map (§ 2971) and the Dart half of the `park_map` pair cut to the three functions the phone calls (§ 2972). The mobile tool maps on the control stack (ui_kit's `MapRoundButton` zoom pair, round Locate with `ReaderPlaceDot` where the map has one, `MapFirstPage` keeping the credit above the bottom, north-up with rotation off) are registered in `map_baseline_guard_test.dart`'s adopted list, which fails on a drift back to a FAB, the square `MapControlButton`, a missing zoom button or a rotating map: the park course page's full-screen map, the park page's courses map (`ParkScreen` over `ParkCoursesOverviewMap`; the guard reads the north-up flags and the reader's dot in `park_course_map.dart`, where the map is built, and its Whole course is the stack's round button, as the full-screen map's is, since issue #1631), privacy zones (the zoom pair and the round Locate, which marks the place, never zooms out, and puts a refusal in a note under the map instead of a banner) and the route builder (its Locate moves from a FAB in the mode row to the round button above the zoom pair, with the same dot, never-out zoom and note). The live spectator map takes the stack through `LiveRunMap`'s `controlStack` flag: the round Re-centre in the locate seat (the reader follows someone else, so it goes back to the runner, not to the reader) over the zoom pair, north-up; a zoom button keeps the follow and changes its zoom, while a drag or pinch stops it until Re-centre, which comes back at the zoom the reader left. A framed `LiveRunMap` (the finished run, run detail, route detail, the public pages) draws the zoom pair without a flag (decisions § 2960). On run detail Replay is the stack's top round button, drawn by `LiveRunMap` itself (`onReplay`, `replaying`): a column over the zoom pair where the map has room, one row along its foot on a shorter map; the pace-colours chip and its legend are a row under the map, and the map's `topEndControl` and `cornerControl` slots are gone (decisions § 3146, `run_detail_map_controls_test.dart`). Their search bar and sheet: the route builder and the privacy-zone picker keep their place search as the field in the app bar or page header (`MapSearchBar` is web's; the phone's floating bar is `MapBrowsePage`'s private one, built for a query plus a layer line, which neither tool has), the builder its mode row and draw toggle at the map's foot, and the picker its zone count and Clear all in the panel under the map: in both the map is the thing being edited, and a sheet would cover the map that takes the taps; the spectator map has nothing to search either (it follows one runner), and its stats and finished card are `MapFirstPage`'s pinned panel under the map, the shared frame's own slot for live stats: it is as tall as its content at any text size and never over the runner, where the draggable `MapFirstSheet` rests at a fraction of the map and would put a stat behind a drag (web's tracker holds the same content in `MapSheet` at the map's foot, sized to its content, decisions § 2964); the route builder's point list is already a sheet (`WaypointListSheet` on `SheetScaffold`, opened from the app bar), its mode row stays on the map because it is what the reader draws with, and its status (distance and climb, the next-tap hint, a picked point's Delete and Cancel) is a row in the pinned panel under the map (decisions § 3146); the park page already has the sheet (`MapFirstSheet`, the course cards and the picked course's card) and nothing to search (a park holds a handful of courses, all listed in that sheet); the full-screen course map shows one course, so nothing to search, and its actions are the panel under the map. The course page's own map (`ParkCourseMap`) takes no controls at all: it is a still glance the page scrolls past, and its Look around chip and a tap on it open the full-screen map, which is the adopter. The recording map (`run_screen.dart`) takes the same `controlStack` flag (decisions § 2956): the stack's top seat is its heading-up toggle, a round `MapRoundButton` given `selected` (ui_kit's toggle form: heard as toggled, the primary container and a navigation glyph when on, the compass glyph when off), so the toggle is the stack's compass; below it the round Re-centre in the locate seat (back to the runner, who is the reader) and the zoom pair. The rotate gesture is off, as on every stack map, so the map turns only through heading-up, which the reader chose; with it off the map is north-up. A zoom button keeps the follow and changes its zoom (clamped to 12-19); a drag or pinch stops it until Re-centre, which resumes the turn at the zoom the pinch left. The stack is hidden during the countdown, whose scrim takes any tap as cancel, and sits above the bottom utility column (cutoff card, treadmill toggle, race undo), sliding when a card comes or goes. It takes the map page's one seat (issue #1631 rule 7, decisions § 3021): `MapControlSeat.end` in from the map's end edge (the stats panel's start edge on a phone on its side) and `MapControlSeat.gap` plus the credit above the stats panel, the same values `MapFirstPage` gives its `controls`, because a `LiveRunMap` asked for the control stack seats it there wherever it is hosted; it used to stand 12 dp in. `run_screen_recording_flow_test.dart` measures both in portrait and on its side. The page is a `MapUnderPanel` (decisions § 3192), not a `MapFirstPage`: the map keeps the whole page while the stats panel collapses or stands beside it. The four placements `map_first_page_guard_test.dart` still counts in `run_screen.dart` are the idle page's Start area and its button, the countdown's Tap to cancel pill and the hold-to-stop caption above its own button; none is over the recording map. The square compass chip beside the stack and the small Re-centre FAB that showed after a pan are gone. The control stack is L2: each button only moves the camera, and the turn keeps its own try/catch (run_recording.md § Heading-up camera), so nothing a control does reaches the trace, the distance or the clock. Its search bar and sheet: nothing to search while recording, and the stats panel is the overlay at the map's foot that the follow-cam already offsets the dot above (`bottomPadding`), never a sheet the runner would have to move to see the map. The first mobile tool map on the control stack is the park course page's full-screen map (`ParkCourseMapScreen`, issue #1601, decisions § 2920): `MapFirstPage` with the zoom pair and a round Locate me (`MapRoundButton`, `ReaderPlaceDot` + accuracy ring, a refused location as a note under the map), Whole course as the stack's round button once the reader has moved the map (issue #1631), and the page's actions in the panel below; north-up with rotation off. Every zoom pair, Explore's included, steps through `mapZoomStep` (`lib/map_zoom_step.dart`, decisions § 2968), which keeps the step inside the map's own zoom range and never moves a camera the wrong way; `map_baseline_guard_test.dart` fails on a literal zoom clamp in any file under `lib/`, with no allow-list. |

## Tests

- Unit: `apps/web/src/lib/explore/map_browse.test.ts`, `legacy_redirects.test.ts`; `mapLayerColour` in
  `apps/web/src/lib/routes/basemap_contrast.test.ts`.
- The wide list column (issue #1642): `apps/web/src/lib/explore/explore_list.test.ts`
  (which view has the column, the closest item it names, and the source gate
  that keeps cards and the column's empty state off the phone: every
  pickable list is `ExploreRows` given `cards={headed}`) and
  `apps/web/tests-e2e/explore/list-column.spec.ts` (cards and a pick at
  1300 px, the search's routes and places as cards with a keyboard pick,
  the "Which one?" list as cards, the empty state with the closest route,
  Show it on the map and Build a route here, a failed nearest read, the
  Segments wording, and at 390 px the sheet's plain rows, plain search
  results and closest list under the same link).
- Baseline guards: `apps/mobile_android/test/map_baseline_guard_test.dart`
  and `apps/web/src/lib/map_baseline_guard.test.ts` (every map build site
  registered, gestures off needs a way out or an owner; on the phone, no
  literal zoom clamp under `lib/`; on web, no hand-built MapLibre control
  group outside `lib/routes/map_whole_view.ts`); the tap back and
  the camera latch in `live_run_map_test.dart` and
  `apps/web/src/lib/routes/overlay_draw.test.ts`.
- Zoom step and whole-view button (decisions § 2968):
  `apps/mobile_android/test/map_zoom_step_test.dart` and
  `apps/web/src/lib/routes/map_whole_view.test.ts` (the `FramedView` latch,
  the button's name following its watch, and the import rule).
- Mobile Explore: `apps/mobile_android/test/explore_screen_test.dart` (the
  layers, the sheet's states, the kept search across routes, parks, races,
  segments and club events, decisions § 2965, and the search's places,
  decisions § 2969), `explore_search_sheet_test.dart` (the sheet's named hits
  and its place lookup failing on its own), `explore_heat_test.dart` (the
  Heat layer's sources and notes, decisions § 2966, and its club pins' card,
  Club page, back and the one pin a club with events keeps, decisions § 2970),
  `global_segments_screen_test.dart` (the segments list and its Map into
  Explore with the search and the surface filter, decisions § 2967 and
  § 2971), `races_courses_screen_test.dart` (Map opens
  Explore on Park courses and Races with the search) and
  `packages/ui_kit/test/map_browse_page_test.dart` (the template, and the
  search bar's clear button).
- A handed search (decisions § 2971): `searchOpening` in `map_browse.test.ts`
  / `map_browse_test.dart` (seven cases each); on the phone
  `explore_screen_test.dart` covers several matches framed over a kept view
  with a later fix ignored, one match at the pick zoom, no match falling back
  to the kept view, a typed search leaving the camera alone, the opening
  facets, and the bar's text width at 320 dp at 1x and 2x beside the view
  menu. Web e2e: `tests-e2e/explore/page.spec.ts` "a search the link carries
  opens the map on what it names, over the kept view".
- Tool-map edges (decisions § 2972):
  `apps/mobile_android/test/run_detail_map_controls_test.dart` (run detail's
  zoom pair, replay button and pace-colours chip on roomy and short maps at
  1x and 2x text) and `apps/web/src/lib/map_control_stack_guard.test.ts`
  (the live grip's two names, in every locale).
- Stack seat and bottom inset on web (issue #1631, decisions § 3025):
  `expectStackSeat` in `apps/web/tests-e2e/fixtures/map-seat.ts`, called from
  `explore/page.spec.ts`, `live/recenter.spec.ts`, `live/event-zoom.spec.ts`,
  `parks/park-course-where-i-am.spec.ts`, `routes/builder.spec.ts`,
  `settings/privacy-zones-picker.spec.ts`, `social/group-runs.spec.ts`,
  `clubs/event-course-lines.spec.ts`, `routes/course-preview-3d.spec.ts` and
  `explore/map-first.spec.ts` (the Routes view, from My routes' view menu); on
  a sheet page it measures again under a 34 px system bar set through
  `--safe-area-bottom` (decisions § 3029). The token's single read of the
  inset and the sheet's use of it are in `map_control_stack_guard.test.ts`.
  Social's Discover tab has no map on web (a search and a list), so there is
  no seat to measure there.
- Playwright: `apps/web/tests-e2e/explore/page.spec.ts` (layer switches in
  Filters, the summary, the badge, the URL across a reload, a park pin's card
  and back, every layer off, the empty view's closest park, anon access) and
  the Map link in `tests-e2e/races/races-and-courses.spec.ts`; the zoom
  stack, the lens and distance sent to the server, "100+", search anywhere
  with save, sort, Heat's source and club pins, and the empty view's server
  nearest and "Build a route here" in the same `page.spec.ts`.
- pgtap: `apps/backend/supabase/tests/explore_nearest_test.sql`, `explore_nearest_events_test.sql` (the closest club event: visibility, cancelled dates, never the meeting point), `public_events_in_bbox_test.sql` (the Events layer's visibility and cancelled occurrences).
- Club events: `apps/web/src/lib/explore/club_events.test.ts`, `apps/mobile_android/test/club_events_layer_test.dart`, the Events widget test in `explore_screen_test.dart`, and the Events case in `tests-e2e/explore/page.spec.ts`.
