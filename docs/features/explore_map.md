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
| Search bar | Floats on the map's top edge. A query of two letters or more also lists, at the top of the sheet, routes anywhere (`public_routes`) and places (the geocoder); a pick flies there and opens the route's card. The query, one line naming the layers that are on (`layerSummary`: "Routes · Park courses", or "Nothing shown"), and one Filters button. It is `FilterBar`, so the button, its badge and the sheet are the list pages' own. |
| Filters badge | Counts the page's facets narrowed away from "any" (`filtersBadgeCount`): distance, surface, a lens other than Popular. Layers, the heat source and club pins are never counted: they choose what is drawn rather than narrow it. |
| Filters sheet | "Show on the map" first: a switch per layer (`ListRow` toggle), its colour as a dot that matches the map (`mapLayerColour`), and a one-line note. The page's facets follow. Every change applies at once. |
| Controls | One stack on the map's trailing edge: zoom + and − (WCAG 2.5.7's single-pointer zoom; decisions § 2881) above the round locate button. |
| Locate | One round button. It goes to the reader's place at a nearby zoom (12, the `openCamera` 'here' zoom) and never zooms out: a closer view keeps its zoom (web's `focus` takes the larger of the two). On the phone the fix also draws the reader's place as a blue dot (`ReaderPlaceDot`) with its accuracy as a ring in metres, above the layer pins, kept while the place is known (issue #1584). A refused or impossible location (`locateAction`) is a note at the top of the sheet saying how to allow it, never a toast or a card over the map. |
| Opening camera | `openCamera`: the last view this browser kept, else the reader's place when location is already granted (opening never asks), else a frame round everything shown. |
| Bottom sheet | Everything that is not the map. Collapsed (the peek): the count in view and the layer line. Expanded: the list of what the view holds, per layer, and under it one "Show all" row per layer that has a full catalogue (parks: the list grouped by region), so the catalogue is one step further and the list never stops following the map (issue #1584). A tapped pin or line turns it into that item's card, with at most two actions. Every-layer-off, error and empty notes (with the closest item) are sheet content (`sheetState`). From 64rem the sheet stands beside the map with the list open. |
| Back | A selected card is a pushed history entry (`page.state.exploreSel`), so back closes the card before it leaves the page. |
| Credit | The locate button and the basemap credit sit above the sheet on a phone. |
| Announce | One aria-live line: the count in view and the layers. |

## Explore (`/explore`)

`apps/web/src/routes/explore/+page.svelte`, anon-reachable (every layer's read
admits anon).

| Layer | Source | Drawn as | Card opens |
|---|---|---|---|
| Routes | `discoverable_routes_in_bbox` per view, with the lens and the distance range, at most 100 ("100+" when full) | coral start pins, clustered | `/routes/[id]`; signed in, the card saves the route |
| Park courses | `fetchParks` + `fetchAllParkCourses` once | the parks map's own markers: grouped by place, count bubbles (`groupByPlace`, decisions § 2875) | the park page |
| Races | `upcoming_races_in_bbox` per view | violet pins, clustered | `/races/[id]` |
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

**Empty view.** The closest item per layer with its distance: parks and segments from the loaded catalogues, routes and races from `explore_nearest` (migration `20280126100000`, same visibility and lens as the viewport reads), and "Build a route here", which opens `/routes/new?at=lat,lng,zoom`.

**URL.** `?show=` the layers (`routes,parks` is the default and is left out;
`none` is every layer off), `?distance=` and `?surface=` the facets, `?q=` the
search (it filters every layer by name; parks also by place and course name),
`?view=list` the expanded list. `browseHref` writes it, so back, forward and a
shared link reopen the same map. The param is `show`, not `layers`, because
the icon-font scanner reads any quoted bare word in the ligature vocabulary as
an icon.

**Entry points.** Races & courses' **Map** opens `/explore?show=parks,races`
(with its course search as `q`). Routes' Explore view, the run list's
heatmap link and the learn pages open Explore with their layers; the old URLs
redirect (Page list below).

## Page list

| Page | Status |
|---|---|
| `/explore` | On the template. |
| `/routes?tab=explore`, `/routes/heatmap`, `/runs/heatmap`, `/parks` | Redirect to Explore with the layers and facets each showed (`lib/explore/legacy_redirects.ts`, decisions § 2881): `?show=routes`; `?show=routes,races,heat&clubs=1`; `?show=heat&heat=mine`; `?show=parks`, keeping `q` and `view=list`. |
| `/segments`, `/parks?view=list` | Lists (the catalogue is in the sitemap); their Map opens Explore. Routes' `Routes · Segments` row shows under Mine too, since Explore's map carries no copy of that nav: it is the wide screen's door to `/segments` from the run surface (decisions § 677), as the phone view menu's Segments entry is. |
| Render | `/explore` and `/segments` set `ssr = false` (production serves both as the app shell); the redirecting `+page.ts` loads set `prerender = false`. |
| Tool maps: route builder, privacy zones, live tracking, course pages | On the shared control stack (`MapControlStack`, decisions § 2887): the route builder's locate button and the privacy-zone picker's "Use current location" are its round button, the live page's re-centre sits in its seat, the live event hub and the park courses map take the zoom pair alone. Every one of them, and Explore, stays north-up through `lockNorthUp` (decisions § 2891): the stack has no compass, so rotation and pitch are off. The floating search bar is `MapSearchBar`, which the route builder draws its place search in (an `AppSearchField` now). The sheet frame is `MapSheet`, which the template renders; its tool-map adopters stay owed because none of their panels is a sheet over a map pane yet (the builder's step panel is the `/routes/new` sidebar, the live runner card the stats block above the map, the park course list a column beside a map that scrolls with the page under a viewport-fixed preview), so each is a page re-lay, not a chrome swap, and the park courses map keeps its top-left credit until its preview is the sheet. The mobile tool maps are owed too. |
| Mobile | `MapBrowsePage` in `ui_kit` and the `map_browse` pair are in (decisions § 2886). The Explore screen (`apps/mobile_android/lib/screens/explore_screen.dart`, decisions § 2892) is the Routes tab's Explore view, with the Routes, Park courses and Segments layers, the layer switches in Filters, the sheet's peek / list / card and its every-layer-off, failed, empty-with-closest (`fetchExploreNearest`) and refused-location notes, and back closing a card. The locate button zooms in to the reader's place and never out, and marks it with `ReaderPlaceDot` and an accuracy ring; the list is what the view holds, with Show all parks (`ParksListScreen`) at its end (issue #1584, decisions § 2894). The old parks map (`parks_screen.dart`) still has the behaviour the owner reported: Near me shows the place at a fixed zoom with no marker, and its list button opens the whole catalogue. Owed: the Races and Heat layers; retiring `explore_routes_screen.dart`, `parks_screen.dart`'s map, the segments explore view and the two heatmap screens, and rewiring the entry points that open them (Races & courses' Map, the segments list's Map, the two heatmap buttons on Explore, the parks list's Map); the mobile tool maps. The first mobile tool map on the control stack is the park course page's full-screen map (`ParkCourseMapScreen`, issue #1601, decisions § 2920): `MapFirstPage` with the zoom pair and a round Where I am (`MapRoundButton`, `ReaderPlaceDot` + accuracy ring, a refused location as a note under the map), a Whole course button at the map's foot and the page's actions in the panel below; north-up with rotation off. |

## Tests

- Unit: `apps/web/src/lib/explore/map_browse.test.ts`, `legacy_redirects.test.ts`; `mapLayerColour` in
  `apps/web/src/lib/routes/basemap_contrast.test.ts`.
- Playwright: `apps/web/tests-e2e/explore/page.spec.ts` (layer switches in
  Filters, the summary, the badge, the URL across a reload, a park pin's card
  and back, every layer off, the empty view's closest park, anon access) and
  the Map link in `tests-e2e/races/races-and-courses.spec.ts`; the zoom
  stack, the lens and distance sent to the server, "100+", search anywhere
  with save, sort, Heat's source and club pins, and the empty view's server
  nearest and "Build a route here" in the same `page.spec.ts`.
- pgtap: `apps/backend/supabase/tests/explore_nearest_test.sql`.
