# The plan that adjusts itself (`plan_auto_adjust.ts` ↔ `plan_auto_adjust.dart`)

Issue #1753. A Pro runner's training plan changes itself when sessions are missed; a free runner keeps the static plan and is told what Pro would have changed. The free re-plan suggestions ([training.md](training.md): **Re-plan remaining weeks**, the adaptive re-plan, the missed-workout prompt, the plan nudges, the break offer) are separate and stay free; the runner taps Accept on those.

This page is the engine's rule book. The pure engine is the `plan_auto_adjust` parity pair (`apps/web/src/lib/training/plan_auto_adjust.ts` ↔ `apps/mobile_android/lib/plan_auto_adjust.dart`, iOS twin identical), registered in [parity_pairs.md](../architecture/parity_pairs.md).

## How it runs

1. When the runner opens the app, the client calls `autoAdjustPlan({ planId, weeks, todayIso, pause })` with the same `ReplanWeek` snapshot `replanRemaining` takes. `pause` is the pause the runner has just come back from, or null: the window of a break offer they have answered (`breakWindow` in `plan_break`, once the offer is no longer showing) or of a paused plan they have resumed. A host does not pass a break whose offer is still on screen, or the week would be eased before the runner has chosen what to do with the missed weeks.
2. The engine returns **at most one** adjustment, or null when the plan stands as it is.
3. For a Pro runner the client sends it to `apply_plan_adjustment` (`autoAdjustChangesJson` writes `p_changes`). The server re-checks every rule below against the stored plan, applies the changes in one transaction and records a `plan_adjustments` row. The runner sees what changed and why, with **Keep the original week** (`revert_plan_adjustment`).
4. A free runner's client only describes the result. Nothing is written.

An adjustment carries a `trigger`, the plan week it changed, an `occurrenceKey` and a list of changes. Each change is one workout's `before` and `after` (`scheduledDate`, `kind`, `targetDistanceM`) and a `reason`.

## What starts an adjustment

The engine checks the triggers in this order and stops at the first one that changes something.

| Trigger | When | What changes | Reasons |
|---|---|---|---|
| `pause_return` | `pause` covers 7 days or more (`BREAK_MIN_DAYS`) | The week back is eased | `ramp_after_pause` |
| `missed_days` | 3 to 6 days in a row, up to yesterday, with no plan workout done and at least 2 sessions missed in them | The first key session back swaps with an easy day, or is run easy; the long run is held | `move_key_session`, `drop_key_session`, `reduce_after_gap` |
| `missed_long_run` | A long run missed in this plan week or the one before | The next long run is stretched, paid for from the same week's easy running | `make_up_long` |
| `missed_session` | A key session (tempo, interval, marathon pace) missed in this plan week | A later easy day of the week takes the session | `move_key_session` |

A workout is **missed** when its day is before today and it is not done, not skipped, not a rest day, not a race, and not inside `pause`. A skipped workout is the runner's own choice and never starts anything. Missed easy running starts nothing: it is let go, never made up.

**Seven days or more** with no workout done and a session missed in them is a break. The engine returns null and leaves it to the break offer ([training.md § Picking a plan back up after a break](training.md)), which re-runs the missed weeks whole. Once the runner has answered that offer, its window comes back as `pause` and `pause_return` eases the week back.

The engine sees plan workouts only, not runs outside the plan: "no plan workout done" is what the input can show.

## The rules, and what each rests on

No threshold here is new where a shipped one exists; each rule reuses the constant the plan generator and the free re-plan already use, and inherits the basis recorded beside that constant.

### Back from a pause (`pause_return`)

The first plan week with a workout on or after the pause's last day is eased: every session still ahead in it that has a distance is scaled down, to the 100 m, and none goes below the generator's 3 km easy floor (`EASY_RUN_FLOOR_KM`). Rest days, races and walk-run sessions are left alone, as `plan_volume_anchor` leaves them.

