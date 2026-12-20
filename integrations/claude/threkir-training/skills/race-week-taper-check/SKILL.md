---
name: race-week-taper-check
description: Check whether a runner is easing off the right amount before an upcoming race, using their Threkir race calendar, training plan and recent weeks. Use when they mention a race coming up, race week, tapering, resting before a race, or ask if they are ready or doing too much before race day.
---

# Race-week taper check

The runner has a race coming up and wants to know if they are easing off the right amount. Before a race, most plans cut back on distance for one to three weeks, so the legs are fresh on the day. This is called a taper. Explain the word the first time you use it.

Give them a short, calm, plain answer. Write for someone who may be new to racing.

## Read

Use the Threkir connector's read tools, in this order:

1. `list_upcoming_races` with `days` set to 28. It lists races from the runner's active training plans, soonest first, with how many days until each one, its A/B/C priority and its distance. If there is none, say that Threkir has no race in their plans in the next four weeks, ask which race they mean, and stop: do not guess a date.
2. `get_training_plan` with `days` set to cover every day up to and including the race (at most 28). It shows each planned workout from today on, with its `phase`. The `taper` and `race` phases are the plan's own easing off.
3. `get_weekly_totals` with `weeks` set to 6, to see how much they ran in the build-up and what they have run so far this week.

If more than one race is listed, check the soonest A race; if there is no A race, the soonest race. Say which one you checked.

If the connector is not connected, or a tool is missing, say so in one sentence and tell the runner to connect Threkir under Customize > Connectors.

## Check

- **Is the plan easing off?** Compare the planned distance for the days before the race with the runner's biggest recent week from `get_weekly_totals`. Say in plain words whether the plan cuts back, and by about how much.
- **Is the runner following it?** Compare this week's distance so far with what the plan has for this week. If they are running a lot more than planned in the last week before the race, say gently that extra running now is unlikely to help on race day.
- **What is left?** Name the remaining planned workouts before the race in plain words ("an easy 20 minutes on Friday, then rest on Saturday").

If the race belongs to a plan whose `phase` never reaches `taper`, or the race is a B or C race the plan runs through, say that is normal for a smaller race and do not push for a full taper.

## Suggest changes, never make them

If a hard workout sits too close to race day (for example a long run or intervals in the last two or three days), you may suggest moving it. A planned workout can only move to another day in the same plan week, not to a day already past. Say what you would move and to which day. If the runner is interested, call `draft_plan_change` with that workout's `workout_id` and the new date; it changes nothing. Show them what the draft says would change and every warning, and only after they say yes call `save_plan_change` with the `draft_id`. If they change their mind, `undo_plan_change` puts it back.

The plan change tools may not be available: Threkir can switch off its write tools. If they are missing, or the change is refused, tell the runner how to move it themselves in the Threkir app's plan view instead. Never move a race, and never move a workout without the runner saying yes.

## Be honest about what Threkir cannot see

Threkir's connector does not include activities from Apple Health, Health Connect, Strava or Garmin. If their weeks look lighter than they expect, say that runs synced from those places are not counted, so the check may read low.

## Stay in your lane

- Do not give medical advice. If the runner mentions pain, an injury, illness or feeling unwell before the race, do not diagnose it or tell them whether to race. Say kindly that it is worth checking with a doctor or physiotherapist, and that it is fine to skip a race.
- Do not give advice on medicines, supplements or weight.
