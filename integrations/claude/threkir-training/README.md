# Threkir Training

Plain-language help with your training, using your own Threkir account.

## What it does

- **Weekly training review.** Ask Claude "how did my week go?" and get a short recap: how much you ran, how it compares with the last few weeks, which planned workouts you did, skipped or missed, and one thing to try next week. Asked on the first day of a new week, it reviews the week that just ended.
- **Race-week taper check.** Ask "am I ready for my race?" and Claude checks whether you are easing off the right amount before race day. If a hard workout sits too close to the race, Claude suggests a change and only saves it after you say yes.
- **Log a workout.** Tell Claude about a gym workout or a run you did. Claude asks for anything missing, shows you what it will save, and saves it once after you say yes.
- **Fix a mistake.** Ask Claude to undo or correct something that was logged wrongly. Claude tells you whether it is done, or waiting for your own answer in Threkir.
- **Weekly tidy-up.** Ask Claude to tidy your week. It points out what looks wrong or missing, such as a likely duplicate, a planned workout not ticked off or a day with no water logged, and offers each fix in turn.

No skill gives medical advice. If you mention pain or an injury, Claude suggests checking with a doctor or physiotherapist.

## Use it

1. Add this plugin, then connect the Threkir connector on the plugin's Connectors tab and sign in to Threkir.
2. On the Threkir consent screen, choose Allow.
3. Ask Claude about your week or your next race, or type `/` and pick a skill.

## What it reads and sends

The skills use the Threkir connector only. They read your run summaries (date, type, distance, time, pace, climb), your weekly totals, your training plan with its past and coming workouts (their targets, steps and notes, whether each was done, skipped or missed, and who wrote the plan), your race calendar and your follow-along sessions. The logging, fixing and tidy-up skills also read your gym workouts and, with health data consent turned on in Threkir, your food log, your water for a day and your saved meals. They never read GPS tracks or heart rate, and never the notes you write on your runs. A workout note that mentions heart rate is not shared with Claude.

The weekly review only reads. The taper check can change your planned workouts, and only in three steps: Claude drafts the change, which changes nothing, shows you what would change and any warnings, and saves it only after you say yes. A change to a plan from your coach goes to your coach to approve. You can ask Claude to undo a saved change, which puts the plan back as it was. The taper check cannot change a race or a workout you have done.

The other three skills can add to your account and change it, always one thing at a time and only after you say yes:

- **Adding.** A gym workout or a run you describe, a follow-along session you finished from one of your own session plans, water you say you drank, or food you say you ate. A gym workout is saved private. A run gets your own default visibility for new runs, which can be public; Claude tells you that before saving.
- **Taking back what a connected app added.** A gym workout, a food entry or water that Claude or another connected app logged can be removed or corrected at once.
- **Changing what you entered yourself.** For a gym workout, a gym routine, a finished follow-along session, a food entry, a day's water total, a saved meal or a run, Claude cannot change it on its own say. It can ask to correct one of these or, except for a water total or a saved meal, to delete it. For a run it can ask to change the title, notes, activity type or did-not-finish, and the distance, time or start of a run you typed in; a recorded or imported run keeps its distance, time and start. Threkir shows you the request under Waiting for you, and nothing changes until you approve it yourself: there, or on a question Threkir itself puts to you in the chat, where your app can show one. A yes you type to Claude is not enough.

Something removed may be kept under Recently deleted in Threkir for a time, where you can restore it; Claude tells you whether it was. Each of these works only if Threkir has that tool switched on, and you choose in Threkir how much a connected app may change.

Activities that came into Threkir from Apple Health, Health Connect, Strava or Garmin are not shared with Claude, so totals can read lower than you expect.

The plugin stores nothing itself. You can disconnect Claude at any time in Threkir under Settings, Integrations, Connected apps.
