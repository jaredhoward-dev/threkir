# graph_cycle map sidecar

Standalone Go service that powers the **v3 graph-cycle loop generator** for
"Generate a route by distance"
([docs/features/graph_cycle_loop_generation.md](../../docs/features/graph_cycle_loop_generation.md)).
It parses an OSM PBF into an in-memory **foot-routable graph** and searches the
real street network for a clean loop near a target distance — tracing the
neighbourhood loop that pure geometry (the v2 polygon generator + GraphHopper
`round_trip`) can't find on irregular grids, and honestly reporting the largest
clean loop where none near target exists.

Deployed to Fly alongside OSRM + GraphHopper, reached by the generate-route
Lambda over **public https** with an `X-Engine-Key` guard (same posture as
GraphHopper — the Lambda runs on AWS with no 6PN path into Fly). Unlike
GraphHopper, the guard is **in-process** (`internal/api/guard.go`), so there's no
Caddy sidecar and the image stays distroless.

## HTTP API

| Route | Method | Purpose |
|---|---|---|
| `/health` | GET | Open (no key). `{"status":"ok","nodes":N,"edges":M,"ways":W}` once the graph is built. |
| `/cycle` | POST | The loop search. Body `{"start":{"lat","lng"},"targetDistanceM"}` + an optional `"preference"`. |
| `/route` | POST | Shortest foot path `{"from","to"}` — for validating the graph against OSRM. |
| `/nearest` | GET | `?lat=&lng=` → nearest graph node. Debug. |

`/cycle` returns `{"found":true,"coordinates":[[lng,lat]…],"distanceM","areaEfficiency","largestClean":{…}}`
when a clean loop exists, or `{"found":false,"largestClean":…}` when the start is
loop-poor (the web client turns `found:false` into a round_trip fallback).

### Route-design preferences

`preference` is optional and takes exactly `"quiet"`, `"scenic"`,
`"cul_de_sac"` or `"quiet_strict"`. Absent, `null`, empty or unrecognised means **no preference** and
behaves byte-identically to a request without the field, so a stale knob on an
older client cannot deny route generation. That covers every *string* the field
can carry; a non-string (`123`, `[]`, `{}`) is a JSON type error like any other
malformed body, and is a 400.

`quiet`, `scenic` and `cul_de_sac` are **soft** per-edge weights (never 0, never
infinite, never an edge removal — a hard filter can disconnect a buildable
neighbourhood) plus a term in the candidate ranking. `quiet_strict` is the one
hard mode, described below. No preference can deny a route: when the preferred
search clears no candidate over the spur floor, or `quiet_strict` finds none
within 15% of the length asked for, the search repeats with no preference and
that loop is served instead.

When — and only when — a preference was actually honoured, the response adds:

| Field | Meaning |
|---|---|
| `preferenceApplied` | the preference the served loop honours (`quiet` / `scenic` / `cul_de_sac` / `quiet_strict`). **Omitted** when none was applied, including when one was asked for and the unweighted retry served the loop. |
| `preferenceShare` | 0..1, the share of the served loop's LENGTH on preferred edges — non-arterial for `quiet`, park/water/forest-adjacent for `scenic`, credited dead-end stubs for `cul_de_sac`, always 1 for `quiet_strict`. Omitted alongside an omitted `preferenceApplied`. |

A `quiet_strict` request adds the following, and no other request does:

