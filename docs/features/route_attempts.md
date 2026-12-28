# After the run: attempts, bests and links on a saved route

One measure decides everything a finished run says about a saved route
(issue #1636 § 11, [decisions § 3011](../architecture/decisions.md)): whether a
linked run is an attempt at the route, the time over each of the route's
segments, and which saved route an unlinked run is offered.

## The measure

`routeCoverage(routePoints, track)` (web `apps/web/src/lib/routes/route_coverage.ts`,
Dart `packages/core_models/lib/src/route_coverage.dart`, a parity pair replaying
`fixtures/route_coverage_cases.json`) answers how much of the route's line the
run covered, in order.

- The run's line (the smoothed position where a fix carries one, without
  off-track fixes) is replayed through `RouteFollower`, the model that places
  a runner on a route while they record
  ([trail_navigation.md § Where the runner is](trail_navigation.md)). On the
  line means within 40 m (`ON_ROUTE_M`) and not held.
- A stretch of the route counts when two fixes in a row are on the line and
  their positions along it are no further apart than the ground between them
  plus 80 m (each fix may sit 40 m off the line). A jump along the line that
  the ground does not account for, which is what a shortcut or a detour that
  rejoins further on looks like, counts for nothing.
- Stretches run with the line and against it are kept apart. The coverage is
  the larger, as metres covered over the route's length, so a route run
  backwards is covered (the follower counts a reversed run down to the other
  end, § 3006), an out-and-back is not counted twice, and laps add nothing
  past the whole route.
- On a loop, a stretch run across the place the line starts and ends counts on
  both sides of it.
- A run of over 10 million fix-by-segment projections is read every nth fix;
  the ground between two fixes read is still measured over every fix between.

**An attempt is a run that reached both ends of its route and covered at least
75% of it** (`coversRoute`, `ROUTE_ATTEMPT_MIN_COVERAGE`). This is the
catalogue matcher's rule for a segment without drawn lines: both ends, and the
ground between them within `GLOBAL_SEGMENT_LENGTH_TOLERANCE` (0.25) of its
length. An attempt is ranked on the run's whole time, so a run that began part
of the way along or stopped short would beat every run that ran it all.

- *Reached* is within 40 m of the end.
- The 25% is for leaving the line round a closed path and rejoining it.
- A loop has one end, so there the question is whether the run came round: it
  may join anywhere, and every stretch of over 40 m it missed must be one it
  went on past. That refuses a run along the loop's last 300 m to the start
  that then stops 1 km short, though it was at both sides of the start.

| Run on a 5 km loop (*: on a 3 km route from one place to another) | Covered | Attempt |
|---|---|---|
| The whole loop, clean or with 4 m of GPS noise | 100% | yes |
| Stopped after 1.5 km | 30% | no |
| Watch started 500 m in* | 83% | no |
| Watch started 1.2 km in* | 60% | no |
| Stopped 300 m short* | 90% | no |
| Started 30 m in and stopped 30 m short* | 98% | yes |
| Watch started 500 m in, stopped at the loop's start | 90% | no |
| Joined 2 km round and ran one whole lap | 100% | yes |
| The last 300 m to the start, then 4 km of the lap | 86% | no |
| The last 300 m to the start, then the whole lap | 100% | yes |
| Left for a parallel street for 500 m | 89% | yes |
| Cut 1.1 km off across a corner | 78% | yes |
| Cut straight across the middle | 49% | no |
| The other way round | 100%, reversed | yes |
| A different loop sharing only one leg | 25% | no |
| Crossed the route once* | 0% | no |

These are `fixtures/route_coverage_cases.json`; each case states the share the
runner truly ran as bounds, and both suites hold the measure inside them.

## Who computes it

Tracks live in Storage, so the server scores them: the `segment-match` Edge
Function runs the web module (bundled by `scripts/gen_edge_segment_matcher.mjs`)
and writes `run_route_coverage` through `record_route_coverage`
([derived_state.md § run_route_coverage](../backend/derived_state.md)). A run is
scored when its track is uploaded or rewritten, when its link changes, and when
its route's line, segments, audience or owner's privacy zones change.

