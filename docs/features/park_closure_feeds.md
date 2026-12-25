# Park closure feeds: who publishes what

Research for issue #1647's first line: which land managers publish
machine-readable alerts or closures, on what terms, and what share of the
park catalogue each covers.

Two passes made this document. The first, on **2026-12-21**, is recorded in
decisions § 3144 as a proposal. The second, on **2026-12-23**, recounted the
catalogue, read the terms of use and `robots.txt` of each source, closed
several of the first pass's open questions and found two feeds the first pass
missed (New York City Parks and the Forest Preserves of Cook County). Its
order of work is recorded in decisions § 3199. Every finding below carries the
day it was checked; a finding marked 12-21 was not read again on 12-23.

Of the recommendations, the page re-read for managers with no feed is built
(items 3 and 4, decisions § 3205; see
[park_courses.md § Closure pages of parks with no feed](park_courses.md#closure-pages-of-parks-with-no-feed)).
Two closure feeds are wired in: the NPS alerts sweep described in
[park_courses.md § Reports and closures](park_courses.md#reports-and-closures),
and, since 2026-12-24, the Forest Service recreation-site status (item 6,
decisions § 3287; see [Built: Forest Service site status](#built-forest-service-site-status-2026-12-24)),
which is off until its flag is turned on. It was built ahead of the three
connectors of item 5 because it is the only one with no terms question open.

Separate from any feed, a weekly job re-reads the pages a dated closure cites
and proposes a new reopening date when one clearly states it
([park_courses.md](park_courses.md), The weekly closure dates check).

## What the catalogue holds

Counted on 2026-12-23 from the committed `park.json` and `manifest.json` of
every park folder under `scripts/parks/catalogue/`: 131 park folders and 309
courses (`courses` plus `race_courses` in each manifest), of which 126 parks
and 294 courses have `release.status: "live"`. The five staged parks are one
NPS unit's summit area, one NPS cave-area park, the two refuges and the
Virginia Capital Trail. "Live courses" below means courses in a live park's
manifest; a course inside a dated seasonal closure still counts. The figures
match the 12-21 count.

The count, run from the repo root (it groups by the park's `agency` and the
host of its `website_url`, which is the nearest thing the spec has to a
manager's name):

```
node -e '
const fs=require("fs"),p=require("path"),root="scripts/parks/catalogue",by={};let live=0;
for(const st of fs.readdirSync(root))for(const s of fs.readdirSync(p.join(root,st))){const d=p.join(root,st,s);if(!fs.existsSync(d+"/park.json"))continue;
const park=JSON.parse(fs.readFileSync(d+"/park.json")).park,m=JSON.parse(fs.readFileSync(d+"/manifest.json"));
const n=(m.courses??[]).length+(m.race_courses??[]).length,isLive=m.release.status==="live";
const k=park.agency+" "+(park.agency==="nps"?"nps.gov":new URL(park.website_url).host.replace(/^www\./,""));
const r=by[k]??={parks:0,courses:0,liveCourses:0};r.parks++;r.courses+=n;if(isLive){r.liveCourses+=n;live+=n}}
for(const[k,r]of Object.entries(by).sort((a,b)=>b[1].liveCourses-a[1].liveCourses))console.log(k,r.parks,r.courses,r.liveCourses,(100*r.liveCourses/live).toFixed(1)+"%");console.log("live courses",live)'
```

By `agency`:

| Land manager (`agency`) | Parks | Share of parks | Courses | Live courses | Share of live courses |
|---|---|---|---|---|---|
| National Park Service (`nps`), 45 units | 72 | 55.0 % | 143 | 139 | 47.3 % |
| State park systems (`state`), three states | 23 | 17.6 % | 69 | 69 | 23.5 % |
| City, regional and trail bodies (`other`) | 26 | 19.8 % | 75 | 66 | 22.4 % |
| Counties (`county`), 4 managers | 4 | 3.1 % | 10 | 10 | 3.4 % |
| US Forest Service (`usfs`), one forest | 4 | 3.1 % | 10 | 10 | 3.4 % |
| US Fish and Wildlife Service (`usfws`) | 2 | 1.5 % | 2 | 0 (both staged) | 0 % |
| Bureau of Land Management | 0 | 0 % | 0 | 0 | 0 % |

Every manager that owns at least one catalogue park, by the host of the
park's `website_url` (a conservancy's site is listed under the body that owns
the land where that is known):

| Manager | `agency` | Parks | Courses | Live courses | Share of live courses |
|---|---|---|---|---|---|
| National Park Service | `nps` | 72 | 143 | 139 | 47.3 % |
| Virginia DCR (Virginia State Parks) | `state` | 21 | 63 | 63 | 21.4 % |
| US Forest Service (George Washington and Jefferson National Forests) | `usfs` | 4 | 10 | 10 | 3.4 % |
| Virginia Creeper Trail (two towns, and USFS past Damascus) | `other` | 1 | 8 | 8 | 2.7 % |
| City of Richmond (James River Park System 6, Powhite Park 2) | `other` | 2 | 8 | 8 | 2.7 % |
| New York City Parks (Central Park 3, Van Cortlandt Park 3, Prospect Park 1; each run day to day by a conservancy or alliance) | `other` | 3 | 7 | 7 | 2.4 % |
| NOVA Parks (W&OD Trail) | `other` | 1 | 6 | 6 | 2.0 % |
| City of Boulder (Open Space and Mountain Parks) | `other` | 1 | 4 | 4 | 1.4 % |
| Massachusetts DCR | `state` | 1 | 3 | 3 | 1.0 % |
| North Carolina State Parks | `state` | 1 | 3 | 3 | 1.0 % |
| Forest Preserves of Cook County | `county` | 1 | 3 | 3 | 1.0 % |
| Hanover County, Virginia | `county` | 1 | 3 | 3 | 1.0 % |
| Seattle Parks and Recreation | `other` | 2 | 3 | 3 | 1.0 % |
| Minneapolis Park and Recreation Board | `other` | 1 | 3 | 3 | 1.0 % |
| Pittsburgh (parks conservancy site) | `other` | 1 | 3 | 3 | 1.0 % |
| Philadelphia Parks and Recreation | `other` | 1 | 3 | 3 | 1.0 % |
| Memorial Park Conservancy, Houston | `other` | 1 | 3 | 3 | 1.0 % |
| Fall Line Trail, Virginia | `other` | 1 | 3 | 3 | 1.0 % |
| Phoenix, Boston, Portland, Forest Park Forever (St. Louis), Huckleberry Trail (Virginia), Henrico County, Chesterfield County | mixed | 1 each | 2 each | 2 each, 14 in all | 4.8 % |
| Los Angeles, Mission Trails (San Diego), Denver, Dallas, the Butler Trail (Austin) | `other` | 1 each | 1 each | 1 each, 5 in all | 1.7 % |
| Virginia Capital Trail (staged) | `other` | 1 | 9 | 0 | 0 % |
| US Fish and Wildlife Service (two refuges, staged) | `usfws` | 2 | 2 | 0 | 0 % |

Two managers carry 69 % of the live courses: NPS and Virginia DCR. No other
manager holds more than 3.4 %.

One NPS-coded park is on state land: the Prairie Creek course (`redw`) is in
a California state park that NPS and the state manage jointly. Whether NPS
alerts for that code carry the state park's closures was not checked.

## What each manager publishes

"Trail level" says whether a closure record names the trail or only the unit.
"Checked" is the last day the source itself was read.

| Manager | Machine-readable alerts or closures | Auth | Rate limit | Dates in the record | Trail level | Checked | Verdict |
|---|---|---|---|---|---|---|---|
| NPS | Yes: Data API `alerts`, JSON | Free key | 1,000 requests an hour per key | No (`lastIndexedDate` only) | In free text only | 12-23 | In use; arm it |
| New York City Parks | Yes: one JSON (and XML) file of closure notices for every property | None | None published | Yes: `start`, `end` | Property, not trail; the place is in free text | 12-23 | Connector; simplest of the new ones |
| City of Boulder OSMP | Yes: ArcGIS services for trail, trailhead, area and wildlife closures | None | None published; 2,000 records a query | Yes: one row per closed segment per day | Yes: trail name, segment id and line | 12-23 | Connector; the only trail-level geometry found |
| Forest Preserves of Cook County | Yes: one JSON file behind the district's closures page | None | None published; `Cache-Control: max-age=1800` | Yes: `start_date`, `end_date` | Location or trail system, with trail colours in the text | 12-23 | Connector |
| USFS | No national alerts feed. Alerts are HTML pages per forest. Two partial structured sources: a national recreation-site layer with an open/closed field, and forest-order polygon layers for two regions only | None | None published; 2,000 records a query | Season text only | Site or polygon, not trail | 12-23 (layer), 12-21 (pages) | Site status as a weak signal; pages by hand |
| Virginia DCR | None. Each park page carries its own "Park Alerts" block in the HTML | None | n/a | In free text | Free text | 12-23 | Page re-read, first in line |
| North Carolina State Parks | None found. An alert block in each park page | None | n/a | In free text | Free text | 12-23 | Page re-read |
| Massachusetts DCR | Not confirmed: `mass.gov` refuses automated requests | ? | ? | ? | ? | 12-23 (refused) | No automated read; owner by hand or ask |
| USFWS | None found. Refuge pages are script-rendered; the trails layer has a static seasonal field | None | n/a | n/a | n/a | 12-23 (page), 12-21 (services) | Page re-read when a refuge goes live |
| BLM | No national closures feed found. One state office publishes seasonal-closure polygons | None | n/a | n/a | Polygon | 12-21 | Not needed: no parks |
| Recreation.gov (RIDB) | An API of facilities and recreation areas; no alerts or closures resource found | Free key, under an access agreement | None published; the agreement reserves the right to impose one | n/a | n/a | 12-23 (agreement) | Not a closure source |
| NOVA Parks, Richmond, Seattle, Minneapolis and the other single-park managers | None found. A closures page or an alerts block in HTML; a news RSS feed at most | None | n/a | In free text | Free text | 12-21, NOVA 12-23 | Page re-read |

### NPS (in use)

- **Endpoint:** `https://developer.nps.gov/api/v1/alerts`, filtered by
  `parkCode`. The sweep asks for ten parks a request, a second apart
  (`apps/backend/supabase/functions/park-closures-sweep/`).
- **Auth and limits (12-23, API guide):** a free key, sent in the `X-Api-Key`
  header or an `api_key` query parameter. "Hourly Limit: 1,000 requests per
  hour. For each API key, these limits are applied across all
  developer.nps.gov API requests." Over the limit the key is "temporarily
  blocked" with a 429, and "the block will automatically be lifted by waiting
  an hour". `X-RateLimit-Limit` and `X-RateLimit-Remaining` report usage. The
  daily sweep needs at most 8 requests for the catalogue's 72 NPS parks. The
  guide page says it was last updated on 11 January 2023.
- **Terms (12-23):** the guide's Terms of Use section says only "Please visit
  the Disclaimer page for information on using NPS data." The disclaimer:
  "material created by the National Park Service and presented on this
  website, unless otherwise indicated, is generally considered in the public
  domain. It may be distributed or copied as permitted by applicable law", and
  "a citation or acknowledgement of the National Park Service as the source is
  appreciated". "The Arrowhead symbol may not be used without prior written
  permission". No caching or redistribution rule is stated.
- **Matching:** the trail named in the title or description is looked up in
  the names of the ways each course walks (`park_courses.trail_names`, issue
  #1647, decisions § 3191;
  [park_courses.md § Reports and closures](park_courses.md#reports-and-closures)).
- **Record (12-23, from the API's own published specification file):** the
  `/alerts` operation takes `parkCode`, `stateCode`, `limit` (default 50),
  `start` and `q`. Each alert has `id`, `parkCode`, `title`, `description`,
  `category` (one of `Danger`, `Caution`, `Information`, `Park Closure`),
  `url`, `lastIndexedDate` and `relatedRoadEvents` (each with `title`, `id`,
  `type`, `url`). There is no start date, no end date and no trail
  identifier: the trail is named, if at all, in the title or description. The
  sweep reads the first six fields; `lastIndexedDate` and `relatedRoadEvents`
  are not read today. This closes the first pass's open question about the
  field list. No response was fetched (that needs the key), so the
  specification, not a live answer, is the evidence.
- **Freshness:** not published. Parks edit alerts by hand; `lastIndexedDate`
  says when the API last indexed the alert, not when the closure starts.

### New York City Parks (found 12-23)

- **Feed:** `https://www.nycgovparks.org/bigapps/DPR_ParkClosure_001.json`
  (and `.xml`), one of the feeds listed on the department's "BigApps XML
  Data" page. No key. One file, about 2.5 MB, 8,183 records on the day read.
- **Record:** `Prop_ID` (the department's property id), `closure_type`
  (`Open`, `Partially Closed`, `Closed`), `start`, `end`, `end_message`,
  `message` (HTML free text), `created`, `modified`, `is_archived`,
  `auto_off`. Every record had an end date.
- **Freshness:** the file's `Last-Modified` header was 2026-12-23 09:00 GMT
  and the newest record was modified on 2026-12-18; 65 records were modified
  in December 2026. The city's open-data listing for the same dataset
  ("Park Closure Notifications") gives the update frequency as "As needed".
  75 records were current on the day read (not archived, started, not ended):
  44 `Open`, 19 `Partially Closed`, 12 `Closed`.
- **Trail level:** no. A record names the property; what is closed inside it
  is in the message. The file holds 57 records for property `M010`, 2 for
  `B073` and 169 for `X092`, read here as Central Park, Prospect Park and
  Van Cortlandt Park; 31 of the `X092` messages name Van Cortlandt, and the
  mapping of the other two ids was not checked against the department's
  property list. None of the three had a current record on the day read.
- **Terms:** not confirmed. The open-data listing shows no licence field, and
  the city's terms-of-use page was fetched but the passage covering data
  reuse was not found in the time given.
- **Caveat:** Central Park, Prospect Park and Van Cortlandt Park are run day
  to day by a conservancy or alliance with its own website. Whether a path
  closure they announce always reaches the department's feed is not known.

### City of Boulder (OSMP)

- **Services (12-23):** `https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp/`
  lists, among others, `vwTrailClosuresEventLog`, `TrailheadClosures`
  ("This layer represents the currently closed trailheads on OSMP", copyright
  text "City of Boulder"), `AreaClosures`, `AllWildlifeClosures` and
  `WildlifeClosuresCurrentClimbingAccessHCA`, with no key.
- **Trail closures (12-23):** `vwTrailClosuresEventLog` layer 0 is a line
  layer with `TrailClosureID`, `SegmentID`, `TrailName`, `Mileage`,
  `CLOSUREAREA`, `ClosureReason`, `Date`, `Alignment`, `Display`; 2,000
  records a query. It is a log with **one row per closed segment per day**:
  26,389 rows in all, 9 rows dated 2026-12-22 (the newest day), 9 dated
  2026-12-21, and between 8 and 83 a day earlier in December. The closures in force
  are therefore the rows carrying the newest date, and a closure has ended
  when its segment stops appearing. `Display` is `Yes` on all but 4 rows, so
  it does not mark what is current. This closes the first pass's open
  question about which rows are in force, subject to one unknown: whether the
  newest day is written before or after that day begins in local time.
- **Terms (12-23):** the city's open-data catalogue lists "OSMP Trails",
  "OSMP Trailheads", "OSMP Wildlife Closures - All" and "OSMP Wildlife
  Closures - Current" with licence `CC0-1.0`. The trail-closure log and the
  trailhead-closure layer were not found in that catalogue, and their own
  service pages carry no licence text, so the licence of the two layers a
  connector would read is **not confirmed**.
- This is the only source found that names the trail and draws the closed
  line, which is what the issue's "match an alert to the ways a course walks"
  line wants. It covers four courses.

### Forest Preserves of Cook County (found 12-23)

- **Feed:** `https://map.fpdcc.com/alerts/list.json`, the file the district's
  own "Closures & Alerts" page loads (its script names the URL). No key;
  served with `Access-Control-Allow-Origin: *` and `Cache-Control:
  max-age=1800`; `Last-Modified` 2026-12-23 09:00 GMT. About 81 KB.
- **Record:** `{ global: [...], locations: [...] }`. Each location has `id`,
  `name`, `map_id`, `type` (`poi` or `trail`), `web_link` and `alerts`; each
  alert has `id`, `alert_type` (`closure` or `alert`), `origin_type`
  (`Pointsofinterest` or `TrailSystem`), `start_date`, `end_date` (may be
  null), `description`, `link`. On the day read: 85 locations (76 `poi`, 9
  `trail`), 112 alerts (40 `closure`, 72 `alert`), 70 with an end date.
- **Trail level:** a trail-system alert names the system and its trail
  colours in the description ("Busse Forest Trails - Red Paved Loop"). The
  catalogue's park is on the Palos system, whose trails are named by colour
  in the park's spec; no Palos alert was in the file on the day read, though
  locations beside the courses (Wolf Road Woods, Maple Lake) were.
- **Terms (12-23):** the district's terms say "The content of Forest
  Preserves websites is copyrighted" and "one should presume the need to
  obtain permission from the copyright holder before reproducing or otherwise
  using images/graphics from this website". Both hosts' `robots.txt` open with
  "As a condition of accessing this website, you agree to abide by the
  following content signals" and set `search=yes, ai-train=no, use=reference`
  for every agent, with `Allow: /`. A closure check that stores dates and
  links back is not model training, but the signal and the copyright line
  are why this connector is on the counsel list below. The park's spec
  (`scripts/parks/catalogue/us-il/palos-preserves/park.json`) records that the
  district's website answered 403 to automated requests on 2026-12-03; it
  answered on 12-23.

### US Forest Service

- **Alerts (12-21):** each forest has an alerts page on `fs.usda.gov` (for
  the catalogue's forest, `/r08/gwj/alerts`): a server-rendered list of cards,
  each with a level (critical, fire restriction, caution, information), a
  title and a link to a detail page; 38 on the day checked. No RSS, no JSON:
  `?_format=json` answers 406 and `/jsonapi` 404.
- **Automated access (12-23):** `www.fs.usda.gov` answered **403** to every
  request made on 12-23, its `robots.txt` and the alerts page included, from
  two different clients. The page read on 12-21 could not be read again. A
  scheduled re-read of this site cannot be relied on, and nothing here tries
  to get round the refusal.
- **Recreation Opportunities layer (12-23; national, no key):**
  `https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_RecreationOpportunities_01/MapServer/0`.
  One point per recreation area as shown on the forest's website. Fields
  include `recareaname`, `recareaid`, `forestname`, `openstatus`,
  `open_season_start`, `open_season_end`, `restrictions`, `recareaurl`.
  Up to 2,000 records a query. `openstatus` across the whole layer on 12-23:
  5,939 `open`, 2,694 `closed`, 305 `temporarily closed`, 5,149 `none`, and
  124 `unreachable`, `not cleared` or `unknown`. The catalogue's forest has
  114 rows; Elizabeth Furnace Recreation Area is one of them (`open`). It says
  whether a site (a campground, a trailhead, a day-use area) is open; it does
  not name a closed trail section.
- **Forest orders (12-21; the legal closures):** polygon layers exist for
  the Southwestern and Intermountain regions only
  (`.../fsgisx02/rest/services/r03/r03_ForestOrder_01`,
  `.../r04/R04_Alerts_And_Closures_01`), with `ordername`, `ordernum`,
  `ordertype`, `description`, `startdate`, `enddate`, `rescinddate`,
  `hyperlink`. The Intermountain service calls itself "in development". The
  Southern region, where all four of the catalogue's forest parks are, lists
  no such service, and the national folder (144 services, counted again on
  12-23) has none.
- **National trails layer (12-21)** (`EDW_TrailNFSPublish_01`): managed uses
  per trail, no status or closure field.
- **Terms (12-23):** the recreation layer's own metadata gives access
  constraints "None", an update frequency of "As needed", and use constraints
  that begin "The USDA Forest Service makes no warranty, expressed or
  implied" and say the data "are not legal documents and are not intended to
  be used as such". The layer's copyright text is "USDA Forest Service". The
  dataset page gave the downloadable copy's last refresh as 29 October 2025;
  how often the live `openstatus` changes is not stated. A CC0 statement was
  seen on 12-21 for a sibling road layer's data.gov listing and was not found
  for this layer.

### US Fish and Wildlife Service

- **12-21:** no developer page (`fws.gov/developer` is a 404) and no alerts
  or closures service among the 1,154 public services of the agency's ArcGIS
  organisation. The nearest are a national trails layer
  (`FWS_HQ_Trails_Cycle_3_Public_View`, with static `SEASONAL` and
  `SEASONALDESC` fields and no status) and hunting-closure areas, which are
  not trail closures.
- **12-23:** the page of one of the catalogue's two refuges redirects to
  `fws.gov/locations/...` and its server-sent HTML holds no alert text at
  all; alerts, if any, are drawn by script. A page re-read would need a
  rendered page or the script's data source, which was not traced.

### BLM (12-21)

- The national recreation folder (`gis.blm.gov/arcgis/rest/services/recreation`)
  holds recreation sites and facilities; no closures layer. The Colorado
  office publishes seasonal-closure polygons. The catalogue has no BLM park,
  so nothing is needed now.

### Recreation.gov (RIDB)

- `https://ridb.recreation.gov/api/v1/` needs a key: an unauthenticated
  request answers 401 (12-21). Recreation.gov says its data "is available for
  free to anyone", and "we encourage you to provide a link to Recreation.gov
  and acknowledge credit, such as 'Data Source: Recreation.gov'" (12-23).
- **Access agreement (12-23, read from the documentation site's own
  script):** registering for a key accepts an "API Access Agreement" with the
  site's contractor, not with the government. It forbids giving "your API Key
  or access to the API to any third party" and building "a product or service
  similar to, or that would otherwise be a substitute for, the API", and says
  the vendor "reserves the right, without prior notice and in its sole
  discretion, to impose limits on the number or rate of Calls, or to impose
  fees for high-frequency Calls". No number is given.
- The documentation's list of resources is drawn by script and was not read.
  Third-party copies of the specification list facilities, recreation areas,
  campsites, permit entrances, tours, activities, events, media, links and
  organisations, and no alerts or closures resource. That remains unconfirmed
  against the official page.
- It could give a campground's or a permit area's season, which is not what a
  course needs.

### Virginia DCR (Virginia State Parks)

- **12-23:** `https://www.dcr.virginia.gov/state-parks/closures` holds no
  closures: it says to look under "Park Alerts" on each park's page.
- **12-23:** each park page (`/state-parks/<park>`) is server-rendered with a
  `<div id="alert">` block holding one `<span>` per alert, empty when the
  park has none, beside a `know_before_you_go` block that says of itself
  "This content takes priority over any other information provided on this
  park's webpage". The block read on 12-23 held a hunting notice with an end
  date in its text and a link to a volunteer group's trail-status page. No
  RSS, JSON or API link on the page. A web search on 12-23 found no DCR
  alerts API, open-data feed or closure layer.
- **Terms (12-23):** `robots.txt` disallows only blog index paths and a few
  unrelated folders for every agent; park pages are allowed and no crawl
  delay is set. The site's policy page says "The copyright to DCR's website
  is owned by the Commonwealth of Virginia and pages are marked with the
  notice 'Copyright ©, All rights reserved.' Permission is granted to website
  visitors to make fair use of the contents", and asks anyone in doubt to
  "send a request for explicit permission to copy contents" to the web team's
  address given there. Nothing on it forbids automated reading.
- So the system with 21 % of the live courses has no feed. It has the next
  best thing: one small, stably named element per park whose text can be
  compared from day to day. Reading it is allowed; **republishing its text**
  (a course-page note that quotes the alert) is what the copyright line
  touches.

### Other state systems

- **North Carolina (12-23):** the park page carries an alert carousel (a
  `block-nc-alert-block`, each alert in an `alert-box` with a type and a
  link). No feed found: `/rss.xml` answered 403 on 12-21 and `/jsonapi` 404
  on 12-23. `robots.txt` allows park pages. The state's terms: "Unless
  otherwise noted on an individual document, the State of North Carolina
  grants permission to copy and distribute non-image files, documents, and
  information for non-commercial use, provided they are copied and
  distributed without alteration and appropriately cite to the source." The
  app has a paid tier, so quoting an alert is not plainly inside that grant.
- **Massachusetts DCR (12-23):** `mass.gov` answered 403 to every automated
  request on both days, `robots.txt` included, from two different clients.
  Search results (not the pages themselves) point to a "Park Alerts" page
  and to dated "DCR Recreational Advisory" notices for single parks; neither
  was read, and the site's current terms were not found. No automated read is
  proposed for this site.

### The long tail

- **NOVA Parks (12-23):** the park page carries a `block-alert-bar` of "Park
  Alerts", each linking to an `/alert/<slug>` page; the one shown for the
  W&OD gave its span in the text ("Through Spring 2028"). `robots.txt` allows
  park pages. No feed.
- **Minneapolis Park and Recreation Board (12-21):** a site-wide news RSS
  feed, not a closures feed.
- **Richmond, Seattle and the rest (12-21):** no feed found at the URLs tried
  (`seattle.gov/parks/alerts` is a 404). Each park's
  `trail_review.source_urls` already names the pages its closures were read
  from at build time.
- **What a re-read would touch (12-23):** the 59 parks that are not NPS name
  248 URLs on 68 hosts in `website_url` and `source_urls`. Of the 58 hosts
  left after dropping map-data, code-hosting and archive hosts, `robots.txt`
  answered 200 on 44, 404 on 9 and 403 on 5. No file that
  answered disallows the whole site for every agent. The 403s were
  `www.fs.usda.gov`, `apps.fs.usda.gov` (whose map services did answer),
  `www.mass.gov`, the City of Pittsburgh's own site (one source URL of a park
  whose main page is the conservancy's, which answered) and a file-storage
  host. Only the Cook County hosts set a
  content signal. A `robots.txt` is not the site's terms; the terms pages of
  the long tail were not read.

### Open source (12-21)

A search for a maintained library that reads or normalises land-manager
closures found only thin wrappers around the NPS API (a Python package and a
tool server, neither checked for maintenance) and paid scraping services.
Nothing covers the Forest Service, state parks or cities, and each feed above
is one `fetch`. Nothing is adopted.

## Recommendation (decisions § 3199)

Coverage per unit of work, on the 294 live courses:

| Step | Work | Live courses reached | Share | Signal |
|---|---|---|---|---|
| Arm the NPS sweep | An owner step: key and schedule | 139 | 47.3 % | Free text, no dates |
| Source-neutral alert record | One schema and interface change | 0 by itself | n/a | Needed by every step below |
| Page re-read job, Virginia DCR first | One job; DCR is one site and one element | 63 | 21.4 % | "This block changed": review only |
| The same job for the other readable sites | Per-park selectors or whole-page text | 68 | 23.1 % | The same |
| New York City Parks connector | One GET of one file | 7 | 2.4 % | Dates and a closed/partial flag; property level |
| Boulder connector | One ArcGIS query | 4 | 1.4 % | Trail, segment, line, day |
| Cook County connector | One GET of one file | 3 | 1.0 % | Dates, closure flag, trail system in text |
| Forest Service site status | One ArcGIS query | 10 | 3.4 % | Site open or closed; not trails |

(The page re-read rows cover every live course that is not NPS and not
reached by one of the three connectors or the Forest Service: 294 - 139 - 7 -
4 - 3 - 10 = 131, of which 63 are DCR's. Massachusetts DCR's 3 courses are
inside the 68 but its site refused automated requests, so 65 is the honest
reach until someone looks by hand.)

In order:

1. **Arm the NPS sweep.** It is built and covers 47 % of the live courses.
   It waits on an owner step: the NPS key and the schedule entry
   ([deployment.md § NPS park closures](../ops/deployment.md)). While the
   record is being generalised, start reading `lastIndexedDate`.
2. **Make the alert record source-neutral before adding a second source.**
   Today the table (`park_course_nps_alerts`), the type (`NpsAlert`) and the
   park's reference (`nps_park_code`) are all NPS-shaped. See the interface
   below.
3. **Virginia DCR by page re-read, first use of the issue's `source_urls`
   line.** 21 % of the live courses and no feed. Read each park page once a
   day, keep the text of its `#alert` block, and flag the park's courses for
   review when the text changes. Store and show our own words and a link to
   the park page, not DCR's text, until DCR or counsel has answered (below).
4. **The same page re-read for every other manager with no feed and a site
   that answers:** North Carolina, NOVA Parks, Richmond, the Virginia
   counties and trails, and the single-park cities, from each park's own
   `source_urls`. A page change says "look", never "closed"; these stay in
   the review queue.
5. **Three small connectors, in this order:** New York City Parks (the most
   courses for the least work, and dated records), Boulder (the only source
   with trail names and lines, and the fixture the trail-matching work
   wants), Cook County (dated, with trail systems named). Together they reach
   14 courses, 4.8 %. Each is built behind the same matching and close rules
   and none before its terms question below is settled.
6. **Forest Service recreation-site status last.** It reaches 10 courses but
   knows sites, not trails, so it can only add a "the trailhead's site is
   marked closed" flag. The forest's alerts page is the better source and
   cannot be read by a job.

Falls to the page re-read (no feed): Virginia DCR, North Carolina State
Parks, NOVA Parks, the City of Richmond, the Virginia Creeper Trail's towns,
Hanover, Henrico and Chesterfield counties, the Fall Line, Huckleberry and
Virginia Capital trails, Seattle, Minneapolis, Pittsburgh, Philadelphia,
Houston's Memorial Park, Phoenix, Boston, Portland, St. Louis's Forest Park, Los
Angeles, San Diego's Mission Trails, Denver, Dallas and Austin, and the two
refuges once they go live and a way to read their script-drawn pages is
found.

Falls to nobody yet (the site refuses automated requests): the Forest
Service's alert pages and Massachusetts DCR. These need a person, or the
manager's answer to a request for a feed.

Not worth a connector: Recreation.gov (no closures, and a contractor
agreement), BLM (no parks), USFWS (no feed).

### Built: Forest Service site status (2026-12-24)

Item 6 is built first of the connectors (decisions § 3287), because each of
item 5's three waits on a terms question (below) and this layer does not: no
key, access constraints "None", and no counsel item names it.

- **Where:** `apps/backend/supabase/functions/park-closures-sweep/usfs.ts`,
  run by the same daily sweep through the shared source shape in `source.ts`
  (pick the parks, read the source, record what may affect a course). NPS
  itself still runs through the handler's own loop.
- **Parks:** `park_usfs_sweep_targets()`: each active `usfs` park with a
  centroid and a course that is not closed. It returns nothing while the
  `park_closures_usfs_sites` flag is off, so the sweep asks the Forest
  Service nothing until then.
- **Read:** one query a park for the recreation areas in a box of 0.1 degrees
  round its centroid, a second apart, no key, without the layer's
  `restrictions` text. An area marked `closed` or `temporarily closed` is an
  alert; `open` and `none` are not; any other status keeps the area's earlier
  flag standing.
- **Match:** the alert's title is this side's own words ("Bolar Mountain
  Recreation Area: marked closed by the Forest Service") and goes through the
  same course-name and trail rules as an NPS alert. One rule is the source's
  own: when the closed area is the park's own site (its name, without
  "Recreation Area", "Day Use Area", "Campground" and the like, stands whole
  in the park's name and is two words or more), every course of the park the
  alert did not already match is flagged `park_wide`.
- **Review only:** flags land in `/admin/park-alerts` beside NPS ones, with
  alert ids of the form `usfs-recarea-<id>` and the category `Site status`.
  The source never closes a course, and it must stay out of any rule that
  closes a course without review: a site's status says the car park or the
  day-use area is shut, most often for the season, not that a trail is.
- **Reopening:** a course an admin closes from one of these flags stays in
  the source's read (`park_usfs_sweep_targets` keeps a course closed for an
  alert nobody has acted on since), and each park's read is settled by
  `settle_park_alert_closures` as an NPS park's is: once the site has been
  off the closed list for three days and three reads, or the recorded
  reopening day has passed, the course is recorded as ready to reopen, and
  reopens when the `park_course_alert_reopen` flag is on, with the note
  "Forest Service closure ended: ...". A read counts only when the layer
  answered, listed at least one area, and every area it listed carried an
  integer `recareaid`. An area with a missing, renamed or string id may be
  the closed one, so one such area is enough for the read not to count (a
  numeric string is not taken as an id: the layer declares an integer).
- **Order and time:** the source runs after the NPS half, inside what is left
  of the request's 140 seconds, at most 25 seconds of reads. With under ten
  seconds left it reads and records nothing, counts its parks as failed and
  the sweep answers 502.
- **Fail-closed:** a refused, failed, unreadable, truncated or malformed
  answer (ArcGIS sends its errors with HTTP 200) records nothing for that
  park and the sweep answers 502.
- **Fixture:** `fixtures/usfs_rec_areas_2026-12-24.json` is the layer's real
  answer to one request on 2026-12-24, cut down to the 21 areas near the four
  Virginia parks, records unaltered. On that day Bolar Mountain Recreation
  Area was `closed`, which flags Lake Moomaw's course, and Elizabeth Furnace
  and Pandapas Pond were `open`.
- **Not measured:** how many of the catalogue's 10 Forest Service courses a
  winter of seasonal site closures flags, and whether the layer answers the
  Edge runtime (it answered a workstation on 12-23 and 12-24).

### One interface for every source

The NPS sweep already has the right three steps: pick the parks, read the
source, record what may affect a course. A shared shape keeps the matching
and the close and reopen rules in one place:

| Part | NPS today | Shared shape proposed |
|---|---|---|
| Park's reference | `park.nps_park_code` | A per-source reference on the park (the NPS code, a property id, a location id, a DCR park page, a layer URL), so a park can have more than one source |
| A source | The handler's fetch loop | `read(parks) -> { alerts, seen, failedParks }`: one per source, owning its own paging, pacing and key. A park whose read failed records nothing, as now |
| An alert | `id`, `parkCode`, `title`, `description`, `category`, `url` | The same, plus `source`, and optional `starts_on`, `ends_on`, `trail_names` and a line or polygon when the source gives them. A page re-read is an alert whose `id` is the page and whose text is the changed block |
| Matching | Course name, or a trail the course walks, in the alert's text (built, decisions § 3191) | Unchanged for text; a source that gives trail names or geometry of its own can be matched against `park_courses.trail_names` or the course line |
| Storage and review | `park_course_nps_alerts`, `/admin/park-alerts` | One table keyed by source and alert id; the same queue |

Only a source that gives a trail and dates can ever meet the issue's
"unambiguous alert" bar for closing a course with no review. Of everything
found, that is Boulder's layer, a forest order where one exists, and a Cook
County trail-system closure whose text names the trail. NPS alerts, New York
City's property-level notices and every page re-read are free text.

What is built for NPS alerts (decisions § 3268) holds to that: the sweep
closes a course with no review only when the alert's own words close a whole
trail the course walks, the alert is filed as a `Park Closure`, that sentence
gives a date that is not already past, and nothing in the alert speaks of a
closure still to come or of one for part of the day or week. None of
the 217 recorded NPS alerts passes, so for NPS the queue stays the rule and
the automatic close the exception. The database function behind it
(`close_park_courses_for_alerts`) and its default-off flag
(`park_course_alert_close`) are what a source with real trail and date
fields would call. The course note it writes names the source and its
address in our words and never carries the manager's text
([park_courses.md § Reports and closures](park_courses.md#reports-and-closures)).

### Needs counsel or an agreement

- **Quoting a manager's alert on a course page.** Virginia's pages are "All
  rights reserved" with fair use granted; North Carolina's grant is for
  non-commercial use, unaltered and cited; Cook County's content "is
  copyrighted". Reading the page and deciding from it is one thing; showing
  the manager's sentence to users of an app with a paid tier is another.
  Until counsel answers, a note says what is closed in our words and links
  the source.
- **Cook County's content signal** (`ai-train=no, use=reference`, stated as a
  condition of access) and whether a scheduled read by a job is the use it
  allows.
- **Virginia DCR:** ask whether a feed exists or is planned and whether a
  daily read of 21 park pages is welcome. The policy page gives the web
  team's address for permission requests.
- **Boulder:** ask the city, or read its open-data terms, for the licence of
  the trail-closure and trailhead-closure layers, which are not in the CC0
  catalogue.
- **New York City:** the terms for the closure feed.
- **Recreation.gov:** if it is ever used for anything, the access agreement
  is with a contractor, forbids sharing the key and has no stated rate limit.
  Not needed for closures.
- **Sites that refuse automated requests** (the Forest Service's website and
  `mass.gov`): no job reads them. Getting their
  closures needs the manager's agreement or a person.

### Owner steps this implies

- Request the NPS Data API key and arm the schedule (already documented).
- Turn on `park_closures_usfs_sites` in `apps/backend/ops/prod_config.json`
  when the Forest Service source should start
  ([deployment.md § NPS park closures](../ops/deployment.md)).
- Send the two questions to Virginia DCR, and the licence question to
  Boulder.
- Look at a Massachusetts DCR park page and the forest's alerts page by hand
  when a course there is in doubt, since no job can.
- No key or sign-up is needed for the New York City, Boulder, Cook County or
  Forest Service services.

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

## Not confirmed

- The NPS alerts in a live response: the field list is from the API's
  specification file, which carries a 2019 cache marker in its URL. That the
  1,000 requests an hour figure is current: the guide stating it was last
  updated in January 2023.
- RIDB's resource list and any rate limit: the documentation is drawn by
  script. That it has no alerts resource rests on third-party copies.
- New York City: the feed's terms; that `M010` and `B073` are Central Park
  and Prospect Park; whether conservancy-announced path closures reach the
  feed.
- Boulder: the licence of the two closure layers; whether the newest day's
  rows are written at the start of the day.
- Cook County: whether the Palos trail system's closures appear under a
  `trail` location (none was present to see); how the file's `id`s behave
  when an alert is edited.
- The Forest Service: how often `openstatus` changes; which recreation areas
  correspond to the other three catalogue parks (only Elizabeth Furnace was
  matched by name); whether an alert card exposes dates or a forest-order
  number in a stable place (the site refused on 12-23).
- Massachusetts DCR entirely. North Carolina's absence of a feed (one park
  page and four guessed URLs were tried).
- The terms pages of the long-tail city, county and conservancy sites; only
  their `robots.txt` was read.
- Where USFWS refuge pages get their alerts.
- Whether NPS alerts for a jointly managed unit carry the state partner's
  closures.
- BLM's lack of a closures feed and USFWS's lack of one rest on service
  listings, not on a statement from the agency.

## Sources

"Read" is the last day the page or service was fetched for this document.

| Source | URL | Read | What it gave |
|---|---|---|---|
| NPS API guides | https://www.nps.gov/subjects/developer/guides.htm | 12-23 | Key header, 1,000 an hour, 429 behaviour, Terms of Use pointer |
| NPS disclaimer | https://www.nps.gov/aboutus/disclaimer.htm | 12-23 | Public domain, credit, Arrowhead, no endorsement |
| NPS API reference | https://www.nps.gov/subjects/developer/api-documentation.htm | 12-23 | Names the specification file |
| NPS API specification | https://www.nps.gov/subjects/developer/customcf/swagger.json | 12-23 | `/alerts` parameters, fields, categories |
| NYC Parks data feeds | https://www.nycgovparks.org/bigapps | 12-23 | List of feeds |
| NYC Parks closure feed | https://www.nycgovparks.org/bigapps/DPR_ParkClosure_001.json | 12-23 | Fields, counts, `Last-Modified` |
| NYC Open Data listing | https://data.cityofnewyork.us/api/views/efsz-uj8v.json | 12-23 | Name, agency, "As needed"; no licence field |
| City of Boulder OSMP services | https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp | 12-23 | Closure services listed |
| Boulder trail closures layer | https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp/vwTrailClosuresEventLog/FeatureServer/0 | 12-23 | Fields, rows by day |
| Boulder trailhead closures layer | https://gis.bouldercolorado.gov/ags_svr2/rest/services/osmp/TrailheadClosures/FeatureServer/0 | 12-23 | Description, copyright text |
| Boulder open-data catalogue | https://open-data.bouldercolorado.gov/ | 12-23 | CC0-1.0 on trails, trailheads and wildlife closures |
| Cook County closures page | https://fpdcc.com/places/closures-alerts/ | 12-23 | Loads the alerts file by script |
| Cook County alerts file | https://map.fpdcc.com/alerts/list.json | 12-23 | Fields, counts, headers |
| Cook County terms | https://fpdcc.com/privacy-policy-terms-of-use/ | 12-23 | Copyright sentence |
| Cook County robots files | https://map.fpdcc.com/robots.txt | 12-23 | Content signal |
| Forest Service alerts page (one forest) | https://www.fs.usda.gov/r08/gwj/alerts | 12-21; 403 on 12-23 | HTML cards, levels, no feed |
| Forest Service enterprise data services | https://apps.fs.usda.gov/arcx/rest/services/EDW | 12-23 | 144 services; no closures layer |
| Recreation Opportunities layer | https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_RecreationOpportunities_01/MapServer/0 | 12-23 | Fields, `openstatus` counts, copyright text |
| Recreation Opportunities metadata | https://data.fs.usda.gov/geodata/edw/edw_resources/meta/S_USA.RECREATIONOPPORTUNITIES.xml | 12-23 | Access and use constraints, update frequency |
| Forest Service dataset catalogue | https://data.fs.usda.gov/geodata/edw/datasets.php | 12-23 | Date of last refresh |
| National Forest System trails layer | https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_TrailNFSPublish_01/MapServer | 12-21 | Fields; no status |
| Forest Service regional services | https://apps.fs.usda.gov/fsgisx02/rest/services | 12-21 | Forest-order layers in two regions only |
| Intermountain alerts and closures service | https://apps.fs.usda.gov/fsgisx02/rest/services/r04/R04_Alerts_And_Closures_01/MapServer | 12-21 | Forest-order fields; "in development" |
| data.gov listing, Forest Service road layer | https://catalog.data.gov/dataset/national-forest-system-roads-closed-to-motorized-uses-feature-layer | 12-21 | CC0 statement |
| USFWS developer page | https://www.fws.gov/developer | 12-21 | 404 |
| USFWS ArcGIS organisation | https://services.arcgis.com/QVENGdaPbd4LUkLV/arcgis/rest/services | 12-21 | 1,154 services; trails layer; no closures |
| USFWS refuge page | https://www.fws.gov/refuge/chincoteague | 12-23 | Redirects; no alert text in the HTML |
| BLM recreation services | https://gis.blm.gov/arcgis/rest/services/recreation | 12-21 | Sites and facilities; no closures |
| BLM Colorado seasonal closures | https://gis.blm.gov/coarcgis/rest/services/recreation/BLM_CO_Seasonal_Closures/FeatureServer | 12-21 | Seen in search only |
| Recreation.gov, use our data | https://www.recreation.gov/use-our-data | 12-23 | Free, credit wording |
| RIDB documentation and access agreement | https://ridb.recreation.gov/docs | 12-23 | Agreement text from the site's script; resource list not read |
| RIDB API | https://ridb.recreation.gov/api/v1/recareas | 12-21 | 401 without a key |
| Virginia State Parks closures | https://www.dcr.virginia.gov/state-parks/closures | 12-23 | Points to each park's alerts |
| Virginia State Parks park page | https://www.dcr.virginia.gov/state-parks/pocahontas | 12-23 | The `#alert` block; no feed |
| Virginia DCR policy page | https://www.dcr.virginia.gov/privacy | 12-23 | Copyright and fair-use sentences |
| Virginia DCR robots file | https://www.dcr.virginia.gov/robots.txt | 12-23 | Park pages allowed |
| North Carolina State Parks park page | https://www.ncparks.gov/state-parks/william-b-umstead-state-park | 12-23 | Alert block in HTML |
| North Carolina terms of use | https://www.nc.gov/disclaimer-terms-use | 12-23 | Non-commercial copy grant |
| Massachusetts DCR park page | https://www.mass.gov/locations/middlesex-fells-reservation | 403 on both days | Nothing |
| NOVA Parks park page | https://www.novaparks.com/parks/washington-and-old-dominion-railroad-regional-park | 12-23 | Alert bar in HTML |
| Minneapolis parks feed | https://www.minneapolisparks.org/feed/ | 12-21 | News RSS |