| Field | Meaning |
|---|---|
| `crossings` | strict loop served: each busy-road crossing in running order, `{"point":[lng,lat],"roadName"?,"roadClass"?,"control"}`. `control` is `signal`, `stop`, `marked` or `none_mapped` (no data, not "no control"). `[]` when there are none. |
| `runOnceShare` | strict loop served: 0..1, share of its length run once |
| `turnArounds` | strict loop served: times the runner turns back at the end of a dead-end street. A strict loop never turns round anywhere else. |
| `padding` | strict loop served, and lengthened with dead-end spurs: `{"spurs","runTwiceM"}`, the dead ends the whole loop runs to and back from, and the metres of street it runs twice. Omitted on a loop served as found. |
| `strictFallbackReason` | strict not served, with or without another loop: `start_not_quiet`, `crossing_cap` (one exists, but only with more crossings), `distance` (none near the length asked for that keeps every rule, no mid-street turn-around included) or `undetermined` (the clock stopped a strict search, or the check that tells the last two apart; 5 s into the request, 2.5 s with the via-point search on) |
| `quietNetworkM` | metres of quiet street and path a strict run from the start can use and come home from, each map segment once, served or not. Counts dead ends, and a separately mapped sidewalk as well as its street, so it is not a possible loop length. `0` on `start_not_quiet`. Omitted when there was no time to measure it. |
| `quietNetworkCapped` | `true` when the measurement stopped at its 200 km cap, so the network is at least that long. Omitted otherwise. |
| `allowedStreetsUsed` | strict loop served, and the request sent at least one name: the `allowedStreets` names the loop travels, as the request spelled them, each once, in running order. `[]` when it travels none. Omitted when no name was sent, under another preference, and when strict was not served. |
| `allowedStreetsNotFound` | `quiet_strict` asked for with at least one name, served or not: the names the map could not place, as the request spelled them. `[]` when every name was found. Omitted when no name was sent and under another preference. |
| `largestQuietLoop` | strict not served, and a shorter strict loop was found: `{"coordinates","distanceM","shortfallM","areaEfficiency","crossings","runOnceShare","turnArounds","padding"?}`. `distanceM + shortfallM` is the length asked for. It keeps every strict rule; the top-level loop beside it does not. |

`cul_de_sac` is the opt-in exception: it splices short quiet dead-end
out-and-backs into a loop running short of target (at most 4, 250 m one way, a
fifth of the target in total) and credits them in the ranking instead of letting
`areaEfficiency` punish them. An augmentation that would stop the loop looking
like a loop is walked back. Its ask is binary, so unlike `quiet` and `scenic` it
reports itself applied only when a spur was actually spliced — a neighbourhood
with no dead ends returns the loop with both fields omitted.

**Elevation-aware is not in the vocabulary**: neither engine is built with
terrain data and an OSM extract carries none, so a grade-weighted edge cost would
have nothing behind it. See
[graph_cycle_loop_generation.md § Extension](../../docs/features/graph_cycle_loop_generation.md)
for what a DEM deploy input would cost.

## One-time setup

The routing graph is built in memory from a PBF on boot, so the only setup is
getting the extract onto `./data`:

```bash
cd apps/graph_cycle
make seed     # copies region.osm.pbf from ../job_worker/osrm/data, or downloads the default
```

`make seed` reuses the OSRM dev stack's extract when present so all three engines
(OSRM, GraphHopper, graph_cycle) share one download and one coverage area.
Override the region:

```bash
make seed REGION_URL=https://download.geofabrik.de/north-america/us/virginia-latest.osm.pbf
```

## Local run

Two ways:

```bash
# Fastest inner loop — run the binary directly against the seeded PBF.
# (GOTOOLCHAIN=auto if your local Go is older than go.mod's pin.)
make dev

# Or the container that matches prod:
make build && make serve
```

Verify (override START for your seeded region — the default is Melbourne):

```bash
curl -s 'http://127.0.0.1:8991/health' | jq .
# {"status":"ok","nodes":...,"edges":...,"ways":...}

make smoke START=-37.81,144.96
```

The web dev server reaches the sidecar via `GRAPH_CYCLE_URL=http://127.0.0.1:8991`
+ `GRAPH_CYCLE_API_KEY=dev-graph-cycle-key` (set in `apps/web/.env.local`; see
`apps/web/.env.development` for the opt-in note). Without `GRAPH_CYCLE_URL` the
generate handler skips graph-cycle and uses round_trip.

`quiet_strict` never runs along a busy road. It travels quiet edges only and may
cross a busy road at a shared node, at most twice per loop:

| Edge | Strict mode |
|---|---|
| busy: tertiary and up, or a residential-bucket road with `maxspeed` above 50 km/h | never travelled; each step through one of its nodes onto a different quiet edge is a crossing |
| barred: `highway=service` except `service=alley`, `highway=road`, `access=private` / `no` / `customers` / `delivery` (unless `foot=yes` or `designated`) | never travelled, not a crossing |
| quiet: `residential`, `living_street`, `unclassified`, alleys, footways, paths, tracks, cycleways | travelled |

The two flags behind this sit in spare bits of the per-edge attribution byte, so
the graph is no larger. Leaving a start on a busy road by one street and coming
home by another counts as a crossing. A divided arterial is two busy nodes, so
over and back is four crossings and no loop spans one under the cap of two.

It reports itself applied only for a loop wholly on quiet edges, inside the cap
and within 15% of the length asked for. A shorter loop is first lengthened with
dead-end spurs (`internal/graph/padding.go`): at most 12, each run to where its
street ends and back, inside the same crossing cap, with at least half of the
whole distance still run once. When there is still none it falls back to the
unpreferenced search and names the reason in `strictFallbackReason`. Crossing
controls and road names come from the same two PBF passes and cost one 10-byte
row per crossable node (`internal/graph/crossing.go`).

**Allowed streets.** A `quiet_strict` request may send `allowedStreets`: up to 3
names of busier streets the runner is willing to run along, each 1 to 80
characters once trimmed. Absent, `null` or `[]` means none. More than 3, a value
that is not a string, or a name that is blank or too long is a 400, under any
preference; a well-formed list is ignored unless the preference is
`quiet_strict`.

```json
{ "start": {"lat": 38.9, "lng": -77.03}, "targetDistanceM": 10000,
  "preference": "quiet_strict", "allowedStreets": ["Elm Street"] }
```

A name allows the busy roads whose `name` (or `ref`, where a road has no name)
equals it once both are trimmed, lower-cased and their runs of whitespace
collapsed. The whole name must match: `Elm` does not allow `Elm Street`. For
that request an allowed street is a quiet street in every strict rule
(`internal/graph/allowed.go`): the loop may run along it, running along it or
over it spends no crossing, and it counts in `preferenceShare`, `quietNetworkM`
and `largestQuietLoop`. Crossing any other busy road, from an allowed street as
from a quiet one, is still a crossing, listed and capped as before. A road
barred to strict travel stays barred whatever it is called, and a quiet street
needs no allowing.

`allowedStreetsNotFound` names what was not within reach: no busy road has the
name, or none that a strict run from the start can get to. The second test is
read off the quiet network, and only when that was measured whole. When it
stopped at its 200 km cap, when the start is on no quiet street (an empty
network), or when there was no time to measure it, only names the map lacks
altogether are listed. Both fields are arrays, empty included, whenever names
were sent: a missing field means the list was not read, not that nothing was
found.

A crossing made from an allowed street takes its control from the crossing
table like any other. A node where busy roads of different names meet has a row
there even when no quiet street reaches it, so a mapped signal or all-way stop
is reported. Markings are not claimed at such a node (`none_mapped`): the
crosswalk the map has may be the one over the allowed street. Where a node also
has two quiet streets, its row predates the allowance and may still credit that
crosswalk.

Matching needs the road of each busy edge, which costs one 9-byte row per busy
directed edge in a table sorted by edge. The graph is never changed: the request
searches a shallow copy that shares every slice.

The quiet network (`internal/graph/quietnetwork.go`) counts a street when a run
can use it and come home inside the cap, if only out and back, which means it is at most one crossing
from the start. The loop offered when none fits is the longest one found, not
proof that no longer one exists. The
wording for runners is "quiet streets", never "safe": the map has sidewalk data
on about 3% of residential ways.

**The via-point search.** `GRAPH_CYCLE_VIA_POINT=on` first routes the start through
random junctions and home. When that gives a loop within 5% of the length asked
for, its best is served and the far-point search does not run. Otherwise both run
and one function (`internal/graph/judge.go`) picks: a loop within 5% first, then
the least street run twice. It is off by default and adds no field to the
response; each strict ask then logs which search won, whether the far-point one
ran, the tries made and the time spent. With it on, a strict ask is answered within
about 7 s, inside the web route's 8 s; a plain loop search stopped by then
with no loop within 15% of the length is a 503.

