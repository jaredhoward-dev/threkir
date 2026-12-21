# Threkir Training

Plain-language check-ins on your running, read from your own Threkir account.

## What it does

- **Weekly training review.** Ask Claude "how did my week go?" and get a short recap: how much you ran, how it compares with the last few weeks, which planned workouts you did, skipped or missed, and one thing to try next week. Asked on the first day of a new week, it reviews the week that just ended.
- **Race-week taper check.** Ask "am I ready for my race?" and Claude checks whether you are easing off the right amount before race day. If a hard workout sits too close to the race, Claude suggests a change and only saves it after you say yes.

Neither skill gives medical advice. If you mention pain or an injury, Claude suggests checking with a doctor or physiotherapist.

## Use it

1. Add this plugin, then connect the Threkir connector on the plugin's Connectors tab and sign in to Threkir.
2. On the Threkir consent screen, choose Allow.
3. Ask Claude about your week or your next race, or type `/` and pick a skill.

## What it reads and sends

The skills use the Threkir connector only. They read your run summaries (date, type, distance, time, pace, climb), your weekly totals, your training plan with its past and coming workouts (their targets, steps and notes, whether each was done, skipped or missed, and who wrote the plan), your race calendar and your follow-along sessions. They never read GPS tracks or heart rate, and never the notes you write on your runs. A workout note that mentions heart rate is not shared with Claude.

The weekly review only reads. The taper check can change your planned workouts, and only in three steps: Claude drafts the change, which changes nothing, shows you what would change and any warnings, and saves it only after you say yes. A change to a plan from your coach goes to your coach to approve. You can ask Claude to undo a saved change, which puts the plan back as it was. Claude cannot change a race, a workout you have done, or anything other than your planned workouts, and these changes work only if Threkir has its write tools switched on.

Activities that came into Threkir from Apple Health, Health Connect, Strava or Garmin are not shared with Claude, so totals can read lower than you expect.

The plugin stores nothing itself. You can disconnect Claude at any time in Threkir under Settings, Integrations, Connected apps.
