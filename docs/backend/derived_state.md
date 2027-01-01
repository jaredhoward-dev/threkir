# Derived state — the cache contract

Several columns and tables in the schema are **denormalised caches**: their
value is a function of other rows, maintained eagerly by a trigger so reads
don't recompute it. Each one is a "the cache must equal this query" invariant
that lives only in a trigger body — easy to break silently (the
`refresh_personal_records_for_user` function has already been clobbered twice by
bare-body `create or replace` rewrites; see [`apps/backend/CLAUDE.md` § Bare-body
trap](../../apps/backend/CLAUDE.md)).

This file is the registry of record for those caches: for each one, the
**authoritative recompute** (the query the cache must always equal), the
**trigger / writer** that maintains it, a **manual rebuild** command, and the
**pgtap** that pins it. When you touch a trigger that maintains one of these,
re-read its row here and confirm the recompute still holds — and never edit the
authoritative query in one place without the other.

F9 (audit-db-optimization) is the reason this file exists; it also flagged that
several of these had no written contract and one (`user_coach_usage`) had a
retention cron referenced in a comment that was never created.

---

## `personal_records`

- **What it caches:** per-user best efforts (fastest time per distance bracket,
  embedded best efforts within longer runs), de-duplicated against DNF runs.
- **Eligible sources:** `app`, `watch`, `strava`, `garmin`, `healthkit`,
  `healthconnect`, `parkrun`, `race` — every valid `runs.source` value. `parkrun`
  (weekly certified 5K) and `race` (chip-timed official results) were added by
  `20270424_001` (#378); before that both were silently excluded, so a fastest 5K
  run at parkrun never earned a PR. Nothing writes `parkrun` since the parkrun import was removed (decisions § 2467); the runs already imported still count. `achievement_tiers_met` (read by
  `award_achievements_for_user`) uses the identical source list so distance badges and PRs agree on what counts.
- **Eligible activity types:** the **run family** — every `runs.activity_type`
  except `cycle` (`20270514_001`). A bicycle covers a PR bracket at speeds no
  runner reaches, so before that migration a 5 km ride at 9:00 permanently
  displaced the runner's genuine 25:00 5K, and an 80 km ride earned the 50 km
  `distance_single` platinum badge. The rule is the client's, not a new one:
  `recap.ts` / `recap.dart` gate every "longest" / "fastest" claim on
  `isRunFamily = (activity_type ?? 'run') !== 'cycle'`. The split is deliberate
  — **`award_achievements_for_user` applies it to `distance_single` only**;
  `distance_lifetime` and the streak stay cross-modal, matching the same
  helper's cross-modal totals and the client `computeRunStreaks`, which is fed
  every activity type. Already-granted badges are not revoked by an ordinary
  edit (the awarder is insert-on-conflict-do-nothing). The one exception is the
  GPS distance recompute: when a write changes both `distance_m` and
  `metadata.distance_recomputed_at`, `revoke_unmet_distance_achievements`
  deletes the `distance_single` / `distance_lifetime` tiers the current runs no
  longer meet (`20270719000002`). Both it and the awarder read the earned set
  from `achievement_tiers_met`, which now holds this source list and the
  run-family split.
- **Authoritative recompute:** the body of `refresh_personal_records_for_user(p_user_id)`,
  whose candidates come from `private.personal_record_candidates(p_user_id)` since
  `20280302100000` (decisions § 3106; the Claude connector ranks the same
  candidates through `mcp_personal_records()`, so change the rule there only)
  — the cumulative result of the widened brackets (`20260528000002`),
  embedded-best efforts (`20260529000002`; read from the promoted
  `runs.fastest_*_s` columns since `20270325_001`), DNF exclusion
  (`20260530000001`), mile bracket (`20261021_001`), the auth guard
  (`20260904_001`), consolidated by `20261009_001`, the parkrun/race source
  widening (`20270424_001`), the positive-time filters (`20270706000003`), and
  the improvement hand-off (`20271104000002`, which changes no candidate), and
  the whole-run duration bound (`20271218000002`).
  The live body is the **latest** migration that
  touches the function — read it, don't reconstruct from the originals.
- **Every candidate time is positive** (`20270706000003`, decisions § 1078).
  `runs_duration_s_check` is `duration_s >= 0` on purpose — a run imported with
  a distance and no time is a row we store — and the whole-run branch had no
  positivity filter at all, so a zero-second run in a PR bracket became the
  FASTEST candidate for it and reached this cache, where
  `personal_records_best_time_s_check` refused it. That refusal happens inside
  an AFTER trigger on `runs`, so the 23514 failed the INSERT of the run:
  measured, an ordinary session could not save
  `(duration_s => 0, distance_m => 5000, source => 'app')` at all. The four
  embedded-best branches read `>= 0` and are tightened with it. The bound
  belongs here rather than on the column — not having run 5 km in zero seconds
  is a PR-eligibility rule, not a storage rule.
- **Every whole-run duration is inside the read-side bound** (`20271218000002`,
  decisions § 2464). The whole-run branch also requires
  `private.run_duration_in_bound(duration_s)` (`0 <= d < 864000`), so a run
  holding the #1300 repair's 864000 s placeholder is no candidate: alone in a
  bracket it would have been that bracket's PR at 240:00:00, and the cap,
  faster than the out-of-bound value it replaced, would have been logged as an
  improvement and notified for a run of the last seven days. The embedded-best
  branches read their own `fastest_*_s` columns and are unaffected.
- **A hand-logged run past the fastest plausible pace is no record**
  (`20280310110000`, decisions § 3114). The whole-run branch of
  `private.personal_record_candidates()` skips a
  `metadata.manual_entry` run that `private.run_pace_is_impossible()` finds
  faster than any person has gone that distance. The web and phone forms and the
  connector refuse such a run; this covers one from an older app build.
- **Maintained by:** statement-level AFTER INSERT/UPDATE/DELETE triggers on
  `runs` (`20270315_001`; per-row until then) calling the refresher once per
  statement per affected `user_id` from the transition tables — a bulk import
  of N runs costs one full recompute per chunk, not N. The UPDATE path only
  refreshes users whose `distance_m` / `duration_s` / `source` / `user_id` /
  `is_dnf` / `fastest_{5k,10k,half_marathon,marathon}_s` values actually
  changed (the old trigger's OF column list, moved in-function because
  transition tables forbid column lists; `metadata` left the watch list with
  the embedded-best promotion, `20270325_001`, and `activity_type` joined it
  with the run-family filter, `20270514_001` — a re-typed run changes what the
  authoritative query returns, so it has to re-derive), and refreshes both the
  old and new owner on a `user_id` change. The duration repair of issue #1300 § 5
  (`20271218000002` and the job_worker's `duration_repair`, [decisions
  § 2464](../architecture/decisions.md)) writes only `duration_s`, so both its
  cap and its track recompute re-derive through this path with no call of
  their own. `trigger_award_achievements_runs`
  watches `activity_type` for the same reason.
