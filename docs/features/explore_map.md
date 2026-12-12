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
| Locate | One round button. It goes to the reader's place at a nearby zoom (12, the `openCamera` 'here' zoom) and never zooms out: a closer view keeps its zoom (web's `focus` takes the larger of the two). On the phone the fix also draws the reader's place as a blue dot (`ReaderPlaceDot`) with its accuracy as a ring in metres, above the layer pins, kept while the place is known (issue #1584). A refused or impossible location (`locateAction`) is a note at the top of the sheet saying how to allow it, never a toast or a card over the map. On web every locate, Explore's and the park course maps', is `locateReader` in `lib/explore/map_browse.ts` (`LOCATE_ZOOM` 12; a refusal already recorded never asks again); the park course maps draw the reader's place with `readerPlaceElement`, and Explore's web map moves the camera and draws no dot yet (followups, decisions § 2938). |
| Opening camera | `openCamera`: the last view this browser kept, else the reader's place when location is already granted (opening never asks), else a frame round everything shown. |
| Bottom sheet | Everything that is not the map. Collapsed (the peek): the count in view and the layer line. Expanded: the list of what the view holds, per layer, and under it one "Show all" row per layer that has a full catalogue (parks: the list grouped by region), so the catalogue is one step further and the list never stops following the map (issue #1584). A tapped pin or line turns it into that item's card, with at most two actions. Every-layer-off, error and empty notes (with the closest item) are sheet content (`sheetState`). From 64rem the sheet stands beside the map with the list open. |
| Back | A selected card is a pushed history entry (`page.state.exploreSel`), so back closes the card before it leaves the page. |
| Credit | The locate button and the basemap credit sit above the sheet on a phone. |
| Announce | One aria-live line: the count in view and the layers. |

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
| Zoom | A pinch (web: the wheel or a pinch) and the + / − pair on the control stack (WCAG 2.5.7's single-pointer zoom, decisions § 2881). | A pinch alone; a lone Zoom out button in an empty-state overlay. |
| Open larger | A map built without gestures opens a movable one in one tap (the whole map is the tap, not a corner glyph). | A glance with nothing to tap. |
| Back to the framed view | A map that opens framed on something (a course, a run, all the pins) has one tap back to that frame once the reader has moved it: a Whole course / Whole route button, or the follow map's Re-centre. A browse map with no framed subject has nothing to go back to and records `n/a`. | Only a reload or a re-pick re-frames. |
| Where I am | A map the reader uses to find or follow something now (browse, build, record, place a zone) has the template's one round Locate: it marks the reader's place and never zooms out from a closer view. A park course is a thing the reader goes and finds, so its maps have it too (issue #1584, decisions § 2938): on web's course page and park page it is the control stack's round button. Every web locate is one flow, `locateReader` in `lib/explore/map_browse.ts`, and one dot, `readerPlaceElement`. A map of a recorded thing (a finished run, a saved route) records `n/a`. | A Locate that moves the camera and draws no dot. |
| The camera never moves on its own | Once the reader has dragged, pinched or wheeled the map, nothing that lands later re-frames it: a catalogue, a fix, the map-matched line, a run finishing, a reconnect. A move the reader asked for (a row tap, Near me, a pick, a jump) may. The latch is one boolean set on a gesture: `_readerMoved`, `_userPanned`, `_moved`, `_cameraClaimed` on the phone; `readerMoved`, `userPanned`, `OverlayDrawState.readerMoved` on web. | A fit on data arrival with no latch. |

### Inventory

Each cell was verified by reading the build site on 2026-12-10: **met**,
**gap** (reason; owner) or **n/a** (reason). An owner is a line of #1601 in its
own words, or "#1558 owed": the Owed list in § Page list (retiring the old
browse maps onto Explore, the mobile tool maps, the web tool maps' stack and
sheet). Mobile is `apps/mobile_android`, mirrored to iOS.

| Mobile map | Pan | Zoom | Open larger | Back to the framed view | Where I am | Camera stays |
|---|---|---|---|---|---|---|
| Explore (`explore_screen.dart`, `MapBrowsePage`) | met | met: pinch + pair | n/a | n/a: a browse map; a picked line frames on the reader's tap | met | met: `_moved`, `opensOn`, `_fitAll` gated |
| Parks map (`parks_screen.dart` → `ParksMap`) | met | gap: pinch only (#1558 owed, retiring onto Explore) | n/a | gap: no tap back to all the parks after a pan (#1558 owed) | gap: Near me moves the camera and draws no dot (#1558 owed) | met: `_readerMoved`; pins landing later never re-frame |
| Explore routes (`explore_routes_screen.dart` → `ExploreRoutesMap`) | met | gap: pinch; Zoom out only in the empty overlay (#1558 owed) | n/a | n/a: browse | met: Near me | met: `_moved`, `opensOn` |
| Segments (`global_segments_screen.dart` → `ExploreSegmentsMap`) | met | gap: pinch; Zoom out only in the empty overlay (#1558 owed) | n/a | n/a: browse | gap: no Locate, only a parks link (#1558 owed) | met: frames once (`_framed`) |
| Routes heatmap (`routes_heatmap_screen.dart`) | met | gap: pinch only (#1558 owed) | n/a | n/a: browse | met: Locate | met: `_userMovedMap` |
| Run heatmap (`run_heatmap_screen.dart`, `MapFirstPage`) | met | met: pinch + the stack's round pair | n/a | met: All my runs at the map's foot frames every run again | n/a: a map of where you have run | met: `_didFit` once; a fix only on the reader's All my runs |
| Route builder (`route_builder_screen.dart`, `MapFirstPage`) | met: drawing takes the drag while on | met: pinch + the stack's round pair | n/a | n/a: nothing framed, the route is being drawn | met: the round Locate marks the place with `ReaderPlaceDot` and never zooms out; a refused location is a note over the mode row with Open settings | met: `_cameraClaimed`, set by a gesture, a zoom button, Locate or a search pick |
| Privacy zones (`privacy_zones_screen.dart`, `MapFirstPage`) | met | met: pinch + the stack's round pair | n/a | n/a | met: the round Locate marks the place with `ReaderPlaceDot` and never zooms out; a refused location is a note under the map with Open settings | met: `_centeredOnce` set on a gesture, a zoom button or Locate |
| Recording map (`run_screen.dart` → `LiveRunMap(controlStack: true)`, following) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat | met: the runner is the reader | met: `_userPanned`, set by a gesture (a zoom button keeps the follow at its new zoom) |
| Spectator (`live_spectator_screen.dart` → `LiveRunMap(controlStack: true)`, following) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat | n/a: following someone else | met: `_userPanned`, set by a gesture (a zoom button keeps the follow at its new zoom) |
| Finished run, run detail, route detail, public run, public route (`LiveRunMap`, framed) | met | met: pinch + the stack's round pair, which every `LiveRunMap` with `followRunner: false` and gestures draws without a flag (decisions § 2960); north-up, rotation off | n/a | met: the round Show the whole route beside the zoom pair after a pan, a pinch or a zoom button (#1601, 2026-12-10) | n/a: a recorded line | met: the fit is the opening camera; a zoom button is the reader's move like a gesture (`_userPanned`), and the matched line landing later does not re-frame |
| Run page idle glance (`pre_run_status.dart` → `LiveRunMap`, `interactive: false`) | n/a: the page scrolls under it | n/a | met: the Look around chip, and a tap on the glance above its credit line, open the full-screen map (decisions § 2961) | n/a | met: the fix is drawn | n/a: no gesture to latch on |
| Full-screen Run page map (`run_glance_map_screen.dart` → `LiveRunMap(controlStack: true)` on `MapFirstPage`, following) | met | met: pinch + the stack's round pair | n/a | met: the round Re-centre in the locate seat | met: the Run page's fix, drawn as the glance draws it and followed as new fixes land | met: `_userPanned`, set by a gesture |
| Event course lines (`course_lines_map.dart`, 160 dp) | n/a: the event page scrolls under it | n/a | met: the Look around chip, and a tap anywhere on the map, open the full-screen map (decisions § 2961) | n/a | n/a | n/a: no gesture to latch on |
| Full-screen course lines map (`course_lines_map_screen.dart`, `MapFirstPage`) | met | met: pinch + the stack's round pair | n/a | met: Whole course frames the lines again | n/a: two timing lines, not a place to find yourself on | met: framed once on opening; nothing arrives later |
| Park page courses map (`park_courses_screen.dart` → `ParkCoursesOverviewMap`, on `MapFirstPage`) | met | met: pinch + pair | n/a | met: Whole course (bottom-left) frames the picked course, or every course with none picked, above the sheet | met: Where I am marks the place with `ReaderPlaceDot` and the accuracy ring and never zooms out; a refused location is a note at the top of the sheet | met: `_readerMoved`; a line landing later never re-frames once the reader has moved, zoomed or located (decisions § 2919) |
| Course page map (`ParkCourseMap`) | n/a: the page scrolls under it | n/a | met: the Look around chip, and a tap anywhere on the map, open the full-screen map (#1601, decisions § 2920) | met: Show the whole course after a jump | n/a | met: moves only on the reader's taps |
| Full-screen course map (`park_course_map_screen.dart`, `MapFirstPage`) | met | met: pinch + pair | n/a | met: Whole course | met: Where I am, the dot and ring, never out | met: `_readerMoved`; a line landing later never re-frames |
| Share cards (`route_share_card.dart`, `run_share_card.dart`) | exempt: rasterised to a PNG, never a map on screen | | | | | |

| Web map | Pan | Zoom | Open larger | Back to the framed view | Where I am | Camera stays |
|---|---|---|---|---|---|---|
| Explore (`MapBrowsePage` + `parks/ParksMap.svelte`) | met | met: wheel + stack pair | n/a | n/a: browse | met: moves there, no dot yet (followups) | met: `readerMoved` |
| Park page courses map (`parks/ParkCoursesMap.svelte`) | met | met: stack pair | n/a | met: Show every course (Show the whole course with one picked) appears under the credit once the reader has moved the map, and a press is the reader's own move (`FramedView`, `wholeViewControl`) | met: Show my location in the stack marks the place with the course page's dot and never zooms out; a refused location is a note above the map, clear of the floating card (issue #1584, 2026-12-11, decisions § 2938) | met: `FramedView.claimed`, set by a drag, a zoom button, a locate and the tap back; courses landing later no longer re-frame a map the reader has moved |
| Course page map (`RunMap` with `courseJump` and `whereIAm`) | met | met: the stack's pair (decisions § 2956) | n/a | met: Whole course | met: Show my location, the stack's round button, marks the place with a dot and never zooms out; a refused location is a note under the map (issue #1584, 2026-12-11) | met: a locate counts as the reader's move |
| Share course page (`RunMap`) | met | met: NavigationControl | n/a | met: Show the whole route | n/a: a signed-out landing page whose map waits for consent; the course page it opens has it | met |
| Run detail, route detail, share pages (`RunMap`) | met | met: NavigationControl | n/a | met: Show the whole route (#1601, 2026-12-10) | n/a | met: the matched line landing after a drag or wheel no longer re-fits (`OverlayDrawState.readerMoved`, 2026-12-10) |
| Route builder (`RouteBuilder.svelte`) | met: drawing takes the drag while on | met: stack pair | n/a | n/a: the fit after a drawn match is the reader's own action | met | met |
| Privacy zone picker (`PrivacyZonePicker.svelte`) | met | met: stack pair | n/a | n/a | met | met: moves only on the reader's Locate |
| Course lines editor (`CourseLinesMap.svelte`, in a dialog) | met | met: stack pair, north-up (MapLibre's NavigationControl is gone) | n/a | met: Show the whole course appears in the map's top-right corner once the organiser has moved the map and frames the lines and the route again (`FramedView`, `wholeViewControl`) | n/a | met: `FramedView.claimed`; a route landing after the organiser has moved the map no longer re-frames it |
| 3D course preview (`CoursePreview3D.svelte`) | met | met: stack pair; a press pauses the flight first, so its next frame does not take the zoom back | n/a | met: Show the whole course in the map's top-right corner, offered whenever the camera is off the whole course (after the viewer's drag, pinch or zoom button, and while the flight is out on the course); a press pauses the flight and goes north-up to the ending's overview, or to the opening frame of a still preview (`wholeCourseView`). The map turns and tilts, so it is not held north-up: the same button is the way back | n/a | met: `viewerDrove` stops the flight's camera, and both buttons set it |
| Live run tracker (`routes/live/[id]`) | met | met: stack pair | n/a | met: Re-centre in the locate seat | met: GeolocateControl | met: `userPanned` stops the follow and, since 2026-12-10, the frame when the run finishes |
| Live event hub (`routes/live/event/[id]/[instance]`) | met | met: stack pair | n/a | met: Show everyone appears in the map's top-right corner once the reader has moved the map and frames every runner's pings again (`FramedView`, `wholeViewControl`) | n/a | met: `didFitBounds` once, and never after the reader has claimed the camera |
| Flyover video export (`course_preview/flyover_video_export.ts`) | exempt: an offscreen renderer the export records | | | | | |

## Explore (`/explore`)

`apps/web/src/routes/explore/+page.svelte`, anon-reachable (every layer's read
admits anon).

| Layer | Source | Drawn as | Card opens |
|---|---|---|---|
| Routes | `discoverable_routes_in_bbox` per view, with the lens and the distance range, at most 100 ("100+" when full) | coral start pins, clustered | `/routes/[id]`; signed in, the card saves the route |
| Park courses | `fetchParks` + `fetchAllParkCourses` once | the parks map's own markers: grouped by place, count bubbles (`groupByPlace`, decisions § 2875) | the park page |
| Races | `upcoming_races_in_bbox` per view | violet pins, clustered | `/races/[id]` |
| Club events | `public_events_in_bbox` per view (security invoker, anon-safe; issue #1596) | magenta pins at the **club's** public point, one per club, clustered; grouped by `groupClubEvents` (`lib/explore/club_events.ts`), a series as its next occurrence on its own clock, skipping an occurrence called off (`cancelled_starts`) | the card lists the club's upcoming public events, soonest first (at most five), each opening `/clubs/[slug]/events/[id]`; the card's button opens the club page |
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

**Empty view.** The closest item per layer with its distance: parks and segments from the loaded catalogues, routes, races and club events from `explore_nearest` (migration `20280126100000`, same visibility and lens as the viewport reads; the events arm since `20280202130000`, asked for only while the Events layer is on, names the closest public club with an upcoming public event not called off, at the club's public point), and "Build a route here", which opens `/routes/new?at=lat,lng,zoom`.

**Club events (issue #1596, decisions § 2955).** Off by default: club supply is thin today (most views would hold no event), and the default map stays Routes and Park courses. A meeting point is never read; the pin, the bbox test and any distance are the club's public `location_point`. Public, not shadow-hidden clubs and public events only, and the read works signed out. The search narrows the layer by club name or event title. The phone draws the same layer (`explore_screen.dart`, `club_events_layer.dart`), with the event time on the reader's clock where web shows it on the event's own.

**URL.** `?show=` the layers (`routes,parks` is the default and is left out; `events` turns on Club events;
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
| Tool maps: route builder, privacy zones, live tracking, course pages | On the shared control stack (`MapControlStack`, decisions § 2887): the route builder's locate button and the privacy-zone picker's "Use current location" are its round button, the live page's re-centre sits in its seat, the live event hub takes the zoom pair alone, the course lines editor (`CourseLinesMap`) and the 3D course preview take the pair in place of MapLibre's NavigationControl and of gestures alone, and the park courses map and the park course page's map (`RunMap` given `courseJump`, decisions § 2956) take the pair and the round Show my location. The course page's map draws the stack inside its map element, held north-up with no compass (MapLibre's NavigationControl, and with it the compass, is not added there; e2e `park-course-where-i-am.spec.ts` checks the zoom pair, the missing compass and the busy locate); Whole course stays a MapLibre button in the top-right corner, beside the jump tags it pairs with. A run's or a route's `RunMap` keeps MapLibre's group and its compass: a recorded track is not a tool map. One tap back to the framed view is one button on every tool map that opens framed (`wholeViewControl` and the `FramedView` latch in `lib/routes/map_whole_view.ts`): the look of `RunMap`'s Show the whole route, shown only once the reader has moved the map, and a press is the reader's own move, so nothing landing later re-frames. The park courses map has it under its top-left credit (Show every course, or Show the whole course with one picked), the live event hub (Show everyone), the course lines editor and the 3D preview in the top-right corner; the 3D preview draws it beside its map, whose container is hidden from assistive technology, and also offers it while the flight is out on the course (decisions § 2963). Every one of them, and Explore, stays north-up through `lockNorthUp` (decisions § 2891): the stack has no compass, so rotation and pitch are off. The floating search bar is `MapSearchBar`, which the route builder draws its place search in (an `AppSearchField` now). The sheet frame is `MapSheet`, which the template renders; its tool-map adopters stay owed because none of their panels is a sheet over a map pane yet (the builder's step panel is the `/routes/new` sidebar, the live runner card the stats block above the map, the park course list a column beside a map that scrolls with the page under a viewport-fixed preview), so each is a page re-lay, not a chrome swap, and the park courses map keeps its top-left credit until its preview is the sheet (checked again for decisions § 2956: the preview is still the viewport-fixed card over the map's foot, not `MapSheet`, so a bottom credit would still sit under it). The course page has nothing to search (one course) and no sheet: its map is a block in a scrolling page, with the key, the guide and the actions below it. The mobile tool maps (route builder, privacy zones, the live spectator map, the run heatmap) are on ui_kit's round stack: see the Mobile row. |
| Mobile | `MapBrowsePage` in `ui_kit` and the `map_browse` pair are in (decisions § 2886). The Explore screen (`apps/mobile_android/lib/screens/explore_screen.dart`, decisions § 2892) is the Routes tab's Explore view, with the Routes, Park courses, Races and Segments layers, the layer switches in Filters (each with its colour and web's one-line note), the sheet's peek / list / card and its every-layer-off, failed, empty-with-closest (`fetchExploreNearest`) and refused-location notes, and back closing a card. The locate button zooms in to the reader's place and never out, and marks it with `ReaderPlaceDot` and an accuracy ring; the list is what the view holds, with Show all parks (`ParksListScreen`) at its end (issue #1584, decisions § 2894). A park the signed-in reader has a collection tick in carries a check in its pin, a Done mark at the end of its row and a Done line on its card (decisions § 2939), as web's Explore pin does. Races are read per view (`fetchUpcomingRacesInBbox`, the Official lens narrowing them to official organisers), drawn as violet pins with a flag in the dot, a card with Race page and Zoom to it, and the closest race in the empty view (decisions § 2948). Club events (issue #1596, decisions § 2955) are read per view (`fetchPublicEventsInBbox`), one magenta pin with an event glyph per club at its public point, a card listing the club's upcoming events, each opening `EventDetailScreen`, and Zoom to it; off by default. The park page (`ParkScreen` in `park_courses_screen.dart`, decisions § 2919) is on `MapFirstPage`: the park's courses on a map that pans and zooms, with the zoom pair, Where I am and Whole course over it, the course cards in the sheet, and a pick that frames the course alone and turns the sheet into its card. The old parks map (`parks_screen.dart`) still has the behaviour the owner reported: Near me shows the place at a fixed zoom with no marker, and its list button opens the whole catalogue. Owed: the Heat layer; retiring `explore_routes_screen.dart`, `parks_screen.dart`'s map, the segments explore view and the two heatmap screens, and rewiring the entry points that open them (Races & courses' Map, the segments list's Map, the two heatmap buttons on Explore, the parks list's Map); the mobile tool maps. The mobile tool maps on the control stack (ui_kit's `MapRoundButton` zoom pair, round Locate with `ReaderPlaceDot` where the map has one, `MapFirstPage` keeping the credit above the bottom, north-up with rotation off) are registered in `map_baseline_guard_test.dart`'s adopted list, which fails on a drift back to a FAB, the square `MapControlButton`, a missing zoom button or a rotating map: the park course page's full-screen map, the park page's courses map (`ParkScreen` over `ParkCoursesOverviewMap`; the guard reads the north-up flags and the reader's dot in `park_course_map.dart`, where the map is built, and its Whole course is the same tonal button at the map's foot as the full-screen map's, no longer the square `MapControlButton`, decisions § 2956), the run heatmap (the zoom pair and an All my runs button that frames every run again; no Locate, since it is a map of where the reader has run), privacy zones (the zoom pair and the round Locate, which marks the place, never zooms out, and puts a refusal in a note under the map instead of a banner) and the route builder (its Locate moves from a FAB in the mode row to the round button above the zoom pair, with the same dot, never-out zoom and note). The live spectator map takes the stack through `LiveRunMap`'s `controlStack` flag: the round Re-centre in the locate seat (the reader follows someone else, so it goes back to the runner, not to the reader) over the zoom pair, north-up; a zoom button keeps the follow and changes its zoom, while a drag or pinch stops it until Re-centre, which comes back at the zoom the reader left. Their search bar and sheet: the route builder and the privacy-zone picker keep their place search as the field in the app bar or page header (`MapSearchBar` is web's; the phone's floating bar is `MapBrowsePage`'s private one, built for a query plus a layer line, which neither tool has), the builder its mode row and draw toggle at the map's foot, and the picker its zone count and Clear all in the panel under the map: in both the map is the thing being edited, and a sheet would cover the map that takes the taps; the run heatmap has nothing to search and its loading, empty and error states are the pill and the panel under the map, not cards over it; the spectator map has nothing to search either (it follows one runner), and its stats and finished card are the panel under the map, never a sheet over the runner it follows; the park page already has the sheet (`MapFirstSheet`, the course cards and the picked course's card) and nothing to search (a park holds a handful of courses, all listed in that sheet); the full-screen course map shows one course, so nothing to search, and its actions are the panel under the map. The course page's own map (`ParkCourseMap`) takes no controls at all: it is a still glance the page scrolls past, and its Look around chip and a tap on it open the full-screen map, which is the adopter. The recording map (`run_screen.dart`) takes the same `controlStack` flag (decisions § 2956): the stack's top seat is its heading-up toggle, a round `MapRoundButton` given `selected` (ui_kit's toggle form: heard as toggled, the primary container and a navigation glyph when on, the compass glyph when off), so the toggle is the stack's compass; below it the round Re-centre in the locate seat (back to the runner, who is the reader) and the zoom pair. The rotate gesture is off, as on every stack map, so the map turns only through heading-up, which the reader chose; with it off the map is north-up. A zoom button keeps the follow and changes its zoom (clamped to 12-19); a drag or pinch stops it until Re-centre, which resumes the turn at the zoom the pinch left. The stack is hidden during the countdown, whose scrim takes any tap as cancel, and sits above the bottom utility column (cutoff card, treadmill toggle, race undo), sliding when a card comes or goes. The square compass chip beside the stack and the small Re-centre FAB that showed after a pan are gone. The control stack is L2: each button only moves the camera, and the turn keeps its own try/catch (run_recording.md § Heading-up camera), so nothing a control does reaches the trace, the distance or the clock. Its search bar and sheet: nothing to search while recording, and the stats panel is the overlay at the map's foot that the follow-cam already offsets the dot above (`bottomPadding`), never a sheet the runner would have to move to see the map. The first mobile tool map on the control stack is the park course page's full-screen map (`ParkCourseMapScreen`, issue #1601, decisions § 2920): `MapFirstPage` with the zoom pair and a round Where I am (`MapRoundButton`, `ReaderPlaceDot` + accuracy ring, a refused location as a note under the map), a Whole course button at the map's foot and the page's actions in the panel below; north-up with rotation off. |

## Tests

- Unit: `apps/web/src/lib/explore/map_browse.test.ts`, `legacy_redirects.test.ts`; `mapLayerColour` in
  `apps/web/src/lib/routes/basemap_contrast.test.ts`.
- Baseline guards: `apps/mobile_android/test/map_baseline_guard_test.dart`
  and `apps/web/src/lib/map_baseline_guard.test.ts` (every map build site
  registered, gestures off needs a way out or an owner); the tap back and
  the camera latch in `live_run_map_test.dart` and
  `apps/web/src/lib/routes/overlay_draw.test.ts`.
- Playwright: `apps/web/tests-e2e/explore/page.spec.ts` (layer switches in
  Filters, the summary, the badge, the URL across a reload, a park pin's card
  and back, every layer off, the empty view's closest park, anon access) and
  the Map link in `tests-e2e/races/races-and-courses.spec.ts`; the zoom
  stack, the lens and distance sent to the server, "100+", search anywhere
  with save, sort, Heat's source and club pins, and the empty view's server
  nearest and "Build a route here" in the same `page.spec.ts`.
- pgtap: `apps/backend/supabase/tests/explore_nearest_test.sql`, `explore_nearest_events_test.sql` (the closest club event: visibility, cancelled dates, never the meeting point), `public_events_in_bbox_test.sql` (the Events layer's visibility and cancelled occurrences).
- Club events: `apps/web/src/lib/explore/club_events.test.ts`, `apps/mobile_android/test/club_events_layer_test.dart`, the Events widget test in `explore_screen_test.dart`, and the Events case in `tests-e2e/explore/page.spec.ts`.
