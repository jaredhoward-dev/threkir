# Park closure feeds: who publishes what

Research for issue #1647's first line: which land managers publish
machine-readable alerts or closures, on what terms, and what share of the
park catalogue each covers. Everything here was checked on **2026-12-21**;
each source carries its URL. The recommendation at the end is a **proposal
for the owner, not an adopted decision** (decisions § 3144).

Of the recommendations, the page re-read for managers with no feed is built
(items 3 and 4, decisions § 3205; see
[park_courses.md § Closure pages of parks with no feed](park_courses.md#closure-pages-of-parks-with-no-feed)).
The only closure feed wired in today is the NPS alerts sweep described in [park_courses.md § Reports and closures](park_courses.md#reports-and-closures).

Separate from any feed, a weekly job re-reads the pages a dated closure cites
and proposes a new reopening date when one clearly states it
([park_courses.md](park_courses.md), The weekly closure dates check).

## What the catalogue holds

Counted from the committed `scripts/parks/catalogue/*/*/park.json` and
`manifest.json` on 2026-12-21: 131 park folders and 309 courses in their
manifests, of which 126 parks and 294 courses have `release.status: "live"`.
"Live courses" below means courses in a live park's manifest; a course inside
a dated seasonal closure still counts.

| Land manager (`agency`) | Parks | Share of parks | Live courses | Share of live courses |
|---|---|---|---|---|
| National Park Service (`nps`), 45 units | 72 | 55.0 % | 139 | 47.3 % |
| State park systems (`state`) | 23 | 17.6 % | 69 | 23.5 % |
| City, regional and trail bodies (`other`), about two dozen managers | 26 | 19.8 % | 66 | 22.4 % |
| Counties (`county`), 4 managers | 4 | 3.1 % | 10 | 3.4 % |
| US Forest Service (`usfs`), one forest | 4 | 3.1 % | 10 | 3.4 % |
| US Fish and Wildlife Service (`usfws`) | 2 | 1.5 % | 0 (both staged) | 0 % |
| Bureau of Land Management | 0 | 0 % | 0 | 0 % |

Inside those rows:

| Manager | Parks | Live courses | Share of live courses |
|---|---|---|---|
| Virginia DCR (Virginia State Parks) | 21 | 63 | 21.4 % |
| City of Richmond (James River Park System, Powhite Park) | 2 | 8 | 2.7 % |
| Virginia Creeper Trail (two towns, and USFS past Damascus) | 1 | 8 | 2.7 % |
| NOVA Parks (W&OD Trail) | 1 | 6 | 2.0 % |
| City of Boulder (Open Space and Mountain Parks) | 1 | 4 | 1.4 % |
| Massachusetts DCR | 1 | 3 | 1.0 % |
| North Carolina State Parks | 1 | 3 | 1.0 % |
| Forest Preserves of Cook County | 1 | 3 | 1.0 % |
| Seattle Parks and Recreation | 2 | 3 | 1.0 % |
| Every other city, county or conservancy park | 21 | 1 to 3 each, 44 in all | 15.0 % |

Two managers carry 69 % of the live courses: NPS and Virginia DCR. The rest
is a long tail of single parks, each with its own website.

One NPS-coded park is on state land: the Prairie Creek course (`redw`) is in
a California state park that NPS and the state manage jointly. Whether NPS
alerts for that code carry the state park's closures was not checked.

## What each manager publishes

"Trail level" says whether a closure record names the trail or only the unit.

| Manager | Machine-readable alerts or closures | Auth | Rate limit | Trail level | Verdict |
|---|---|---|---|---|---|
| NPS | Yes: Data API `alerts`, JSON | Free key | 1,000 requests an hour per key | In free text only | In use; arm it |
| USFS | No national alerts feed. Alerts are HTML pages per forest. Two partial structured sources: a national recreation-site layer with an open/closed field, and forest-order polygon layers for two regions only | None | None published | Site or polygon, not trail | Page re-read; site status as a cheap extra |
| USFWS | None found. Refuge pages are HTML; the trails layer has a static seasonal field | None | n/a | n/a | Page re-read |
| BLM | No national closures feed found. One state office publishes seasonal-closure polygons | None | n/a | Polygon | Not needed: no parks |
| Recreation.gov (RIDB) | An API of facilities and recreation areas; no alerts or closures resource found | Free key | Not verified | n/a | Not a closure source |
| Virginia DCR | None. Each park page carries its own "Park Alerts" block in the HTML | None | n/a | Free text | Page re-read, first in line |
| North Carolina State Parks | None found. An alert block in each park page | None | n/a | Free text | Page re-read |
| Massachusetts DCR | Not verified (the site refused automated requests) | ? | ? | ? | Page re-read; owner may need to look by hand |
| City of Boulder OSMP | Yes: ArcGIS feature services for trail closures, trailhead closures and wildlife closures | None | None published | Yes: trail name and segment | The one true trail-level feed found; small share |
| Cook County, NOVA Parks, Richmond, Seattle, Minneapolis and the other single-park managers | None found. A closures page or an alerts block in HTML; a news RSS feed at most | None | n/a | Free text | Page re-read |

### NPS (in use)

- **Endpoint:** `https://developer.nps.gov/api/v1/alerts`, filtered by
  `parkCode`. The sweep asks for ten parks a request, a second apart
  (`apps/backend/supabase/functions/park-closures-sweep/`).
- **Auth and limits:** a free key, sent in the `X-Api-Key` header (or an
  `api_key` query parameter); 1,000 requests an hour per key across the whole
  API; a 429 when over, lifted after an hour; `X-RateLimit-Limit` and
  `X-RateLimit-Remaining` report usage. The daily sweep needs at most 8 requests for
  the catalogue's 72 NPS parks.
- **Terms:** NPS information is "generally considered in the public domain";
  a credit to the National Park Service "is appreciated"; the Arrowhead may
  not be used without written permission; use is not an endorsement. No
  caching or redistribution rule is stated on the API guide.
- **Matching:** the trail named in the title or description is looked up in
  the names of the ways each course walks (`park_courses.trail_names`, issue
  #1647, decisions § 3191;
  [park_courses.md § Reports and closures](park_courses.md#reports-and-closures)).
- **Record (fields the sweep reads):** `id`, `parkCode`, `title`,
  `description`, `category`, `url`. No start or end date and no trail
  identifier: the trail is named, if at all, in the title or description.
  The API's own reference page is a script-rendered page that could not be
  read, so the full field list is not verified here.
- **Update frequency:** not published. Parks edit alerts by hand.

### US Forest Service

- **Alerts:** each forest has an alerts page on `fs.usda.gov` (for the
  catalogue's forest, `/r08/gwj/alerts`): a server-rendered list of cards,
  each with a level (critical, fire restriction, caution, information), a
  title and a link to a detail page; 38 on the day checked. No RSS, no JSON:
  `?_format=json` answers 406 and `/jsonapi` 404.
- **Recreation Opportunities layer** (national, no key):
  `https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_RecreationOpportunities_01/MapServer/0`.
  One point per recreation area as shown on the forest's website. Fields
  include `recareaname`, `recareaid`, `forestname`, `openstatus`,
  `open_season_start`, `open_season_end`, `restrictions`, `recareaurl`.
  Up to 2,000 records a query. It says whether a site (a campground, a
  trailhead, a day-use area) is open; it does not name a closed trail section.
- **Forest orders** (the legal closures): polygon layers exist for the
  Southwestern and Intermountain regions only
  (`.../fsgisx02/rest/services/r03/r03_ForestOrder_01`,
  `.../r04/R04_Alerts_And_Closures_01`), with `ordername`, `ordernum`,
  `ordertype`, `description`, `startdate`, `enddate`, `rescinddate`,
  `hyperlink`. The Intermountain service calls itself "in development" and
  sends readers to the forest pages for current information. The Southern
  region, where all four of the catalogue's forest parks are, lists no such
  service, and the national folder (144 services) has none.
- **National trails layer** (`EDW_TrailNFSPublish_01`): managed uses per
  trail, no status or closure field.
- **Terms:** the Forest Service publishes its enterprise data under CC0 (seen
  on its data.gov listing for a sibling road layer; the same statement was not
  found on the recreation layer's own page). The service's disclaimer says the
  data are not legal documents and may change.

### US Fish and Wildlife Service

- No developer page (`fws.gov/developer` is a 404) and no alerts or closures
  service among the 1,154 public services of the agency's ArcGIS organisation.
  The nearest are a national trails layer (`FWS_HQ_Trails_Cycle_3_Public_View`,
  with static `SEASONAL` and `SEASONALDESC` fields and no status) and
  hunting-closure areas, which are not trail closures.
- Refuge pages are script-rendered; no alert block was found in the page
  source of the one checked. A refuge news feed URL turned up in search
  (`fws.gov/refuges/newsfeed.xml`) but now answers with an HTML page.

### BLM

- The national recreation folder (`gis.blm.gov/arcgis/rest/services/recreation`)
  holds recreation sites and facilities, synced nightly from RIDB by the
  service's own description as returned in search; no closures layer. The
  Colorado office publishes seasonal-closure polygons. The catalogue has no
  BLM park, so nothing is needed now.

### Recreation.gov (RIDB)

- `https://ridb.recreation.gov/api/v1/` needs a key: an unauthenticated
  request answers 401. Recreation.gov says its data is free, needs no prior
  contact, and asks for a credit such as "Data Source: Recreation.gov".
- The documentation page is script-rendered and could not be read. Third-party
  copies of its specification list facilities, recreation areas, campsites,
  permit entrances, tours, activities, events, media, links and organisations,
  and no alerts or closures resource; one third-party source gives 50 requests
  a minute. Neither is verified against the official page.
- It could give a campground's or a permit area's season, which is not what a
  course needs.

### Virginia DCR (Virginia State Parks)

- `https://www.dcr.virginia.gov/state-parks/closures` holds no closures: it
  says to look under "Park Alerts" on each park's page.
- Each park page (`/state-parks/<park>`) is server-rendered with an
  `<div id="alert">` block, empty when the park has no alert, beside a
  "know before you go" block. No RSS, JSON or API link on the page or in its
  scripts.
- Terms of use for automated reads were not found on the pages fetched.
- So the system with 21 % of the live courses has no feed. It has the next
  best thing: one small, stably named element per park whose text can be
  compared from day to day.

### Other state systems

- **North Carolina:** the park page carries an alert carousel (a
  `block-nc-alert-block`, each alert in an `alert-box` with a type and a
  link). No feed found; `/rss.xml` answers 403.
- **Massachusetts DCR:** `mass.gov` answered 403 to every automated request.
  Not verified either way.

### City of Boulder (OSMP)

- `https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp/` lists, among
  others, `vwTrailClosuresEventLog`, `TrailheadClosures`, `AreaClosures` and
  `AllWildlifeClosures`, with no key.
- `vwTrailClosuresEventLog` layer 0 is a line layer with `TrailClosureID`,
  `SegmentID`, `TrailName`, `Mileage`, `CLOSUREAREA`, `ClosureReason`, `Date`,
  `Alignment`, `Display`. It held 26,371 rows on the day checked, so it is a
  log, not a list of current closures: which rows are in force (`Display`,
  `Date`) needs reading before it is used. The layer carries no description
  or copyright text, and the city's open-data terms were not read.
- This is the only source found that names the trail and draws the closed
  line, which is what the issue's "match an alert to the ways a course walks"
  line wants. It covers four courses.

### The long tail

- **Forest Preserves of Cook County:** a closures and alerts page in HTML
  (`fpdcc.com/places/closures-alerts/`), a site RSS feed and a WordPress REST
  root. Whether the alerts are exposed through either was not checked.
- **NOVA Parks:** an alerts block in the park page's HTML.
- **Minneapolis Park and Recreation Board:** a site-wide news RSS feed, not a
  closures feed.
- **Richmond, Seattle and the rest:** no feed found at the URLs tried
  (`seattle.gov/parks/alerts` is a 404). Each park's `trail_review.source_urls`
  already names the pages its closures were read from at build time.

### Open source

A search for a maintained library that reads or normalises land-manager
closures found only thin wrappers around the NPS API (a Python package and a
tool server, neither checked for maintenance) and paid scraping services.
Nothing covers the Forest Service, state parks or cities, and the NPS call is
one `fetch`. Nothing is adopted.

## Recommendation (a proposal)

In order, by coverage against effort and reliability:

1. **Arm the NPS sweep.** It is built and covers 47 % of the live courses.
   It waits on an owner step: the NPS key and the schedule entry
   ([deployment.md § NPS park closures](../ops/deployment.md)).
2. **Make the alert record source-neutral before adding a second source.**
   Today the table (`park_course_nps_alerts`), the type (`NpsAlert`) and the
   park's reference (`nps_park_code`) are all NPS-shaped. See the interface
   below.
3. **Virginia DCR by page re-read, first use of the issue's `source_urls`
   line.** 21 % of the live courses and no feed. Read each park page once a
   day, keep the text of its alert block, and flag the park's courses for
   review when the text changes. This is the same job the issue describes for
   every manager with no feed; DCR is where it pays most and is easiest (one
   site, one element).
4. **The same page re-read for everyone else with no feed:** the Forest
   Service alerts page for the forest, the two refuges, North Carolina,
   Massachusetts and the single-park cities and counties, from each park's
   own `source_urls`. A page change says "look", never "closed"; these stay in
   the review queue.
5. **Two structured connectors later, when the catalogue grows into them:**
   the Forest Service recreation-site `openstatus` (national, no key, but it
   knows sites, not trails, and covers 3.4 % today) and Boulder's
   trail-closure layer (trail-level, but four courses). Boulder's is the
   model for any city that publishes ArcGIS closures; build it when a second
   such city is in the catalogue or when the trail-matching work wants a real
   fixture with geometry.

Not worth a connector: Recreation.gov (no closures), BLM (no parks), USFWS
(no feed).

### One interface for every source

The NPS sweep already has the right three steps: pick the parks, read the
source, record what may affect a course. A shared shape keeps the matching
and the close and reopen rules in one place:

| Part | NPS today | Shared shape proposed |
|---|---|---|
| Park's reference | `park.nps_park_code` | A per-source reference on the park (the NPS code, a forest's alerts page, a DCR park page, a layer URL), so a park can have more than one source |
| A source | The handler's fetch loop | `read(parks) -> { alerts, seen, failedParks }`: one per source, owning its own paging, pacing and key. A park whose read failed records nothing, as now |
| An alert | `id`, `parkCode`, `title`, `description`, `category`, `url` | The same, plus `source`, and optional `starts_on`, `ends_on`, `trail_names` and a line or polygon when the source gives them. A page re-read is an alert whose `id` is the page and whose text is the changed block |
| Matching | Course name, or a trail the course walks, in the alert's text (built, decisions § 3191) | Unchanged for text; a source that gives trail names or geometry of its own can be matched against `park_courses.trail_names` or the course line |
| Storage and review | `park_course_nps_alerts`, `/admin/park-alerts` | One table keyed by source and alert id; the same queue |

Only a source that gives a trail and dates (Boulder's layer, a forest order)
can ever meet the issue's "unambiguous alert" bar for closing a course with
no review. NPS alerts and every page re-read are free text.

### Owner steps this implies

- Request the NPS Data API key and arm the schedule (already documented).
- Decide whether to ask Virginia DCR if a feed exists or is planned, and
  whether a daily read of 21 park pages is welcome. No terms for automated
  reads were found.
- Look at a Massachusetts DCR park page by hand, since it could not be read
  from here.
- No key or sign-up is needed for the Forest Service or Boulder services.
  Boulder's open-data terms should be read before its layer is used.

### What the page re-read found (2026-12-23)

Single requests with the check's own user agent:

- **Virginia DCR** answers it, and its robots.txt allows the park pages. The
  `#alert` box is present when empty, so a park with no alert can be told from
  a page whose layout changed.
- **The Forest Service site refused it** (HTTP 403, robots.txt included), from
  one home connection. If it also refuses the workflow's runner, the forest's
  four parks are reported as not checked, and the forest-site `openstatus`
  layer in item 5 becomes the only automated source for them.
- **North Carolina State Parks and Portland** answer it, with validators for
  conditional requests.
- The other sites were not tried. The first run's report lists each one that
  refuses.

## Not verified

- The NPS `alerts` response's full field list, its categories and how often
  alerts update: the API reference could not be read. The six fields above are
  the ones the sweep parses.
- That the 1,000 requests an hour figure is current: the guide stating it was
  last updated in January 2023.
- RIDB's rate limit, its key header and that it has no alerts resource: the
  official documentation could not be read.
- The Forest Service's CC0 statement for the recreation layer itself, and how
  often `openstatus` is updated.
- Whether a Forest Service alert card exposes dates or a forest-order number
  in a stable place; only the card's classes were read.
- Massachusetts DCR entirely. North Carolina's absence of a feed (only one
  park page and three guessed URLs were tried).
- Terms of use for automated reads of any state, county or city website.
- Which Boulder closure rows are current, and Boulder's data terms.
- Whether NPS alerts for a jointly managed unit carry the state partner's
  closures.
- BLM's nightly-sync statement and USFWS's lack of a feed rest on search
  results and service listings, not on a statement from the agency.

## Sources

All checked 2026-12-21.

| Source | URL | What it gave |
|---|---|---|
| NPS API guides | https://www.nps.gov/subjects/developer/guides.htm | Key header, 1,000 an hour, 429 behaviour |
| NPS disclaimer | https://www.nps.gov/aboutus/disclaimer.htm | Public domain, credit, Arrowhead, no endorsement |
| NPS API reference | https://www.nps.gov/subjects/developer/api-documentation.htm | Could not be read (script-rendered) |
| Forest Service alerts page (one forest) | https://www.fs.usda.gov/r08/gwj/alerts | HTML cards, levels, no feed |
| Forest Service enterprise data services | https://apps.fs.usda.gov/arcx/rest/services/EDW | 144 services; recreation and trail layers; no closures layer |
| Recreation Opportunities layer | https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_RecreationOpportunities_01/MapServer | Fields, 2,000-record limit, disclaimer |
| National Forest System trails layer | https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_TrailNFSPublish_01/MapServer | Fields; no status |
| Forest Service regional services | https://apps.fs.usda.gov/fsgisx02/rest/services | Forest-order layers in two regions only |
| Intermountain alerts and closures service | https://apps.fs.usda.gov/fsgisx02/rest/services/r04/R04_Alerts_And_Closures_01/MapServer | Forest-order fields; "in development" |
| Forest Service dataset catalogue | https://data.fs.usda.gov/geodata/edw/datasets.php | Recreation sites dataset; page read in part |
| data.gov listing, Forest Service road layer | https://catalog.data.gov/dataset/national-forest-system-roads-closed-to-motorized-uses-feature-layer | CC0 statement |
| USFWS developer page | https://www.fws.gov/developer | 404 |
| USFWS ArcGIS organisation | https://services.arcgis.com/QVENGdaPbd4LUkLV/arcgis/rest/services | 1,154 services; trails layer; no closures |
| USFWS refuge page | https://www.fws.gov/refuge/great-dismal-swamp | Script-rendered; no alert block in source |
| BLM recreation services | https://gis.blm.gov/arcgis/rest/services/recreation | Sites and facilities; no closures |
| BLM Colorado seasonal closures | https://gis.blm.gov/coarcgis/rest/services/recreation/BLM_CO_Seasonal_Closures/FeatureServer | Seen in search only |
| Recreation.gov, use our data | https://www.recreation.gov/use-our-data | Free, credit wording |
| RIDB documentation | https://ridb.recreation.gov/docs | Could not be read (script-rendered) |
| RIDB API | https://ridb.recreation.gov/api/v1/recareas | 401 without a key |
| Virginia State Parks closures | https://www.dcr.virginia.gov/state-parks/closures | Points to each park's alerts |
| Virginia State Parks park page | https://www.dcr.virginia.gov/state-parks/caledon | The `#alert` block; no feed |
| North Carolina State Parks park page | https://www.ncparks.gov/state-parks/william-b-umstead-state-park | Alert block in HTML |
| Massachusetts DCR park page | https://www.mass.gov/locations/middlesex-fells-reservation | 403 |
| City of Boulder OSMP services | https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp | Closure services listed |
| Boulder trail closures layer | https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp/vwTrailClosuresEventLog/FeatureServer | Fields, row count |
| Forest Preserves of Cook County closures | https://fpdcc.com/places/closures-alerts/ | HTML page; RSS and REST root linked |
| NOVA Parks park page | https://www.novaparks.com/parks/washington-and-old-dominion-railroad-regional-park | Alerts block in HTML |
| Minneapolis parks feed | https://www.minneapolisparks.org/feed/ | News RSS |