- **Improvement log + notification:** since `20271104000002` the refresher
  reads the user's bests before its DELETE and hands them to
  `private.record_personal_record_improvements` after its INSERT, which logs
  each bracket now strictly faster (or newly filled) in
  `personal_record_improvements` and raises one `personal_record` notification
  per run started in the last 7 days ([decisions § 2266](../architecture/decisions.md)),
  unless the run is an import filling a history (`private.run_is_news`, `20280817100300`).
  The comparison is against the cache as it stood, so the manual rebuild below,
  an unrelated edit and a repeated backfill record and raise nothing; a deleted
  PR run makes the cache slower, which is not an improvement. The log is
  unique on `(run_id, distance)`, so a run returning to the cache is not
  announced twice. A re-emission of the refresher must keep both the
  before-read and the hand-off. Pinned by `personal_record_notifications_test.sql`.
- **Manual rebuild:** `select refresh_personal_records_for_user(id) from auth.users;`
- **Pinned by:** `personal_records_cache_invariants_test.sql` (mutate a run, assert
  the cache matches the authoritative query), `personal_records_statement_trigger_test.sql`
  (multi-row statements refresh once per affected user and still land the
  authoritative result), `personal_records_run_family_test.sql` (a bike ride
  holds no PR and no single-run distance badge; a re-type re-derives the cache),
  `personal_records_positive_times_test.sql` (a zero-second run saves and sets
  nothing, a zero embedded best sets nothing, both with positive controls),
  plus the brackets / DNF / embedded / mile suites.
- **Trap:** this function is the canonical bare-body casualty. Any new migration
  that does `create or replace function refresh_personal_records_for_user` must
  patch the **latest** body, not rewrite from scratch.

## `routes.run_count`

- **What it caches:** how many *public* runs are matched to a route. Private
  runs are deliberately excluded so a public viewer can't infer that private
  activity occurred against a route (`20260716_001`).
- **Authoritative recompute:** `count(*) from runs where route_id = <route> and
  is_public = true and private.is_route_visible_to(route_id, user_id)`.
- **Maintained by:** `routes_run_count_trigger()` (AFTER INSERT/DELETE/UPDATE OF
  route_id on `runs`), gated on `is_public = true` + route visibility
  (`20260628_001` + `20260716_001`). Since `20270526_001` it calls
  `refresh_route_run_count(route_id)` for each affected route — the
  authoritative query above, run from scratch — instead of applying a ±1 delta.
  The delta form could not be made correct: it decided whether a decrement was
  owed by re-evaluating `is_route_visible_to` on the OLD row at trigger time,
  which reads the route's **current** visibility, not the visibility in force
  when the increment happened. A route that had since gone private answered
  "was never counted", so the run detached without giving the count back and
  the counter stayed permanently high with nothing to revisit it. That answer
  is not derivable from the row's own OLD image, so recompute is the only
  correct read.
- **Known drift (accepted):** the trigger fires on `route_id` change, not on an
  `is_public` flip, so a run toggled public↔private after creation does not
  re-count until its `route_id` is next touched (`20260716_001`); a flip on the
  *route* is likewise unwatched. Since the trigger recomputes rather than
  increments, that drift **heals** on the next `route_id` touch instead of
  compounding on top of a stale value. Audience sharing (`20270802000003`)
  adds more unwatched inputs to the same visibility test: a follow edge, a
  `route_shares` grant or the `audience_sharing` gate changing can admit or
  drop a runner without touching a run row. Same drift, same healing.
- **Manual rebuild:** `select refresh_route_run_count(id) from routes;` (batch it
  by id range on a populated database — `20270526_001`'s backfill is the worked
  form). A bare `count(*)` would overcount by including private runs and runs
  whose author cannot see the route, leaving the cache permanently above what
  the trigger maintains.
- **Client writes are discarded (`20270704000003`):** the column carried no lock,
  and the `popular` lens of `discoverable_routes_in_bbox` gates on
  `official OR featured OR run_count > 0` while `hidden_gems` excludes a route with any —
  so an author setting their own route's count promoted it into a map every
  viewer sees. `routes_freeze_managed_columns` discards a client's value, along
  with `is_featured` / `featured_at` and the three derived geometries.
- **Pinned by:** `routes_run_count_test.sql` (match, private-run exclusion, move
  between routes, delete, the went-private-then-detached decrement, the
  visibility gate, and the self-heal on the next touch — each asserted against
  the authoritative query, on a route the earlier assertions have not already
  skewed).

## `routes.geom_public`

- **What it caches:** the route's polyline **as a non-owner is allowed to see
  it** — the owner's privacy zones already clipped off (`20270509_001`). It
  exists so a public spatial predicate has zone-aware geometry to run against:
  `routes_within_box` is granted to `anon`, and running its `ST_Intersects`
  over the raw `geom` while returning the route id made it a membership oracle
  that traced the in-zone tail box by box (decisions §566). This is a privacy
  boundary, not a performance cache — a stale or missing value must never fall
  back to `geom`.
