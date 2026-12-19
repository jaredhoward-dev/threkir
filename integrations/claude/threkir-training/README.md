# Threkir Training

Plain-language check-ins on your running, read from your own Threkir account.

## What it does

- **Weekly training review.** Ask Claude "how did my week go?" and get a short recap: how much you ran, how it compares with the last few weeks, how it lines up with your training plan, and one thing to try next week.
- **Race-week taper check.** Ask "am I ready for my race?" and Claude checks whether you are easing off the right amount before race day. If a hard workout sits too close to the race, Claude suggests moving it and only moves it after you say yes.

Neither skill gives medical advice. If you mention pain or an injury, Claude suggests checking with a doctor or physiotherapist.

## Use it

1. Add this plugin, then connect the Threkir connector on the plugin's Connectors tab and sign in to Threkir.
2. On the Threkir consent screen, choose Allow.
3. Ask Claude about your week or your next race, or type `/` and pick a skill.

## What it reads and sends

The skills use the Threkir connector only. They read your run summaries (date, type, distance, time, pace, climb), your weekly totals, your training plan and planned workouts, your race calendar and your follow-along sessions. They never read GPS tracks, heart rate or notes. The taper check can move one planned workout to another day of the same week, only when you agree and only if Threkir has its write tools switched on.

Activities that came into Threkir from Apple Health, Health Connect, Strava or Garmin are not shared with Claude, so totals can read lower than you expect.

The plugin stores nothing itself. You can disconnect Claude at any time in Threkir under Settings, Integrations, Connected apps.
