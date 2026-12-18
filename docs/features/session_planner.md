# Session planner — structured yoga / pilates / class-content sequences

A **session-content engine**: a reusable, ordered sequence of timed/counted movements (poses, holds, flows, mat/reformer exercises) that an instructor builds once, optionally attaches to a `class` event, and that an attendee can **follow along** with — timed auto-advance, per-side switching, breath/alignment cues, TTS. It is the yoga/pilates analogue of the gym routine engine ([gym_programming.md](gym_programming.md)) and reuses the live-execution state-machine precedent ([workout_execution.md](workout_execution.md)).

> **Status: P1 SHIPPED (web canonical + mobile read).** The build/save/reuse slice is built: `session_plans` / `_blocks` / `_items` + `events.session_plan_id` (migration `20270103_001`), the `expandSessionSteps` TS↔Dart parity pair, the web `SessionPlanEditor` + `/sessions` list + `/sessions/[id]` read view, the class-event attach surface, and a mobile read/list (`SessionsScreen` / `SessionDetailScreen`, editor stays web-first) — the phone's class event page also shows the attached sequence and takes the organiser's attach / change / clear (2026-10-13). **P2 pure-logic + runner SHIPPED (2026-06-12):** the planned-vs-actual layer of the follow-along slice is merged — `expandSessionSteps` gains `computeSessionAdherence` (web `apps/web/src/lib/social/session_steps.ts` ↔ mobile `apps/mobile_android/lib/session_steps.dart`), the `workoutDraftFromSession` seam helper (added alongside `workoutDraftFromTemplate` in the `event_gym_template` pair), and the `gym_workouts.metadata` session trio (`session_plan_id` / `session_step_results` / `session_adherence`, registered in [metadata.md](../backend/metadata.md) + `MetadataKeys`). **Web follow-along player SHIPPED (2026-06-12):** `/sessions/[id]` gains a Start control that mounts a sustained page-level `SessionRunner` overlay (`SessionRunner.svelte` + `SessionExecutionBand.svelte`) — timed `hold`/`flow` steps auto-advance off the cumulative axis, `reps`/`flow` wait on Done, Pause/Resume/Skip/Abandon; on finish it builds `workoutDraftFromSession` and `createGymWorkout` with the session metadata trio (toast on save / save-failure). The `EventEditor` create form also gains a session-plan picker (`setEventSessionPlan`, organiser-only at the DB trigger, failure surfaced as a toast). **Mobile follow-along runner SHIPPED (2026-06-12):** the on-screen follow-along loop lives on `session_detail_screen.dart` (Start → timed auto-advance on `hold`/`flow`, Done on `reps`, Pause/Resume/Skip/Abandon, keep-alive + wakelock + locale-aware TTS cues + a wall-clock ticker that survives backgrounding; on finish `workoutDraftFromSession` → `createGymWorkout` with the session metadata trio); byte-identical iOS twin, pinned by `session_detail_visibility_test.dart` (commit `19e377e6`, pause/resume fix `c8eb9415`). **The mobile runner reads the server, not an offline cache** — the `LocalSessionStore` that commit added was never wired to a screen and was deleted 2026-08-24 ([decisions § 707](../architecture/decisions.md)); mobile offline sessions are unbuilt. **P3 sharing slice SHIPPED (2026-06-12):** (1) a logged-out-safe public share page `/share/session/[id]` (`lookupSharedSession` + an `is_public` toggle + copy-share-link on `/sessions/[id]`, mirrored as an owner-gated toggle on mobile `session_detail_screen` via `ApiClient.setSessionPlanPublic`) — public read gated on `is_public` + the existing RLS (the public-plan + inherit-visibility policies already expose a public plan's blocks/items to anon), so no migration was needed; (2) movement-name autocomplete in the web `SessionPlanEditor` from the user's prior `session_plan_items` (`fetchSessionMovementNames`, web-only per P1); (3) club-published session templates — a club-owned `session_plans` row is the template, published via `publishSessionAsTemplate`, surfaced on the club-detail Templates tab (web + mobile) with per-row Adopt → the `clone_session_template` SECURITY DEFINER RPC (migration `20270104_001`, author/member-gated + rate-limited, pinned by `clone_session_template_test.sql`); Adopt keeps the user on the club Templates tab (the adopted copy lands in their own plans, reachable from Gym → Session plans) rather than navigating to the otherwise-orphaned `/sessions/[id]`; a club admin can now also **create a club-owned template in one step** via the unified create hub at `/plans/new` (the Templates tab has a single "Add template" button → `/plans/new?club=<id>`; the hub's chooser lets the admin pick Session, and a `clubId` prop on `SessionPlanEditor` writes the `club_id`-set row directly — no build-a-personal-plan-then-publish detour, closing the gap where the session create surface had no nav entry point at all and lived only on the orphaned `/sessions` page), pinned by `tests-e2e/sessions/club-template-create.spec.ts`. **The create hub** (`/plans/new`, [decisions.md §146](../architecture/decisions.md#146-the-three-reusable-plan-engines-share-one-create-front-door-plansnew-hub-but-not-one-form-or-one-club-create-path)) is the single front door for all three reusable-plan engines — a Training / Session / Gym-routine chooser swaps in the matching editor. The chooser shows on the bare `/plans/new` entry; an explicit `?type=` (a future contextual deep link) skips it. `?club=` targets a club: the session branch creates a club-owned template directly, while the training + gym branches build a personal artifact and show a "publish from its detail page" note. Pinned by `tests-e2e/plans/create-hub.spec.ts`. The P3 curated pose catalog + AI sequencing remain deferred to P3/P4. The rest of this spec is the design of record for those slices. It assumes the typed-events + class→gym work is already shipped (see [Dependencies already in place](#dependencies-already-in-place)). P1–P3 have shipped (web + mobile); only P4 (curated pose catalog, multi-week courses, watch follow-along, AI sequencing) remains deferred. Read [gym_programming.md](gym_programming.md) and [workout_execution.md](workout_execution.md) first — this spec deliberately mirrors their shapes and only diverges where the yoga/pilates domain forces it.

> **Goal / north star.** Same as the rest of the product ([multi_modal.md](multi_modal.md)): a **personal multi-modal training app whose differentiator is cross-modal intelligence.** A session planner serves that goal two ways — (1) it lets the instructors who anchor club communities run real classes (retention, not a second business — see [club_events.md](club_events.md)), and (2) **executing a session logs a `gym_workout`**, so a yoga/pilates session feeds the same recovery/load curve and Coach context as runs and lifts. If a slice doesn't deepen the core app, it doesn't ship.

**Contents:** [What it is / isn't](#what-it-is--isnt) · [Dependencies already in place](#dependencies-already-in-place) · [Why a new engine, not gym routines](#why-a-new-engine-not-gym-routines) · [Validation gate](#the-validation-gate-stated-honestly) · [Data flow](#data-flow) · [Data model](#data-model) · [The expand-once helper (parity pair)](#the-expand-once-helper-parity-pair) · [Execution: the follow-along runner](#execution-the-follow-along-runner) · [Logging: session → gym_workout](#logging-session--gym_workout) · [Web UI](#web-ui) · [Mobile & watch](#mobile--watch) · [Relationship to the gym_template seam](#relationship-to-the-gym_template-seam) · [Persistence](#persistence) · [Failure modes](#failure-modes) · [Testing](#testing) · [File list](#file-list) · [Phasing & rollout](#phasing--rollout) · [Open questions](#open-questions) · [Rough sizing](#rough-sizing) · [Appendix A — proposed ADR](#appendix-a--proposed-adr) · [Appendix B — roadmap edits](#appendix-b--roadmap-edits) · [Appendix C — docs-to-update](#appendix-c--docs-to-update-when-each-slice-lands)

## What it is / isn't

**A session plan is** a named, ordered list of **movements** (free-text — "Downward Dog", "Warrior II", "Roll-Up", "The Hundred"), optionally grouped into **blocks** (Warm-up / Standing / Floor / Cool-down), where each movement carries a **kind** (`hold` | `reps` | `flow`), a **duration or rep count**, an optional **per-side** flag, and free-text **cue** (breath / alignment / tempo). It is a **reusable template**, not a dated activity — like a gym routine, it does not itself appear in History or the `activities` view.

A session plan **can be**:
- built + saved by any user (instructor or self-practitioner),
- attached to a **`class`-category event** (the yoga/pilates events typed in [club_events.md](club_events.md)) so the host teaches from it and paid attendees follow it,
- **followed along** in a timed runner (instructor teaching screen or attendee at-home player), which on completion **logs a `gym_workout`** to the follower's own log.

**Non-goals for v1:** a curated pose catalog with images/anatomy (free-text first, catalog is P3); video; live class streaming (that's the deferred virtual-events / IAP question in `club_events.md` P4 — out of scope here); multi-week courses (P4); AI sequencing (P4); a watch follow-along (defer, like gym — see [Mobile & watch](#mobile--watch)).

## Dependencies already in place

This spec builds on shipped infrastructure — **verify each still exists before starting** (grep / read; don't assume):

- **Typed events** — `events.category` (`run`/`cycle`/`class`/`social`), `events.discipline` (free-text label), `events.host_user_id`, `events.gym_template` (jsonb). The `class` category + `isAthleticCategory()` gating. Migrations `20261227_001` (+ `20261228_001`, `20261230_001` grants). See [club_events.md § Slice E](club_events.md#slice-e--typed-events).
- **The class→gym seam** — `event_gym_template.ts` ↔ `.dart` (a TS↔Dart parity pair): `parseGymTemplate` / `gymTemplateFromInputs` / `workoutDraftFromTemplate`. An attendee one-tap-logs a `gym_workout` from a class's `gym_template`. The session planner is the **rich successor** to this lightweight seam — see [Relationship to the gym_template seam](#relationship-to-the-gym_template-seam).
- **The gym routine engine spec** — [gym_programming.md](gym_programming.md): mirror its plan→items relational shape, expand-once helper, planned-vs-actual metadata trio, and self-hiding/gate discipline.
- **The live-execution runner** — [workout_execution.md](workout_execution.md) + `packages/run_recorder`'s `WorkoutRunner` (step expansion, auto-advance, halfway/last-step progress, skip/abandon, results JSON, `workout_runner_test.dart`). The session runner is a sibling state machine.
- **The gym log + offline stores** — `gym_workouts` / `gym_sets`, `LocalGymStore` (offline-first, client-minted UUIDs, sets inline), `GymEditor.svelte` / `gym_compose_sheet.dart`. Executing a session writes here.
- **Conventions** — web-canonical (§24), byte-identical mobile twin (§39), TS↔Dart parity pairs + the `shared-library-syncer` agent, narrow-union+CHECK lockstep (`check_constraint_unions.mjs`), i18n in every web locale + seven mobile ARBs, layered resilience (L0–L4), no emojis, minimal comments.

## Why a new engine, not gym routines

The axes differ enough to warrant a sibling structure (while mirroring its *shape*):

| | Gym routine ([gym_programming.md](gym_programming.md)) | Session plan (this spec) |
|---|---|---|
| End axis | sets × reps × **load (kg)** | time **or** reps, often **per-side**, **no load** |
| Order | matters loosely (supersets) | **sequence-critical** (a flow is the point) |
| Structure | exercises + supersets | **blocks** (warm-up / standing / floor / savasana) |
| Tempo/cue | RPE | **breath + alignment cue** per movement |
| Equipment | implicit (weights) | mat / **reformer** / props (yoga blocks, bands) |
| Execution | check off sets | **timed auto-advance** + per-side switch + TTS |

Reusing gym routines would force load/RPE semantics onto poses and lose hold-time + per-side + flow ordering. So: **a separate `session_plans` family that mirrors gym routines' relational shape + expand-once + planned-vs-actual, diverging on the time/side/cue axes.** Don't fork the *patterns*; do fork the *schema*.

## The validation gate (stated honestly)

Like the gym engine, **P1 is the probe, not a separate measurement phase.** P1 ships the cheapest durable slice — build + save + reuse a session plan, no execution, near-zero coupling — and its signal (do instructors actually build sessions? do self-practitioners?) justifies P2–P4. If the signal is flat, freeze at P1.

- **The bet:** the `class`-event instructors (yoga/pilates) who drove [club_events.md](club_events.md) want to author the *content* of their classes, not just schedule them; and self-practitioners want to build/repeat a personal flow.
- **The tradeoff:** P1 builds the session schema before execution proves out — accepted because it's additive, web-first, and independently useful (you can build + print/share a sequence even with no runner).
- **Owner sign-off to start.** No compliance gate (no payments, no new sub-processor) — this is gate-free on the legal axis, unlike `club_events.md` P. It only competes for build attention.

## Data flow

```
session_plans  +  session_plan_blocks  +  session_plan_items   (relational template)
    │
    │  expandSessionSteps(plan)   — flatten blocks→items, split per_side into L/R steps,
    │                               compute cumulative time   (PURE; TS↔Dart parity pair)
    ▼
List<SessionStep>                  ← computed once at execution start
    │
    │  SessionRunner consumes step timers / "next" taps → emits SessionExecEvent stream
    ▼
Follow-along band (Pose 4/12 · "Warrior II" · hold 0:90 · breath cue · Switch sides)
    │
    │  on finish → workoutDraftFromSession(plan, actuals)  → opens the gym composer pre-filled
    ▼
gym_workouts (+ gym_sets)          ← the session is LOGGED as a gym_workout (cross-modal)
gym_workouts.metadata.session_plan_id     ← links the log back to the plan
gym_workouts.metadata.session_step_results ← per-step planned-vs-actual
gym_workouts.metadata.session_adherence    ← 'completed' | 'partial' | 'abandoned'

events.session_plan_id  ── optional FK ──▶ a class event teaches from / offers a plan
```

The **template** (session_plan tables) and the **log** (`gym_workouts`, unchanged) bind by `metadata.session_plan_id`, never by FK between activity rows (mirrors the gym-routine ↔ gym-workout binding). A session plan is reusable and not dated → it does **not** feed the `activities` view.

## Data model

New tables (P1 migration `2026XXXX_001_session_plans.sql`; **run both type generators** — `npm run gen:types` + `dart run scripts/gen_dart_models.dart` — and **grow the Dart generator's table list** if needed, the way the paid-events tables were added):

- **`session_plans`** — `id` PK, `author_id` (FK → `auth.users`, the creator), `club_id` (nullable FK → `clubs`; set when a club owns the plan, mirroring `routes.club_id`), `title`, `discipline` (text, free-text label — "Vinyasa Yoga" / "Reformer Pilates" / "Barre"), `equipment` (text, nullable — "mat" / "reformer" / "none"), `est_duration_min` (int, nullable — derived from items, cached), `is_public` (bool, default false), `wait_between_steps` (bool not null, default true for new plans, false on plans that predate migration `20280219110000`; see § Execution — Pacing), `checkin_label` (text, nullable, 1-120 chars; see § Execution — Check-in), `created_at`, `updated_at`. RLS: author reads/writes own; `is_public` readable by anyone; club-owned readable by club members + writable by club admins (mirror the club-owned-routes policies in [clubs.md § Club-owned routes](clubs.md#club-owned-routes)).
- **`session_plan_blocks`** — `id` PK, `plan_id` (FK, cascade), `position` (int), `name` (text — "Warm-up" / "Standing" / "Cool-down"; nullable → a flat plan with no blocks), `rounds` (int, default 1, CHECK 1-10 — how many times the block repeats), `rest_between_s` (int, nullable, CHECK 0-600 — the rest the runner inserts between moves of a round), `rest_between_rounds_s` (int, nullable, CHECK 0-1800 — the rest between rounds; null falls back to `rest_between_s`, 0 means none). The three circuit columns arrived with issue #1654 (migration `20280218120000_session_plan_rounds_rest`), so a circuit (8 moves x 45 s on / 15 s rest, 2 rounds) is written once instead of with fake "Rest" holds and a duplicated block. Optional grouping layer. RLS inherits the parent plan's visibility.
- **`session_plan_items`** — `id` PK, `plan_id` (FK, cascade), `block_id` (nullable FK → blocks), `position` (int, ordering within plan/block), `movement_name` (text, free-text — normalise like gym exercise names), `kind` (text CHECK in (`'hold'`, `'reps'`, `'flow'`, `'rest'`) — a **narrow union + CHECK pair**, registered in `check_constraint_unions.mjs`; a `rest` must carry a positive `duration_s` and is never `per_side`, `session_plan_items_rest_shape_check`), `duration_s` (int, nullable — for `hold`/`flow`), `reps` (int, nullable — for `reps`), `per_side` (bool, default false — splits into L/R at expand time), `tempo` (text, nullable — "slow" / "4-count"), `cue` (text, nullable — breath/alignment). RLS inherits the parent.

Additive column on the existing `events` table:

- **`events.session_plan_id`** (nullable FK → `session_plans`). A `class` event optionally attaches a full session plan (richer than the existing `gym_template` jsonb hint — see [Relationship](#relationship-to-the-gym_template-seam)). Readable wherever the event is; writable by the event organiser.

New narrow union (TS `types.ts` + CHECK, lockstep — append to `check_constraint_unions.mjs` `PAIRS`):

- `SessionItemKind = 'hold' | 'reps' | 'flow' | 'rest'` (`rest` since issue #1654)

New `gym_workouts.metadata` keys (document in [metadata.md](../backend/metadata.md)): `session_plan_id`, `session_step_results`, `session_adherence`. (Sessions log as `gym_workouts`, never as runs, so these are gym keys — not `runs.metadata`.) **Prerequisite:** `gym_workouts` has **no `metadata` column today** — it's added by the gym_programming.md P-tier migration (see [gym_programming.md § Prerequisite](gym_programming.md#prerequisite-add-gym_workoutsmetadata)). The follow-along log (P2) therefore depends on that column existing; if it hasn't landed, this spec's P2 migration must add it.

## The expand-once helper (parity pair)

`expandSessionSteps(plan)` — **pure**, the session analogue of gym's `expandRoutineSteps` / the workout runner's `expandWorkoutSteps`. Web `apps/web/src/lib/social/session_steps.ts` ↔ mobile `apps/mobile_android/lib/session_steps.dart` (**new TS↔Dart parity pair** — register in `CLAUDE.md` + `shared-library-syncer.md`). It:
- flattens blocks → items in `position` order,
- splits a `per_side` item into two consecutive steps (`…Left`, `…Right`),
- carries `kind` / `duration_s` / `reps` / `cue` / `tempo` onto each `SessionStep`,
- computes cumulative + total time (a `reps` step with no duration contributes 0 to the time estimate; note it in the est-duration caveat),
- unrolls a block's `rounds` (invalid -> 1, capped at 10) and stamps every step with its 1-based `round` and the block's `roundCount` (blockless items are round 1 of 1),
- inserts a timed `rest` step (itemId `<block id>:rest`, empty `movementName` the display localizes as "Rest") between the moves of a round (`rest_between_s`) and between rounds (`rest_between_rounds_s`, falling back to `rest_between_s`); no rest trails the block, none is inserted beside an explicit `rest` item, and a `rest` item is never split into sides,
- gives every step a `key` unique within the expansion (`<item id>:<round>[:<side>]`, or `<block id>:rest:<round>:<index of the move it follows>` for an inserted rest), because itemId repeats across rounds and rests; every step list keys on it (`session_step_keys_guard.test.ts`),
- is deterministic + side-effect-free so both platforms render identical step lists and the runner is unit-testable without a clock.

Mirror the test shape of `workout_runner_test.dart` / `distance_bands_test.dart` (same cases both sides, same count).

## Execution: the follow-along runner

A `SessionRunner` state machine mirroring `WorkoutRunner` ([workout_execution.md](workout_execution.md)) — but **time-driven**, not distance-driven:

- **States:** `idle → running → (paused) → finished | abandoned`.
- **Per step:** show `Pose i/N · movement_name · kind`, a **countdown** for `hold`/`flow` (auto-advances at 0), or a **rep counter + "Done" tap** for `reps`; the `cue` text; a **"Switch sides"** beat between an L and R step; **Skip** / **Pause** / **Abandon** controls; a progress bar + remaining time.
- **TTS (device-led):** announce the movement + cue + a 3-2-1 / "switch sides" / "last pose" via the existing locale-aware `audio_cues.dart` pattern (engine language follows `activeLocaleTag`); wrap every announcement in its own try/catch (L4 — a TTS failure never stops the timer). Pair with a haptic pulse like the run pace cues.
- **Keep-alive (mobile):** the runner is a keep-alive page like the recorder (it owns a foreground timer + TTS); it must survive backgrounding for the class duration. Do **not** demote it to a modal.
- **Two audiences, one runner:** an **instructor** runs it on the teaching screen (cue-forward, larger type, no "log my workout" prompt by default); an **attendee** runs it to follow along at home and on finish is offered the log step.
- **Rounds and rests (issue #1654):** a step of a multi-round block shows "Round 2 of 3" under the step counter; a `rest` step counts down like a hold and shows the next step's line ("Next: Lunge · 10 reps"). `computeSessionAdherence` counts neither rest steps nor rest results, so skipping every rest still finishes a session as `completed`, and `workoutDraftFromSession` logs no set for a rest. Each step result carries its `round`. The runner flow itself (Start before timed steps, lead-in, side pauses) is #1653's, below.
- **Rounds in the read views:** the plan page, the public share page and the class event page (web `/sessions/[id]`, `/share/session/[id]`, `/clubs/[slug]/events/[id]`; mobile `SessionDetailScreen`, `EventDetailScreen`) list a repeating block's steps under one "Round n of N" heading per round, reusing the runner's string (`session.run.round` / `sessionRunRound`). Every round is spelled out rather than shown once with a "× N" note, so a beginner reads the plan in the order they will do it; a rest between rounds sits at the end of the round it follows, and a block that runs once gets no heading. The grouping is the `session_step_rounds` pair (`groupSessionStepsByRound`, web `apps/web/src/lib/social/session_step_rounds.ts` ↔ mobile `apps/mobile_android/lib/session_step_rounds.dart`): consecutive steps sharing `round` and `roundCount` form one group, keyed on its first step's `key`.
- **Pacing (issue #1653, decisions § 3037):** every timing decision lives in the `session_pacing` parity pair (web `apps/web/src/lib/social/session_pacing.ts` ↔ mobile `apps/mobile_android/lib/session_pacing.dart`), a clock-free state machine over the phases `waiting` / `lead_in` / `running` / `paused` / `switching` / `done`, driven by explicit timestamps; both runners only tick a clock, speak and render. The plan's **"Wait for me between steps"** (`session_plans.wait_between_steps`, on by default for a plan created from 2028-02-19, off for every plan that existed before, so their auto-advance is unchanged; the web editor toggles it, a cloned template keeps the template's choice) stops the runner after a timed step ends and shows the next one with a large **Start**; nothing counts until it is tapped. A timed step entered after Start, Done, Skip, Back or Restart, or on auto-advance with the option off, runs a **3 s lead-in** ("Get ready", spoken 3, 2, 1, go on mobile). The right side of a per-side item follows a **3 s "Switch sides" countdown** instead of a wait, never taken from the hold. Rest and reps steps start at once. A phase that runs out ends at its exact boundary, so a late tick never shortens the next one. **Back** restarts the current step once it has run 2 s, otherwise returns to the previous step and clears its result; **Restart step** reruns the current step's lead-in; **Skip** logs `skipped`, never `completed`. A Start, Pause/Resume, Back or Restart within 0.7 s of the last tap is ignored, so a double tap can't start and then pause; a **Done** within 0.7 s of a step becoming current is ignored too, so a double-tapped Done can't log the next step `completed` at 0 s (Skip is not guarded). **Done on a timed step whose clock never ran** (waiting, lead-in, switch sides, or a pause of one) logs `skipped`, not `completed`, so it can't raise the session's adherence; a reps step's Done always logs `completed`. The phase names are what resume (#1655) will persist. The web runner has no speech yet (no web TTS layer exists); the count is shown on screen.
- **Check-in (issue #1656, decisions § 3041):** a plan may ask one 0-10 question before Start (editor toggle "Ask a check-in before starting", label default "How does your body feel? 0 = great, 10 = worst", stored in `session_plans.checkin_label`; web only, mobile has no plan editor). Pressing Start on such a plan shows the check-in prompt (web `SessionCheckinPrompt.svelte` from `sessions/[id]/+page.svelte` → `startSession`; mobile `session_detail_screen.dart` with its picker widget) with the runner's previous score for the plan ("Last time: N", the newest own `gym_workouts` row for the plan carrying a valid one, picked on both platforms by the `session_checkin` pair's `lastSessionCheckin`, which passes over a blank label or an out-of-range score) and Start / Skip. The score is self-reported health data, so the prompt is shown **only when the runner has health-data consent on record** (`health_data_consent_at`); without consent, or when the consent read fails, the session starts with no prompt and nothing is stored. The database holds the same rule: a `gym_workouts` trigger (`private.strip_session_checkin_without_consent`) drops the key from any write by a runner without consent (stripping rather than refusing, so an offline-logged session still syncs), and `private.erase_consent_gated_values` erases every stored score on withdrawal; the consent and withdrawal texts on both platforms name "session check-in scores" (`health_consent_scope.test.ts`). An answer is logged as `metadata.session_checkin` `{label, score}` (`docs/backend/metadata.md`); the label is copied so a later edit to the question does not change what an old score meant, and a resumed, partial or finish-saving log carries the `{label, score}` the record holds, never the plan's current question. Withdrawing consent also drops the score from the device: the unfinished session's record keeps the session and loses its `checkin` (web `dropSessionResumeCheckin` on both withdrawal paths; mobile `SessionResumeStore.dropCheckin`), and mobile strips `session_checkin` from every workout in its local gym store (`LocalGymStore.stripSessionCheckins`), since a synced workout older than the fetch window is never re-fetched. The Claude connector's session tools return it only while consent stands (`mcp_session_workouts`). Counsel/CISO review of a self-reported pain score as Art 9 health data is a **pre-deploy checklist item**, not a code gate. Out of scope here: the issue's optional plan rule "if worse than last time, suggest the shorter variant" (no shorter-variant concept exists yet).
- **Resume (issue #1655, decisions § 3040):** the runner writes one in-progress record per user after every step transition, every 5 s whatever the phase (a wait for Start and a reps step included), and the moment the app is hidden (web `visibilitychange` to hidden and `pagehide`; mobile `AppLifecycleState` paused / inactive / hidden) (web: `localStorage` key `threkir.session_resume.<user id>` via `session_resume_store.ts`; mobile: `SharedPreferences` key `session_resume.<user id>` via `session_resume_store.dart`). The record's shape, validation, 12 h expiry and changed-plan rule are the `session_resume` parity pair (web `apps/web/src/lib/social/session_resume.ts` ↔ mobile `apps/mobile_android/lib/session_resume.dart`): plan id + `updated_at`, step index + step key, the `session_pacing` phase, wall-clock `startedAtMs` / `savedAtMs`, the active time so far, the step results so far (each with its step key), a `checkin` slot (`{ label, score }` or null) for the check-in score (#1656), and the `workoutId` the session's gym workout is logged under, chosen when the run starts. Opening the plan again asks **"Resume <plan> at step N?"**: **Resume** lands on that step waiting for Start (a reps step runs at once; never mid-countdown), **Save as partial** logs a `partial` gym workout from the results so far, **Discard** is held for the undo window (it is reversible, so no confirm dialog). After 12 h, or when the plan changed so that the current step or a done step's key is gone, only Save as partial and Discard are offered; a changed plan whose keys all survive resumes by key. A record is cleared on a successful save and on abandoning the run (only when it is this plan's: cancelling one plan never clears another plan's unfinished session); a failed save keeps it, so a reload still offers it. A record at phase `done` is a finished run whose save did not land: it resolves to `finish` and offers **Finish saving**, which logs the verdict the run earned rather than `partial`. Every save inserts under the record's `workoutId` (web `createGymWorkout({ id })`, which reads the row back on a `23505`; mobile `LocalGymStore.createLocal(id:)`, which returns the stored row), so a save whose answer was lost is never logged twice. The web editor keeps each existing block's and item's id when a plan is saved (update in place, delete removed, insert new), so the step keys `<itemId>:<round>` an unfinished session resumes by survive an edit. The record leaves with the account: web clears it whenever a session ends (`dropUserState` in `stores/auth.svelte.ts`, which also sees an expired refresh token or a sign-out in another tab), and mobile clears it in `main.dart`'s signed-out branch, because it can carry a check-in score (health data).
- **Logged duration:** `gym_workouts.duration_s` is the time actually spent, not the plan's estimate: active time from start to finish minus pauses, summed across resumes (time the app was closed is not counted). Waits for Start, lead-ins and side switches count; skipped steps add only the moments spent on them. An idle interval (a wait for Start, or an untimed reps step) adds at most 10 min from the moment it began, so a phone left on a waiting step does not log the afternoon, and a backwards clock adds nothing; the logged total is bounded at twice the plan's estimate plus 30 min. `gym_workouts.started_at` is the run's first start (`startedAtMs`, kept across resumes), so a partial saved days later lands on the day it ran. Both runners pace on a monotonic clock (`performance.now()` on web, a `Stopwatch` on mobile) so a wall-clock jump cannot stretch or skip a step; only the persisted anchors are wall clock. Save as partial logs the same rule from the record. Readers of `duration_s` (the activities history, exercise calories, the coach context, the connector's session tools) all mean time spent, so measured time is the right value for each; no trigger-maintained cache reads it. `workoutDraftFromSession` still returns the estimate, for the class-event prefill where nothing ran.
- **Results:** on finish, emit `session_step_results` (per step: planned vs actual — completed / skipped, actual hold time if cut short) + a `session_adherence` pill (`completed` / `partial` / `abandoned`, e.g. <80% of steps completed = partial), mirroring the gym/workout planned-vs-actual trio.

## Logging: session → gym_workout

On an attendee finishing a follow-along (confirm-first, inform-tier — never auto-write), open the **existing gym composer** (`GymEditor.svelte` / `gym_compose_sheet.dart`) pre-filled from the session: title = plan title, each movement → an "exercise" row (a `hold` → one set with the duration noted; a `reps` → reps, no load), `metadata.session_plan_id` + `session_adherence` stamped. This reuses `LocalGymStore` (offline-first) and means **a yoga/pilates session lands in the same gym log + recovery/load curve as a lift** — the cross-modal payoff. Extend `workoutDraftFromTemplate` (the existing seam helper) into `workoutDraftFromSession`, or add a sibling; keep it a parity pair.

(Open question: do timed holds map cleanly onto `gym_sets` (which assume reps/load), or does this need a `duration_s` column on `gym_sets`? See [Open questions](#open-questions).)

## Web UI

Web-first (§24). Surfaces:

- **`/sessions`** — list of the user's session plans + a "New session" button; club-owned plans surface on the club page (mirror club-owned routes). Reached from the **Gym surface header** ("Sessions" link next to Routines/Records, `gym.sessions.link`), which self-hides on session-plan presence (independent of gym-workout count, so a yoga user with no logged workouts still sees it). Session plans are a gym-modality artifact (the follow-along logs a `gym_workout`), so Gym is their home; without this link the page is otherwise unreachable from the main nav.
- **`SessionPlanEditor.svelte`** (modal-hosted on `/sessions`, also a branch of the `/plans/new` create hub) — title / discipline / equipment, then an ordered list of blocks + items; each item picks `kind` (Hold / Reps / Flow), enters duration-or-reps, a per-side toggle, tempo, and a free-text cue; drag-reorder; movement-name autocomplete from the user's history (like the gym exercise autocomplete). Live total-duration estimate. Save drops a row with no movement name unless it is a Rest: a rest needs only its duration and is saved with an empty name, which every reader shows as the localized "Rest" (`savableSessionItems`, `lib/social/session_plan_items.ts`). Takes an optional `clubId` prop — when set on a create it writes a club-owned (`club_id`-set) row instead of a personal one, so picking the Session kind in the hub with `?club=<id>` (from the club Templates tab's "Add template" button) produces a club template in one step.
- **`/sessions/[id]`** — read view + an "Attach to a class event" action (sets `events.session_plan_id`) + a web **player** (a simpler follow-along: timed auto-advance + on-screen cues; TTS optional on web).
- **`EventEditor.svelte`** (class events) — gains a "Session plan" picker (attach an existing plan or "none"), additive to the existing `gym_template` quick-hint. When the user has no session plans yet, the picker shows a hint pointing at a club's Templates tab as the place to build one.
- **`/clubs/[slug]/events/[id]`** — a class event with a `session_plan_id` shows the sequence + a "Start session" (host) / "Follow along" (attendee) entry.

## Mobile & watch

- **Mobile (Android/iOS, byte-identical twin §39):** the editor mirrors web; **mobile leads the follow-along runner** (TTS + timer + keep-alive page + haptics are device-led, the run-recorder precedent). The runner lands under the Fitness hub's Gym surface (a session is a gym-modality activity once logged) or off the class event detail. ARB keys in all seven catalogues.
- **Watch (Wear OS / watchOS):** a wrist follow-along (current pose + countdown + buzz on "switch sides") is a natural fit but **defer to P3/P4** — same call as the gym engine deferring the wrist follow-along. Build the phone runner first.

## Relationship to the gym_template seam

The shipped `events.gym_template` (jsonb `{discipline, duration_min}`) is the **lightweight** class→gym hint — "this class logs as ~50 min of Vinyasa." The `session_plan` is the **rich** successor — the actual movement sequence. They coexist:

- A class with **neither** → attendance only (current behaviour).
- A class with **`gym_template` only** → one-tap log a flat `gym_workout` (shipped seam).
- A class with **`session_plan_id`** → the full follow-along runner + a richer logged `gym_workout`; the plan's `discipline` + `est_duration_min` **supersede** the `gym_template` hint for that class.

Do **not** remove `gym_template` — it stays the zero-effort path for a host who doesn't want to author a full sequence. `workoutDraftFromSession` should fall back to `workoutDraftFromTemplate` when there's no plan.

> **Shipped on web (2026-07-06):** the event-detail "Log as workout" now does exactly this — with a `session_plan_id` attached it seeds `GymEditor` from `workoutDraftFromSession` (title from the class discipline, one exercise row per expanded step), falling back to the flat `workoutDraftFromTemplate` title when no plan is attached. Pinned by `tests-e2e/gym/class-instructor-depth.spec.ts`. Mobile's `event_detail_screen` does the same since 2026-07-11 ([followups.md](../product/followups.md)), and since 2026-10-13 it also shows the attached sequence on a session-sequence card and lets the organiser attach, change or clear the plan from the event page, as web does.

## Persistence

- **Backend:** the three tables + `events.session_plan_id`, with RLS mirroring club-owned routes (author / public / club-member-read / club-admin-write).
- **Mobile offline — design of record, NOT built:** a `LocalSessionStore` mirroring `LocalGymStore` / `LocalRouteStore` (one JSON file per plan, client-minted UUIDs, per-row sync state, `syncWithServer` drain create→update→delete, crash-atomic `writeJsonAtomic`, `_v` schema-version stamp). Building + editing a plan must work offline; the follow-along runner must work fully offline (it's a timer + local plan). A store of exactly this shape was written for P2 and never wired to a screen, so it was deleted rather than carried untested — whoever builds the offline slice writes it against the schema as it stands then ([decisions § 707](../architecture/decisions.md)).
- The runner's in-progress state survives backgrounding (keep-alive); a crash mid-session should not corrupt the plan (the plan is immutable during execution; only the result draft is in flight).

## Failure modes

Per the [layered-resilience contract](../architecture/conventions.md#layered-resilience):
- **TTS / haptic failure** (L4) → wrapped per-effect; the timer + visual runner keep going.
- **A `reps` step with no duration** → contributes 0 to the time estimate; the runner waits on a "Done" tap, never auto-advances a rep step on a timer.
- **Backgrounding mid-session** → keep-alive page + a wall-clock anchor (don't trust a paused JS/Dart timer; recompute remaining from `started_at + elapsed`), like the recorder.
- **Plan edited while attached to a past event** → the logged `gym_workout` already captured the actuals; the plan is a template, so later edits don't rewrite history (no FK from the log to plan rows, only `metadata.session_plan_id`).
- **Empty plan / single item** → editor disallows save with zero items; the runner handles N=1.

## Testing

Per the [test-hygiene rule](../architecture/conventions.md#test-hygiene--review-then-unit-then-e2e):
- **Unit (both platforms, parity pair):** `expandSessionSteps` — block flattening, per-side L/R split, cumulative-time, reps-step-zero-duration, empty/single. Same cases + count web (`npx tsx --test`) and Dart (`flutter test`).
- **Unit:** the `SessionRunner` state machine (auto-advance on hold, wait on reps, skip/abandon, adherence classification) — mirror `workout_runner_test.dart`.
- **e2e (web, Playwright):** build a 3-item plan with a per-side hold → save → reopen → attach to a class event → the event shows the sequence. Backend pgtap: RLS (author/public/club-member read, club-admin write), the `SessionItemKind` CHECK, `events.session_plan_id` organiser-write.
- **Mobile widget:** the editor adds/reorders items; the runner renders a step + countdown + switch-sides beat; finishing opens the pre-filled gym composer.
- **Twin parity:** every Dart `lib/`+`test/` edit mirrored to iOS (§39); the new parity pair registered.

## File list

P1 (build + save + reuse a plan; no execution):
- `apps/backend/supabase/migrations/2026XXXX_001_session_plans.sql` — three tables + `events.session_plan_id` + RLS + the `SessionItemKind` CHECK. Regenerate both type files; grow the Dart generator table list.
- `apps/web/src/lib/social/session_steps.ts` (+ `.test.ts`) — pure expand helper (parity pair).
- `apps/web/src/lib/components/SessionPlanEditor.svelte` + `apps/web/src/routes/sessions/` (list + `[id]`).
- `apps/web/src/lib/core/data.ts` — `fetchSessionPlans` / `fetchSessionPlan` / `createSessionPlan` / `updateSessionPlan` / `deleteSessionPlan` / `setEventSessionPlan`.
- `apps/web/src/lib/types.ts` + `check_constraint_unions.mjs` — `SessionItemKind`.
- i18n: every web locale.
- `apps/mobile_android/lib/session_steps.dart` (+ test, twin) — the Dart parity twin (P1 can ship the helper + a read/list view; the editor can follow in P1.5 or with execution).

P2 (attach + follow-along runner + log): `SessionRunner` (web + a `packages`-level or `lib/` state machine mirroring `WorkoutRunner`), the runner UI (web player + mobile keep-alive page + TTS via `audio_cues`), `workoutDraftFromSession`, the `metadata` keys, and — still unbuilt — `LocalSessionStore` (see [Persistence](#persistence)).
P3: movement/pose catalog + plan sharing/discovery + club-published session templates (mirror plan templates).
P4: progression/variations (beginner/intermediate per pose), multi-week courses (ties to `club_events.md` P4), watch follow-along, AI-assisted sequencing.

## Phasing & rollout

| Slice | Scope | Gate |
|---|---|---|
| **P1 — SHIPPED** | Build + save + reuse a session plan (editor, list, the pure expand helper as a parity pair). Web-first; mobile gets the helper + read/list. **No execution, no logging.** Migration `20270103_001`; `expandSessionSteps` parity pair; web `SessionPlanEditor` + `/sessions`; mobile `SessionsScreen`/`SessionDetailScreen`; pgtap RLS coverage. | Owner sign-off (low-risk, additive, no compliance gate) |
| **P2 — SHIPPED (2026-06-12)** | Attach a plan to a class event + the follow-along runner (timed, TTS, keep-alive) + log-as-gym_workout (cross-modal). Web `SessionRunner` overlay + `EventEditor` session-plan picker; mobile on-screen runner on `session_detail_screen.dart`, reading the server (byte-identical iOS twin); the `computeSessionAdherence` + `workoutDraftFromSession` parity helpers + the `gym_workouts.metadata` session trio. | P1 showed instructors/self-practitioners build plans |
| **P3 — sharing slice SHIPPED (2026-06-12)** | Public share page (`/share/session/[id]` + `is_public` toggle, web + mobile) · movement-name autocomplete (web) · club-published session templates (`clone_session_template` RPC + club-detail Templates surface + Adopt, web + mobile), migration `20270104_001` · unified create hub at `/plans/new` (Training / Session / Gym-routine chooser; `?type=`+`?club=` deep links) — the single front door, reached from the club Templates tab's one "Add template" button (`?club=`); picking Session creates a club-owned template in one step (`SessionPlanEditor` `clubId` prop, web). **Deferred:** the curated movement/pose catalog. | P2 engagement |
| **Claude connector reads (issue #1657)** | The MCP endpoint (`apps/backend/supabase/functions/mcp/`, decisions § 3031) lets Claude read completed follow-along sessions (`list_workout_sessions`: date, plan, duration, adherence, skipped steps with the round each ran in, over at most 90 days in the runner's `time_zone`; `get_workout_session`: every step planned against actual) and the user's **own** session plans (`list_session_plans`, `get_session_plan` with blocks and items, as `expandSessionSteps` plays them, so an item whose block is missing is left out; plans readable only through a club, a class or a public link are left out). Read-only, as the user under RLS, every query filtered on the token's user; the session reads select the three metadata keys by path, never the whole bag or notes. Shaping in `mcp/sessions.ts`. | Off unless `MCP_CONNECTOR_ENABLED=true` |
| **Claude connector writes (issue #1658)** | `create_session_plan`, `update_session_plan`, `delete_session_plan` on the same endpoint (decisions § 3042): blocks with `rounds` and rests, items of kind hold / flow / rest (`duration_s`) or reps (`reps`), `per_side` (never on a rest), `cue`, `tempo`, and `wait_between_steps`. Update replaces the whole plan, as the web editor's save does, and only if the plan's `updated_at` is still the one Claude read. Delete removes the plan as the web's delete does; completed follow-along sessions keep their history. Only the user's own personal plans: a club plan is refused. Each write is a SECURITY DEFINER function (migration `20280220110000`) validating what the editor validates, with a message naming the item; the connector's database role holds no write privilege. | Off unless `MCP_CONNECTOR_ENABLED=true` and the `mcp_plan_write` flag is on (off in production until its sign-off) |
| **P4** | Progression/variations, multi-week courses, watch follow-along, AI sequencing. | Separate product decision |

## Open questions

1. **Timed holds vs `gym_sets`.** `gym_sets` assume reps/load. Does logging a session need a `duration_s` column on `gym_sets` (so a 90 s plank is first-class), or do we stash hold-time in `gym_sets.notes` / a metadata map for v1? Recommend a `gym_sets.duration_s` nullable column (clean, reusable for any timed exercise) — but it touches the gym schema, so decide before P2.
2. **Per-side modelling.** Split at expand time into L/R steps (recommended — keeps the data simple, the runner explicit) vs a `sides` count on the item. Expand-time split is the spec's default.
3. **Activity type.** Does an executed session log as a `gym_workout` (recommended — reuses the cross-modal model + recovery/load) or warrant its own activity type / `activities`-view branch? Reusing gym keeps it simple and on-model; revisit only if "yoga" needs to be visually distinct in History.
4. **Catalog vs free-text.** Free-text movement names (P1, like gym exercises) vs a curated pose catalog with images/cues (P3). Free-text first.
5. **Instructor vs attendee runner divergence.** One runner with a mode flag (recommended) vs two screens. Mode flag.
6. **Standalone vs class-only.** Can a self-practitioner build + run a session with no club/event (recommended yes — it's a personal-practice tool too) or is it class-only? Yes, standalone.

## Rough sizing

- **P1:** ~1.5–2 wk (3 tables + RLS + the editor + the pure helper + parity twin + tests). Low risk, additive, no compliance gate.
- **P2:** ~2–3 wk (the runner state machine + TTS/keep-alive + the log seam + offline store) — the meatiest, device-led slice.
- **P3 / P4:** separate, sized when reached.

## Appendix A — proposed ADR

Append to [decisions.md](../architecture/decisions.md) at the next free number when P1 lands:

> **§N. Yoga/pilates session content uses a dedicated `session_plans` engine (mirroring gym routines), not the gym-routine schema; executing a session logs a `gym_workout`.** The yoga/pilates domain is time-or-reps × per-side × sequence-critical × breath-cue — not sets × reps × load — so it gets a sibling relational family (`session_plans` / `_blocks` / `_items`) that mirrors the gym-routine engine's *shape* (expand-once, planned-vs-actual, self-hiding, parity-paired pure helper) while diverging on the axes. A `class` event optionally attaches a `session_plan_id` (the rich successor to the lightweight `events.gym_template` jsonb seam, which stays as the zero-effort path). The follow-along runner is a time-driven sibling of `WorkoutRunner`; on finish it logs a `gym_workout` (confirm-first, inform-tier) so a yoga/pilates session feeds the same recovery/load curve + Coach context as runs and lifts — the cross-modal payoff that is the product's north star. P1 (build/save/reuse, no execution) is the gate probe; no compliance gate (no payments).

## Appendix B — roadmap edits

When P1 lands: add a "Session planner (yoga/pilates content)" row under the Clubs/multi-modal area of [roadmap.md](../product/roadmap.md) (P1 shipped / P2–P4 planned). Flip [parity.md](../product/parity.md) cells (web ✓ editor; mobile ✓ when the twin lands; execution mobile-led in P2).

## Appendix C — docs-to-update (when each slice lands)

- [club_events.md](club_events.md) — the class→gym seam section: note `session_plan_id` as the rich successor to `gym_template`.
- [gym_programming.md](gym_programming.md) — cross-reference the sibling engine.
- [multi_modal.md](multi_modal.md) — a logged session is a gym-modality activity feeding the cross-modal curve.
- [api_database.md](../backend/api_database.md) — the three tables + RLS + `events.session_plan_id`.
- [metadata.md](../backend/metadata.md) — `session_plan_id` / `session_step_results` / `session_adherence` keys.
- `CLAUDE.md` + `shared-library-syncer.md` — register the `session_steps` (and any `workoutDraftFromSession`) parity pair; both type generators regenerated; `check_constraint_unions.mjs` updated for `SessionItemKind`.
- The per-app `CLAUDE.md` nav notes when the editor/runner surfaces land.