- **Authoritative recompute:** the LineString over
  `clip_track_for_user(routes.user_id, routes.waypoints)`, or `NULL` when that
  clip leaves fewer than two valid points. `privacy_aware_route_geom(waypoints,
  user_id)` **is** that query — it calls `clip_track_for_user` rather than
  re-implementing the zone walk, precisely so the cached geometry cannot drift
  away from what `clip_route_for_viewer` serves.
- **Consumers (read the cache, do NOT recompute):** `routes_within_box`, which
  fails closed on `geom_public is not null` with no `geom` fallback.
  `nearby_routes` is deliberately not a consumer — its predicate and ordering
  run on the zone-aware `start_point` (`20260925_001`).
- **Maintained by:** the same trigger pair as `start_point` —
  `routes_set_geom()` (BEFORE INSERT OR UPDATE OF waypoints on `routes`, folded
  into the existing `geom` trigger so the two columns can't be written by
  different paths) and `user_settings_recompute_route_start_points()` (AFTER
  UPDATE OF prefs on `user_settings`, short-circuited when `privacy_zones` is
  unchanged), which recomputes `start_point` and `geom_public` in one pass over
  the owner's routes. Both are SECURITY DEFINER.
- **Known drift (accepted):** the routes trigger watches `waypoints` only, so a
  `user_id` change would leave the value computed against the previous owner's
  zones. Routes never change hands today; the same assumption already underpins
  `start_point`.
- **Client writes are discarded (`20270704000003`):** that same `OF waypoints`
  watch meant a write touching only this column was never recomputed, so
  `update routes set geom_public = geom` from the route's own author stood —
  putting the in-zone tail back inside a box oracle `anon` may query.
  `routes_freeze_managed_columns` restores the previous value first and the
  derivation trigger then recomputes if `waypoints` really changed; it is named
  to sort ahead of `routes_geom_trigger`, so on INSERT it nulls the client's
  geometry and the derivation computes the real one.
- **Manual rebuild:** `update routes r set geom_public =
  privacy_aware_route_geom(r.waypoints, r.user_id) where r.geom is not null;`
  (batch it by id range on a populated database — `20270509_001`'s backfill is
  the worked form).
- **Pinned by:** `routes_within_box_geom_public_test.sql` — asserts the raw
  `geom` crosses the head box, that an anon `routes_within_box` sweep over that
  box returns nothing, that the out-of-zone body still answers, and that a
  later zone change re-clips routes saved before it.

## `gym_workouts.set_count` / `gym_workouts.volume_kg`

- **What it caches:** the number of sets in a workout and its total
  `sum(reps * weight_kg)`. Lets the `activities` view's lift branch read flat
  columns instead of two correlated subqueries per workout row (F7), and the
  `/gym` list render its per-row stats without fetching a single set
  (decisions §568 — it used to re-derive both from raw `gym_sets`).
- **Authoritative recompute:** for a workout `w`,
  `count(*)` and `sum(coalesce(reps,0) * coalesce(weight_kg,0))` over
  `gym_sets where workout_id = w.id` (0 when there are no sets).
- **Maintained by:** `gym_sets_maintain_totals()` (AFTER INSERT/UPDATE/DELETE on
  `gym_sets`), which calls `refresh_gym_workout_totals(workout_id)` for the
  affected workout(s). The refresh recomputes from scratch (not an increment) so
  a partial-update bug can't accumulate drift; an UPDATE that moves a set between
  workouts refreshes both. Migration `20261214_001`.
- **Manual rebuild:** `select refresh_gym_workout_totals(id) from gym_workouts;`
- **Client writes are discarded (`20270704000003`):** `gym_workouts_freeze_managed_columns`,
  for uniformity rather than for a measured exploit — after that migration no
  client writes a trigger-maintained cache anywhere in the schema, which is a
  rule that can be checked, where "these matter and those do not" is a judgement
  that has to be re-made every time a cache is added.
- **Pinned by:** `gym_workout_totals_test.sql` (insert/update/delete a set, assert
  both the columns and the view summary track the recompute) and
  `frozen_managed_columns_test.sql`.

## `gym_sets.exercise_key`

- **What it caches:** the exercise grouping key for one logged set —
  `normalise_exercise_name(exercise_name)`. Every RPC that groups a lifter's
  history (`gym_exercise_names`, `gym_exercise_records`,
  `gym_exercise_set_history`, `gym_exercise_set_history_batch`, `gym_exercise_sets`,
  `gym_workout_summaries`) folded the name once per `gym_sets` row inside its
  own scan until `20270706000002`; they read the column now. Measured on a
  15,000-set history the same aggregate went from 66-74 ms to 4.9-5.4 ms, and
  from 2,241 ms to 196 ms at 500,000 sets (decisions § 1076).
- **Authoritative recompute:**
  `public.normalise_exercise_name(exercise_name)`, and the validated CHECK
  `gym_sets_exercise_key_canonical` says so at the boundary rather than leaving
  it a claim. `gym_sets_exercise_key_len_chk` bounds it at the name's own 120,
  which the fold cannot exceed.
- **Maintained by:** `gym_sets_stamp_exercise_key()` (BEFORE INSERT OR UPDATE on
  `gym_sets`), migration `20270706000001`. Unqualified rather than
  `update of exercise_name`, so an UPDATE naming only the key is re-stamped
  instead of hitting a 23514 the client cannot act on.
- **Manual rebuild:**
  `update gym_sets set exercise_key = normalise_exercise_name(exercise_name)
  where exercise_key is distinct from normalise_exercise_name(exercise_name);`
  — batch it by primary-key range on a populated database
  (`migration_locks.md`), and keyset-paginate rather than re-running the
  predicate, which is O(n²/batch).