## Settings

Read once at boot.

| Variable | Default | Meaning |
|---|---|---|
| `GRAPH_CYCLE_PBF` | `/data/region.osm.pbf` | the map extract |
| `PORT` | `8989` | bind port |
| `GRAPH_CYCLE_API_KEY` | unset | shared secret; unset, every route but `/health` is a 403 |
| `GRAPH_CYCLE_VIA_POINT` | off | `on` runs the via-point search first. `off`, unset or any other value leaves it off; an unrecognised one is logged as an error |
| `GRAPH_CYCLE_VIA_POINT_TRIES` | `1000` | random loops drawn an ask, 1 to 10000 |
| `GRAPH_CYCLE_VIA_POINT_BUDGET_MS` | `1000` | clock for its tries and the padding of their loops, 1 to 4000 |
| `GRAPH_CYCLE_VIA_POINT_CONCURRENT` | `2` | asks that may run their strict searches at once, 1 to 32; one that gets no turn in 2.5 s is given the plain loop with `undetermined` |

A try count, budget or number at once outside its range leaves the search off as well.
Measure on the extract you serve before switching it on:

```bash
go run ./cmd/measure_strict -pbf data/region.osm.pbf
```

It prints asks served, times and memory with the search off and on, and no
coordinates.

## Tests

```bash
go test ./...   # pure unit tests, no extract, no network
```

The graph build, Dijkstra, penalty rerouting, cycle search, the preference
layer, the strict quiet search, crossing controls, the guard, and the HTTP handlers are all covered. Synthetic graphs stand
in for a PBF: `graph.BuildTestGrid` / `BuildTestLine` for the loop-rich and
loop-poor cases, `BuildTestSplitGrid` for an attributed map with a preferred
half (mirrorable, so a test can watch the chosen loop follow it), and
`BuildTestStubGrid` for the cul-de-sac fixture, and `BuildTestArterialGrid` for
a named, signalled busy road with quiet streets over it. `crossing_test.go` also
writes a few-node PBF by hand to run `Build` end to end.

## Deploying to production

```bash
# 1. Volume (one-time)
flyctl volumes create graph_cycle_data --app graph-cycle --region lhr --size 10

# 2. Deploy
cd apps/graph_cycle && flyctl deploy --app graph-cycle

# 3. Seed the PBF (the SAME extract OSRM uses)
flyctl ssh sftp shell --app graph-cycle
put data/region.osm.pbf /data/region.osm.pbf
exit

# 4. Shared secret (must equal the Lambda's GRAPH_CYCLE_API_KEY from sops)
flyctl secrets set GRAPH_CYCLE_API_KEY=<value> --app graph-cycle

# 5. Restart to parse the PBF
flyctl machine restart <id> --app graph-cycle
```

Sizing: the in-memory node-level foot graph fits a metro / single-country
extract in a few GB; bump `[[vm]]` memory + the machine for a continent. The
graph is rebuilt from the PBF on every boot (no persisted graph-cache) —
`grace_period` in `fly.toml` covers the parse. A serialized-graph cache is the
natural future optimization if boot time on a large extract becomes a problem.

## Troubleshooting

- **`graph has zero nodes`** at startup → the PBF is missing, empty, or the
  wrong file. Re-run `make seed` and confirm `data/region.osm.pbf` exists.
- **`/cycle` always `found:false`** → the start coordinate falls outside the
  seeded extent (wrong region for the PBF), or the start is genuinely loop-poor.
  Check `/nearest` returns a node close to your start.
- **403 from every route except `/health`** → `GRAPH_CYCLE_API_KEY` is unset or
  the `X-Engine-Key` header doesn't match. The guard fails closed by design.
- **Older local Go than `go.mod`** → prefix commands with `GOTOOLCHAIN=auto` so
  the pinned toolchain resolves (matches CI's `setup-go` reading `go.mod`).
