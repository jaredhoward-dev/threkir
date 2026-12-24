# Street data beyond one region: coverage plan and cost (research)

Research for the "Coverage plan for street data beyond one region, with cost"
line of [issue #1646](https://github.com/jaredhoward-dev/threkir/issues/1646),
[decisions § 3234](../architecture/decisions.md). Nothing here is built, and
nothing was started, deployed or downloaded to write it. The service it is about
is the `graph_cycle` sidecar
([graph_cycle_loop_generation.md](graph_cycle_loop_generation.md),
[`apps/graph_cycle/README.md`](../../apps/graph_cycle/README.md)).

Every price and extract size below was read on **2026-12-23** from the page
linked beside it. Figures are labelled:

- **measured**: recorded from a real run and already in the repo's docs.
- **read**: taken from a primary page on 2026-12-23.
- **derived**: arithmetic on measured or read figures plus a stated assumption.
  A derived figure is a planning number, not a result.
- **unconfirmed**: could not be read from a primary source; do not rely on it.

Whether the sidecar is deployed in production was not checked for this document
and is not claimed. [graph_cycle_loop_generation.md § Deploy handoff](graph_cycle_loop_generation.md#deploy-handoff-operator-gated)
still describes the first deploy as operator-gated.

## Summary

- One process holds one extract. The graph is rebuilt from the `.osm.pbf` on
  every boot, and the build needs several times the memory the finished graph
  does. The build, not the finished graph, is what sets the machine size.
- The finished graph is small: about 43 bytes per node, or 1.5 MB of memory per
  MB of extract (derived). The whole United States would be about 17 GB at rest
  and 47 to 94 GB while building (derived).
- **Recommended order:** measure the real machine first; then build the graph
  once, offline, into a file the service loads (removes the build peak from the
  serving machine); then keep one file per region on the volume and load the
  ones in use, least recently used out first; add machines per continent only
  when one is full. A third-party routing service outside covered regions is
  not recommended, because it sends a runner's start point, usually a home, to
  another company and cannot serve the strict quiet mode.

## What limits coverage today

Read from the code on this branch.

1. **One extract per process.** `main.go` reads one path (`GRAPH_CYCLE_PBF`,
   default `/data/region.osm.pbf`) and builds one `Graph`. There is no notion of
   a second region, and a start outside the extract finds no nearby node.
2. **The graph is rebuilt on every boot.** `graph.Build` makes two passes over
   the PBF (`internal/graph/build.go`). Nothing is written back to disk, so
   every restart and every deploy pays the whole build again, and
   `fly.toml` carries a 10 minute health-check grace period for it.
3. **The build holds far more than the result.** At its peak the builder holds
   three hash maps keyed by 64-bit ids (node coordinates, id to index, seen
   segments), every kept way's node list, and the temporary segment arrays, all
   at the same time as the finished arrays.
4. **Indices are 32-bit.** Node indices and the CSR offsets (`edgeHead`,
   `edgeTo`) are `int32`, so one graph tops out at 2,147,483,647 directed
   edges. This is far away for a country and is crossed by a whole-continent
   graph (see the Europe row below).
5. **The neighbours are regional too.** The fallback after `graph_cycle` is the
   self-hosted GraphHopper `round_trip`, and this service's `fly.toml` and README
   describe all three engines as sharing one extract. So outside the extract there is no second
   engine with data. This is read from the config comments; it was not tested.
6. **Region is unsettled.** `fly.toml` says `lhr`, and
   [`apps/job_worker/deployment.md`](../../apps/job_worker/deployment.md) notes
   that the sibling services "still say `lhr`" and need reconciling before any
   of them deploys. Machine prices differ by region, so both are priced below.

### Memory at rest (derived from the struct)

`internal/graph/graph.go` stores the graph as parallel arrays:

| Per | Arrays | Bytes |
|---|---|---|
| node | `lat` 8, `lng` 8, `edgeHead` 4 | 20 |
| node | its slot in the nearest-node grid (`[]int32`) | 4 |
| directed edge | `edgeTo` 4, `edgeLen` 4, `edgeAttr` 1 | 9 |

The measured Virginia build is 405 MB of PBF, 14.2 M nodes and 29.4 M directed
edges, built in 27.7 s on a local machine
([§ Built results](graph_cycle_loop_generation.md#built--results-p1p3-2026-06-10)).
From those:

- nodes: 14.2 M x 24 B = 340.8 MB
- edges: 29.4 M x 9 B = 264.6 MB
- total: **605.4 MB**, which is 42.6 B per node (2.07 directed edges per node)
  and **1.49 MB of memory per MB of PBF**
- density: 14.2 M / 405 MB = about 35,060 graph nodes per MB of PBF

Not counted, because the code does not let them be derived: the grid's per-cell
map and slice headers, the crossing table (10 bytes per crossable node plus road
names), spare capacity left in `lat` / `lng` by `append`, the Go runtime, and
per-request search scratch (which is bounded by the search radius, not by the
graph). Resident memory was never recorded for the Virginia run, so 605 MB is a
floor, not a measurement.

### Memory during the build (derived, with one assumption)

Live at the same moment in `builder.finalize`, counting payload bytes only:

| Held | Bytes | Virginia |
|---|---|---|
| `coords` map: id 8 + coordinate 16, per node | 24 | 340.8 MB |
| `idx` map: id 8 + index 4, per node | 12 | 170.4 MB |
| `seenSeg` set: key 8, per undirected segment (14.7 M) | 8 | 117.6 MB |
| segment arrays: from 4, to 4, length 4, attr 1 | 13 | 191.1 MB |
| kept ways' node lists: 8 per reference, at least one per segment | 8 | 117.6 MB or more |
| `degree` + `cursor`, per node | 8 | 113.6 MB |
| the finished arrays | | 605.4 MB |
| **payload floor** | | **1,656.5 MB** |

That floor is 4.1 MB per MB of PBF. A Go hash map costs more than its payload
(control bytes, load factor, growth), and the garbage collector at its default
setting lets the heap grow to about twice the live set before collecting.
**Assumption:** plan for twice the floor, 8.2 MB per MB of PBF. For Virginia that
is 1.7 to 3.3 GB, which is close to the 4 GB the Fly machine is configured with.
The 27.7 s build was local, on a machine whose memory is not recorded, so
whether Virginia builds inside 4 GB on Fly is **not known**. It is the first
thing to measure.

### What that means per region (derived)

Sizes are **read** from Geofabrik's listing pages on 2026-12-23; a size printed
in GB is converted at 1,024 MB. Everything to the right of the size column is
**derived** by scaling Virginia in proportion to PBF size. That proportion is an
assumption: an extract dense in buildings and land use (much of Europe) has
fewer street nodes per MB than Virginia, so the European rows are likely high.

| Extract | PBF (read) | Nodes | Directed edges | At rest | Build peak, floor to planning | Build time at Virginia's rate |
|---|---|---|---|---|---|---|
| [Virginia](https://download.geofabrik.de/north-america/us/virginia.html) | 411 MB | 14.4 M | 30 M | 0.6 GB | 1.6 to 3.3 GB | 0.5 min |
| [Texas](https://download.geofabrik.de/north-america/us.html) | 699 MB | 24.5 M | 51 M | 1.0 GB | 2.8 to 5.6 GB | 0.8 min |
| [California](https://download.geofabrik.de/north-america/us.html) | 1.2 GB | 43 M | 89 M | 1.8 GB | 4.9 to 9.8 GB | 1.4 min |
| [Netherlands](https://download.geofabrik.de/europe.html) | 1.3 GB | 47 M | 97 M | 1.9 GB | 5.3 to 10.6 GB | 1.5 min |
| [United Kingdom](https://download.geofabrik.de/europe.html) | 2.1 GB | 75 M | 156 M | 3.1 GB | 8.6 to 17.2 GB | 2.5 min |
| [Germany](https://download.geofabrik.de/europe/germany.html) | 4.6 GB | 165 M | 342 M | 6.9 GB | 18.8 to 37.6 GB | 5.4 min |
| [France](https://download.geofabrik.de/europe.html) | 4.8 GB | 172 M | 357 M | 7.2 GB | 19.6 to 39.3 GB | 5.6 min |
| [United States](https://download.geofabrik.de/north-america/us.html) | 11.5 GB | 413 M | 855 M | 17.2 GB | 47 to 94 GB | 13.4 min |
| [Europe](https://download.geofabrik.de/europe.html) | 33.3 GB | 1,196 M | 2,475 M | 49.8 GB | 136 to 272 GB | 39 min |

Three things fall out of the table:

- A whole-US build would take longer than the 10 minute grace period, on faster
  CPUs than the shared ones the app is configured with.
- A whole-Europe graph does not fit one `Graph`: 2,475 M directed edges is past
  the 32-bit limit, and its build peak is past the largest machine Fly lists.
- At rest, the whole US is smaller than the build peak of one large country.
  Moving the build off the serving machine is worth more than any other single
  change.

Disk follows the same sizes. A volume holding raw extracts needs the PBF size; a
volume holding built graphs needs about the at-rest size (a graph file is those
arrays written out, so about 1.5 times the PBF, derived). Geofabrik also lists
[North America at 18.3 GB and Canada at 6.0 GB](https://download.geofabrik.de/north-america.html)
(read).

## Machine prices (Fly.io, read 2026-12-23)

Source: [docs.fly.io/about/pricing](https://docs.fly.io/about/pricing). The page
prints six preset prices and builds the rest of its table in the browser from
constants in the page: a price per vCPU-second (shared 0.0000008465,
performance 0.000012732), RAM included per vCPU (shared 0.25 GB, performance
2 GB), extra RAM at 0.000002316 per GB-second ($6.00 per GB per 30 days), and a
per-region multiplier (`iad` and `ewr` 1.0, `lhr` 1.1346, `fra` 1.1538, `ams`
1.0385). The rows below are computed with that formula over 30 days of
continuous running; it reproduces all six printed prices (for example
`shared-cpu-2x` 2 GB $13.39 and `performance-2x` 4 GB $66.00), and the page's
own Frankfurt example ($7.73).

| Machine | RAM | `iad` per month | `lhr` per month |
|---|---|---|---|
| `shared-cpu-2x` | 2 GB | $13.39 (printed) | $15.20 |
| `shared-cpu-2x` (today's `fly.toml`) | 4 GB | $25.40 | $28.82 |
| `shared-cpu-4x` | 8 GB | $50.80 | $57.64 |
| `shared-cpu-8x` | 16 GB | $101.60 | $115.27 |
| `performance-2x` | 16 GB | $138.04 | $156.62 |
| `performance-4x` | 32 GB | $276.08 | $313.24 |
| `performance-8x` | 64 GB | $552.16 | $626.49 |
| `performance-12x` | 96 GB | $828.24 | $939.73 |
| `performance-16x` | 128 GB | $1,104.32 | $1,252.97 |

Also read from the same page: volumes $0.15 per GB per month of provisioned
size; volume snapshots $0.08 per GB per month with the first 10 GB free; a
stopped machine $0.15 per GB of root file system per month; outbound data $0.02
per GB in North America and Europe; regional reservation blocks 30% off for a
year paid up front. The largest RAM tier the page lists is 16 GB for a shared
preset and 128 GB for a performance preset. Whether more can be attached is
**unconfirmed**. Taxes and plan fees are not included.

## Options

Each option says how it works, what it changes in the service, and what it
costs. Costs use the table above at `iad` rates; multiply by 1.13 for `lhr`.

### A. A bigger single machine with a larger extract

- **How:** seed a larger `.osm.pbf` (several states merged, a country, the whole
  US) and raise `[[vm]]` memory. No code change.
- **Changes:** `fly.toml` only, plus a longer grace period.
- **Memory and disk:** the machine must fit the build peak, every boot.
  One state 4 to 16 GB; a European country 16 to 64 GB; the whole US 64 to
  128 GB. Disk is the PBF: 0.4 to 1.2 GB, 2 to 5 GB, 11.5 GB.
- **Cost:** one state $25 to $102 a month; a country $102 to $552; the whole US
  $552 to $1,104, for a graph that then sits in 17 GB. The volume is $0.15 to
  $1.73.
- **Limits:** every restart is minutes of fallback-only service; a whole
  continent does not fit at all; most of the money buys memory used for a few
  minutes per boot.
- **Verdict:** fine as a stopgap for a handful of neighbouring states. Not a
  plan for a country.

### B. One machine per region, with a router

- **How:** one Fly app or machine per extract, each as today. The caller picks
  the machine from the start point: a table of region outlines in the
  generate-route handler, or one front machine that hands the request on (Fly
  documents a replay response header for this; its page was not re-read here).
- **Changes:** `GRAPH_CYCLE_URL` becomes a lookup; a region-outline table; one
  volume and one release target per region. The Go service is unchanged.
- **Memory and disk:** each machine sized for its own build peak, as in A.
- **Cost:** the sum of the machines. Fifty states at today's 4 GB size is
  50 x $25.40 = $1,270 a month, more than one whole-US machine, and the large
  states need more than 4 GB. Stopping idle machines does not rescue it while
  the graph is parsed on boot: a wake-up is the whole build, longer than a
  request can wait, so the first runner in a quiet region gets the fallback.
- **Limits:** a start near a border sees streets cut off at the outline unless
  extracts overlap; fifty things to deploy and refresh.
- **Verdict:** right at the continent level later (one machine near its
  runners), wrong at the state level.

### C. Load extracts on demand per request area, least recently used out first

- **How:** the volume holds every region; the process holds a few graphs. A
  request whose start falls in a region not in memory loads it, evicting the
  one used longest ago when a memory budget is reached.
- **Changes:** a graph registry in place of the single `Graph` in `api.Server`;
  a region lookup; a memory budget; a "loading" answer or a wait on the first
  request; `/health` reporting per region.
- **Memory and disk:** RAM follows the regions in use at once, disk follows
  coverage. With PBF parsing a load is a build, so the machine needs the at-rest
  size of what is loaded plus the build peak of the largest region. With built
  graph files (option D) it needs the at-rest sizes only: four states the size
  of Virginia in 2.4 GB, or California plus three mid-sized states in about
  5 GB. Disk for the whole US as built files is about 17 GB, so a 20 to 25 GB
  volume at $3.00 to $3.75 a month.
- **Cost:** one machine. `shared-cpu-4x` with 8 GB is $50.80 a month and, with
  built files, would hold several states at once (derived).
- **Limits:** only worth doing on top of D. A cold region costs one file read,
  whose speed on a Fly volume is unmeasured.
- **Verdict:** the lowest cost per region covered, once D exists.

### D. A pre-built compact graph file instead of parsing the PBF at boot

- **How:** a build step, run offline, parses the PBF once and writes the
  finished arrays (`lat`, `lng`, `edgeHead`, `edgeTo`, `edgeLen`, `edgeAttr`,
  the grid, the crossing table) to a versioned file with a header: format
  version, source extract date, counts and a checksum. The service reads or
  memory-maps that file at boot.
- **Changes:** a `build` mode in the binary and a loader; a file format to
  version; a place to keep built files; the release workflow gains a step. The
  search code does not change, because it reads the same arrays.
- **Memory and disk:** the serving machine needs the at-rest size, not the build
  peak: Virginia 0.6 GB in place of 1.6 to 3.3 GB, the whole US 17 GB in place of
  47 to 94 GB. The file is about the at-rest size, 605 MB for Virginia (derived).
  Storing coordinates as 32-bit fixed point would cut 8 bytes a node, about 19%;
  that is a later choice, since it changes the search's arithmetic.
- **Cost:** a state would fit `shared-cpu-2x` with 2 GB at $13.39 a month in
  place of $25.40, if the measured resident size confirms the derivation. The
  whole US would fit `performance-4x` with 32 GB at $276 in place of $552 to
  $1,104. The build itself needs the peak once per refresh, on a machine that
  exists for minutes: per-second billing puts a one-hour 128 GB build at about
  $1.53 (derived from the per-second rate). Whether a hosted CI runner has the
  memory for a large state is **unconfirmed**; runner sizes were not read.
- **Limits:** the file is tied to the binary's format version, so a format
  change means rebuilding every region; the build is still memory-hungry until
  the maps in `builder` are replaced with sorted arrays (a later code change).
- **Verdict:** do this first. It is the change every other option depends on:
  it makes restarts fast, makes stopped machines usable, and makes C possible.

### E. Tiled or partitioned graphs

- **How:** cut the map into tiles and load the tiles a request touches. Two
  forms. *Stitched tiles* share boundary nodes and the search crosses from tile
  to tile. *Overlapping tiles* each hold their own area plus a
  margin, and a request is served entirely by the tile whose core holds the
  start.
- **Changes:** stitched tiles change the core: node indices are one dense
  `int32` space today, and Dijkstra, the nearest-node grid and the crossing
  table all assume it. Overlapping tiles change nothing in the search; they are
  C with smaller regions and a margin. A loop of length L never goes further
  than L/2 from its start, and `/cycle` caps L at 100 km, so a 50 km margin is
  always enough and a smaller one serves ordinary distances.
- **Memory and disk:** RAM per loaded tile is small and predictable, which
  removes the "one huge state" problem (California, Texas). Disk grows by the
  overlap, in proportion to margin over tile size; not estimated here because it
  depends on the tile size chosen.
- **Cost:** as C, with a smaller machine for the same number of active runners.
- **Verdict:** overlapping tiles are the natural second step of C, when a single
  region file is too big to load quickly. Stitched tiles are not justified for
  loops that are local by construction.

### F. A third-party hosted routing service outside covered regions

The issue compared the engines; hosted prices were read on 2026-12-23.

| Service | Engine fit (from the issue) | Hosted price (read) |
|---|---|---|
| [GraphHopper Directions API](https://www.graphhopper.com/pricing/) | has `round_trip`; a custom model can block a road class; no cul-de-sac padding or crossing report | Free 500 credits a day, non-commercial only and without flexible mode; Basic 69 EUR a month for 5,000 credits a day; Standard 199 EUR for 15,000; Premium 479 EUR for 50,000; prices exclude VAT |
| [openrouteservice](https://openrouteservice.org/plans/) | has `round_trip`; foot profile cannot exclude a road class | **unconfirmed**: the plans page did not return its content |
| [Stadia Maps](https://stadiamaps.com/pricing/) (hosted Valhalla) | no loop generation at all; point-to-point only | Free 200,000 credits a month, commercial use not allowed; Starter $20 for 1,000,000; Standard $80 for 7,500,000; Professional $250 for 25,000,000; standard routing 20 credits a request |

**Unconfirmed:** how many GraphHopper credits one round-trip request costs, and
whether round trips need the flexible mode the free plan lacks; the page links
out for credit costs and that page was not read.

- **How:** when the start is outside every covered region, call the hosted
  service for a plain loop.
- **Changes:** a third engine in the fallback chain, a key in the secrets
  store, a new sub-processor in the privacy documents.
- **Memory and disk:** none on our side.
- **Cost:** 69 EUR a month at the smallest commercial GraphHopper tier, whether
  or not anyone uses it.
- **Limits:** it sends the start point to another company, and the issue's own
  reasoning for self-hosting is that the start is usually a home. None of the
  three can serve the strict quiet mode, so the runner outside coverage gets a
  different product, not a slower one.
- **Verdict:** not recommended. Outside coverage, say so plainly.

## Data licence and updates

- **Licence.** Geofabrik's listing pages carry "License: ODbL 1.0" (read). The
  [OpenStreetMap copyright page](https://www.openstreetmap.org/copyright) asks
  for credit to OpenStreetMap, a statement that the data is under the Open
  Database License, and that a result built on the data is distributed only
  under the same licence (read). A built graph file is a database made from OSM
  data; if it is never published, share-alike has nothing to attach to, but if
  built files were ever put on a public bucket they would be offered under ODbL
  with attribution. The issue's open question, whether a runner's stored routes
  are a Produced Work, is unchanged by this plan and still wants a legal check
  before a paid launch.
- **Where the credit shows.** More regions do not change what must be credited
  or where. Whether every page that draws a generated route shows the credit
  today was not audited for this document.
- **How often extracts refresh.** Geofabrik's index says extracts are "normally
  updated every day" (read), and each listing page showed a file a few hours
  old. Its [technical page](https://download.geofabrik.de/technical.html)
  describes a daily planet update and per-extract daily change files usable with
  the standard update tools (read through a page summary, not line by line).
- **How often to refresh ours.** Streets change slowly. A monthly rebuild is a
  reasonable starting point and is an owner choice. The README asks that OSRM,
  GraphHopper and this service share one extract, so a refresh is one extract
  date across all three, or an explicit decision to let them differ.
- **Rolling out a refresh today.** Upload the new PBF over the old one and
  restart; the service is fallback-only for the length of the build, and there
  is no check that the new graph is sane beyond `nodes > 0`.
- **Rolling out a refresh with built files (D).** Build off the serving machine;
  compare node and edge counts to the previous build and refuse a large drop;
  write the new file beside the old one under a dated name; switch by restart or
  by swapping the loaded graph; keep the previous file for one cycle as the
  rollback. With C, regions refresh one at a time.

## Recommendation

In order, cheapest first. Each stage stands on its own and can stop there.

0. **Measure, and settle the facts.** No new spend. Confirm whether the service
   is deployed; take the measurements listed below on the configured machine
   with the Virginia extract. Every derived number in this document is checked
   or replaced at this step.
1. **Built graph files (D).** The serving machine drops from the build peak to
   the at-rest size, restarts take seconds, and a refresh can be checked before
   it is served. For one state this is a saving of about $12 a month (derived);
   its real value is that it unlocks the next stage.
2. **Region files on one volume, loaded on demand (C).** Add regions where
   runners actually are, one file at a time, at about $0.15 per GB of volume a
   month and no extra machine until the regions in use at once outgrow the RAM.
   Regions overlap at their edges (E, overlapping form) so a start near a border
   is whole. Outside every region the response says the area is not covered
   yet. This is the lowest cost per runner covered, because cost follows active
   runners and not map area.
3. **A second machine per continent (B), only when needed.** When European
   runners justify it, a machine in a European region with its own volume, and a
   lookup in the caller. Same binary, same files.

Not recommended: a single machine parsing a country-sized PBF at boot (A) beyond
a few states; stitched tiles (E); a third-party service for uncovered areas (F).

### Measurements to take before committing

On a real machine of the configured class, not a workstation:

1. Peak resident memory during `Build` for the Virginia extract.
2. Resident memory at rest after the build, once the collector has run.
3. Build wall time on `shared-cpu-2x`, to replace the local 27.7 s.
4. Nodes and edges per MB of PBF for one dense European extract and one large US
   state, to test the proportional scaling the tables assume.
5. `/cycle` latency (median and 95th percentile) and added memory with several
   requests in flight, for the plain search and for `quiet_strict`.
6. For stage 1: the built file's size, and the time to load it cold from a Fly
   volume.
7. For stage 2: the share of real start points within 5, 10 and 21 km of a
   region edge, to size the overlap.
8. Where signed-up runners are, as counts per country and state only.

### What needs the owner

- Whether and when the first deploy happens; this plan assumes it has not.
- Which regions come first, and a monthly ceiling for this service.
- The Fly region, since the sibling configs disagree and price differs by 13%.
- The refresh cadence, and whether the three engines must share one extract
  date.
- Whether sending a start point to a third-party router is ever acceptable. This
  plan assumes it is not.
- The ODbL legal check already raised in the issue, extended to built graph
  files if they are ever stored somewhere public.
- What a runner outside coverage is told.