- **Client writes are discarded:** by the same trigger, and unconditionally —
  a client value is OVERWRITTEN, never refused. That used to be the difference
  from `gym_routine_exercises.exercise_key` and `exercises.name_key`, where the
  client stamped the key under a CHECK and an older Unicode case table could
  therefore produce a 23514 on a legitimate save (decisions § 830); since
  `20270711000001` all three columns are stamped the same way and the entry
  below records the other two (decisions § 1284). The trigger is not keyed on
  `current_user` as `20270704000003`'s freezes are: the value is a pure function
  of a column on the same row, so there is no writer, privileged or not, that
  should be allowed a different answer.
- **Pinned by:** `gym_sets_exercise_key_test.sql` (13 tests — the stamp on
  insert, on rename and on a key-only UPDATE, the empty key for a
  whitespace-only name, the `service_role` write, the five RPCs bucketing four
  spellings as one exercise, and a mutation that moves a stored key with the
  trigger and CHECK dropped, proving the RPCs read the column rather than
  re-folding the name).

## `gym_routine_exercises.exercise_key` / `exercises.name_key`

- **What it caches:** the same exercise grouping key as the entry above, on the
  two tables that PLAN rather than log — `normalise_exercise_name(exercise_name)`
  binds a routine's planned exercise to the sets a lifter logs, and
  `normalise_exercise_name(name)` is what the two partial unique indexes on
  `exercises` make a custom catalogue entry unique by. Unlike `gym_sets`'
  key these were never a read-path cost; they are persisted because they are the
  join key and the uniqueness key.
- **Authoritative recompute:** `public.normalise_exercise_name(<the name column>)`,
  and the validated CHECKs `gym_routine_exercises_exercise_key_canonical` /
  `exercises_name_key_canonical` (`20270623000001`) say so at the boundary. Each
  column's own `length(… between 1 and 120)` CHECK bounds it at the name's own
  120, which the fold cannot exceed.
- **Maintained by:** `gym_routine_exercises_stamp_exercise_key()` and
  `exercises_stamp_name_key()`, both BEFORE INSERT OR UPDATE, migration
  `20270711000001`. Unqualified rather than `update of <name>`, for the same
  reason as `gym_sets`: an UPDATE naming only the key is re-stamped instead of
  hitting a 23514 the client cannot act on.
- **Manual rebuild:** the `update … where <key> is distinct from
  normalise_exercise_name(<name>)` shape of the entry above, per table. It has
  never been needed: both CHECKs are VALIDATED, which is a statement about every
  row, so no row can be outside the derivation to begin with.
- **Client writes are discarded:** by the triggers, unconditionally. Before them
  a client COMPUTED these keys and the CHECK REFUSED a disagreeing value, which
  coupled the write to the client's Unicode version — 410 code points before
  decisions § 1175, 465 after, 55 newly so (§ 1252). The CHECKs stay behind the
  triggers on purpose: nothing can now violate them, so what they buy is that a
  disabled or dropped trigger fails loudly instead of silently splitting a
  lifter's history.
- **Duplicates are allowed and that is deliberate:** there is no unique index on
  `(routine_id, exercise_key)`. Two blocks of one lift in one routine is the
  heavy-top-set-then-back-off pattern, and `computeRoutineAdherence` matches on
  `(exerciseKey, stepIndex)` rather than on the key alone precisely so it works
  (decisions § 1286). `gym_repeated_exercise_key_test.sql` now refuses any
  uniqueness covering a SUBSET of that pair, on this table and on `gym_sets`
  (decisions § 1662).
- **Pinned by:** `exercise_key_server_stamped_test.sql` (11 tests — the stamp on
  a stale-client key, on an omitted key, on a key-only UPDATE and on a rename,
  for both tables, plus a mutation that disables the trigger and requires the
  CHECK to raise 23514) and `normalise_exercise_name_test.sql`.

## `user_coach_usage`

- **What it caches:** per-(user, UTC day) AI-coach message count. The cap RPCs
  (`increment` / `get_coach_usage`, `20261002_001`, and the ticketed
  `spend` / `refund_coach_usage_slot` that replaced `decrement`, `20270829000011`) read a rolling
  24h sum across today's bucket plus yesterday's when the window straddles UTC
  midnight.
- **Authoritative read:** `sum(message_count) where user_id = ? and usage_date >=
  (now() - interval '24 hours')::date`. The table is the source of truth — there
  is no separate cache to reconcile, but it IS denormalised time-bucketed state
  with a retention obligation.
- **Retention:** `cleanup_stale_user_coach_usage()` deletes buckets older than 7
  days (a margin over the ~2-day rolling read window), scheduled hourly via
  pg_cron `cleanup-stale-user-coach-usage`. Migration `20261215_001` — this is
  the cron that `20261002_001`'s comment referenced but that was never created
  (F9). Without it the table grows one row per user per day forever.
- **Manual rebuild:** none — it is the source of truth, not a derived copy. The
  retention purge is the only maintenance.
- **Writers:** the definer RPCs and the retention cron, nothing else. No
  client verb reaches the table (migration `20270505_001` revoked
  INSERT/UPDATE/DELETE from `anon` + `authenticated` and replaced the self-write
  policies with explicit denies) — a meter the metered party can rewrite is not a
  cap.
- **Pinned by:** `user_coach_usage_retention_test.sql` (stale bucket purged, fresh
  bucket + cap read survive) + `rls_user_coach_usage_test.sql` (every client verb
  rejected, the definer RPC still meters).

## `fitness_snapshots`

- **What it stores:** an append-only time series of computed fitness metrics
  (VDOT, VO2 max, the ATL/CTL/TSB load trio) — one row per computation, source
  tagged `'server'` | `'client'`. The advisor reads the **latest** row per user;
  trend charts read a window. Migration `20260507_001`.
