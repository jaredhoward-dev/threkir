# Exercise demonstrations

A moving figure and a how-to text for a movement in a session plan (issue
#1692). The app draws the figure from pose data that ships with it: SVG on web,
a painter on mobile. The phone bundles the files, so they work with no
connection. Web loads them as a separate chunk when the session player opens
with the gate on, so a connection lost after that does not take the figure
away; a web page opened with no connection does not load at all
(§ With no connection on web).

**Status: built for 22 movements (21 drawings): the first routine and seven more from the official routines, and off
for everyone.** No drawing or text has been checked by someone qualified. The
`exercise_demos` flag stays off until that check is done and the owner agrees
(owner decision on #1692, 2026-12-22).

## Files

| What | Where |
|---|---|
| Poses, one file per drawing | `apps/web/src/lib/exercise_demos/movements/<id>.json` |
| How-to text, one file per movement | `apps/web/src/lib/exercise_demos/howto/en/<id>.json` |
| Skeleton, interpolation, strokes (TS) | `apps/web/src/lib/exercise_demos/pose.ts` |
| The same in Dart | `apps/mobile_android/lib/exercise_demo_pose.dart` |
| Cases both matchers must agree on | `fixtures/exercise_demo_match_cases.json`, written by hand |
| Cases both halves must agree on | `fixtures/exercise_demo_cases.json` (poses and drawings, and the value of each ease along a span), written from `pose.ts` by `pnpm gen:exercise-demo-cases`; `pose.test.ts` fails when the committed file is not what the module computes |
| Matching and loading (web) | `apps/web/src/lib/exercise_demos/match.ts`, `load.ts` (the gate read and a lazy import of `library.ts`, so nothing is downloaded while the gate is off) |
| Figure and how-to text (web) | `apps/web/src/lib/components/ExerciseDemo.svelte` |
| The way to it from a list or a form (web) | `apps/web/src/lib/components/ExerciseDemoLink.svelte`, fed by `exercise_demos/use_library.svelte.ts` |
| Bundle, matching and gate (phone) | `apps/mobile_android/lib/exercise_demos.dart`, `exercise_demo_gate.dart` |
| Figure, how-to sheet and the way to it from a list or a form (phone) | `apps/mobile_android/lib/exercise_demonstration.dart` (`ExerciseHowToEntry`) |
| The copy the phone bundles | `apps/mobile_android/assets/exercise_demos/exercise_demos.json` (and the iOS twin): every pose and how-to file in one, written by `pnpm gen:exercise-demos` |
| Checker and size budget | `scripts/check_exercise_demos.mjs` |
| Contact sheet for authoring | `scripts/exercise_demos/preview.mjs` |

The web folder is the source. The phone's copy is generated and committed;
CI fails when it drifts.

## Pose file

```json
{
  "id": "squat",
  "view": "side",
  "duration_ms": 4000,
  "still_at": 0.5,
  "floor_y": 180,
  "shoulder_half": 0,
  "hip_half": 0,
  "props": [{ "type": "line", "from": [230, 40], "to": [230, 180] }],
  "accent": ["thigh_r", "shin_r"],
  "keyframes": [
    { "at": 0, "root": [150, 99], "angles": { "spine_lower": -90, "...": 0 } },
    { "at": 0.5, "ease": "inout", "root": [132, 135], "angles": { "...": 0 } },
    { "at": 1, "root": [150, 99], "angles": { "...": 0 } }
  ]
}
```

- The view box is 320 x 200. `root` is the pelvis.
- Every keyframe gives an angle for all 13 segments: `spine_lower`,
  `spine_upper`, `head`, `upper_arm_l`, `forearm_l`, `upper_arm_r`,
  `forearm_r`, `thigh_l`, `shin_l`, `foot_l`, `thigh_r`, `shin_r`, `foot_r`.
  Lengths are fixed in `pose.ts`.
- An angle is the direction the segment points, in degrees: 0 is right, 90 is
  down, -90 is up, 180 is left. Standing and facing right: spine and head -90,
  arms, thighs and shins 90, feet 0.
- Angles are interpolated as plain numbers and never wrapped. Keep a segment's
  angle continuous from one keyframe to the next (write 190, not -170, after
  170).
- `at` runs from 0 to 1. The first keyframe is at 0, the last at 1, and the
  last repeats the first, so the loop has no jump.
- `ease` is how the figure arrives at a keyframe: `inout` (default),
  `linear`, `in` or `out`. See [Easing](#easing).
- `view: "side"`: the `_l` limbs are the far side and are drawn muted, behind
  the body. `view: "front"`: both sides are drawn alike, and `shoulder_half`
  and `hip_half` spread the joints (`_l` at -x, `_r` at +x).
- `accent` names the segments that are working; they take the accent colour.
- `props` are lines and unfilled rectangles in the muted colour: a wall, a
  chair, a step. `floor_y` draws the floor line, or `null` for none.
- `still_at` is the loop position shown when the reader has asked for reduced
  motion. Choose the pose that best shows the movement.

Colours come from the theme, the same tokens the help illustrations use: ink is
the text colour, muted and accent are the theme's, and the head is filled with
the surface colour.

### Easing

A span is the stretch from one keyframe to the next. With `u` the fraction of
the span's time that has passed, the figure has covered `f(u)` of the way to
the keyframe it is arriving at. Speeds below are in units of the span's mean
speed (its travel divided by its time).

| `ease` | `f(u)` | Speed leaving | Speed arriving | Use it when |
|---|---|---|---|---|
| `inout` | `u * u * (3 - 2 * u)` | 0 | 0 | the figure rests at both keyframes |
| `linear` | `u` | 1 | 1 | the figure passes through both keyframes |
| `in` | `u * u * (3 - u) / 2` | 0 | 1.5 | it rests at the keyframe it leaves and passes through the one it arrives at |
| `out` | `u * (3 - u * u) / 2` | 1.5 | 0 | it passes through the keyframe it leaves and rests at the one it arrives at |

`in` and `out` are the two halves of `inout`. Their speed only rises (`in`) or
only falls (`out`), never goes above 1.5, and the acceleration is zero at the
moving end. Every curve is 0 at `u = 0` and exactly 1 at `u = 1`.

A keyframe the figure passes through (one that exists only to keep a planted
foot or hand still, say) joins without a jump in speed only when the speeds on
its two sides are equal, value by value: each angle and each root coordinate
is interpolated on its own.

- **`in` then `out`.** Both meet at 1.5 times their span's mean speed, so the
  join is smooth when the two spans take the same time and cover the same
  travel. Put the keyframe half way in time and make it the half-way pose
  (root and free angles the mean of the poses either side). The two spans are
  then exactly one `inout` over both.
- **`in`, `linear`, `out`.** The `linear` span runs at its own mean speed and
  the eased spans meet it at 1.5 times theirs. For the same time, give each
  eased span two thirds of a `linear` span's travel; for the same travel, make
  each eased span 1.5 times as long. Three spans of equal time and equal
  travel cannot join smoothly: a curve that starts at rest and covers its span
  has to go faster than its mean speed somewhere, and one made to end at
  exactly the mean speed would surge above it on the way and visibly slow
  down before the join. The format has no such curve.
- **A planted limb.** Its angles at a pass-through keyframe come from where
  the foot or hand has to be, not from a share of the travel, so a jump
  in their speed remains at each join (up to about three to one in `squat`
  and `push-up`) and the foot or hand drifts a little
  between keyframes. More pass-through keyframes make both smaller.

`squat` and `push-up` use the second pattern: each way is four spans of equal
time, `in`, `linear`, `linear`, `out`, with the pass-through keyframes at 20%,
50% and 80% of the way (travel in the ratio 2 : 3 : 3 : 2). The pelvis of the
squat and the body angle of the push-up are placed at those shares and the
planted legs and arms are solved from the fixed ankles and hands. The squat's
ankles stay within 0.6 of a view-box unit of where they start and the
push-up's hands within 0.5.

`step-up` uses the same pattern with a rest between its parts: the lead foot
swings onto the box (`in`, `linear`, `out`), the figure holds with that foot
planted and the lower foot flat (the `still_at` frame), then rises (`in`,
three `linear`, `out`) and holds on top; the way down is the same keyframes in
reverse. Each swinging foot has keyframes that carry it over the corner of the
box, so it stays 2 units or more above the top, and the foot on the box stays
within 0.9 of a unit of where it was planted.

The checker refuses any other value. In the app, a value the format does not
name is drawn as `inout`, on web and on the phone alike.

## How-to file

```json
{
  "id": "slow-squat",
  "demo": "squat",
  "names": ["Slow squats", "Slow squat"],
  "title": "Slow squats",
  "figure_label": "A person lowering slowly into a squat and standing up",
  "setup": "Set up as for a squat.",
  "steps": ["Take 4 seconds to go down.", "Take 1 second to stand up."],
  "feel": "The same muscles as a squat, tiring sooner.",
  "avoid": "Speeding up near the bottom; losing the flat back as you tire.",
  "easier": "Lower to a chair.",
  "sides": "No sides.",
  "reviewed": null
}
```

- `demo` names the pose file. Two movements can share one drawing.
- `names` are the exact names a movement is matched by. A session plan's
  movement is free text, so both sides are folded with the exercise name fold
  (`normaliseExerciseName`) and compared for equality. Nothing is matched by a
  guess, and no folded name appears in two files. With no match the player
  shows its usual layout and no empty box.
- `figure_label` is what a screen reader hears for the figure.
- `reviewed` is `null` until a qualified person has checked the form, then
  `{ "by": "...", "on": "YYYY-MM-DD" }`. While it is `null` the app shows "Not
  yet checked by someone qualified" with the text.
- The text is English only. Translation waits on an owner decision (#1692), so
  these files are outside the i18n catalogue. The headings around the text
  ("Set up", "Avoid" and the rest) are ordinary catalogue keys in all seven
  languages.

## The gate

`exercise_demos` is a `private.feature_flags` row, off by default, read through
`public.exercise_demos_enabled()`. Web and mobile show nothing while it is off.

- **Per user.** Web asks once per signed-in user per tab; the phone asks with
  the home screen's plan overview, and sign-out turns its gate off at once. A
  second account on the same device is off until the server answers for it.
- **With no connection.** Each client keeps the last "on" the server gave that
  user (web `localStorage` key `run_app.exercise_demos_gate_v1:<user id>`,
  phone SharedPreferences key `exercise_demos_on_for`) and uses it only when a
  read fails. A server "off" removes it, so does signing out on the phone, and
  with nothing kept a failed read is off. A switch turned off on the server
  therefore reaches an offline device when it next connects.
- **Reviewed.** A how-to counts as reviewed only when `reviewed` holds a
  non-empty `by` and `on`; anything else shows "Not yet checked by someone
  qualified".

It is turned on in `apps/backend/ops/prod_config.json`, with the sign-off
link. Local stacks and CI turn it on in `seed.sql`; production stays off
until `prod_config.json` changes.

## Authoring a drawing

1. Write the pose file.
2. `node scripts/exercise_demos/preview.mjs <file> <out.svg> 8`, then
   `magick <out.svg> <out.png>`, and look at the frames. 16 frames show the
   timing of an ease better than 8.
3. Expect two or three passes. Look for a foot through the floor, a limb that
   swings the long way round, and a range of motion larger than the how-to
   text asks for.
4. `node scripts/check_exercise_demos.mjs`, then `pnpm gen:exercise-demos`.

Budget: 10 kB a pose file, 1 MB for the folder and for the phone's bundle
(10,000 and 1,000,000 bytes). 20 of the 21 drawings are 1.4 to 4.4 kB
each, `step-up` is 9.3 kB (21 keyframes), and the bundle is 50 kB.

## In the session player

The figure sits in the player's demonstration slot, above the movement's name.
During a rest it shows the movement the rest leads to. With no match, or the
gate off, the player is laid out as it was before.

- **Web:** the how-to text is a closed "How to do it" disclosure under the
  figure. The animation stops while the figure is off screen or the tab is
  hidden.
- **Phone:** "How to do it" under the figure opens the text in a bottom sheet,
  so the countdown and controls do not move. The gate is read with the home
  screen's plan overview, and the bundle is read only when the gate is on.
- With reduced motion the figure holds `still_at` and nothing animates: the
  `prefers-reduced-motion` query on web, Android's "Remove animations" or iOS's
  "Reduce Motion" on the phone (`reduceMotion()` in `ui_kit` reads both).
- A file that cannot be read or drawn counts as no match. A failure while
  drawing is caught and logged, and the player carries on without the figure.

## Where a movement is picked

Outside the session player a movement gets one small way to its how-to, and
no figure is drawn until it is used, so nothing animates in a list.

- **Web:** a "How to do it" text button (`ExerciseDemoLink`) opens a dialog
  titled with the movement, holding the same figure with its text already
  open. A screen reader hears "How to do it: Squats".
- **Phone:** a 48 dp icon button with the "How to do it" tooltip
  (`ExerciseHowToEntry`) opens the session player's bottom sheet with the
  figure above the text. It is an icon because the words do not fit beside a
  name on a 320 dp row at 2x text.
- **Nothing is shown** while the gate is off, the library has not arrived, or
  the name matches no drawing: no button, no gap. The name is matched the way
  the player matches it, so a field shows the button once what is typed is
  exactly a name a how-to lists.
- Web reads the library once per surface (`exerciseDemoLibrary()`), through
  the same gated loader the player uses, so with the gate off these surfaces
  download nothing either. The phone listens to the gate and the bundle the
  home screen already read.

| Surface | Web | Phone |
|---|---|---|
| Session player | figure in the demonstration slot | the same |
| Session plan page, each movement | `routes/sessions/[id]` | `session_detail_screen.dart` |
| Session plan editor, the open movement | `SessionPlanEditor.svelte` | no editor on the phone |
| Gym session runner, the current exercise | `GymExecutionBand.svelte` (library handed down by `GymSessionRunner`) | `gym_execution_band.dart` |
| Exercise catalogue picker, each row | `ExerciseCataloguePicker.svelte` | `exercise_catalogue_picker.dart` |
| Workout logging form, each exercise | `GymEditor.svelte` | `gym_compose_sheet.dart` (also the phone's routine editor) |
| Routine editor, each exercise | `RoutineEditor.svelte` | the compose sheet above |
| Your routine's page | `routes/gym/routines/[id]` | `routine_detail_screen.dart` |
| Official and public routine preview | `routes/gym/routines/library/[id]` | `routine_public_library_screen.dart` |
| A class event's page, each movement of its routine | not yet (#1692) | `event_detail_screen.dart` |

Not offered, on purpose: a logged workout's page, one exercise's history, the
records page and the dashboard (records of what was done, not a place a
movement is picked or followed), the review at the end of a gym session, and
the public share page for a session (no signed-in user, so no gate).

In both themes the strokes are theme colours and each clears 3:1 against what
is behind the figure (`contrast_guard.test.ts` on web; the phone measures the
sheet and the player's page in `exercise_how_to_entry_test.dart`, at 320 dp
and at 1x and 2x text).

## With no connection on web

The phone bundles the library, so nothing here applies to it.

What holds on web:

- **A surface that lists movements asks for the whole library when it
  opens**, as the player does, and only with the gate on.
- **The player asks for the whole library when it opens.** With the gate on
  for the signed-in user, `SessionRunner` requests the one chunk that holds
  every pose and how-to file as it mounts, before any step needs it. Once it
  has arrived it stays in memory for the tab, and every later step, rest and
  "How to do it" text is drawn from it with no request. A connection lost
  after that point changes nothing about the figure.
- **A failed load is asked for again.** If the chunk could not be fetched (the
  connection dropped between opening the page and the gate's answer), the
  player shows no figure and no empty box for that step, and asks once more
  each time the step changes, until the library arrives. One attempt per step,
  no timer and no loop. Steps that change together share one request
  (`library_load.ts`).
- **The gate's answer survives a failed read**, per user, as § The gate says.
- **With the gate off, the chunk is never requested.**
- **The player itself needs nothing from the network while it runs.** Its
  steps arrive as props, the clock and cues are local, and progress is kept in
  the browser. Saving the finished session at the end does need a connection.

What does not hold:

- **A page opened or reloaded with no connection does not load.** The web app
  has no service worker that caches pages or scripts (`static/sw.js` handles
  push notifications only and answers no requests), so nothing of the app,
  the player or the library is available on a cold offline load. Adding one
  is a whole-app decision and is not part of this feature.
- **The library is not stored by the app.** It lives in memory for the tab and
  in whatever the browser's HTTP cache keeps. A reload offline loses it.
- **A retry is a new `import()`, and the browser decides what that does.** A
  browser that remembers a failed module fetch for the life of the page will
  answer the retry with the same failure until the page is reloaded; the
  player then carries on without the figure, as with the gate off.

## What the first drawings cannot show

A side view has no depth, and the skeleton's proportions are fixed. Known
limits of the 21, for whoever checks the form:

- Curl-up: the hands under the low back cannot be seen.
- Side plank: the supporting forearm is drawn along the floor.
- World's greatest stretch: the chest turn is suggested only by the raised arm.
- Leg swings, side to side: the wall the runner holds is not drawn.
- Cat-cow and bird dog: the back slopes up to the shoulders, because the arm
  is longer than the thigh.
- A head resting on the floor is tilted so the circle does not cut the floor.
- The head cannot take the accent colour.
- Glute stretch: drawn as one knee held and drawn in while lying down. The
  pull across, towards the opposite shoulder, has no depth to show it.
- Hip flexor stretch and ankle rocks: the tailbone tuck and the knee tracking
  over the middle toes cannot be seen, and the two drawings look alike.
- Hamstring stretch: the flat back is a straight line by construction, so the
  drawing cannot show the rounding the text warns about.
- Calf stretch: only the straight-knee hold is drawn; the bent-knee second
  hold is in the text only.
- Single-leg calf raise: the free leg is the far, muted one, tucked behind.

## Still owed

On #1692: the form check by a qualified person, the three official routine
movements with no file yet (Bulgarian Split Squat, Hip Thrust and Romanian
Deadlift, which need a bench or a load), the rest of the catalogue,
equipment (barbell, cable, machine), translation of the how-to text, the way
to the how-to from a class event's page on web (the phone's lists the attached
routine's exercises with it, decisions § 3427), and a first
look at the figures moving in a browser and on a phone (none has been seen
outside the contact sheets).
