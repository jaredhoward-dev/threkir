# The plan that adjusts itself (`plan_auto_adjust.ts` ↔ `plan_auto_adjust.dart`)

Issue #1753. A Pro runner's training plan changes itself when sessions are missed; a free runner keeps the static plan and is told what Pro would have changed. The free re-plan suggestions ([training.md](training.md): **Re-plan remaining weeks**, the adaptive re-plan, the missed-workout prompt, the plan nudges, the break offer) are separate and stay free; the runner taps Accept on those.

This page is the engine's rule book. The pure engine is the `plan_auto_adjust` parity pair (`apps/web/src/lib/training/plan_auto_adjust.ts` ↔ `apps/mobile_android/lib/plan_auto_adjust.dart`, iOS twin identical), registered in [parity_pairs.md](../architecture/parity_pairs.md).

## How it runs

1. When the runner opens their plan (the web plan page or the mobile plan screen), the client calls `autoAdjustPlan({ planId, weeks, todayIso, pause, handledKeys, answeredIds, easeReturn, easedIds, structures })` with the same `ReplanWeek` snapshot `replanRemaining` takes. `structures` holds each workout's stored steps by id, which decide whether a missed key session fits a day. `pause` is the pause the runner has just come back from, or null. On web and on the phone it is the later, by last day, of two windows. One is the pause the plan was last resumed from: the plan row keeps when it began and when the plan went back to active (`training_plans.last_pause_started_at` / `last_pause_ended_at`, written by the status trigger, decisions § 3600), read in the runner's local days, so a plan paused on one device and resumed on another, or opened again days later, passes the same pause. The other is the window of a break offer they answered with "Keep the plan as it is" (`plan_break_dismissed` marked `answer: 'kept'`, once the offer is no longer showing); a break change they accepted is no pause, since accepting already reshaped the plan. When the plan was started over since, the window follows [Starting the plan again](#starting-the-plan-again). A host does not pass a pause or a break whose offer is still on screen, or the week would be eased before the runner has chosen what to do with the missed weeks.
2. `handledKeys` holds the occurrence key of every `plan_adjustments` row the plan already has, reverted or not; `answeredIds` holds the ids of the missed workouts the runner already answered through the free missed-workout prompt ("Let it go" or "Make it up"). Both are optional and empty by default.
3. The engine returns **at most one** adjustment, or null when the plan stands as it is.
4. For a Pro runner the client sends it to `apply_plan_adjustment` (`autoAdjustChangesJson` writes `p_changes`). The server re-checks its own rules (see [What it never does](#what-it-never-does)) against the stored plan, applies the changes in one transaction and records a `plan_adjustments` row. The runner sees what changed and why, with **Keep the original week** (`revert_plan_adjustment`). A plan a coach assigned goes the same way, and the server tells that coach (see [A plan from a coach](#a-plan-from-a-coach)).
5. A free runner's client only describes the result. Nothing is written.

An adjustment carries a `trigger`, the plan week it changed, an `occurrenceKey` and a list of changes. Each change is one workout's `before` and `after` (`scheduledDate`, `kind`, `targetDistanceM`) and a `reason`. The change of a day that takes over a missed key session also carries `structureFrom`, the missed session's id (`structure_from` on the wire); see [A missed key session](#a-missed-key-session-missed_session).

## What starts an adjustment

The engine checks the triggers in this order and stops at the first one that changes something. A rule whose occurrence key is in `handledKeys` proposes nothing and the next rule is checked, with one exception: while the run of missed days is on, `missed_days` owns the week and nothing after it is checked, whether or not it changed anything and whether or not its key is handled.

| Trigger | When | What changes | Reasons |
|---|---|---|---|
| `pause_return` | `pause` covers 7 days or more (`BREAK_MIN_DAYS`) | The seven days back are eased | `ramp_after_pause` |
| `missed_days` | 3 to 6 days in a row, up to yesterday, with no plan workout done and at least 2 sessions missed in them | The first key session back swaps with an easy day, or is run easy; the long run is held | `move_key_session`, `drop_key_session`, `reduce_after_gap` |
| `missed_long_run` | A long run missed in this plan week or the one before, outside a run of missed days, with no long run done since | The next long run is stretched, paid for from the same week's easy running | `make_up_long` |
| `missed_session` | A key session (tempo, interval, marathon pace) missed in this plan week, outside a run of missed days | A later easy day of the week takes the session | `move_key_session` |

A workout is **missed** when its day is before today and it is not done, not skipped, not a rest day, not a race, not inside `pause`, and not in `answeredIds`. A miss the runner answered through the prompt is theirs: after "Make it up" the free re-plan has already stretched the next long run, and the engine must not stretch it again. A skipped workout is the runner's own choice and never starts anything. Missed easy running starts nothing: it is let go, never made up.

**Seven days or more** with no workout done and a session missed in them is a break. The engine returns null and leaves it to the break offer ([training.md § Picking a plan back up after a break](training.md)), which re-runs the missed weeks whole. Once the runner has answered that offer, its window comes back as `pause` and `pause_return` eases the week back.

The engine sees plan workouts only, not runs outside the plan: "no plan workout done" is what the input can show.

## The rules, and what each rests on

No threshold here is new where a shipped one exists; each rule reuses the constant the plan generator and the free re-plan already use, and inherits the basis recorded beside that constant.

### Back from a pause (`pause_return`)

The seven days from the pause's last day are eased: every session still ahead in them that has a distance is scaled down, to the 100 m, and none goes below the generator's 3 km easy floor (`EASY_RUN_FLOOR_KM`). Rest days, races, walk-run sessions and anything in a taper or race week are left alone. Seven days, not the plan week, so a runner who comes back on a Sunday does not get one eased day and then a full week.

- A pause of 28 days or more (`LAYOFF_MIN_DAYS`, the point at which `training_load` writes the runner's modelled fitness down to zero) scales those days to `RETURN_WEEK_SHARE` (0.5): the widely taught return-to-running shape is to resume at around half of what you were doing and rebuild, as recorded on `comeback.ts` and decisions § 2090.
- A shorter pause scales them by `EASE_OFF_SCALE` (0.85), the one-week ease-off `replanRemaining` already applies.

The key names the first plan week with a workout on or after the pause's last day, so the same pause always has the same key; if that week is a taper or race week nothing is proposed. Once that key is in `handledKeys` the ease is not proposed again and the later rules are checked.

#### Starting the plan again

A plan is started over when its start moves to the day the pause ended or later (**Shift dates**), when an ended plan is made active again, and when **Restart** copies it. The last resume and a break answered with "Keep the plan as it is" follow one rule (decisions § 3667):

- **Under 28 days** the pause is forgotten: the runner chose a new start, and nothing is eased.
- **28 days or more** still eases the first week, once, by the same half. The length is the pause's own, in the runner's local days; a start weeks later does not add to it. The seven eased days begin on the new start's first session, not on the day the pause ended, however far off that is, and the change appears in the week before that session.
- **A layoff is spent, and eases nothing more,** once the runner has been running again at any time since it ended: four or more days with a run within any 28 (stroller runs count; walks, hikes, rides and today do not), the first of them a week ago or more. It is spent too once its eased week is behind them with at least half of the eased runs done. If they stop again for 28 days or more, only that new pause or break counts. Anything less still eases: an easy week that was not needed costs little and can be put back, a full week too soon can injure.
- **An ordinary resume** that leaves the plan under way is eased from the day the runner is back, as above.

An ease already on the plan never stays under a new one. When the plan is started over, the server first puts back every workout that still reads exactly as the ease left it (kind, distance, no steps, no time) and is not done or skipped, marks the row reverted and frees its key, so the new start is eased from the original week. A workout the runner or a coach changed since is theirs: it stays as it is and is not eased again for that layoff, nor is its copy in a restarted plan (`private.pause_eased_workouts`). A week the runner put back with **Keep the original week** is not eased again either.

An ended plan made active again has no new start date. While its return week is still ahead or under way nothing changes, so the ease neither repeats nor grows. Once that week has gone by, the database stores the pause as ending that day and the seven days begin there.

The clients place the window (`autoAdjustPause` ↔ `planPauseForEngine`) from the plan row alone once the plan was started over, since the database stores a long enough kept break there. When a day could still be eased (`pauseInReach`) they ask `plan_return_state`, which says whether the layoff is spent and which workouts were already eased for it (`easedIds`, which `pause_return` skips). Spent is said of the layoff on the plan row, so a break kept since then takes its place (`returnForEngine`). The rule lives on the server because only it has every run of the account: a newly installed phone may hold none. If it cannot answer, the engine gets `easeReturn: false`: nothing is eased on that visit, the days of the pause still do not count as missed, and the other rules run. A run recorded but not yet uploaded is not counted. `apply_plan_adjustment` never judges the pause; it holds whatever it is sent to its own rules, except that a `pause_return` leaves out the workouts already eased for the same layoff and applies the rest, which covers apps that do not ask. With none left it stores the key with a reverted row that changes nothing, so the app stops asking and the other rules get their turn.

The phone's plan page offers a break, and adjusts the plan, once its own store holds runs or the server's recent runs have loaded, and judges by both together. Home shows no offer from an empty store unless the account has no history.

Not covered: a break of 28 days that was never answered, on a plan that is then restarted, leaves no pause to read. A plan ended while it was paused does not keep that pause.

### Missed days (`missed_days`)

Three to six days without a done workout is too short to re-run weeks and too long to carry on as if nothing happened. The rule is the one the whole engine holds: **never add load after a gap.** In the current plan week:

- **Ease back in before intensity.** If the first session back is a key session, it swaps days with the earliest later easy or recovery day of the same week that would not put it beside another hard day (reason `move_key_session`, both workouts in the result). The session keeps its structure and paces. When no such day is left, the session is run easy at its own distance instead (`drop_key_session`). Quality sessions are the cheap ones to drop, as `missedWorkoutAdvice` (`plan_adherence`) already says.
- **Hold the long run.** If the week's long run is longer than the last long run the runner finished, it is held at that distance (`reduce_after_gap`). Long-run progression continues from what was run, the same idea `plan_volume_anchor` applies to weekly volume.

**Missed days own their week.** While the run is on (3 to 6 days up to yesterday, 2 or more sessions missed), this is the only rule that can answer: if it has nothing to change, or its key is already handled, the engine returns null and does not go on to make up a long run or move a key session. A session missed inside a run of missed days is never made up one at a time later either, after the runner has run again: the run of days it sat in (from the day after the last workout done before it to the next one done) is checked the same way.

"3" is the issue's own lower bound, and the upper bound is `BREAK_MIN_DAYS - 1`. One missed session inside the stretch is a missed session, not missed days, which is why two are needed.

### A missed long run (`missed_long_run`)

`missedWorkoutAdvice` decides whether the long run is worth making up, exactly as for the free re-plan: yes in a base or build week, no in a taper, no when a step-back week comes next. When it is, the make-up is `replanRemaining`'s: the next long run still ahead is stretched toward the missed distance, by at most 15% (`MAKE_UP_MAX_INCREASE`).

The automatic version adds one rule the suggestion does not have, because the server refuses a result that adds distance: **the stretch is paid for.** The easy and recovery runs still ahead in the long run's own week give up the same distance, in plan order, each down to the 3 km floor. If they cannot pay for all of it the stretch is smaller; if they cannot pay for any of it, nothing is proposed. The long run is the session worth protecting; easy distance is the distance a plan can lose.

A miss is made up once. Its key names the plan week the long run was **missed** in, not the week that receives the stretch, so the same miss has the same key next week. Once any later long run has been done the miss is dropped, with or without the key. `weekIndex` on the result is still the week that changed.

Distances are worked in hundredths of a metre, the precision the `numeric(10,2)` column stores, so a plan in miles (3 mi is 4828.03 m) gets values with at most two decimals and a total after that equals the total before exactly.

In a plan whose long runs only ever grow, the next long run is already longer than the missed one and nothing changes, the same as in `replanRemaining`.

### A missed key session (`missed_session`)

The missed day is in the past and stays as it is. If an easy day still ahead in the same plan week has no hard day (a key session, a long run or a race, done or still to come) on either side of it, and enough of the session fits it, that day takes the missed session's kind, at no more than the distance it had, so the week's distance does not grow. The key kinds are the `tempo`, `interval` and `marathon_pace` set the rest of the training code calls quality. When no such day is left the session is let go: two hard days in a row to catch up is how runners get hurt.

**The session keeps its paces and intervals.** The change names the missed session in `structureFrom`, and `apply_plan_adjustment` copies that session's own targets onto the day from the stored row: pace zone, pace, pace range and tolerance, heart-rate and effort targets, its steps (`structure`), and its duration when the day runs the session whole.

**A shorter day runs a shorter session** (`shorterSession` in the `workout_structure` pair, `private.shorter_session` in the database; decisions § 3660). The warm-up, the cool-down, every pace, and each repeat with its recovery stay as they are. A session of repeats loses repeats: 5 × 1000 m in 10 km becomes 3 × 1000 m in 7.2 km on an 8 km day. A tempo or marathon-pace session loses steady distance. When fewer than two repeats would be left, or less than half of the repeats or of the steady part, the day cannot take the session and stays the easy run it was, with its easy pace; the engine tries the next easy day, and lets the session go when none can. The same holds for a session that cannot be measured against the day: one with no distance, with a timed part the rule keeps, or with steps the structure trigger would refuse, which fit no day of any length. Steps in the older `{count, rep, recovery}` spelling, or with fields no client reads, are first put in the form the table takes. A plain session with no steps runs the day's distance.

Keeping the repeat and its pace follows Daniels: an interval session trains through minutes spent near VO2max, which each repeat takes about two minutes to reach, and running faster adds stress and no benefit, so what gives is the number of repeats (read in [a reader's notes on *Daniels' Running Formula*](https://run.wxm.be/books/jack-daniels-running-formula.html), not in the book). The notes give no smallest session; the half and the two repeats are ours. A race-week taper on a walk/run day already loses repeats the same way ([training.md](training.md)).

The client names the session and sends no pace and no step. The distance it sends for that day is not read either: the server works it out from the two stored rows, writes that, counts that in the distance sum and records that as `after`, so the card, the day and **Keep the original week** all hold the same figure. A session the day cannot take is answered `stale`. A client that is wrong or tampered with has nowhere to put a harder workout: anything else it sends is not read. The server takes the targets only from a session of the kind the day becomes, in the same plan week, dated before today and before the day, not done and not skipped. When the named row is not that (the runner has since run it, skipped it, moved it or changed its kind), the answer is `stale`, the client reads the plan again and the engine decides again. A change that names a session without the day becoming a key session from another kind, names one twice, or names something that is not an id is refused (`22023`).

The missed session is read and never written. The day's own targets go into the change's `restore`, so **Keep the original week** makes it the easy run it was, with its own pace. Steps the day had from before the structure trigger are kept there in the form it takes (`private.savable_workout_structure`), or left out when no client could run them, so they never block the way back.

After missed days the first session back swaps days with an easy day instead ([Missed days](#missed-days-missed_days)); nothing is copied there, since each workout keeps its own row and only the dates trade.

## What it never does

Guarantees of the engine: every result `autoAdjustPlan` returns keeps all of these. Where `apply_plan_adjustment` also refuses a call that breaks the rule, the line says so; that is the only server behaviour claimed here.

- **The past is frozen.** No workout dated before today changes. Engine, and enforced by `apply_plan_adjustment`.
- **Done and skipped workouts are left alone.** Engine, and enforced by `apply_plan_adjustment` (it answers `stale`).
- **The taper is sacred.** Nothing in a `taper` or `race` week changes. Engine, and enforced by `apply_plan_adjustment`.
- **Race day never moves.** A `race` workout and the workout on the plan's last day are never touched. Engine, and enforced by `apply_plan_adjustment`.
- **No distance is added.** The distances after, at two decimal places, never add up to more than the distances before. Engine, and enforced by `apply_plan_adjustment`, which rounds each distance to two decimals before it compares, sums and stores.
- **No workout leaves its plan week.** Engine, and enforced by `apply_plan_adjustment`.
- **A date only changes as a swap** of two workouts of the same plan week, and both are in the result, also in a week with empty days. Engine, and enforced by `apply_plan_adjustment` (a move onto a day no other change frees is refused).
- **No session from nothing.** A rest day, or a session with no distance (a timed one), keeps its kind or becomes `rest` or `easy`, nothing harder, and is never the day that takes a missed session. Engine, and enforced by `apply_plan_adjustment`.
- **A key session only lands on an easy day with no hard day beside it**, and only at that day's distance or less. The distance is the server's as well; the hard day beside it is an engine guarantee.
- **A day that takes a session takes that session's targets, never the client's.** The engine names the missed session and sends no pace or step. `apply_plan_adjustment` reads them from the stored row, answers `stale` when the row is not a missed session of the same week and kind or too little of it fits the day, and shortens the session by the same rule the engine used.
- **Nothing is added after missed days.** While a run of missed days is on, and for the sessions missed inside it afterwards, no long run is stretched and no key session is moved onto another day. Engine guarantee.
- **A miss the runner answered starts nothing.** Engine guarantee, given `answeredIds`.
- **One adjustment per call**, of at most 20 changes. Engine; `apply_plan_adjustment` refuses more than 20.
- **One adjustment per key.** Engine, given `handledKeys`; `apply_plan_adjustment` also answers a repeated key with the first row's id and writes nothing.

## Keep the original week

`revert_plan_adjustment` puts back what it still can and returns how many workouts it restored. It skips a workout that is now done or skipped, one whose day (now, or the day it would go back to) is before today, and one that no longer matches what the adjustment left. So a revert can leave part of an adjustment in place, or restore nothing and return 0; the host says which.

The engine does not look at reverts. The row keeps its key whether its changes were put back in whole, in part or not at all, the host passes that key in `handledKeys`, and the rule proposes nothing more for that occurrence. A half-restored week is not a new miss: nothing in it is past and undone that was not before.

## A plan from a coach

A plan a coach assigned adjusts under the same Pro gate and the same rules as any other (decisions § 3596). The engine does not know who assigned the plan and neither host asks.

- **The coach is told.** After `apply_plan_adjustment` records the adjustment it sends the coach who assigned the plan one in-app `plan_adjusted` notification, which opens the athlete's plan. Only a coach whose link with the runner is still active is told; a plan from a former coach adjusts and tells nobody. While an earlier notice about the same plan is unread it is refreshed, not repeated. The notice never goes to email or push.
- **Fail closed.** If the notice cannot be written the whole call fails and the plan is not adjusted. A free runner is refused before anything is written, and the coach hears nothing of it.
- **Keep the original week**, when the coach has not read the notice, sends them nothing. The unread notice is withdrawn when nothing it tells of is left in the plan: every change of this adjustment went back, and so did every other adjustment the coach was told of since the last notice they read. Otherwise it stays, since the plan still differs.
- **Keep the original week, when the coach has read the notice, tells them** (decisions § 3661, migration `20280806200000`): one in-app `plan_adjustment_reverted` notification, "{name} chose to keep the original week on a plan you assigned", which opens the same page. It is sent when at least one workout went back, in whole or in part; a revert that put nothing back changed nothing and sends nothing. While an earlier one about the same plan is unread it is refreshed, so adjust, revert, adjust and revert again leaves at most one unread notice of each kind. "Read" is per adjustment: a read `plan_adjusted` notice dated at or after it. A notice the coach cleared from their list counts as read. Only the coach the plan names now, with an active link, is told, and only of a change they were told of: `private.plan_adjustment_coach_notices` keeps which coach was sent the notice of each adjustment, so a coach who took the plan over hears nothing of an earlier one. A former coach, a coach linked after the change and a plan with no coach hear nothing.
- **What the coach can see.** The plan as it now stands, through the coach's read of an athlete's plan, and since `20280802100000` what each adjustment changed (decisions § 3612). See [What the coach reads](#what-the-coach-reads).

### What the coach reads

- **Who.** The coach the plan names in `assigned_by_coach_id`, while their `coach_athletes` link with the runner is `active`, on a plan that is not a template. That is the coach `apply_plan_adjustment` tells, so the people who can read a change are the people who were told of it. A second coach of the same runner who did not assign the plan, a former coach, a stranger and a signed-out caller read nothing, and the adjustments of a plan the runner made for themselves stay the runner's alone even when they have a coach. The read ends the moment the link does.
- **How.** One more SELECT policy on `plan_adjustments` (`assigning coach reads athlete plan adjustments`) beside the owner's. No RPC, no view, no new grant: `authenticated` still holds SELECT alone on the table, and `apply_plan_adjustment` and `revert_plan_adjustment` still refuse anyone but the plan's owner. No flag gates it; the feature has none to reuse, and the gate is the policy.
- **What.** The rows as the runner reads them: the trigger, the week, and each workout's date, kind and distance before and after, with the server's `restore` targets. Reverted adjustments are included.
- **The coach's card (web).** `PlanAdjustmentsCoachCard.svelte` mounts on the plan page when `coachSeesAdjustments` says the viewer is the assigning coach of someone else's plan. It lists up to `COACH_ADJUSTMENT_LIMIT` (10) adjustments, newest first, each with the day it was made, why (the four triggers in the third person), and the before and after of every workout, parsed by the runner's own `storedAdjustmentLines`. A reverted adjustment stays in the list, with what Keep the original week did: "Your athlete kept the original week." when it all went back, "Your athlete put back 1 of 2 runs. The others are done, skipped, changed or in the past." when part did, and that they asked but nothing could go back when none did. The count is `plan_adjustments.restored_count`, stored by the revert; a row reverted before that column says only that the athlete kept the original week. The card has no apply and no revert. Its states are loading, none ("This plan has not changed itself"), the list, and a failed read with **Try again**; `coachCardState` puts a failed read ahead of an empty list, so a read that failed never says nothing changed. The view model is `plan_adjust_coach_view.ts`, web only: the coach's view of an athlete's plan is a web surface (decisions § 24), and mobile has no coach card.
- **The runner is told (web and mobile).** On the runner's own card for a plan a coach assigned, one sentence: "Your coach is told about this change and can see it." It shows only when the runner's link with that coach is active, the same condition the server uses for the notice and the read; when that lookup fails or has not answered, the sentence stays away and the card is otherwise unchanged. Web asks `coachLinkIsActive` (`planAdjust.coachTold`). The phone's plan screen asks the existing `fetchMyCoaches` (active links only) for the assigning coach in `_loadCoachTold`, an auxiliary read beside the plan load that the card never waits for, and passes the answer to `PlanAdjustmentCard` as `coachTold` (`planAdjustCoachTold`, all seven ARBs); pinned by `plan_detail_auto_adjust_test.dart`. The help guide says the same: that coach can see what changed while they are the runner's coach, and only the runner can keep the original week.

## What the host supplies

`handledKeys` and `answeredIds` come from the host, not from the plan snapshot: the engine cannot see `plan_adjustments` rows or the runner's answers to the missed-workout prompt. A host that leaves them out gets the rules without those two guarantees; the server still refuses a second row for the same key.

## The occurrence key

`autoAdjustKey` builds `<trigger>:<plan id>:w<week index>`. The week is the current plan week for `missed_days` and `missed_session`, the first week back for `pause_return`, and the week the long run was missed in for `missed_long_run`. The server keeps one row per plan and key and answers a repeat with the first row's id, so a second open, a second device, or the same miss seen a day later cannot adjust twice.

The host passes the keys of the plan's existing rows as `handledKeys`. A rule whose key is there proposes nothing, so an adjustment that was applied, or one the runner undid with **Keep the original week**, is never offered again, and it no longer hides a later trigger: after a make-up in week 2, a tempo missed that Tuesday is still seen.

## Tests

`apps/web/src/lib/training/plan_auto_adjust.test.ts` ↔ `apps/mobile_android/test/plan_auto_adjust_test.dart` (equal counts) cover each trigger, each never-rule, the swap, the session a day takes over, the paid-for make-up, mile distances (one fixed case and a sweep of 625), answered misses and the key. A set of them apply a result to the fixture as the server would, add its key to `handledKeys`, keep or advance the date and run the engine again, asserting that the week's total never grows and the same miss is never answered twice. Every result in them is also run through a check of the server's refusal rules. The RPC's own rules are pinned by the pgTAP suites beside the migration; `workout_shorter_session_test.sql` runs `private.shorter_session` over the cases both clients' `shorterSession` tests read (`fixtures/workout_structure_cases.json`), `plan_last_pause_test.sql` holds when a pause is kept and when it is forgotten, `plan_adjustments_structure_test.sql` holds the copied targets, the shortened session, the revert, and what a call may not name or send. The coach's notice is pinned by `plan_adjustments_coach_test.sql`, what a revert tells them by `plan_adjustments_revert_notice_test.sql`, and who reads the rows by `plan_adjustments_coach_read_test.sql`. The coach's card is covered by `plan_adjust_coach_view.test.ts` and `tests-e2e/coaching/coach-plan-adjustments.spec.ts`, which also holds the runner's sentence.

What the plan page and the plan screen say about an adjustment (which one the card shows, its lines, the revert outcome, the free line, and the `pause` a host hands the engine) is the `plan_adjust_view` parity pair, `apps/web/src/lib/training/plan_adjust_view.ts` ↔ `apps/mobile_android/lib/plan_adjustment_view.dart`. Their suites share 47 cases under the same names, the stored pause and its ranking against a kept break among them. The web suite has 7 more, each named `web only:` (an adjustment whose date does not read and another plan's resume, which the phone's typed rows and `storedPlanPause` cannot hold; the preview links; the apply attempts, which the phone keeps in `PlanAdjustmentsController`), and the phone suite 3 in its `phone only` group (the line kind, the read window, the break-offer wait). The phone suite reads the refusal kinds through `planAdjustmentRefusal` and `planAdjustmentRuleRefusal`, and the pause through `storedPlanPause`, `answeredBreakPause` and `planPauseForEngine` together. On both, the `pause` is read from the stored `plan_break_dismissed` answer, never from the break still being detected.
