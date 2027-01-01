# Graph-cycle loop generation (v3) — BUILT

**Status: BUILT (2026-06-10) — code-complete + live-validated; prod deploy is operator-gated.** The durable fix for
"Generate a route by distance" producing *clean neighbourhood loops* everywhere,
not just where the street grid happens to be roughly circular. Successor to the
polygon generator ([route_loop_generation.md](route_loop_generation.md), v2, now
retired) and the GraphHopper `round_trip` fallback
([decisions §575](../architecture/decisions.md)). Written 2026-06-10 after a user
observed that even with good distance accuracy, the generated route "still didn't
use the loop in the neighbourhood."

**What shipped (see § Built results):** the `apps/graph_cycle` Go sidecar (foot
graph from the OSM PBF + disjoint-path cycle search + HTTP API), `graph_cycle.ts`
wired graph-cycle-FIRST into `handleGenerate` with the `round_trip` fallback, the
polygon path deleted, `GRAPH_CYCLE_URL`/`GRAPH_CYCLE_API_KEY` threaded through the
SvelteKit `+server.ts` and the generate-route Lambda in parity, unit + e2e tests,
a CI job, and a `release-graph-cycle.yml`. **Operator-gated remainder:** the Fly
app create + volume + PBF seed + secret + first deploy (see § Deploy handoff).

## Problem — why v2 (polygon) and round_trip both fall short

Both current generators reason about **geometry**, not the **graph**:

- **`round_trip`** picks headings and lets the engine build a round trip. It
  meanders and leaves out-and-back tails — it doesn't trace the cleanest circuit.
- **The v2 polygon generator** places via-points on a *ring* and routes between
  them. It only works where the local loop is roughly circular (dense, regular
  grids). On an irregular neighbourhood grid it finds nothing.

**Evidence (live OSRM, start `37.6518,-77.3614`, 5 km target):** a wide-open
polygon sweep — **K = 3/4/5 × 18 rotations × 8 radius fractions = 432 placements**
— found **zero** in-band loops (`areaEfficiency > 0.12`). Yet `round_trip` *did*
return a real 5.24 km loop there. So **a loop exists in the graph** that no
geometric placement can find — because the loop follows an irregular path through
the grid that evenly-spaced points on a circle can never trace. Geometry guesses;
it doesn't *search the streets*.

The only thing that reliably traces the circuit a human would pick is to operate
on the **actual local street graph** and search it for cycles.

## P0 spike — results (2026-06-10, green-light)

Ran the P0 spike (Overpass foot graph + Dijkstra + disjoint-path cycle search +
`areaEfficiency`, pure stdlib — `osmnx` wraps the same Overpass→graph step).
Verdict: **build it.**

| Start | result | areaEff | |
|---|---|---|---|
| Medium (Reston) | 5246 m (+5%) | **0.60** | clean round loop ✓ |
| Dense (Arlington) | 4391 m (−12%) | **0.42** | clean loop ✓ |
| Sparse (report `37.6518`) | 4942 m (−1%) | 0.06 | spur — no clean 5 km loop ✗ |

- **Graph-cycle search decisively beats geometry** where loops exist — real clean
  loops (areaEff 0.42–0.60, confirmed visually) vs the v2 polygon generator's
  *zero* at the same starts.
- **The sparse report start is genuinely loop-poor** — a 4th independent
  confirmation. Strict edge-disjoint paths fail at *every* far-point there
  (`p2_strict = 0`: a bottlenecked network with no second way back), and even with
  edge reuse the best shape is areaEff 0.06 (a spur). No generator can conjure a
  loop the streets don't contain.
- **Bonus — it answers the loop-poor case for free.** Sweeping targets at that
  start, the search reports the *largest clean loop achievable*: ~4.5 km (areaEff
  0.22), clean up to ~4 km, then collapsing to spurs at 5 km. That is exactly the
  data the deferred loop-poor 3-way probe needs, so graph-cycle **subsumes that
  follow-up**.

Two P1 implementation notes the spike surfaced: (1) use **penalised edge reuse**
(~×8), not strict edge removal — strict disjointness fails in bottlenecked sparse
networks; (2) wire the largest-clean-loop the search already finds into the
loop-poor UX.

## Built — results (P1–P3, 2026-06-10)

P1–P3 are code-complete. The validated P0 algorithm was ported verbatim into a
standalone Go sidecar; the only remaining work is the operator-gated Fly deploy.

**What landed:**
- **P1 — `apps/graph_cycle` Go sidecar.** Two-pass OSM PBF parse (`paulmach/osm`)
  → in-memory foot graph (OSRM-foot-profile-equivalent access filtering, CSR
  adjacency, uniform-grid nearest-node index); sparse radius-capped Dijkstra with
  penalised (×8) edge reuse; `SearchCycle` (direction-sampled far-points,
  disjoint-path cycles, `areaEfficiency` scoring, in-band→roundest else
  closest-to-target selection + largest-clean-loop); HTTP API
  (`/health` · `/cycle` · `/route` · `/nearest`) behind an in-process,
  fail-closed `X-Engine-Key` guard. Distroless image + `fly.toml` +
  `docker-compose` + `Makefile` + CI `test-graph-cycle` job. ~40 Go unit tests.
- **P2 — web wiring.** `graph_cycle.ts` (sidecar client mirroring `graphhopper.ts`)
  wired **graph-cycle-FIRST → round_trip fallback** in `handleGenerate`; the v2
  polygon generator deleted; `GRAPH_CYCLE_URL`/`GRAPH_CYCLE_API_KEY` threaded
  through the SvelteKit `+server.ts` and the generate-route Lambda in parity;
  unit tests for the client + the full fallback chain; the e2e
  `generate-loop.spec.ts` reframed onto graph-cycle.
- **P3 — `release-graph-cycle.yml`** (deploys the Fly app on a `graph-cycle@*`
  tag, mirroring `release-osrm.yml`), Terraform Lambda-env wiring, docs (this
  doc + decisions §575 + the sub-processor changelog).

**Live measurement** (local Virginia extract, 405 MB → **14.2 M nodes / 29.4 M
edges**, graph built in **27.7 s**; 5 km target):

| Start | tier | result | areaEff | latency | largest clean loop |
|---|---|---|---|---|---|
| Richmond downtown `37.5407,-77.4360` | dense | 4715 m (−6%) | **0.574** | 537 ms | 6530 m @ 0.49 |
| The Fan `37.5545,-77.4620` | dense residential | 4451 m (−11%) | **0.502** | 482 ms | 6323 m @ 0.26 |
| Report start `37.6518,-77.3614` | sparse / loop-poor | 5676 m (+14%) | 0.145 | 260 ms | 12822 m @ **0.637** |

The dense starts trace genuinely round loops (areaEff 0.50–0.57) where the v2
polygon sweep found *zero*. The report start is confirmed loop-poor a 5th way:
the best ~5 km cycle barely clears the 0.12 spur floor (0.145), and the only
truly round loop there needs ~12.8 km — exactly the data the deferred loop-poor
probe wanted, surfaced for free as `largestClean`. Per-request latency (82–537 ms
on a 14 M-node graph) sits comfortably inside the few-seconds budget.

### An answer belongs to the choices it was asked for (2026-12-31)

On `/routes/new` a request carries the start, the end, the distance, the
preference and the allowed streets. If the runner changes one of them before the
answer lands, the page stops the generation, says so under the button and offers
Generate again. The surface only says what is saved, so changing it stops
nothing
([decisions § 3665](../architecture/decisions.md)). It never asks again by
itself. `generateInputsKey` (`generate_inputs.ts`) says whether two sets of
choices are the same request; the page draws every loop through `generateWith`,
and a new input needs a place in that key. `RouteBuilder`'s `stopGeneration`
aborts the POST, puts the earlier route back as it was drawn, with no routing
request, and frees the builder at once. A failed run leaves the earlier route
too. What an answer offers (a shorter quiet loop, the best loop nearby, the
distance the roads allow) is withdrawn as soon as the choices differ from the
ones it was for.
Cancel, Clear, any edit of the line and leaving the page go through the same
path or abort the request. The abort ends the browser's
wait only: the server does not pass it on, so its search may still finish and
the request still counts against the rate limit.

### Loop-poor 3-way choice — BUILT (2026-06-13)