- **Contract:** this is NOT a single-value cache (no "the cache must equal this
  query" invariant — each row is an immutable historical computation). It is
  derived-from-runs state with an **unbounded-growth** risk: no endpoint writes
  it yet, but once a background job emits one snapshot per user per day, the table
  accumulates indefinitely (`computed_at` indexes reads, nothing purges).
- **Retention obligation (when a writer ships):** the snapshot writer must land
  with a retention policy — keep the latest-per-user plus a downsampled history
  window (e.g. daily for 90 days, weekly beyond), or a `cleanup_stale_*` cron in
  the `derived_state` pattern above. Do not ship the writer without it; add the
  cron + a pgtap mirroring `user_coach_usage_retention_test.sql`. Until a writer
  exists this is a documented obligation, not live code.

---

## `challenges.participant_count`

- **What it caches:** how many participants a challenge has (rows in
  `challenge_participants` for that challenge). Lets the ranked Browse feed
  (`browse_public_challenges`) score + paginate without aggregating participants
  at read time (`20270308_001`).
- **Authoritative recompute:** `count(*) from challenge_participants where
  challenge_id = <challenge>`.
- **Read by:** `browse_public_challenges` (server-side), and since 2026-09-05
  the two web readers as well — `fetchChallenges` and `fetchChallengeById` in
  `apps/web/src/lib/core/data.ts`, whose `select('*')` already carried the
  column. Both used to length a `challenge_participants` page instead, which is
  the shape `clubs.member_count` was created to remove (issue #331): the read
  was unbounded, PostgREST truncates a result at its configured row ceiling
  without saying so, and the same page was also scanned for the caller's own
  membership — so a popular challenge under-reported its board and could drop a
  genuine participant's row, emptying their "My challenges" tab and offering
  them "Join" on a challenge they were already in. The membership read is now
  scoped to the caller.
- **Maintained by:** `sync_challenge_participant_count()` (AFTER INSERT/DELETE on
  `challenge_participants`), SECURITY DEFINER — a runner joining a challenge they
  don't own has no UPDATE grant on the `challenges` row (the update RLS policy is
  creator/club-admin only), so the recompute must bypass it. Recompute-from-`count(*)`
  (not ±1) is self-healing — the cache can't drift.
- **Client writes are discarded (`20270704000003`):** the column used to be
  writable by the challenge's creator/club-admin through the normal `challenges`
  UPDATE policy, and this file recorded that as accepted drift on the grounds
  that the next join recomputes it. `clubs.member_count` had the same shape and
  did **not** self-heal — a club nobody joins never gets a recompute, and
  `search_clubs` sorts on it — so the whole class was closed rather than the one
  instance: `challenges_freeze_managed_columns` (a SECURITY INVOKER BEFORE
  INSERT OR UPDATE trigger keyed on `current_user`) discards a client's value
  and leaves the trigger's.
- **Manual rebuild:** `update challenges c set participant_count = (select count(*)
  from challenge_participants p where p.challenge_id = c.id);`
- **Pinned by:** `challenge_browse_test.sql` (asserts cache == count(*) on insert +
  decrement on delete) and `frozen_managed_columns_test.sql` (a client-declared
  count at INSERT lands as the cache's own value).

---

## `clubs.member_count`

- **What it caches:** how many *active* members a club has (rows in
  `club_members` for that club with `status = 'active'`). Lets `search_clubs`
  rank by size and lets the web `enrichClubs` helper render the count off the
  club row instead of re-counting the roster on every `/social` clubs render
  (`20260906_001`).
- **Authoritative recompute:** `count(*) from club_members where club_id =
  <club> and status = 'active'`.
- **Consumers (read the cache, do NOT recompute):** `search_clubs` (sort key)
  and every `enrichClubs` caller in `apps/web/src/lib/core/data.ts`
  (`browseClubs`, `searchClubs` name/label fallback, `fetchMyClubsWithError`,
  `fetchClubBySlug`) — `CLUB_SELECT_COLS` selects `member_count` and
  `enrichClubs` reads `c.member_count` (issue #331; the old post-query aggregate
  is gone), and mobile's `SocialService._enrichClubs` reads the same column off
  `_clubSelectCols` — it re-counted `club_members` rows until § 1940, an
  unranged select that `db.max-rows` capped at 1000 rows across every listed
  club.
- **Maintained by:** `clubs_member_count_trigger()` (AFTER INSERT/UPDATE OF
  status, club_id/DELETE on `club_members`), SECURITY DEFINER since
  `20270205_001` — the ON DELETE CASCADE from an owner's account deletion runs
  as `supabase_auth_admin`, which lacks UPDATE on `clubs`, so the count UPDATE
  must run as the function owner (a club owner was otherwise undeletable). The
  owner is auto-enrolled active by `enroll_club_owner_trigger`, so a fresh club
  is `member_count = 1`. Since `20270526_001` it calls
  `refresh_club_member_count(club_id)` for the affected club(s) — the
  authoritative query above, run from scratch — instead of applying a ±1 delta.
  The delta form had two non-exclusive `if` blocks on UPDATE (status changed,
  club_id changed) and the trigger's own watch list is `OF status, club_id`, so
  a statement changing both ran both: approving a pending member into another
  club in one UPDATE incremented the destination twice, and demoting an active
  member while moving them decremented the source twice.
- **Client writes are discarded (`20270704000003`):** the column carried no lock
  at all, and an owner setting it to 999999 kept that value and ranked first in
  `search_clubs` — the trigger only recomputes on a `club_members` change, and a
  club nobody joins never has one, so this was the cache in the registry that
  could NOT self-heal. `clubs_freeze_managed_columns` discards a client's value,
  alongside `shadow_hidden` and `is_verified` on the same table.
- **Manual rebuild:** `select refresh_club_member_count(id) from clubs;`
- **Pinned by:** `clubs_member_count_test.sql` (mutate `club_members` through
  insert-active / insert-pending / approve / leave / demote / move club /
  move-and-approve / move-and-demote and assert the cache equals the
  authoritative active-count each time). The `club_id` half was added by
  `20270526_001`: this file previously claimed the suite "guards every branch"
  while it never changed `club_id` at all, which is how the double-count
  survived. The two combined-UPDATE cases run on their own clubs, because a
  double increment followed by a double decrement on one club cancels out and
  lets a broken trigger pass.

## `sign_in_devices`

- **What it stores:** per account, the coarse `(browser, platform)` classes
  that have signed in, with first/last seen times — a projection of
  `auth.sessions` reduced to two enum values per session (migration
  `20270804000002`). It exists to tell a sign-in from an unseen class apart
  from a familiar one, for the new-device alert (email.md § Security emails).
- **Authoritative read:** for the classes with a live session, `select
  user_id, sign_in_browser_class(user_agent), sign_in_platform_class(user_agent),
  max(greatest(created_at, updated_at)) from auth.sessions group by 1, 2, 3`.
  The table is **deliberately not** a pure cache of that query: it remembers
  classes whose sessions have ended (that memory is the point — a laptop you
  signed out of last month is still yours), and GoTrue deletes ended sessions.
  So the table is the source of truth for "seen before", and auth.sessions is
  the source of truth for "seen recently".
- **Writers:** `record_sign_in_device()` (the two auth.sessions triggers) and
  `prune_sign_in_devices()`, nothing else. No client verb reaches it — there is
  no INSERT/UPDATE/DELETE grant to `authenticated` — because a class a client
  could pre-register is an alert an intruder could pre-silence.
- **Retention:** `prune_sign_in_devices()`, pg_cron `prune-sign-in-devices`
  daily. It first refreshes `last_seen_at` from the authoritative read above
  (a session that stays signed in for months only refreshes, so without this a
  phone used every day would age out), then deletes classes unseen for 180
  days — **never an account's most recently seen class**, because an account
  with no rows reads as a first-ever sign-in, which the trigger keeps silent.
- **Manual rebuild:** none needed and none safe — rebuilding from auth.sessions
  would forget every ended session's class and make each one "new" again. The
  migration's one-time backfill from auth.sessions is the only bulk write.
- **Pinned by:** `sign_in_devices_test.sql` (baseline, repeat, new class,
  refresh, late User-Agent, anonymous, RLS, prune refresh + floor).

---

## `global_segment_efforts` (catalogue efforts) and `run_track_extents`

Not trigger-maintained: a job keeps them, because the recompute is the TS
matcher over a stored track, which SQL cannot run (decisions § 2392).

- **What it caches:** for each run and each active catalogue segment near its
  track, the effort time the `segments` matcher computes
  (`computeGlobalSegmentEfforts`, with a park course's checkpoints), and in
  `run_track_extents` the extent of the track that was scored.
- **The pass's end:** `run_track_extents.courses_scored_at` is stamped by
  `record_park_course_attempts` for the same `track_version`, an empty attempt
  list included. It is a completion marker, not a cache of a query, so there
  is nothing to recompute. The owner reads it through
  `run_park_courses_scored`: true when `courses_scored_at >= scored_at`, or
  when `scored_at` is over five minutes old; a rewritten track reads false
  until its own pass (decisions § 2927), and so does a run whose activity
  type is no longer the one the pass scored under
  (`run_track_extents.scored_activity_type`, decisions § 3381). Both run
  details read it, the phone
  and the web (decisions § 2933).
- **Authoritative recompute:** the owner's stored track (plus the smoothed
  sidecar the run's metadata names for those bytes), scored against
  `global_segments_in_bbox(extent, 50 m)` plus the segments the run already
  holds an effort on (`global_segments_held_by_run`, decisions § 2944), minus
  courses whose checkpoints do not parse. For each such candidate, the effort row must exist iff the matcher
  times the run, with that time and start. Its `state` is not part of the
  recompute: a new row is `ok` when the run chose the course and `unclaimed`
  when it did not (`private.run_chose_global_segment`, `20280225100000`,
  decisions § 3095), unless its runner added the course to the board before
  (`park_course_claims`, `20280627120000`, decisions § 3404), and from then on only a decision, the owner's
  `claim_park_course_effort`, or the run choosing the course since (at once when
  its runner links the route or event, `runs_choice_adds_course_times`,
  `20280629100001`, decisions § 3419; else at the next re-score) moves it. A claim fires the triggers a new `ok` row fires (badges
  through `global_segment_efforts_award_restored`, the hold, the outlier
  check, a decision tombstone, the signal-quality review while its gate is on) and refreshes the month notices; the boards
  are computed on read. A park course that is `closed` is
  no candidate and its rows are frozen as they were when it closed: no writer
  inserts, corrects or deletes one (`private.global_segment_course_closed`,
  `20271219001313`, decisions § 2465), so the contract holds only for the
  segments that are not closed.
- **Writers:** the `segment-match` Edge Function, through
  `record_segment_match` (service role), for a `segment_match` job queued by
  `runs_enqueue_segment_match` (a new `track_url`) or
  `runs_track_object_enqueue_segment_match` (the bytes uploaded or rewritten)
  or `runs_activity_type_enqueue_segment_match` (the owner changed the run's
  `activity_type`, which the physics check reads, `20280108081455`).
  A result for bytes that are no longer stored, or timed under an activity
  type the run no longer has, is refused and the job retried.
  It is the only writer: no client role may insert, update or delete an
  effort (`20280214120000`, decisions § 2987). Until then the web run-detail
  fallback reconciled the owner's run itself, held to a client-bounds trigger
  that let it diverge from the authoritative recompute.
- **Not recomputed on:** a segment's geometry being edited, a new segment being
  added, or a matcher version change. The park sync queues the backfill for a
  created or redrawn course; a matcher change ships a one-off ops task that
  queues it for every active segment not on a closed course
  (`apps/backend/ops/tasks/20271219001313_rematch_segments_matcher_v3.sql`);
  anything else is the manual rebuild below. A course reopening is not
  re-scored either. Nor is an effort scored before the physics check
  (decisions § 2616), or one on a run whose activity type changed before
  `20280108081455` queued a job on that change: those wait on the owner-approved
  re-score below (decisions § 2621).
- **Manual rebuild:** one run, `insert into jobs (kind, payload) values
  ('segment_match', jsonb_build_object('run_id', '<run>'))`; one segment over
  all history, `select enqueue_segment_backfill('<segment>')`; every run that
  holds an effort, `private.requeue_catalogue_effort_rescore(p_apply, p_batch_size)`
  (`20280108111455`), a dry run by default that returns the count it would
  queue, revoked from every API role and called by no migration. Its live run
  removes efforts the physics check refuses, so it runs only as an ops task
  added after the owner's sign-off
  ([docs/ops/catalogue_effort_rescore.md](../ops/catalogue_effort_rescore.md));
  the committed task `20280108111455_preview_catalogue_effort_rescore` records
  the dry-run count.
- **Retention:** both cascade from `runs`, so a deleted run or account takes
  them. `run_track_extents` is location-derived, has no client grant, and is
  not exported (the export carries the track it is derived from).
- **pgtap:** `segment_match_jobs_test.sql`, the activity-type re-queue in
  `segment_match_activity_type_rematch_test.sql`, the bulk re-score in
  `catalogue_effort_rescore_test.sql`; the closed-course rule in
  `park_course_boards_test.sql`; the `unclaimed` state and the claim in
  `park_course_unclaimed_effort_test.sql`; a choice made after scoring in
  `park_course_time_later_choice_test.sql`.

## `run_route_coverage` and `segment_efforts` (a run's linked route)

Not trigger-maintained: the same job keeps them, because the recompute is the
TS route coverage measure over a stored track (issue #1636,
[decisions § 3011](../architecture/decisions.md),
[route_attempts.md](../features/route_attempts.md)).

- **What it caches:** for a run and the route it is linked to, the metres of
  the route's line the run covered in order (`covered_m` of `route_m`), whether
  it ran it reversed, and whether that makes it an attempt (`is_attempt`); and
  in `segment_efforts`, the run's time over each of that route's segments.
- **Authoritative recompute:** the owner's stored track (with the smoothed
  sidecar the run names for those bytes) and the route's line as the runner
  can see it (`route_coverage_run_source`: `routes.waypoints` for its owner,
  without the ends in the owner's privacy zones for anyone else), through `routeCoverage` / `coversRoute`
  (`routes/route_coverage.ts`) and `routeSliceEfforts`
  (`routes/route_slice_efforts.ts`) at `ROUTE_COVERAGE_VERSION`. The row must
  say what the measure says of those bytes against that line; an effort row
  must exist iff the slice timer times the run over that segment, with that
  time and start. A run with no link, no track, a route its runner cannot see,
  or nothing to judge holds no row.
- **Writers:** the `segment-match` Edge Function, through
  `record_route_coverage` (service role): at the end of every `{run_id}` pass
  (a new or rewritten track), and for `{coverage_run_id}` and
  `{coverage_route_id}` jobs, which score the linked route only and touch no
  catalogue effort. A result for bytes or a line that are no longer stored is
  refused and the job retried. It is the only writer of both: no client role
  holds a grant on `run_route_coverage`, or INSERT / UPDATE on
  `segment_efforts` (`20280216110400`). A pass that finds the runner can no
  longer see the linked route calls `clear_unseen_route_coverage`, which
  removes the row and the run's efforts on that route's segments.
- **A run that fails** in a route's walk is queued on its own
  (`enqueue_run_coverage`) and the walk goes on. That job has the queue's own
  retries; out of them it stays a `failed` row named by `find_failed_jobs`.
- **Invalidated at once, re-scored by a job:** `runs_route_link_changed`
  deletes the run's row, and its efforts on the segments of any other route,
  when `route_id` changes and queues the run;
  `routes_line_changed_rescore` deletes every row for a route whose
  `waypoints` change and queues the route; `segments_changed_rescore` queues
  the route when a segment is added or moved, and deletes a moved segment's
  efforts. Readers also join on `route_id`, so a row for a previous link never
  counts. Between the delete and the job the run reads as unscored, which
  ranks nowhere.
  `routes_line_changed_rescore` also queues the route when `is_public`,
  `followers_only`, `shadow_hidden` or `club_id` changes, and
  `user_settings_zones_rescore_routes` (`20280216110500`) queues an owner's
  routes when their privacy zones change, both only for a route someone else
  has run; these delete nothing, and the old row stands until the walk reaches
  it. A pass that read the line before the change is refused, because the
  digest is of the line the runner sees.
- **Not recomputed on:** a runner losing sight of a route without the route
  changing (leaving its club, unfollowed, a share withdrawn): the row stands
  until the run or route is next scored. A track rewritten in place is re-scored by its own
  `{run_id}` job, and until that lands the row describes the old bytes (the
  same window the catalogue efforts have). A measure version change ships an
  ops task calling `private.enqueue_route_coverage_backfill()`, as
  `20280216110000_rescore_route_coverage` did for the runs recorded before the
  measure. An effort on a segment of a route the run is not linked to (written
  by the retired on-view path for an unlinked run) is never re-scored: no link
  says which line to judge it against.
- **Manual rebuild:** one run, `insert into jobs (kind, payload) values
  ('segment_match', jsonb_build_object('coverage_run_id', '<run>'))`; one
  route, `select enqueue_route_coverage('<route>')`; everything,
  `select private.enqueue_route_coverage_backfill()`.
- **Retention:** `run_route_coverage` cascades from `runs` and from `routes`,
  so a deleted run, route or account takes it. It is location-derived and not
  exported (the export carries the track and the route it is derived from).
- **pgtap:** `route_coverage_test.sql`; the route branch of
  `head_to_head_test.sql`.

## `global_segments.preview`

- **What it caches:** a catalogue segment's line as the park lists draw and
  order it: `{"line": [[lat, lng], ...], "box": [south, west, north, east]}`,
  the readable line cut to at most 60 points with both ends kept, and the box
  round the whole line (decisions § 2706, issue #1534). It exists so
  `fetchAllParkCourses` (web and `api_client`) reads ~1/25 of the bytes the
  whole lines came to (about 5 MB at 142 courses, ~50 MB at 1,500). Segments
  explore reads it too (`fetchGlobalSegmentSummaries`, web and `api_client`,
  decisions § 2728), for every segment's pin, map line and thumbnail. A list
  row is never handed to a course or segment screen: those read the row
  whole.
- **Authoritative recompute:** `private.global_segment_preview(waypoints)`.
  Same-row, so there is no fan-out and nothing to increment.
- **Maintained by:** `global_segments_set_preview` (BEFORE INSERT OR UPDATE on
  `global_segments`, SECURITY DEFINER `private.global_segments_set_preview()`):
  computed on insert and whenever `waypoints` changes, otherwise the stored
  value is put back, so a write to the column alone (the admin update policy
  allows one) is discarded (step 1b below). The catalogue load
  (`private.load_park_catalogue`) writes `waypoints` only when a course line
  changed, so every load that moves a line moves its preview in the same
  statement.
- **Manual rebuild:** the trigger keeps an unchanged line's stored value, so
  rebuild through the function with the trigger out of the way, in one
  transaction: `alter table global_segments disable trigger
  global_segments_set_preview; update global_segments set preview =
  private.global_segment_preview(waypoints); alter table global_segments
  enable trigger global_segments_set_preview;` (the catalogue is bounded, so
  one statement; migration `20280119100000` is the worked form).
- **Retention:** none; one value per segment.
- **pgtap:** `global_segment_preview_test.sql`: the load writes it, a re-load
  moves it with the line, an edit that leaves the line alone leaves it, a
  write to it alone is discarded, and every row equals the recompute.

## `run_deletions`

Not a cache of another table: the runs it names are gone, so nothing can rebuild it. The contract is with `runs`: a runner's id is in `run_deletions` or in `runs`, never both. `runs_record_deletions` (AFTER DELETE) and `runs_clear_deletions` (AFTER INSERT), both statement triggers in the deleting or inserting transaction, keep it. A phone deletes its copies on it, so a row left behind for a live run would matter; the phone therefore checks `runs` too. Kept 365 days. A row with `gone_on_strava` also keeps the run out: a client's insert under that id is skipped (`20280629140100`, [decisions § 3425](../architecture/decisions.md)). It is written while the run is in Recently deleted, or later if the run was erased here first (`private.deleted_strava_runs`, `20280726100300`, [decisions § 3532](../architecture/decisions.md)), and a restore clears it with the row. Migration `20280329100000`, [decisions § 3160](../architecture/decisions.md); pgtap `run_deletions_test.sql`, `strava_deletes_and_edits_test.sql`.

## `deleted_items`

Not a cache: the rows it holds are gone from their own tables, and nothing may derive a total, record or list from it. What it owes the caches is on restore. Rows go back through ordinary inserts, so `gym_workouts.set_count` / `volume_kg` are recomputed by `gym_sets_maintain_totals` and the exercise keys are stamped again, and the result equals what was deleted. `gym_routines.exercise_count` is client-stamped and comes back as stored. Kept 28 days. Migration `20280422110000`, [decisions § 3202](../architecture/decisions.md); pgtap `deleted_items_test.sql`.

A run (migration `20280501100000`, [decisions § 3224](../architecture/decisions.md)) touches more of them. `private.run_references()` names every column that points at one and says what happens to it: rows that record something are kept and put back as they were (segment and course times with their moderation state, improvements, matched track, extents, coverage, motion, shoes, photos, kudos and comments), and what is worked out is left to its own trigger (`personal_records`, `routes.run_count`, challenge totals) or linked again (`plan_workouts`, `event_results`). During a restore `threkir.restoring_run` is set for the transaction: nothing goes into `notifications` or `jobs`, and the triggers that judge a new row leave the saved one alone. A new table that points at a run, or a new insert or delete trigger on `runs`, fails `deleted_runs_test.sql` until it is added there.

## `change_requests`

Not a cache: what connected apps asked to change, until the runner answers or can no longer undo it, and nothing may derive a total from it. An approved edit updates `gym_workouts` and replaces its `gym_sets` with ordinary statements, so `gym_sets_maintain_totals` recomputes `set_count` / `volume_kg`; its undo puts the same rows back, ids included. A delete and its undo go through `deleted_items`. An approved water total is written to `water_intake` with `app_ml` capped at it, and a saved meal's or recipe's foods are replaced with their count; each undo puts back what was there. Triggers remove a request when its workout, saved meal or recipe goes, or a workout leaves `deleted_items`; another closes an app's waiting requests when its row in `private.connector_app_levels` goes or is no longer `edit`. Kept 28 days at most. Migrations `20280430100000` and `20280507100000`, [decisions § 3221, § 3235](../architecture/decisions.md); pgtap `change_requests_test.sql`, `change_requests_water_and_meals_test.sql`.

## Adding a new derived cache

When you add a trigger-maintained denormalised column or a derived table:

1. Add a row to this file: authoritative recompute, trigger/writer, manual
   rebuild, retention (if it grows), pgtap.
1b. Make the column unwritable by a client. The default column grants let the
   row's owner set any cache to any value, and a cache the metered party can
   rewrite is not a cache — `clubs.member_count` ranked a global search off a
   self-declared 999999 for as long as nobody joined the club. The shape is a
   SECURITY INVOKER BEFORE INSERT OR UPDATE trigger keyed on `current_user`
   (`20270704000003`), which discards the client's value while leaving every
   SECURITY DEFINER writer — including the maintaining trigger itself —
   untouched.
2. Recompute from scratch in the trigger where it's cheap (one parent's children)
   rather than incrementing — drift-proof beats a micro-optimisation.
3. Add a pgtap that mutates the source and asserts the cache equals the
   authoritative query. That test is what catches the next bare-body clobber.
4. If the cache is a growing table (per-day / per-event rows), give it a
   `cleanup_stale_*` SECURITY DEFINER purge + a pg_cron schedule in the same
   migration. An unbounded high-write table is a cost surprise waiting to happen.