**Someone else's route is scored on the line the runner can see**, the one
`clip_route_for_viewer` gives them: without the ends that lie in the owner's
privacy zones. Coverage, both ends and segment times all read that line, and a
segment that begins or ends in the hidden part is not timed. Scored on the
whole line, anyone could link made-up tracks to a public route and find the
hidden end from which ones counted. The route's owner is scored on all of it.
When the owner's privacy zones or the route's audience change, the runs others
have on it are scored again, and a run whose runner can no longer see the route
loses its score and segment times while it keeps its link.

- **Attempts and bests.** `route_attempts(route)` returns the caller's linked
  runs with the verdict on each. The route comparison on run detail (web
  `RouteHistory.svelte`, phone `_buildRouteComparison`) ranks only attempts,
  through `qualifyingAttempts` (the `route_history` pair), and `head_to_head`'s
  route branch does the same. A run the server has not scored yet does not
  rank, with one exception: the run being looked at is judged on the device
  by the same measure when the device holds the track and the runner's own
  copy of the route. The phone draws no comparison while the verdicts cannot
  be read (offline).
- **Segment times.** `routeSliceEfforts`
  (`apps/web/src/lib/routes/route_slice_efforts.ts`, server only) times a slice
  between the moments the run passes its start and its end on the route line,
  and only when the run moved along all of it without leaving the line: a late
  start or a detour earns no time for a stretch not run. The fastest such pass
  is the effort, in the route's own direction only. `segment-match` is the one
  writer of `segment_efforts`; both run details only read them.
- **Segment times after a link.** The link queues the pass, so the run's
  Segments list (`RunSegmentEfforts.svelte`, `run_segment_efforts.dart`) asks
  `route_attempts` whether the run is `scored` on the route and reads its
  times after a yes: `record_route_coverage` writes the score and the times
  together. Until then it says it is checking, never that the run has no
  segment times. It asks every 30 seconds, six times at most, none while the
  page is hidden, then says it is taking a while and to open the run again
  later (decisions § 3515). It stops sooner, on the line below, when the
  server says no pass is on its way any more.
- **A linked run opened with no segment times** is asked about the same way
  (decisions § 3520, § 3541). Not `scored` means one of two things, and
  `run_timing_pass_pending` tells them apart: while a pass over the run is
  queued or running the list says it is checking, however old the run is.
  Otherwise, and always for a run with no track, it says the run hasn't been
  timed on this route's segments. "No segment efforts" is said only of a run
  the server scored. A failed read shows an error with Retry. Where the server
  cannot say (no function yet, or a track still to be uploaded) the list goes
  by `run_park_courses_scored`, which answers for the pass over the run's
  track, and by the clock, for at most a day after the run ended or reached
  the server.
- **Linking an unlinked run.** `route_link_candidates(track)` returns the
  caller's own routes whose line passes the track, with their lines, and
  `routesTheRunFits` keeps those the run covers as an attempt and is within 20%
  of in length. None: no suggestion. One: the one-tap link on run detail, and
  on the phone the link made when the recording is saved. Two or more: run
  detail asks "Which route was this?" and nothing is linked until the runner
  picks.

## What is not changed

- **A link is never removed.** A run that is no attempt keeps its `route_id`
  and stops ranking.
- **`routes.run_count`** still counts public linked runs: it is how often a
  route is used, not how often it was finished.
- **Park courses** keep their own, stricter rule
  ([park_courses.md](park_courses.md)): a course is timed from its drawn start
  box to its finish box, through every checkpoint in order, in one direction,
  with the physics check, because its times go on a public board. A saved
  route has no boxes or checkpoints and its bests are the runner's own, so it
  asks only that both ends were reached and most of the line covered. The two
  agree where they overlap: both read the run's line, and the 75% floor is the
  park matcher's own length tolerance. A run can be an attempt at a saved route and get no
  time on a park course drawn over the same ground.
- **Runs with no track** (a manual entry linked to a route) cannot be judged
  and do not rank.