The largest-achievable-loop probe + the explicit 3-way choice (the original v2
deferral, then "subsumed" by graph-cycle's `largestClean`) is now wired
end-to-end. `largestClean.distanceM` from the sidecar is threaded through
`parseLargestCleanM` → `fetchGraphCycle` (now returns `{ loop, largestCleanM }`)
→ `handleGenerate` → the 200 body as `largestLoopM` — attached **only** when the
served loop is a round_trip out-and-back fallback AND the largest clean loop is
>5% larger than what was served (so we never offer a "better" loop the same size
as the fallback). The `+server.ts` / Lambda pass the body through verbatim.
`RouteBuilder` reads `largestLoopM` and emits it via `ongeneratemismatch`;
`/routes/new` replaces the single "use X instead" affordance with the three
honest choices: **(a)** generate the largest real loop nearby ("best loop near
you is ~X km" — re-runs generation at that distance), **(b)** accept the
achievable out-and-back distance, **(c)** try a different start (clears the route
and drops into start-picking). When the graph search reports no `largestClean`,
choice (a) is hidden and the user still gets (b) + (c). Unit-pinned in
`graph_cycle.test.ts` (threading + the >5% gate) and `generate-loop.spec.ts`
(the 3-way surfacing + best-loop re-generate).

In the same change, the round_trip-fallback **in-band selection** was tightened
toward target: `select.ts` now scores in-band candidates by roundness *discounted
by distance-from-target* (`inBandScore`) instead of pure "roundest wins", which
had surfaced a +8–11% loop in dense grids when a near-target in-band loop existed.
The graph-cycle multi-distance radius race is the sidecar's own selection; the
web-side fix is the round_trip fallback's selection contract.

## Deploy handoff (operator-gated)

Everything up to the Fly deploy is shipped. To go live (needs Fly + sops access):

1. `flyctl volumes create graph_cycle_data --app graph-cycle --region lhr --size 10`
2. `cd apps/graph_cycle && flyctl deploy --app graph-cycle`
3. Seed the PBF (the SAME extract OSRM uses): `flyctl ssh sftp shell --app graph-cycle` → `put data/region.osm.pbf /data/region.osm.pbf`
4. Set the shared secret equal to the Lambda's `GRAPH_CYCLE_API_KEY` (sops): `flyctl secrets set GRAPH_CYCLE_API_KEY=<value> --app graph-cycle`
5. Add `GRAPH_CYCLE_URL=https://graph-cycle.fly.dev` + the `GRAPH_CYCLE_API_KEY` secret to the generate-route Lambda env (Terraform var + sops; the wiring is in `infra/` — supply the values and `terraform apply`).
6. `flyctl machine restart <id> --app graph-cycle` to parse the PBF, then confirm `/health` reports `nodes > 0` and a `/cycle` call returns a loop.

Until step 5's `GRAPH_CYCLE_URL` is set, `handleGenerate` simply skips graph-cycle
and serves round_trip — no regression. See `apps/graph_cycle/README.md` for the
full recipe.

One deploy covers one regional extract. What it would take to cover more than
one, with memory estimates and prices, is in
[graph_cycle_coverage_plan.md](graph_cycle_coverage_plan.md) (research, nothing
built; [decisions § 3257](../architecture/decisions.md)).

## Goal / success criteria

- Trace a **real loop on the local street network** of length ≈ ±10% of target,
  with low self-overlap and no gratuitous out-and-back tails (high enclosed-area
  efficiency), **including on irregular grids** where v2 returns nothing.
- Adapt per-location (the loop's shape is whatever the streets allow).
- Latency: a few seconds (user-initiated). Falls back gracefully where no cycle
  near target exists (genuinely loop-poor → round_trip out-and-back + the
  loop-poor 3-way choice, see § Loop-poor 3-way choice).
- Server-side + transport-agnostic (decisions §53), same as the existing handler.

## Approach: direction-sampled disjoint-path cycles on a local foot graph

Operate on a **pre-extracted routable foot graph** (nodes = intersections, edges
= road segments with length + foot-permission). For a start `S` and target `D`:

1. **Sample candidate far-points** `F` across many bearings AND a *spread* of
   network shortest-path distances around `D/2` from `S`. The final loop length is
   **not precisely controllable** — the disjoint return path can detour well past
   `D/2` — so, exactly as in the `round_trip` multi-distance race, we sample widely
   and keep whichever *actual* loop lands closest to target rather than trusting a
   single divisor.
2. For each `F`, find **two near-disjoint shortest paths** `S→F` and `F→S` and
   concatenate them into a **cycle**. **P0 finding:** strict *removal* of the
   `S→F` corridor disconnects the return in bottlenecked sparse networks
   (`p2_strict = 0` at the report start), so **penalise** those edges (~×8) rather
   than removing them — the return prefers disjoint roads but may reuse a lone
   connector where there's no alternative. Disjointness is what kills the
   out-and-back tail `round_trip` leaves; edge-disjoint still permits **node
   reuse** (a figure-8) which the shape score below penalises. (Suurballe's gives
   the optimal *strict* edge-disjoint pair, but penalised reuse is the robust
   choice given the spike.)
3. **Score** each cycle: distance error `|len − D|` (primary), the existing
   `areaEfficiency` shape metric (enclosed area vs equal-perimeter circle), and a
   self-overlap penalty. Reject near-degenerate results.
4. **Pick** the best by the v2 selection contract: in-band → roundest, else
   closest-to-target. Return `null` when no cycle clears the bar (loop-poor →
   existing shortfall UX). Generation is deterministic; "Generate again" re-rolls
   the far-point direction among the top-scored candidates for variety (as v2).

This is the classic "round trip via two disjoint paths," done on a real graph we
control rather than guessed geometrically. It is far more tractable than full
cycle enumeration (a handful of shortest-path computations per candidate `F`) and,
crucially, it **searches the streets**, so it finds the loop the 432-sample
geometric sweep could not.

### Alternatives considered
- **Budgeted DFS / branch-and-bound cycle search** — exact but exponential; needs
  aggressive distance-to-`S` pruning + visit penalties. Higher quality ceiling,
  far higher complexity. Keep as a future upgrade if disjoint-paths underperforms.
- **Biased random walks that close near `S`** — simple, generates variety, but
  noisy shape and weak distance control. Possible variety source, not the core.
- **Isochrone boundary + connect** — essentially what `round_trip` approximates;
  no better than v2 on irregular grids.

## Data source — the crux decision

The cycle search needs a **local routable graph**. Options:

| Source | Pro | Con |
|---|---|---|
| **Pre-extracted foot graph sidecar from our PBF** (recommended) | Fast, offline, consistent with OSRM/GraphHopper (same OSM extract), no external rate limits | New sidecar to build + deploy + keep PBF-in-sync |
| Overpass API (live OSM) | No graph to maintain | External dependency, rate-limited, slow/fragile per-request, server egress of coordinates |
| Export OSRM/GraphHopper's internal graph | Reuses a running engine | Neither exposes its graph as a usable API; brittle |

**Recommended for prod:** a **Go sidecar** (matches `apps/job_worker/`) that parses
the same regional `.osm.pbf` the OSRM stack already downloads into an in-memory
foot graph and exposes a tiny HTTP API: `nearest(lat,lng)`, `shortestPath(a,b,
excludedEdges)`, and ideally `cycleNearTarget(start, targetM)` so the heavy search
lives next to the graph. Reuse `apps/job_worker/osrm/data/region.osm.pbf`.

**Be honest about the cost:** building a *correct foot-routable* graph from a PBF
— foot-access tags (`foot=no`/`access`/`highway` filtering), barriers, splitting
ways at intersections into routable edges — is most of P1. It's a slice of what
OSRM/GraphHopper do at build time, **not a trivial parse**, so use an existing OSM
graph library rather than hand-rolling it. (The **P0 spike already validated the
algorithm** on a live Overpass foot graph + stdlib Dijkstra — see § P0 results — so
P1 is purely the prod graph build, with no remaining algorithm risk.)

## Architecture + fallback chain

- New `graph_cycle.ts` core in `apps/web/src/lib/routes/generate/`, transport-
  agnostic; the SvelteKit route + the Lambda both pass it the sidecar URL.
- **Generate order:** graph-cycle FIRST (when the sidecar is configured) →
  `round_trip` + multi-distance fallback → loop-poor UX. **Retire the v2 polygon
  generator** when graph-cycle ships — the P0 spike showed graph-cycle beats it at
  every start (clean loops areaEff 0.42–0.60 vs polygon's zero), so it adds no
  coverage as a middle tier.
- Selection + the loop-poor shortfall banner are reused unchanged.
- **Pro gate (decisions §204, 2026-07-05):** the whole server chain is a Pro
  perk. After input validation the handler answers 501 when no engine is
  configured, then requires a `x-supabase-authorization` JWT + a true
  `is_pro()` (fail-closed) before any engine fetch; free/anonymous callers get
  403 `{error:'pro_required'}` and the route builder falls back to the
  in-browser OSRM heuristic, which stays the free tier. The 501-before-403
  order means an engines-deferred deploy never upsells. Client advertising
  (the `/routes/new` upsell + the Pro-card bullet) is gated on
  `PUBLIC_ROUTE_GEN_ENABLED` (`route_gen_flag.ts`). See
  [paywall.md](paywall.md).

## Phases (all DONE — see § Built results)

- **P0 — spike — ✅ DONE (2026-06-10, green-lit)**: validated the algorithm on a
  live Overpass foot graph + stdlib Dijkstra/disjoint-path search (§ P0 results).
- **P1 — Go graph sidecar — ✅ DONE**: `apps/graph_cycle` — PBF → foot graph
  (`paulmach/osm`) + `nearest`/`route`/`cycle` HTTP API, in-process guard,
  distroless image + Fly config; ~40 Go tests; adversarial-reviewed + fixed.
- **P2 — integration — ✅ DONE**: `graph_cycle.ts` + handler wiring
  (graph-cycle-first + round_trip fallback) + selection reuse + unit tests (mocked
  sidecar); polygon retired; `+server.ts` / Lambda parity; e2e reframed.
- **P3 — ship — ✅ DONE (code) / operator-gated (deploy)**: live measurement (VA
  extract), Lambda + Terraform wiring, `release-graph-cycle.yml`, docs/§575 +
  sub-processor note. The Fly app create + volume + PBF seed + secret + first
  deploy need operator access (§ Deploy handoff).

## Risks + mitigations

- **New prod service.** A graph sidecar must run + be operated in prod (Fly),
  with the PBF kept in sync with the OSRM/GraphHopper extracts. Mitigate: reuse
  the exact same PBF + the existing Fly + job_worker patterns; one extract feeds
  all three engines.
- **Disjoint-path failures in sparse graphs** (no second path back). Mitigate:
  this is the genuine loop-poor signal → fall through to round_trip + the
  shortfall UX. No regression vs today.
- **Latency** of many shortest-path computations. Mitigate: do the search in the
  sidecar (native, next to the graph); cap candidate count; cache per-start.
- **Coverage** must match where users start. Mitigate: same regional PBF as OSRM
  governs coverage; outside it, fall back.
- **Scope creep into a full routing engine.** Mitigate: disjoint-paths only;
  budgeted-DFS is explicitly a *later* upgrade, not part of this build (P0–P3).

## Decisions

**Resolved (by the P0 spike / analysis):**
- **Prod sidecar stack = Go** (matches `job_worker`). `osmnx`/Python was the spike
  tool only — don't ship a Python runtime to prod.
- **Retire the v2 polygon generator** once graph-cycle ships — it beat polygon at
  every spike start, so polygon adds no coverage. Keep `round_trip` (+ multi-
  distance) as the sole fallback.
- **Algorithm = penalised-reuse disjoint-path cycles** (not strict removal) — the
  spike proved strict disjointness fails in bottlenecked sparse networks.

**Resolved at P1 kickoff (2026-06-10):**
- **Where the cycle search runs** → **in the Go sidecar** (`cycleNearTarget` =
  `POST /cycle`): native, next to the graph, one HTTP round-trip per request
  instead of dozens of Node-driven `shortestPath` calls.
- **Prod cost/ops** → **standalone Fly app** (`graph-cycle`), not co-located on the
  OSRM machine. OSRM runs the upstream image with `osrm-routed` as its only
  process; a standalone app mirrors the GraphHopper sidecar exactly and shares the
  same PBF, at the cost of one small auto-stop machine.

## Built — what to read instead of this proposal

The proposal above is the original design record. For the as-shipped system see:
**§ Built results** + **§ Deploy handoff** (above), `apps/graph_cycle/README.md`
(the sidecar), and [decisions §575 amendment](../architecture/decisions.md). The
algorithm was ported verbatim from the P0 spike; nothing in the design changed at
build time beyond the two resolved decisions and the review fixes.

## Extension: route-design preferences (a layer on the graph)

A follow-on to the P0–P3 core — **not** part of it. Once the graph search traces
real loops, user preferences fall out of the substrate as **edge weights, filters,
and scoring terms, not new algorithms**:

- **Hard filters** exclude edges. *Avoid highways* = drop OSM
  `highway=motorway/trunk/primary` (+ their `_link`s) from the search graph.
  Over-filtering can disconnect the graph and force a `null` (loop-poor) → fall
  back; apply as a soft weight first, hard-exclude only on explicit ask.
- **Soft weights** bias the per-edge shortest-path cost. *Stick to neighbourhoods*
  = cheap `residential`/`living_street`, expensive arterials; *quiet / scenic* =
  cheaper near `leisure=park` / `natural=water` / lower road class; *elevation
  preference* = weight by per-edge grade. The disjoint-path search then routes
  through the preferred streets on its own — no special-casing.
- **Post-hoc scoring** ranks candidate loops by a weighted multi-objective:
  distance error + `areaEfficiency` + preference terms (km on quiet roads,
  park/water adjacency, total vert vs a target). "Design principles" live here —
  they're weights in one tunable scoring function.

**Cul-de-sacs are the deliberate exception.** A cul-de-sac is an out-and-back spur
— exactly what `areaEfficiency` penalises and what the user disliked elsewhere. So
*add cul-de-sacs* is an explicit opt-in mode that **inverts** part of the score:
permit a capped number/length of short stubs into quiet dead-ends, crediting
quietness/distance instead of penalising the spur. Separate scoring path, off by
default.

**Some of this needs no v3.** The avoid-highways / prefer-residential pair is
mostly a GraphHopper **custom model** (weight by road class); a `round_trip`
variant honours it today as a cheap interim.

### Avoid-highways / prefer-residential — BUILT (2026-06-14, web-only)

> **Superseded in part on 2026-08-30** by the section below. The custom model and
> its fallback are still there and still the `round_trip` path, but "skips the
> graph-cycle sidecar" below is no longer true: the sidecar honours preferences on
> its own search now, so the preference rides the chain rather than diverting the
> request off it. Kept as the record of what the cheap half was.

The cheap half shipped as a `round_trip` custom-model variant, no v3 required:

- **UI** — a "Quiet roads (avoid highways)" checkbox in the distance panel on
  `/routes/new`. Off → today's request; on → the page passes `'quiet'` as a fourth
  `generateLoop(target, start, end, preference)` arg, which `RouteBuilder.svelte`
  forwards as `preference` on the `POST /api/routes/generate` body.
- **Server** — `handler.ts` threads the preference through `parseGenerateRequest`
  (an unrecognised value is silently dropped, never a 400). When a known preference
  is set it **skips the graph-cycle sidecar** (which doesn't yet honour preferences
  and would return a clean-but-arterial loop) and runs a custom-model `round_trip`:
  `graphhopper.ts#buildCustomModel('quiet')` emits a `priority` model that
  multiplies `road_class` MOTORWAY/TRUNK/PRIMARY by 0.1/0.2/0.4 and
  RESIDENTIAL/LIVING_STREET by 1.4/1.5. `fetchRoundTrip` then **POSTs**
  `buildRoundTripBody` (with `ch.disable: true`, required for custom models)
  instead of the plain GET.
- **Graceful fallback** — soft weights only (never 0) so the model can't disconnect
  the graph into a `no_route`; and if the preference-aware race still yields nothing
  (engine rejects the model, or no loop), the handler **retries the whole race once
  without the preference**. A preference is an enhancement, never a way to deny a
  buildable route.
- **Out of scope** — the harder preference set below, which needs v3. The phone
  passes the preference since 2026-12-23 (§ Phone: generate through the server).

### Scenic, cul-de-sac mode + multi-objective ranking — BUILT (2026-08-30, sidecar)

The half that needed v3 shipped inside the Go sidecar, where we own the edges
and the scoring:

- **Per-edge attribution.** The PBF parse used to throw every way tag away. It
  now keeps one packed byte per directed edge (`internal/graph/attributes.go`):
  a road-class bucket (arterial / residential-ish / foot-first) plus a green
  flag. Green space (`leisure=park,garden,nature_reserve`, `natural=water`,
  `landuse=forest,grass,recreation_ground`) is collected in the *same* way pass
  and rasterised into a coarse occupancy grid on the spatial index’s own 200 m
  cell scheme (`green.go`); an edge is green when its midpoint lands in a green
  cell, which is also how a footpath *through* a park earns the flag. A closed
  way’s rows are filled between its own extremes so the middle of a park counts
  and not just its boundary, capped at ~10 km so one forest polygon can’t
  blanket an extract. The green coordinates are released before the graph is
  built — the raster is all that survives, and nothing is retained at query time.
- **Soft weights.** `dijkstra` multiplies each edge’s true length by a
  preference multiplier (`preference.go`): quiet = arterial ×1.8 / foot-first
  ×0.85, scenic = green ×0.65 / arterial ×1.3. **Never 0, never infinite, never
  an edge removal** — a hard filter can disconnect a buildable neighbourhood.
  `PrefNone` skips the multiply outright, so the unpreferenced search is
  bit-identical to the one that shipped. Dijkstra now returns TRUE metres
  alongside the weighted cost, because the far-point picker sizes candidates
  against the loop the runner asked for and a weighted cost is no longer a
  measure of that.
- **Never denies a route.** If the weighted search clears no candidate over the
  spur floor, the whole search repeats unweighted and that loop is served with
  **no preference reported** — the same rule the web handler already applies to
  its `round_trip` race. Given the reuse penalty (×8) dwarfs every preference
  multiplier, the retry is cheap insurance rather than a common path; what the
  suite enforces is the outcome (a preference never returns nil where the plain
  search returns a loop), not the branch.
- **Cul-de-sac mode** (`culdesac.go`) is the design’s deliberate exception, and
  opt-in. Dead ends are found structurally — the shortest walk to a degree-1
  node touching neither the loop nor an arterial — and spliced in as
  out-and-backs, capped at 4 per loop, 250 m one way, and a fifth of the target
  in total, and only ever added to a loop running *short* of target. The
  inversion is in the ranking, not in the shape score: the stub length is
  credited at a weight sized to cancel the isoperimetric penalty the spur
  incurs, and an augmentation that would drop the loop below the spur floor is
  walked back a stub at a time. A cul-de-sac loop is still a loop.
- **Multi-objective ranking.** The old two-branch selection (in-band → roundest,
  else closest-to-target) is now one weighted score over distance error,
  `areaEfficiency` and the preference share. **The unpreferenced ordering is the
  shipped contract**, pinned against a verbatim copy of the old selector; the
  leading objective is snapped to the same 1e-9 grid the old comparison called a
  tie. Both branches score on an O(1) scale so each tie-break is representable at
  the magnitude of the term it joins — the first draft added a `1e-12` roundness
  tie-break to a number of **metres**, which float rounding annihilated above a
  ~4.5 km target, and the pin's own corpus stopped at exactly 4,500 m. It now
  covers the whole accepted range `(0, 100 km]`: 4 corpus shapes × 10 target
  cells × 20,000 sets = 800,000, including the exact-`delta` ties the old rule's
  tolerance branch existed for.
- **Wire.** `POST /cycle` takes an optional `"preference"` of
  `quiet | scenic | cul_de_sac` (and, since 2026-12-22, `quiet_strict`, below). Absent, empty or unrecognised means none and
  behaves byte-identically to before, so a stale knob on an older client cannot
  deny route generation — that holds for any *string*; a non-string (`123`, `[]`,
  `{}`) is a decode type error and still 400s. The response adds
  `preferenceApplied` + `preferenceShare` (0..1 of the served loop’s LENGTH on
  preferred edges; under cul-de-sac, on credited stubs), **omitted** when nothing
  was honoured — including when one was asked for and the unweighted retry served
  the loop, and including a `cul_de_sac` ask that spliced no spur at all. That
  last case is why the gate is not simply "a loop came back": a cul-de-sac ask is
  binary and observable, so a loop carrying no spur did not honour it however the
  search was weighted, where `quiet` and `scenic` are gradients whose share
  reports what the bias achieved.
- **Client-side half — landed in the same change** ([decisions § 796](../architecture/decisions.md)).
  The handler used to skip the sidecar entirely whenever a preference was set, so
  ticking "Quiet roads" moved the runner off this generator onto the `round_trip`
  custom model. It could not have been otherwise: `decodeBody` uses
  `DisallowUnknownFields`, so a request carrying `preference` got a **400**. The
  preference now rides the chain — sidecar first carrying it, `round_trip` under a
  custom model only as the fallback it already was.
- **Deploy order matters, and it degrades rather than breaks.** The Lambda and the
  sidecar ship separately, so a window where the web half is live against an
  *older* sidecar is normal. In it, every preference request is rejected 400, the
  handler swallows it as a sidecar error, logs `graph_cycle sidecar error, falling
  back`, and serves the `round_trip` custom model — exactly the behaviour that
  shipped before this change. No runner sees a failure; the cost is that the
  preference is served by the weaker generator until the sidecar deploys, and that
  log line is the signal it has not.
- **Mobile** passes these preferences since 2026-12-23 (§ Phone: generate
  through the server).

### Strict quiet mode, graph and search half — BUILT (2026-12-22, sidecar)

The "Graph: hard arterial exclusion" line of [issue #1646](https://github.com/jaredhoward-dev/threkir/issues/1646),
[decisions § 3150](../architecture/decisions.md). The soft `quiet` above still
runs along a busy road when that is shorter; strict mode never does. It is
additive: `quiet`, `scenic`, `cul_de_sac` and the unpreferenced search are
unchanged, and `dijkstra` is untouched.

- **Three tiers per edge, read by strict mode only** (`attributes.go`):

  | Tier | Edges | Strict mode |
  |---|---|---|
  | busy | the arterial class (tertiary and up, a `foot=yes` trunk), plus a residential-bucket road whose `maxspeed` is above 50 km/h | never travelled; every node it touches is a crossing point |
  | barred | `highway=service` other than `service=alley`; `highway=road`; `access=private`, `no`, `customers` or `delivery` | never travelled; not a busy road, so passing its mouth is not a crossing |
  | quiet | everything else: `residential`, `living_street`, `unclassified`, alleys, and the whole foot-first class | travelled |

- **Per-class choices.** `service` is barred except alleys: the rest are car
  parks, driveways and yard roads. `unclassified` stays quiet, as it was in the
  hand-built routes the issue describes, unless its `maxspeed` demotes it.
  `highway=road` is barred because its class is unknown. An explicit `foot=yes`
  or `foot=designated` lifts the service and access bars (the precedence
  `footAllowed` already gives the tag), not the `road` one.
- **`access=private`.** A way tagged only `access=private` or `access=no` was
  already dropped at build time for every mode. What strict mode adds is the
  ways a `foot=permissive` or `foot=destination` tag lets back in, and
  `access=customers` / `delivery`, which the build keeps. `access=destination`
  is not barred: on a street it means no through traffic, not no runners.
- **`maxspeed`.** Above 50 km/h demotes a residential-bucket road to busy. 50
  km/h is the default urban limit across most of Europe and 30 mph (48 km/h) the
  UK's, so a street tagged with its default is never demoted; the first common
  limit above the line is 35 mph (56 km/h). `mph`, `knots` and bare or `km/h`
  numbers are read, `none` is fast, and anything else (`walk`, `signals`, a
  zone code, a `;` list) is no data, which never reads as slow or as fast. The
  tag is on about a tenth of residential ways, so this catches the tagged fast
  road and proves nothing about an untagged one.
- **Storage: no bytes.** The two flags take bits 3 and 4 of the attribution
  byte each directed edge already has (bits 0-1 class, bit 2 green), so the
  graph is the same size. During the build a kept way carries one more byte,
  inside its struct's existing padding. `access`, `maxspeed` and `service` are
  read in the way pass that already streams every tag; nothing else is kept.
- **Crossings** (`strict.go`). A busy road's edges are unusable but its nodes
  stay, so a quiet street reaches the far side through one. A step from a quiet
  edge to a *different* quiet edge through a node a busy edge touches is one
  crossing; turning back at the kerb is none; starting or ending at such a node
  is none. A closed loop also counts the step through its own start when it
  comes home by a different street than it left on: a runner who sets off on
  one side of the road and returns on the other still has that road to cross.
  The return search spends that crossing on its last edge, so a way home that
  cannot afford it loses to one that can. It over-counts where the map cannot say (two quiet streets meeting a busy road
  from the same side, a quiet street passing the node where a busy road ends):
  a crossing reported that was not one costs a candidate, one missed would
  break the promise.
- **The cap is in the search state.** `strictDijkstra` searches over (node,
  crossings spent), default cap 2, because the cheapest way to a node can spend
  the whole budget while a dearer one that spends none is the only way over the
  next road; one label per node reports that far side unreachable. A state is
  dropped only when another reaches the same node at no more cost with no more
  crossings.
- **Where it runs today.** `quiet_strict` on `/cycle` runs the existing
  far-point search over quiet edges: the outbound tree, then each return leg
  with whatever budget the outbound leg left, then a recount of the closed loop.
  It applies no soft multiplier. `preferenceApplied: "quiet_strict"` is
  reported only for a loop wholly on quiet edges, inside the cap and within
  `distanceBand` (±15%) of the length asked for, with `preferenceShare` 1.
- **An off-length strict loop is not served.** Barring the busy roads leaves far
  fewer loops, so the nearest one to a 4 km ask may be 800 m. When the best
  strict loop is outside the band and dead-end spurs cannot bring one into it
  (§ spur padding below), the search repeats with no preference, as it
  does when there is no strict loop at all; `preferenceApplied` is omitted and
  `strictFallbackReason` says why (next section).
  That holds even where the plain search is off length too. The soft modes
  still serve and report an off-length loop: they bar nothing.
- **A divided arterial costs two crossings.** Its carriageways are two ways, so
  a street over it passes two busy nodes. Over and back is four, so with a cap
  of 2 a loop never spans one. The map does not say the two are one road;
  merging them is not built.
- **Still open on the issue**: the via-point search, a
  caller-set cap, and the phone's allow-a-street control (the exception itself,
  the web page's control and wording, and the phone's generator are built, below). The far-point generator picks one
  outbound label per far point (the cheapest), so from that far point it can
  miss a strict loop a different split of the budget would allow. Another far
  point on the same loop usually finds it, and the via-point generator replaces
  this one for the mode. A separately mapped sidewalk beside a busy road is a
  footway and so is quiet.

### Strict quiet mode, crossings and the fallback reason — BUILT (2026-12-22, sidecar + server route)

The "Node-tag pass" and "Wire" lines of issue #1646,
[decisions § 3155](../architecture/decisions.md). The web page shows it since 2026-12-23
([§ Strict quiet mode on the web page](#strict-quiet-mode-on-the-web-page--built-2026-12-23-web)), and the phone's Generate loop does too ([§ Phone](#phone-generate-through-the-server--built-2026-12-23-mobile)).

**Response fields.** All are absent unless the request asked for
`quiet_strict`, so every other request gets the response it always got.

| Field | When | Meaning |
|---|---|---|
| `crossings[]` | strict loop served | one entry per busy-road crossing, in running order: `point` `[lng, lat]`, `roadName`, `roadClass`, `control`. `[]` means none. A junction crossed twice is listed twice; the step through a start on a busy road comes last. |
| `runOnceShare` | strict loop served | 0..1, share of the loop's length on map segments it runs once |
| `turnArounds` | strict loop served | times the runner doubles back on the spot. Coming home by the street the loop left on is not one. |
| `strictFallbackReason` | strict asked for, not served | `start_not_quiet`, `crossing_cap`, `distance` or `undetermined`. Sent with `found: false` too. |

**Which control.** `signal`, `stop`, `marked` or `none_mapped`. The last is no
data and must be worded so ("no crossing control mapped"): most crossings carry
no tag.

- Tags read: `highway=traffic_signals` (not ramp meters, blinkers or
  fire-station signals), `highway=stop` with `stop=`, and `highway=crossing` in
  both schemes. The old `crossing=traffic_signals` is a signal, and `marked`,
  `zebra` and `uncontrolled` are marked. The newer `crossing:signals` and
  `crossing:markings` each win over it when present, including when they say
  `no`.
- **Claiming a control that is not there is the unsafe mistake**, so whatever the
  map leaves open is `none_mapped`.
- A control is often mapped at the stop line or the painted crosswalk rather
  than the shared node, so at a street junction each approach is searched for up
  to 30 m. What is found there may be the next junction's. One that carries a
  direction (`traffic_signals:direction`, or `direction`) counts when it faces
  traffic heading for the crossing and the crossing is the nearer junction. One
  that carries none counts only when the next junction is more than 30 m beyond
  it; otherwise it could be either's and goes to neither.
- "Next junction" includes one made by a road the foot graph leaves out, such as
  a motorway ramp or a private street. The way pass notes those nodes.
- A signal on any approach counts. A crosswalk counts only when it is over the
  busy road. A stop sign is mapped on the road it stops, so one on the quiet
  street says nothing about the traffic being crossed: `stop` needs an all-way
  stop (`stop=all`) or a sign on every busy approach. A bare `highway=stop` on
  the junction node does not say which road stops, and does not count.
- A path crossing mid-block uses its own node only. A pedestrian signal or
  markings count. A road signal counts only with no direction and no junction
  within 30 m, since otherwise it stops one side of the road. A stop sign never
  counts.
- **Can still miss a real control:** one on the other carriageway of a divided
  road, one past a driveway mouth (which reads as a junction), and an undirected
  one between two close junctions.
- **Can still claim one wrongly:** a mid-block signal or crosswalk within 30 m of
  the crossing with no other junction near it, a direction tagged the wrong way,
  and a signal at a private driveway or a road missing from the map, neither of
  which the matching can see as a junction.

**Road names.** From the busy way's `name`, or its `ref` ("VA 7") when it has no
name; omitted when it has neither. Where several busy roads meet, the busiest
names the crossing. `roadClass` is the `highway=` value without `_link`, and is
a street class for a road that is busy only because of its `maxspeed`.

**Memory.** Node tags come from the blocks the node pass already decodes, so
there is no third pass and nothing is stored per node or per edge. The graph
keeps one 10-byte row for each node where a strict loop can cross a busy road (a
busy edge and two quiet ones), so about 1 MB per 100,000 such nodes, plus each
distinct busy-road name once. During the build only, tagged foot nodes and
the directions of directional ones sit in maps, the nodes of left-out roads in a
list, and a kept way carries five more bytes inside its existing padding. **Not
measured on a real extract.**

**Fallback reasons.** `start_not_quiet`: no quiet street or path touches the
node the start snaps to. `crossing_cap`: a second strict search with crossings
free finds a clean loop within 15% of the length. `distance`: it does not, which
includes a start with no quiet loop at all. `undetermined`: there was no time to
finish every strict search, or to tell those two apart (§ 3664). The second search runs only when the cap turned the first
one back, after the plain loop is in hand, and stops 5 s into the request: the
server route gives up at 8 s, and a reason must not cost the runner the loop. On a synthetic 400 x 400 lattice it took about
0.8 times as long as the plain search before it (0.4 s against 0.5 s at
21 km). A fallback also runs the searches for a shorter loop, described in the
next section, so what bounds it is the 5 s and not a multiple of the plain
search.

**Left out.** `runOnceShare` works on
map segments, so a street and its separately mapped sidewalk count as two.

**Server route.** `POST /api/routes/generate` accepts `quiet_strict`
(`ROUTE_PREFERENCES`) and passes the fields through. An
unreadable crossing (a coordinate out of range included), or more than 50 of
them, drops the whole list, since a list one short understates the busy roads. A
road name or class over 255 characters, OSM's own limit, is left out. GraphHopper has no model for strict, so a `round_trip` fallback runs
plain and is never called strict. Every 200 to an unserved strict ask carries
`strictFallbackReason`: the sidecar's, or `unavailable` when the sidecar was not
configured, not reachable, did not answer within 8 s, or was too old to give
one.

### Strict quiet mode, the quiet network and the shorter loop — BUILT (2026-12-22, sidecar + server route)

The "Reachable quiet-network length" line of issue #1646,
[decisions § 3175](../architecture/decisions.md). Synthetic graphs only, not yet
a real extract. The web page shows it since 2026-12-23
([§ Strict quiet mode on the web page](#strict-quiet-mode-on-the-web-page--built-2026-12-23-web)); the phone offers the shorter loop but does not show the quiet-network length ([§ Phone](#phone-generate-through-the-server--built-2026-12-23-mobile)).

| Field | When | Meaning |
|---|---|---|
| `quietNetworkM` | strict asked for, served or not | metres of quiet street and path a strict run from the start can use and come home from, each map segment once. Includes dead ends. **Not a possible loop length.** `0` when no quiet street touches the start. Absent when there was no time to measure it. |
| `quietNetworkCapped` | with it, when true | the measurement stopped at 200 km: the network is **at least** that long |
| `largestQuietLoop` | strict not served, and a shorter strict loop was found | its own `coordinates`, `distanceM`, `areaEfficiency`, `crossings[]`, `runOnceShare`, `turnArounds`, `padding` when it has any, and `shortfallM`, how far it falls short of the ask |

- **What "reachable" means under the cap.** A street counts when some run from
  the start can use it and come home inside the cap of 2, so it is at most one
  crossing from the start: over and back is two. A street two crossings out can
  be reached, but not returned from, unless another way round makes it one
  crossing from the other side, in which case it counts. While the
  200 km cap is not hit, every street a strict loop runs is in the measured set;
  past it the set is only the nearest 200 km.
- **It is not a possible loop length, and a page must not present it as one.** A
  dead end counts, though only an out-and-back can use it, so a neighbourhood of
  cul-de-sacs measures long and loops short. A sidewalk mapped separately from
  its street counts as well as the street. `largestQuietLoop.distanceM` is the
  length to show as a loop.
- **It does not depend on the distance asked for.** It is a flood outward from
  the start, nearest streets first, that stops at 200 km of street, twice the
  longest loop the sidecar accepts. Memory follows the length measured, not the
  size of the map. On a synthetic 1.4 M node lattice with 25 m blocks, reaching
  the cap took 3 ms and 1.5 MB.
- **An out-of-time measurement is left out**, not sent part-done, because it
  would read as a small network.
- **The shorter loop is an offer, not the answer.** The top-level loop is still
  the unpreferenced one, and `strictFallbackReason` still says which rule it
  relaxes. `largestQuietLoop` keeps every strict rule and sits in its own object
  so that nothing can take it for the distance asked for.
- **"Largest" means the longest found.** The search that missed samples only the
  far edge of a small neighbourhood, mostly dead ends, so up to eight more
  strict searches aim at 0.7 of the length before, starting from the smaller of
  the ask and the network, and stop once a loop as long as the next aim is in
  hand. A finer pass then starts again from the top at 0.9 of the length before,
  down to the best loop in hand, inside half of the time left. Measured on 500
  random synthetic towns (464 asks), against what the same mode serves when asked
  for less in steps of 3%, mid-street turn-arounds cut from both: offers more
  than 5% short went from 38 of 261 to 12 of 199 with the finer pass and padding.
  Against the served length as reported, turn-arounds left in, it was 65 of 199;
  since 2026-12-24 no served loop has one, so that second comparison is gone.
  The far-point search can still miss longer loops, and the via-point search on
  the issue is what would improve that.
- **A quiet loop longer than the ask is not offered.** When the only one is
  longer, the field is absent.
- **Budget.** The measurement, the shorter searches, the padding and the search
  for the reason share the 5 s limit above, in that order, so `undetermined` can be
  a little more common than it was. If a shorter search turns up a loop within
  15% of the ask, that loop is served as strict.

**Server route.** The fields pass through for a `quiet_strict` ask only.
`largestQuietLoop` is dropped unless every coordinate is readable, the line ends
within 5 m of where it starts, and `distanceM + shortfallM` is the distance asked
for, to a metre; its crossing list follows the same rule as a served loop's. A
`quietNetworkM` above 200 km is dropped, and a cap flag that cannot be read counts
as set. The fields come through beside a `round_trip` loop too, and on a 422,
where there is no loop of the asked length to serve: its `error` and status are
unchanged, and `strictFallbackReason`, the network fields and `largestQuietLoop`
sit beside them. A 422 to any other ask is as it was.

### Strict quiet mode, spur padding — BUILT (2026-12-22, sidecar + server route)

The "Strict padding" line of issue #1646,
[decisions § 3180](../architecture/decisions.md), `internal/graph/padding.go`.
Synthetic graphs only.

When no strict loop is within 15% of the ask, the shorter ones are lengthened with
dead-end spurs: out to the end of a street and back. One that lands in the band is
served as strict. A loop in the band is never padded.

- **A turn-around is only ever at a street's end**: a node with one public way in
  or out. A private or service road carrying on from it does not make it a
  through street. A busy road does: the runner would be turning at its kerb. An
  out-and-back that the search itself left turning mid-street is cut off every
  candidate before it is measured against the band, so **no loop served as
  strict or offered in `largestQuietLoop` turns round mid-street** (since
  2026-12-24, next section). `turnArounds` counts dead ends only.
- **Every strict rule holds.** Spurs use quiet streets the loop does not touch,
  one per branch off it, so no street is run more than out and back. A busy road
  on the way to the end is crossed twice, and leaving the loop at a junction on a
  busy road costs one crossing more. The padded loop is recounted from its path.
- **Which spurs**: a bounded subset sum. Nearest the target in steps of 50 m
  (the closeness the hand-built routes were padded to), then fewest spurs, so
  longest, then nearest outright. At most 12, what the longest hand-built route
  took. Any length of spur is allowed.
- **At least half the distance is run once.** The issue sets no limit; its
  hand-built half marathon kept 58%, and under half it is more out-and-back than
  loop. Up to eight shorter loops are padded, and the one served has the highest
  run-once share less 0.01 a turn-around.
- **When padding cannot reach the band**, the offer in `largestQuietLoop` is
  padded instead, if that makes it more than 5% longer.
- **`areaEfficiency` is of the loop as run**, so padding lowers it. The 0.12 floor
  is applied to the loop before padding.

| Field | When | Meaning |
|---|---|---|
| `padding` | on a padded loop, beside `turnArounds`: at the top level when it is served, inside `largestQuietLoop` when it is offered | `{ "spurs", "runTwiceM" }` for the whole loop: dead ends run to and back (equal to `turnArounds`), and metres of street run twice, a shared way out and home included |

The server route passes `padding` on when it agrees with `turnArounds` and, to a
metre, with `runOnceShare`. Otherwise it is `null`: padded, by an unknown amount.
A page must say a loop is padded in either case.

A street that ends in a loop (a mapped turning circle) is not a dead end here, as
nobody turns round on it, so padding does not use it.

**For the page.** The three-way choice for a loop-poor start is the intended UI:
"the longest quiet loop we found is X km" from `largestQuietLoop.distanceM`, drawn
from its own `coordinates`, with no second request. `largestLoopM` is not a
substitute: it comes from the unpreferenced search and may run along busy roads.

### Strict quiet mode, no mid-street turn-around in any served loop — BUILT (2026-12-24, sidecar)

Closes the "Strict padding" line of issue #1646: the part § 3180 left open,
[decisions § 3286](../architecture/decisions.md), `searchStrict` in
`internal/graph/strict.go`. Synthetic graphs only.

Until now a loop the first search found in the band was served as found, and
the far-point search leaves an out-and-back along a through street whenever its
far point is mid-street and the way home starts back along it. Now every
candidate is cut back to where such a stretch left the loop before anything is
measured, in the first search as well as the later ones:

1. A cut loop still in the band is served, unpadded.
2. Otherwise the cut loops are short loops like any other: the shorter and finer
   searches run, then padding, which may send the loop to real dead ends instead.
3. Otherwise the ask is unserved, with the plain loop, `strictFallbackReason`
   and `largestQuietLoop` as before. There is no new reason token. `distance`
   now reads "no quiet loop near the length that keeps every rule, this one
   included", and `crossing_cap` is only given when lifting the cap finds a loop
   in the band that does not turn round mid-street either.

**Which limits apply to strict padding, and why.** None of the soft
`cul_de_sac` mode's caps do (4 stubs, 250 m one way, 20% of the target, stop at
the target, 64-node probe): they exist to keep a soft loop from becoming an
out-and-back by accident, and strict mode has its own rule for that. Strict
padding is bound by:

| Limit | Value | Why |
|---|---|---|
| Turn only at a street's end | always | the rule this line is about |
| Quiet streets only, none the loop or another spur uses | always | a busy or private road is never run along; no street more than out and back |
| Busy-road crossings | 2 for the whole loop, a spur's counted both ways | the mode's cap; a spur is part of the loop |
| Share run once | at least half | replaces the 20% cap: any number and length of dead ends, while it is still more loop than out-and-back |
| Dead ends | at most 12 | what the longest hand-built route took |
| Length | within 15% of the ask, nearest in 50 m steps, then fewest dead ends | the mode's band, where soft mode stops at the target |
| Work | 8 loops, 256 branches, 32 dead ends a branch, 2000 subset-sum steps, inside the 5 s budget | bounds on time, not on the route |

**What it costs.** On 1,334 strict asks of random synthetic towns, 480 were
served by the first search before, 115 of them with a mid-street turn-around.
Of those 115: 39 are served a loop without one, 18 a padded loop, and 58 are no
longer served as strict and get the reason and the shorter offer instead. The
towns are lattices with few dead ends, so padding has little to work with; a
suburb has more. A lattice ask the search used to answer with "a block and 200 m
up the street and back" is the typical loss, and a clean loop of that length
often exists that the far-point search does not find. The via-point search on
the issue is what would find it.

Tests: `TestNoStrictLoopTurnsRoundMidStreet` (every served loop over 1,500 random
asks), `TestPaddingChoosesOnlyRealDeadEnds` (a table on one known ring: reaches
the target, nearer subset wins, a loop that fits gains nothing, no turn half way
down a street, and a dead end that is a busy road, private, reached only along a
busy road, or stops at a busy road's kerb is never used),
`TestALoopThatFitsIsNeverPadded`.

**For the page and the phone: nothing to change.** The fields and tokens are the
same. More strict asks come back unserved with `largestQuietLoop`, which both
already show.

### Via-point search, first when switched on — BUILT, off by default (2026-12-31, sidecar)

[Decisions § 3664](../architecture/decisions.md), issue #1646. With
`GRAPH_CYCLE_VIA_POINT=on`, a `quiet_strict` ask runs the via-point search
(`internal/graph/viapoint.go`) first. When that has a loop within 5% of the
length asked for, padding included, its best is served and nothing else runs.
Otherwise the far-point search, the searches for a shorter loop and the padding
run too, and one function picks from all of it (`strictOrder`,
`internal/graph/judge.go`). Only when no strict loop fits is the plain loop looked
for, and it is served with the reason and the shorter loop as before
(`searchViaPointFirst`, `internal/graph/strict_via.go`). Unset,
the answers are the ones served before it: `strict_pin_test.go` holds 27
synthetic asks to a digest taken from the code before the change.

**The rule** (the owner's), over loops that already keep every strict rule and
the 15% band:

1. A loop within 5% of the length asked for, the edge included, beats one that
   is not.
2. Among those within 5%, the highest share run once wins.
3. When none is within 5%, the nearest to the length wins.
4. What is still level goes to the other of those two, then fewer crossings,
   fewer turn-arounds, the rounder loop, and last the path itself, so the pick
   does not depend on the order loops were found in.

**Padding.** Unless a loop within 5% runs no street twice, the short loops of
both searches (the eight with the most street run once) are padded with
dead-end spurs and judged with the rest. The spur floor on shape applies to
every loop before padding, whichever search made it. The spike below did not
apply it to its own, which is why it served more loop-poor asks than this does.

**Not guaranteed:** the switch can serve a loop a little worse by the rule than
the far-point search would have, when the via-point one is within 5% and the
other was never asked, or when the other's padding would have started from the
searches for a shorter loop. That happened on 2 of 270 synthetic asks at 1,000
tries, and no ask served with the switch off was lost.

**Bounds.** The via-point search gets `GRAPH_CYCLE_VIA_POINT_TRIES` tries (1,000)
and `GRAPH_CYCLE_VIA_POINT_BUDGET_MS` (1,000) of clock. Tries may use two thirds
of it and padding has the rest; padding the far-point loops, when that search
runs, gets the same again. The clock is checked inside every leg, and a leg cut short is dropped; what was
found by then is judged. The seed is fixed, so an ask gets the same loop each time
unless the clock cuts it short. A setting the service does not recognise leaves
the search off and logs an error.

**No ask outlasts the web route,** which gives up on the sidecar at 8 s. Every
strict search stops 2.5 s into the request and the plain one at 7 s, and a strict
search cut short gives what it had. A plain search cut short serves its best only
when that is in the 15% band. With a loop of some other length, or none, the
answer is a 503 and the web route falls back: where a search had got to is neither
"no loop here" nor the nearest one there is.

**The reason** is `distance` only when every strict search and the padding ran to
its end. If the clock stopped any of them, the via-point tries included, it is
`undetermined`; a crossing cap that lifting it proves to be in the way still
stands, unless the far-point search was itself cut. The same holds with the switch
off, at that path's own 5 s limit, and is the one thing about it that changed.

**Memory.** At most `GRAPH_CYCLE_VIA_POINT_CONCURRENT` asks (2) run their strict
searches at once. One that gets no slot inside its 2.5 s goes to the plain loop
with `undetermined`. The via-point search takes in at most 500,000 map nodes round
the start, nearest first. A lattice with a junction at every node, the worst case,
peaked at about 260 MB there and held 109 MB. The plain search is not limited by
either.

With the switch off there is no such limit, and the loops and times are the old
ones.

**Speed.** Plain nodes between two junctions are folded into one edge and each leg
is aimed at its end (A*), so the search works on junctions rather than on every
bend in a street.

**What can be seen.** Each strict ask with the switch on logs `strict search` with
`generator` (`far_point`, `via_point` or `none`), `far_point_run`, `tries`,
`via_point_ms`, `out_of_time` (the tries), `far_point_out_of_time`,
`plain_out_of_time`, `no_slot`, `reason` and `answered`, a refused ask included. Nothing in it says where or how far. The response has no new field.

**Measured on Virginia** (2026-12-31, Apple M3 Pro, 36 GB, Go 1.27.5;
`cmd/measure_strict`, 1,000 tries, 1,000 ms budget). 40 random residential starts,
20 each from seeds 2 and 3, run as two processes side by side on a busy machine
(load 12 to 32), so read the times as high. Another 70 starts drawn were passed
over for having under 25 km of quiet street in reach, so "served" is not a rate
for the whole state. Time columns give seed 2 / seed 3.

| km | Search | Served strict, of 40 | Plain loop instead | Within 5% | p50 ms | p95 ms | Worst ms | Far-point run | Plain search cut |
|---|---|---|---|---|---|---|---|---|---|
| 10 | switch off | 20 | 18 | 9 | 141 / 401 | 788 / 1,452 | 918 / 2,501 | 40 | no limit |
| 10 | via-point alone | 20 | | 19 | 56 / 38 | 441 / 677 | 680 / 740 | 0 | |
| 10 | switch on | 21 | 17 | 19 | 195 / 508 | 683 / 1,507 | 794 / 3,358 | 21 | 0 |
| 21.1 | switch off | 9 | 30 | 6 | 1,088 / 1,854 | 5,778 / 6,169 | 9,086 / 6,994 | 40 | no limit |
| 21.1 | via-point alone | 14 | | 12 | 96 / 91 | 674 / 673 | 753 / 734 | 0 | |
| 21.1 | switch on | 14 | 25 | 12 | 709 / 1,487 | 7,001 / 7,001 | 7,001 / 7,001 | 28 | 5 |

| km | Search | Median distance off | Run once | Crossings |
|---|---|---|---|---|
| 10 | switch off | 5.22% / 7.85% | 0.764 / 0.764 | 0.77 / 1.14 |
| 10 | switch on | 0.98% / 1.18% | 0.771 / 0.816 | 0.64 / 0.86 |
| 21.1 | switch off | 5.13% / 0.08% | 0.781 / 0.632 | 0.00 / 0.00 |
| 21.1 | switch on | 1.14% / 3.46% | 0.750 / 0.761 | 0.56 / 0.80 |

- **Measured before three later changes,** and not run again as the extract is
  gone. The five 21.1 km asks and two 42.2 km ones whose plain search was cut were
  served what it had; one outside the 15% band is now a 503, so "Plain loop
  instead" with the switch on is at most the figure shown. Some reasons are now
  `undetermined`. The 500,000-node limit could only touch a start with more quiet
  streets than that in reach, which was not recorded. The asks ran one at a time,
  so the slot limit changes nothing here.
- **The limit holds.** No ask took over 7.0 s, and every ask that got a loop with
  the switch off got one with it on. At 42.2 km (10 starts, seed 2) the worst was
  7.0 s against 19.3 s with the switch off, 3 strict against 1, and all 10 got a
  loop. No far-point search was cut.
- **The plain search is the slow part, not the far-point one.** Timed alone on the
  20 starts of seed 2 at 21.1 km, the far-point search took 16 ms at the median
  and 174 ms at worst; the plain search took 859 ms and 8.0 s. With the switch off
  the plain search runs before the searches for a shorter loop and the padding, so
  it eats their 5 s. That is why the served count with the switch off moves
  with the load on the machine (9 to 11 of 40 at 21.1 km over three runs), and why
  strict work now comes first.
- **Why via-point goes first.** With its loops judged after the far-point ones (56
  starts, seeds 1 to 3, 1,000 tries, 1,500 ms) half marathons served were 12 with
  the switch off, 17 from the via-point search alone and 16 from both. Alone it
  finds more loops within 5%, and when it does nothing else has to run.
- **1,000 tries:** against 200 in those runs, via-point alone served 31 of 56
  against 28 at 10 km and 17 against 14 at 21.1 km, for tens of milliseconds more
  at the median. **1,000 ms:** against 1,500 on these 40 starts it lost one 10 km
  loop from the via-point search alone, which the far-point search then found.
- The far-point search and what follows it added one served loop in 80 asks (10
  km, seed 3), and the 10 km median went up by 54 to 107 ms.
- **Graph:** 431 MB extract, 14.45 M nodes, 29.9 M directed edges, built in 22 to
  37 s. About 3.9 to 4.1 GB resident as the build ends, of which 771 MB is live
  heap; the rest is the build's garbage, and the searches did not raise the peak.
  `fly.toml` gives the machine 4 GB, which is no margin for this extract.

The command prints no coordinates unless given `-print-starts`, and stops asking
after `-max-time` (4 minutes):

```bash
cd apps/graph_cycle
go run ./cmd/measure_strict -pbf data/region.osm.pbf -tries 1000 -starts 20 -seed 2
```

**Synthetic comparison,** the same 90 asks a kind of town as the spike below,
1,000 tries, no time budget (`go test ./internal/graph -run AgainstTheFar -v
-spike.asks=90 -spike.tries=1000`):

| Town | Search | Served, of 90 | Run once | Crossings | Dead-end turns | Distance off | Mean ms | Worst ms |
|---|---|---|---|---|---|---|---|---|
| Dense grid | switch off | 65 | 0.979 | 1.54 | 0.05 | 8.86% | 7.0 | 51.5 |
| Dense grid | switch on | 77 | 0.989 | 1.40 | 0.01 | 1.52% | 85.7 | 238.7 |
| Medium suburb | switch off | 79 | 0.865 | 1.52 | 0.73 | 7.24% | 4.9 | 18.0 |
| Medium suburb | switch on | 82 | 0.907 | 1.49 | 0.59 | 1.49% | 50.7 | 176.8 |
| Loop-poor | switch off | 61 | 0.745 | 1.21 | 0.62 | 6.42% | 5.8 | 73.1 |
| Loop-poor | switch on | 68 | 0.762 | 1.21 | 0.59 | 2.47% | 17.7 | 110.2 |

Means are over the asks each row served.

### Via-point search — the spike (2026-12-25, sidecar)

> Kept as the record of why the search was adopted. `SearchViaPointSpike` is
> gone: the search is now the one described above.

The "Spike: port the via-point search and spur padding" line of issue #1646,
[decisions § 3329](../architecture/decisions.md),
`SearchViaPointSpike` in `internal/graph/viapoint.go`. **Nothing the service
serves calls it**: `/cycle` and `SearchCycle` are unchanged. Synthetic towns
only, no map extract.

**What it is.** The issue's hand-built method on the sidecar's graph: route
start → random junctions → start over quiet streets only, where a street
already run costs `1 + 3 × uses`, leaving a via point by the street the run
arrived on costs ×6, and stepping onto a busy road's node adds 1,500 m. Keep
the tries that hold every strict rule; prefer one between the ask and 40 m
over; score by run-once share less 0.01 a dead-end turn.

**What was ported from where, and what could not be.**

| Piece | Source | In the spike |
|---|---|---|
| Via-point search | the issue's description only. There is no TypeScript via-point search: `apps/web/src/lib/routes/generate/` holds the sidecar client, the GraphHopper fallback and the selection. The scripts the method came from are not in this repo and were not read | written from the description; its costs, the 40 m window, the crossing cap and the score are the issue's numbers |
| Number of via points | the issue says only "grows with distance" | the spike's own: 1 to `2 + target / 4 km`, at most 6 |
| Spur padding, strict form | already Go in the sidecar (`padLoops`, § 3180 and § 3286) | reused as it is, so up to 12 dead ends to within the 15% band, not the method's "1 to 3 spurs to within 50 m of a base 150 to 1,200 m short" |
| A try that turns round mid-street | the method discards it | the turn is cut off (`trimUTurns`) and the try judged at its new length, as the served search does |
| Where via points are drawn | the method: anywhere on the quiet component | quiet streets no farther from the start than half the longest loop the band allows |
| Several seeds | the method ran several | one seed an ask |
| Routing calls | none needed: every leg is a Dijkstra on the sidecar's graph. No OSRM, no network | nothing stubbed |
| Allowed streets | the method's allow-list | it travels whatever `strictQuiet` allows on the graph it is given; not exercised with an allowed street |

No constant was copied from the TypeScript, so the spike adds no TS↔Go pair to
register.

**The comparison.** `TestViaPointAgainstTheFarPointSearch`, run with
`-spike.asks=90 -spike.tries=N`: for each kind of town, 90 strict asks (30 each
of 3, 5 and 10 km) put to both searches. The far-point row is `SearchCycle`
with `quiet_strict`, served only when `Applied` is strict, its own padding
included. Every loop either search serves is checked against the graph for
every strict rule.

The towns are **synthetic**, as the repo holds no street-graph fixture of real
streets: a 28 × 28 jittered lattice, a share of its streets missing and a share
of its rows and columns busy. Dense grid: 120 m blocks, 3% missing, 8% busy.
Medium suburb: 150 m, 25% missing, 15% busy. Loop-poor: 150 m, 45% missing, 10%
busy. A start whose quiet network is shorter than the ask is drawn again, so the
table says nothing about how often a start has no chance.

| Town | Search | Served, of 90 | Served by this search alone | Run once | Run once, asks both served | Crossings | Dead-end turns | Distance off | 0 to 40 m over |
|---|---|---|---|---|---|---|---|---|---|
| Dense grid | far-point (served today) | 65 | 0 | 0.979 | 0.979 | 1.54 | 0.05 | 8.86% | 2 |
| Dense grid | via-point, 200 tries | 75 | 10 | 0.981 | 0.979 | 1.17 | 0.05 | 3.61% | 44 |
| Dense grid | via-point, 2,000 tries | 81 | 16 | 0.985 | 0.990 | 1.38 | 0.01 | 2.04% | 64 |
| Medium suburb | far-point (served today) | 79 | 0 | 0.865 | 0.865 | 1.52 | 0.73 | 7.24% | 6 |
| Medium suburb | via-point, 200 tries | 83 | 4 | 0.835 | 0.840 | 1.54 | 0.92 | 2.15% | 41 |
| Medium suburb | via-point, 2,000 tries | 84 | 5 | 0.892 | 0.902 | 1.48 | 0.60 | 1.06% | 58 |
| Loop-poor | far-point (served today) | 61 | 1 | 0.745 | 0.749 | 1.21 | 0.62 | 6.42% | 6 |
| Loop-poor | via-point, 200 tries | 79 | 19 | 0.676 | 0.722 | 1.16 | 0.75 | 2.61% | 38 |
| Loop-poor | via-point, 2,000 tries | 81 | 21 | 0.687 | 0.743 | 1.16 | 0.46 | 2.73% | 49 |

How each figure is computed: **served** is asks answered with a loop keeping
every strict rule within 15% of the ask. **Run once** is the mean
`runOnceShare` (metres run once over metres run) over the asks that search
served; the next column is the same mean over only the asks both served, which
is the fair one, as the extra asks a search serves are the hard ones.
**Crossings** and **dead-end turns** are means a served loop. **Distance off**
is the mean of `|distance − ask| / ask` over served loops. **0 to 40 m over**
counts served loops in the issue's window.

**Latency.** `BenchmarkSpikeSearch`, 27 runs over 9 asks of each kind (3 each
of 3, 5 and 10 km), Go 1.27.5, Apple M3 Pro (12 cores), the via-point search single-threaded, while
other builds were running on the machine (load average about 17), so read them
as relative:

| Town | far-point | via-point, 200 tries | via-point, 2,000 tries |
|---|---|---|---|
| Dense grid | 7.4 ms | 18.7 ms | 185 ms |
| Medium suburb | 5.6 ms | 19.3 ms | 135 ms |
| Loop-poor | 11.3 ms | 6.2 ms | 49.6 ms |

The worst single ask in the comparison run was 425 ms (via-point, 2,000 tries,
medium suburb) against 84 ms for the far-point search (loop-poor). **Not
measured:** anything on a real extract. A town here is 784 nodes; the quiet
streets within 5.75 km of a real suburban start are many times that, every try
runs its legs over all of them, and the figures above do not say what that
costs.

**What it shows.**

- It serves asks the far-point search does not: 16, 5 and 21 more of 90 at
  2,000 tries, and 10, 4 and 19 at 200. The far-point search served one ask the
  via-point search did not at 2,000 tries (loop-poor).
- It lands much nearer the length asked for: about 1 to 4% off against 6 to 9%,
  and 38 to 64 of 90 loops in the 40 m window against 2 to 6.
- Run-once share on the asks both serve is level on the dense grid, and at 200
  tries lower on the suburb (0.840 against 0.865) and the loop-poor town (0.722
  against 0.749); at 2,000 tries it is higher on the suburb and still slightly
  lower on the loop-poor town. The spike takes a loop in the 40 m window ahead
  of a cleaner one farther off, which is the method's rule and the cost of it.
- Crossings are no worse, and the cap of 2 held on every loop.

**Recommendation: adopt in part.** Add it to `searchStrict` as a second
generator, not a replacement: the far-point search first, as now, then the
via-point search with a few hundred tries, both sets of candidates judged by
one function. The far-point search is the cheaper and sometimes the cleaner of
the two; the via-point search is what finds the loop when the first has none,
and what gets the length right. A production version would need:

- **One scoring function** for both generators (the issue's design asks for
  it), with the weight between "on the length asked" and "run once" chosen by
  the owner: the table shows the two pull apart on loop-poor starts.
- **A measurement on a real extract** before it is switched on, for latency and
  memory at 10 km and a half marathon, and a try count and time budget set from
  it. The search already stops on a cancelled context.
- **Nothing new on the wire.** A via-point loop is reported by the same
  `StrictReport`; the spike's `on_target` / `padded` / `in_band` label is for
  the comparison only.
- **Deploy, extract, DEM:** no change. It reads the graph the service already
  holds, and neither search uses elevation.
- **ODbL:** unchanged by this. A loop from either search is the same kind of
  result from the same data; whether stored routes are a Produced Work is
  still the open legal line of issue #1646, not settled here.

Tests: `TestViaPointFindsAKnownLoop` (the 1,200 m ring, on target),
`TestViaPointPadsAShortLoopToTheTarget` (ring plus a 200 m dead end to within
50 m of 1,600 m), `TestViaPointPaddedLoopsTurnOnlyAtStreetEnds`,
`TestViaPointFindsNothingOnADeadEndStreet`, `TestViaPointIsRepeatable`, and the
comparison itself at a small size on every run.

### Strict quiet mode, allowed streets — BUILT (2026-12-23, sidecar)

The worked example behind the mode needed one connector: a collector street,
busy by its class, that the runner was happy to use. `POST /cycle` now takes
`allowedStreets` beside `preference: "quiet_strict"` (decisions § 3254).

| Field | Where | Meaning |
|---|---|---|
| `allowedStreets` | request, optional | up to 3 street names, each 1 to 80 characters once trimmed. Absent, `null` or `[]` means none. More than 3, a non-string, or a blank or over-long name is a 400 under any preference. A well-formed list is ignored unless the preference is `quiet_strict` |
| `allowedStreetsUsed` | strict loop served, and the request sent at least one name | the allowed names the loop travels, spelled as the request spelled them, each once, in running order. `[]` when it travels none. Omitted when no name was sent, under another preference, and when strict was not served |
| `allowedStreetsNotFound` | `quiet_strict` asked for with at least one name, served or not | the allowed names the map could not place, spelled as the request spelled them. `[]` when every name was found. Omitted when no name was sent and under another preference |

- **Matching.** A name allows the busy roads whose map name (or `ref`, for a
  road with no name) equals it after trimming, lower-casing and collapsing runs
  of whitespace. The whole name must match; there is no substring or
  abbreviation match, so `Elm St` does not allow `Elm Street`. Every busy road
  with that name in the extract is allowed, not only the nearest.
- **What allowing does.** For that request the street is a quiet street in every
  strict rule. The loop may run along it. Running along it, turning on or off
  it, or going straight over it spends no crossing. It counts in
  `preferenceShare`, `quietNetworkM` and `largestQuietLoop`, and a start that
  only it touches is a quiet start.
- **What it does not do.** Every other busy road is as before: never travelled,
  and a step through one of its nodes is a crossing, listed in `crossings[]` and
  held to the cap of 2, whether the runner is on a quiet street or an allowed
  one. A barred road (private, a car park aisle) stays barred under any name.
- **Not found.** A name is not found when no busy road carries it, or when none
  that does is on the quiet network measured from the start. The second test
  applies only when the network was measured whole. When it stopped at its
  200 km cap, when the start is on no quiet street, or when there was no time to
  measure, only names the extract lacks altogether are listed. A quiet street
  named in the list matches no busy road and is listed too. A missing field
  means the list was not read, never that nothing was found.
- **A crossing made from an allowed street** takes its `roadName` and
  `roadClass` from the busiest road at the node that is not allowed. Its
  `control` is the mapped signal or all-way stop where differently named busy
  roads meet. Wherever an allowed street meets the node, markings are not claimed
  and read `none_mapped`, because the mapped crosswalk may be the one over the
  allowed street; this is decided per request, so with nothing allowed there the
  marking stands. Those junctions cost
  10 bytes each in the crossing table; the total on a real extract is unmeasured.
- **Cost.** One 9-byte row per busy directed edge, built in the same pass. A
  request that allows a street searches a shallow copy of the graph that shares
  every slice, so the graph stays immutable and nothing is copied per request.

Tested on synthetic graphs only, not on a real map extract. The web server
route and page send and show it (the web section, decisions § 3255); the phone
does not yet.

### Phone: generate through the server — BUILT (2026-12-23, mobile)

The "Phone" line of issue #1646, [decisions § 3256](../architecture/decisions.md).
Widget and unit tests only; not run on a device or against a live server.

The phone's route builder (`route_builder_screen.dart`, "Generate loop" in the
toolbar overflow) now asks `POST /api/routes/generate` first and keeps the
on-device loop (four scaffold points through OSRM, `route_loop.dart`) as the
fallback underneath it. `route_generate_client.dart` is the network glue: the
same body as the web page (`start`, `targetDistanceM`, optional `preference`),
the session token in `x-supabase-authorization`, the payload hash CloudFront
needs, and one 25 s bound on the whole call. The server route was not changed.

- **The choice.** The distance dialog carries one single-choice row: no
  preference, quieter roads (`quiet`), scenic, dead-end streets (`cul_de_sac`)
  and quiet streets only (`quiet_strict`), as the web page offers. With quiet
  streets only picked, the dialog also takes up to three busier streets the loop
  may run along (`allowedStreets`), and the notice says which were used, not
  found, not needed or not taken into account, in web's words. The dialog opens
  on the last ask made on that screen ([decisions § 3414](../architecture/decisions.md)).
- **A served loop** is drawn as the server sent it, with four pins sampled from
  it (`selectLoopAnchors`), so it is not routed again through OSRM. Moving a pin
  afterwards re-routes through OSRM as any edit does, and clears the notice
  below because it no longer describes the line.
- **A quiet-streets loop the server vouches for** (`preferenceApplied` is
  `quiet_strict` and there is no `strictFallbackReason`) shows a notice under
  the map: how many busy roads it crosses, then one line per crossing with the
  road's name and its control. `none_mapped` reads "no signal or crossing on the
  map", never "none". Absent `crossings` reads "not known".
- **A quiet-streets ask that was not served** shows why, in the runner's words,
  beside whatever loop is on the map: no quiet street at the start
  (`start_not_quiet`), too many busy-road crossings (`crossing_cap`), no quiet
  loop near the distance (`distance`), or not checked (`undetermined`,
  `unavailable`, and any reason a later server adds). Each says the loop "may
  run along busy roads". When `largestQuietLoop` is present a button offers it
  by its own distance, and one tap replaces the loop with it and shows its
  crossings; without one the notice says how much quiet street the start reaches
  (`quietNetworkM`). On a 422 the map gets the on-device loop and the same notice.
- **A served loop outside the accept band** says what was asked for and what it
  is, and offers `largestLoopM` as "Try a longer loop", asked for from the same
  start. An unserved strict ask gives its reason instead of that sentence, and
  offers the longer loop only when there is no quiet loop to offer.
- **Every such choice also has** a close button (keep this loop, which leaves
  the busy-road warning up) and "Try a different start", which keeps the loop on
  the map, asks for the map to be moved, and puts Generate loop in the notice.
- **Crossings are on the map** as square badges, the same badge as their line in
  the notice. A tap on a badge says its line; a tap on a line moves the map to it.
- **A soft preference the server could not follow** (no matching
  `preferenceApplied`) says so in the notice.
- **Basics always work.** Signed out, not Pro (403), rate limited, an engine
  that is unconfigured or down, a timeout, no network, or a body the phone
  cannot read: the call is caught and logged in its own `try`, and the
  on-device loop is tried. With no network that finds no road either, so the
  route on the map stays and a banner says so. If a preference was chosen, a
  banner says it could not be used. With no preference the fallback is silent.
- **Not Pro says so** ([decisions § 3341](../architecture/decisions.md)). The
  403 `pro_required` is the one refusal the phone names. The loop is still
  built on the phone; under the map the notice then carries web's own sentence
  (`routeBuilderLoopProUpsell`, the wording of `routeNew.generateProUpsell`)
  beside the See Pro link every phone upsell uses (`ProUpsellLink`), and, when
  a preference was chosen, the line that it could not be used in place of the
  banner. As on web, it shows only when the deploy advertises the perk
  (`route_gen` in `/app-capabilities.json`, read after the refusal); an
  unreadable manifest or a perk that is off leaves the fallback as above. Any
  other 403 is an ordinary failure.
- **The dialog's sentence** says only that the loop starts and ends at the
  centre of the map, which holds whichever generator answers.
- **A padded loop says so.** A served quiet-streets loop, or the offered shorter
  one, that carries `padding` adds one sentence about the out-and-back stretches.
  A served loop with `turnArounds` counts the dead ends instead, and one that
  runs 100 m or more of street twice (from `runOnceShare`) says how much.
- **An edit withdraws the notice.** Moving, adding or removing a pin, Undo, or a
  drawing clears it, because it no longer describes the line.
- **A loop on its way can be stopped** (web's rule, [decisions § 3665](../architecture/decisions.md)).
  "Cancel generating…" takes the status line's place in the panel under the map
  while the server or the phone works, and closes the request. The route on the map is not touched
  until a loop is ready, so Cancel, or an ask that finds no road ("Couldn't
  generate a … loop here"), leaves it whole, its notice and offers included.
  When the server had refused a quiet-streets ask with a shorter quiet loop, that
  offer outlives the phone's own failure: the notice says the same sentence
  beside the offer, and Dismiss brings back what was said about the earlier route.
  Closing the notice that asks for another start brings it back too.
  Map taps, Undo, Clear, a drawing and the point list stay live: each stops the
  loop first, then acts on the earlier route, and Generate is on again at once.
  Changing Trail / Road / Straight stops it, and a banner says why. A late answer changes
  nothing. A runner who moves the map meanwhile keeps their view when the loop
  lands; Save waits.

### Strict quiet mode on the web page — BUILT (2026-12-23, web)

The web half of the "Web: the option, the crossings list, the wording, the
allow-a-street control" line of issue #1646,
[decisions § 3255](../architecture/decisions.md). Not yet tried against a real
map extract or a deployed sidecar; the Playwright spec mocks the endpoint.

- **An edit withdraws the panel.** Any change to the line after a quiet-streets
  result (a click, drag, undo, nudge, art draw, clear) removes the crossings list
  and the shorter-loop button, because they no longer describe the line.
- **Allowed streets that were not needed** read "This loop did not need the
  streets you allowed" (both lists present, the used one empty). A reply with
  neither list reads as not taken into account: an older service.
- **Loops only.** With a separate end point no request is made and the page
  says quiet streets works for loops only.

- **The option.** "Generate a route by distance" on `/routes/new` has a fifth
  radio in the existing single-choice preference group, "Quiet streets", directly
  under "Quiet roads". It sends `preference: "quiet_strict"`. The endpoint, the
  page's radios and the route assistant share one list, `ROUTE_PREFERENCES`; the
  assistant can set this choice since 2026-12-27 (decisions § 3499).
- **The allow-a-street control** shows only while "Quiet streets" is picked: a
  text field and an "Allow" button that build a list of at most 3 names, each
  removable. The request carries `allowedStreets` only for `quiet_strict` and
  only when at least one is named. The handler trims and validates the list (at
  most 3, 1 to 80 characters each) and answers 400 to a malformed one; it passes
  the list to the sidecar for `quiet_strict` only. A sidecar that refuses the
  field (deployed before it) is asked again for the strict loop without the list,
  and only then without the preference.
- **What the page says after a strict loop** (`route-strict-outcome`, a live
  region under the Generate button): "Busy-road crossings" and one line per
  crossing in running order, "High Street: traffic signal". The lines are
  lettered, and each crossing stands on the map as a square badge with its
  letter (decisions § 3530). Pressing a line moves the map to its badge; a badge
  is a button, so it takes the keyboard too, and pressing it focuses its line.
  `signal`, `stop`,
  `marked` and `none_mapped` read "traffic signal", "stop sign", "marked
  crossing" and "no signal, stop sign or marked crossing on the map"; a crossing
  with no `roadName` is "Unnamed road". `crossings: []` reads "This loop does not
  cross a busy road."; an absent or unreadable list reads "could not be listed",
  never "none". A loop with `turnArounds` says how many dead-end streets it runs
  to the end of and back; a padded one without the count says only that it runs
  out and back along dead ends. One that runs 100 m or more of street twice (from
  `runOnceShare`) says how much, as on the phone.
  `allowedStreetsUsed` and `allowedStreetsNotFound` are each listed by name; when
  streets were named and the answer carries neither field, the page says they
  could not be taken into account.
- **What the page says when strict was not served**: "No quiet-streets loop was
  made.", the rule from `strictFallbackReason` (`start_not_quiet`,
  `crossing_cap`, `distance`, `undetermined`, or `unavailable` when the strict
  search never answered, which includes the in-browser fallback), and, when a
  route is on the map, "The route shown may run along busy roads." Then the
  reachable quiet network (`quietNetworkM`, "at least" when capped), any allowed
  streets not found, and a button for `largestQuietLoop` showing its own
  distance. The button draws that loop from the coordinates already sent, with no
  second request, and the panel switches to that loop's crossings. A 422 to a
  strict ask is read for the same fields before the in-browser fallback runs.
- **Where the code is.** `apps/web/src/lib/routes/generate/strict_outcome.ts`
  reads the body into what the page shows, with the same parsers the handler
  uses; `RouteBuilder.svelte` reports it through `onstrictoutcome` and draws an
  offered loop with `drawGeneratedLoop`.

**Elevation-aware is deferred, for want of data, not want of code.** Neither
engine has terrain: GraphHopper is booted with no `graph.elevation.provider`
(`apps/job_worker/graphhopper/config.yml` lines 5 + 13–15, and
`apps/job_worker/deployment.md` § "No elevation" — the stock `foot_elevation.json`
profile wants SRTM tiles and the extra disk + RAM they cost), and the sidecar’s
own PBF parse keeps only `lat`/`lng` per node, because an OSM extract carries no
terrain to keep. A grade-weighted edge cost would therefore have nothing behind
it, and inventing a grade signal would be worse than not offering the preference.
The cost to unblock it is a **DEM as a deploy input** — an SRTM/Copernicus tile
set mounted on the sidecar’s Fly volume beside the PBF, sampled per node at build
time into a per-edge grade alongside the existing attribution byte, plus the disk
and RAM for it on both engines. Until that ships, `elevation` is not in the wire
vocabulary at all rather than accepted and ignored.

**Remaining effort:** the natural-language front-end that *sets* these
preferences from a plain-English request is its own proposal:
[ai_route_assistant.md](ai_route_assistant.md).
