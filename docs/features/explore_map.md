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
twin (`ui_kit`'s `MapBrowsePage` over `MapFirstPage`, and
`apps/mobile_android/lib/map_browse.dart`) is owed; `map_browse` becomes a
declared parity pair in [parity_pairs.md](../architecture/parity_pairs.md)
when both sides exist.

| Part | Contract |
|---|---|
| Search bar | Floats on the map's top edge. The query, one line naming the layers that are on (`layerSummary`: "Routes · Park courses", or "Nothing shown"), and one Filters button. It is `FilterBar`, so the button, its badge and the sheet are the list pages' own. |
| Filters badge | Counts the page's facets narrowed away from "any" (`filtersBadgeCount`). Layers are never counted: the search bar already names them. |
| Filters sheet | "Show on the map" first: a switch per layer (`ListRow` toggle), its colour as a dot that matches the map (`mapLayerColour`), and a one-line note. The page's facets follow. Every change applies at once. |
| Locate | One round button. A refused or impossible location (`locateAction`) is a note at the top of the sheet saying how to allow it, never a toast or a card over the map. |
| Opening camera | `openCamera`: the last view this browser kept, else the reader's place when location is already granted (opening never asks), else a frame round everything shown. |
| Bottom sheet | Everything that is not the map. Collapsed (the peek): the count in view and the layer line. Expanded: the list. A tapped pin or line turns it into that item's card, with at most two actions. Every-layer-off, error and empty notes (with the closest item) are sheet content (`sheetState`). From 64rem the sheet stands beside the map with the list open. |
| Back | A selected card is a pushed history entry (`page.state.exploreSel`), so back closes the card before it leaves the page. |
| Credit | The locate button and the basemap credit sit above the sheet on a phone. |
| Announce | One aria-live line: the count in view and the layers. |

## Explore (`/explore`)

`apps/web/src/routes/explore/+page.svelte`, anon-reachable (every layer's read
admits anon).

| Layer | Source | Drawn as | Card opens |
|---|---|---|---|
| Routes | `discoverable_routes_in_bbox` per view | coral start pins, clustered | `/routes/[id]` |
| Park courses | `fetchParks` + `fetchAllParkCourses` once | the parks map's own markers: grouped by place, count bubbles (`groupByPlace`, decisions § 2875) | the park page |
| Races | `upcoming_races_in_bbox` per view | violet pins, clustered | `/races/[id]` |
| Segments | `fetchGlobalSegmentSummaries` once (previews only) | cyan start pins; the selected one's preview line | `/segments/[id]` |
| Heat | `heatmap_points_in_bbox` per view | a heatmap layer on the personal-heatmap ramp | none |

A park course is never an anonymous route: an official route whose id is a
`park_courses.route_id` (`ParkCourseRouteLookup`) is left out of Routes (an
official route is held back until that check answers), and a catalogue
segment that is a park course is left out of Segments.

The map is `ParksMap` (`memoryKey` gives it the shared opening and hides its
own zoom buttons; `onparkpick` opens a park's card instead of following its
link; `onready` hands the map over), with the other layers painted onto it by
`lib/explore/explore_overlays.ts`.

**URL.** `?show=` the layers (`routes,parks` is the default and is left out;
`none` is every layer off), `?distance=` and `?surface=` the facets, `?q=` the
search (it filters every layer by name; parks also by place and course name),
`?view=list` the expanded list. `browseHref` writes it, so back, forward and a
shared link reopen the same map. The param is `show`, not `layers`, because
the icon-font scanner reads any quoted bare word in the ligature vocabulary as
an icon.

**Entry points.** Races & courses' **Map** opens `/explore?show=parks,races`
(with its course search as `q`). Explore routes' map buttons carry **All
layers** (`/explore?show=routes,parks,races`).

## Page list

| Page | Status |
|---|---|
| `/explore` | On the template (this change). |
| `/parks` map, `/routes?tab=explore`, `/segments`, `/routes/heatmap`, `/runs/heatmap` | Still their own pages. Folding them into Explore with preset layers (and redirects) is owed until Explore has their functions: route search anywhere with fly-to, save from the card, list sort and the Featured filter (Explore routes); the segment catalogue's list as an indexable page (`/segments` is in the sitemap); the heatmap's lens filters, distance bands and club pins (`/routes/heatmap`); the runner's own tracks (`/runs/heatmap`, a "Where you've run" heat facet when signed in). `/parks?view=list` and the region and park pages stay. |
| Tool maps: route builder, privacy zones, live tracking, run heatmap, course pages | Owed: adopt the shared locate button, search bar style, credit placement and sheet without changing what they do. |
| Mobile | Owed: `MapBrowsePage` in `ui_kit`, the Explore screen replacing the Routes tab's Explore views and `ParksScreen`. |

## Tests

- Unit: `apps/web/src/lib/explore/map_browse.test.ts`; `mapLayerColour` in
  `apps/web/src/lib/routes/basemap_contrast.test.ts`.
- Playwright: `apps/web/tests-e2e/explore/page.spec.ts` (layer switches in
  Filters, the summary, the badge, the URL across a reload, a park pin's card
  and back, every layer off, the empty view's closest park, anon access) and
  the Map link in `tests-e2e/races/races-and-courses.spec.ts`.
