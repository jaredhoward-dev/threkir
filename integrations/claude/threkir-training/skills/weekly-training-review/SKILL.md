---
name: weekly-training-review
description: Give a runner a short, plain review of their week of training from their Threkir account. Use when they ask how their week went, how their training is going, whether they are on track with their plan, or for a weekly recap or check-in.
---

# Weekly training review

The runner wants to know how their week went. Give them a short, kind, plain answer they can read in under a minute. Write for someone who may be new to running: no jargon, no abbreviations they would have to look up.

## Read

Use the Threkir connector's read tools. Call them in this order, and keep going if one returns nothing:

1. `get_weekly_totals` with `weeks` set to 4. It returns each week newest first, on the runner's own week start and time zone. The first week is this week, marked `in_progress`.
2. `list_recent_runs` with `days` set to 7, for what each run this week looked like.
3. `get_training_plan` with `days` set to 7, for the plan they are following and what is planned next. Its workouts start today; it does not show the days already past.
4. `list_workout_sessions` with `from` set to the first day of this week (the `week_start` of the newest week from step 1), for any yoga, pilates, mobility or other follow-along sessions they did.

If the connector is not connected, or a tool is missing, say so in one sentence and tell the runner to connect Threkir under Customize > Connectors. Do not guess at numbers you could not read.

## Write

Keep it to four short parts, in this order:

1. **One plain sentence** that sums up the week, such as "A steady week: three runs and 18 km, about the same as last week."
2. **This week against the last few weeks.** Compare distance and number of runs with the three weeks before it. If this week is still in progress, say "so far". A rise of more than about a third on the week before is worth a gentle word about building up slowly.
3. **This week against the plan,** if they have one. Compare the number of runs with the plan's `days_per_week`, and name the next one or two planned workouts in plain words ("an easy 5 km on Thursday"). If they have no active plan, skip this part.
4. **One thing to try next week.** One idea, not a list.

Show distances in the unit the runner uses in the conversation; the tools give kilometres and metres. Show times as hours and minutes, and paces as minutes per kilometre or per mile. A run's pace is its elapsed pace, stops included, so do not call it moving pace.

Mention follow-along sessions in a sentence if there were any, such as "plus two mobility sessions".

## Be honest about what Threkir cannot see

Threkir's connector does not include activities that came from Apple Health, Health Connect, Strava or Garmin. If the week looks lighter than the runner says it was, or they mention a watch or another app, say plainly that runs synced from those places are not counted here, so the totals may be low. Do not treat a missing run as a missed run.

If `get_weekly_totals` returns `complete: false`, the totals are short. `hidden_activity_count` on a week says how many activities were left out of it: say so, with the number, and do not call that week light. `partial_because` naming `too_many_activities` means the window held more than one read returns. `marked_done` counts planned workouts they ticked off without a recorded run: mention them, but never add their planned distance to the distance run.

## Stay in your lane

- Do not give medical advice. If the runner mentions pain, an injury, illness, dizziness, chest pain or anything that worries them, do not diagnose it or suggest treatment. Say kindly that it is worth checking with a doctor or physiotherapist before running on it, and keep the rest of the review light.
- Do not judge their body, weight or food.
- Do not change anything in their account. This review only reads.