- A pause of 28 days or more (`LAYOFF_MIN_DAYS`, the point at which `training_load` writes the runner's modelled fitness down to zero) scales the week to `RETURN_WEEK_SHARE` (0.5): the widely taught return-to-running shape is to resume at around half of what you were doing and rebuild, as recorded on `comeback.ts` and decisions § 2090.
- A shorter pause scales the week by `EASE_OFF_SCALE` (0.85), the one-week ease-off `replanRemaining` already applies.

The week is chosen from the pause's last day, not from today, so the same pause always eases the same week.

### Missed days (`missed_days`)

Three to six days without a done workout is too short to re-run weeks and too long to carry on as if nothing happened. The rule is the one the whole engine holds: **never add load after a gap.** In the current plan week:

- **Ease back in before intensity.** If the first session back is a key session, it swaps days with the earliest later easy or recovery day of the same week that would not put it beside another hard day (reason `move_key_session`, both workouts in the result). The session keeps its structure and paces. When no such day is left, the session is run easy at its own distance instead (`drop_key_session`). Quality sessions are the cheap ones to drop, as `missedWorkoutAdvice` (`plan_adherence`) already says.
- **Hold the long run.** If the week's long run is longer than the last long run the runner finished, it is held at that distance (`reduce_after_gap`). Long-run progression continues from what was run, the same idea `plan_volume_anchor` applies to weekly volume.

"3" is the issue's own lower bound, and the upper bound is `BREAK_MIN_DAYS - 1`. One missed session inside the stretch is a missed session, not missed days, which is why two are needed.

### A missed long run (`missed_long_run`)

`missedWorkoutAdvice` decides whether the long run is worth making up, exactly as for the free re-plan: yes in a base or build week, no in a taper, no when a step-back week comes next. When it is, the make-up is `replanRemaining`'s: the next long run still ahead is stretched toward the missed distance, by at most 15% (`MAKE_UP_MAX_INCREASE`).

The automatic version adds one rule the suggestion does not have, because the server refuses a result that adds distance: **the stretch is paid for.** The easy and recovery runs still ahead in the long run's own week give up the same distance, in plan order, each down to the 3 km floor. If they cannot pay for all of it the stretch is smaller; if they cannot pay for any of it, nothing is proposed. The long run is the session worth protecting; easy distance is the distance a plan can lose.

In a plan whose long runs only ever grow, the next long run is already longer than the missed one and nothing changes, the same as in `replanRemaining`.

### A missed key session (`missed_session`)

The missed day is in the past and stays as it is. If an easy day still ahead in the same plan week has no hard day (a key session, a long run or a race, done or still to come) on either side of it, that day takes the missed session's kind, at the smaller of the two distances, so the week's distance does not grow. The key kinds are the `tempo`, `interval` and `marathon_pace` set the rest of the training code calls quality. When no such day is left the session is let go: two hard days in a row to catch up is how runners get hurt.

Because the easy day changes kind, the server clears its pace and structure; the moved session is a plain session of that kind and distance.

## What it never does

Every result keeps these, and `apply_plan_adjustment` refuses anything that does not:

- **The past is frozen.** No workout dated before today changes.
- **Done and skipped workouts are left alone.**
- **The taper is sacred.** Nothing in a `taper` or `race` week changes, and neither trigger eases or reorders one.
- **Race day never moves.** A `race` workout and the workout on the plan's last day are never touched.
- **No load is added.** The distances after never add up to more than the distances before.
- **A date only changes as a swap** of two workouts of the same plan week, and both are in the result.
- **One adjustment at a time**, of at most 20 changes.

## The occurrence key

`autoAdjustKey` builds `<trigger>:<plan id>:w<week index>`: one adjustment per plan, trigger and plan week. The server keeps one row per plan and key and answers a repeat with the first row's id, so a second open of the app, a second device, or the same miss seen a day later (when a different easy day is the earliest one left) cannot adjust the week twice. A runner who chose **Keep the original week** is not adjusted again for that trigger in that week, because the reverted row still holds the key.

## Tests

`apps/web/src/lib/training/plan_auto_adjust.test.ts` ↔ `apps/mobile_android/test/plan_auto_adjust_test.dart` (equal counts) cover each trigger, each never-rule, the swap, the paid-for make-up and the key. Every result in them is also run through a check of the server's refusal rules. The RPC's own rules are pinned by the pgTAP suite beside the migration.
