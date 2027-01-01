# Releasing

Per-app release workflows, **triggered by publishing a GitHub Release**
(not a bare tag push). Each app ships on its own cadence — publishing a
`mobile_android@1.2.3` Release cuts an Android release and does not touch
web, backend, or any of the watches. The published Release is the deploy
gate: no Release object, no deploy (added 2026-07-11 — every
`release-*.yml` moved from `on: push: tags` to `on: release: [published]`).

This file covers the **release → CI workflow** mechanics. For where each
service runs in production (provider, region, sizing, secrets,
observability, rollback, DR) see the per-service deployment plans:

- [`docs/ops/deployment.md`](deployment.md) — cross-service hub
- [`apps/backend/deployment.md`](../../apps/backend/deployment.md)
- [`apps/web/deployment.md`](../../apps/web/deployment.md)
- [`apps/job_worker/deployment.md`](../../apps/job_worker/deployment.md) (worker + OSRM)
- [`apps/mobile_android/deployment.md`](../../apps/mobile_android/deployment.md)
- [`apps/mobile_ios/deployment.md`](../../apps/mobile_ios/deployment.md) (covers Apple Watch bundling)
- [`apps/watch_wear/deployment.md`](../../apps/watch_wear/deployment.md)

**CI-only.** Release builds happen on GitHub Actions runners, never on a
laptop. Signing keys live in GitHub Secrets; no developer ever holds a
copy. A release APK built with `flutter build apk` on your machine will
not install as an update over the Play Store build because the keys
don't match — use `flutter run` for local testing.

## Tag conventions

The tag naming is unchanged — `gh release create` creates the tag as it
publishes the Release, so the same `<app>@<version>` names route to the
same workflows. What changed is the *trigger*: the Release, not the tag
push, is what fires the deploy.

```
mobile_android@1.2.3   → .github/workflows/release-android.yml
mobile_ios@1.2.3       → .github/workflows/release-ios.yml
watch_wear@1.2.3       → .github/workflows/release-watch-wear.yml
watch_ios@1.2.3        → .github/workflows/release-watch.yml
web@1.2.3              → .github/workflows/release-web.yml
backend@1.2.3          → .github/workflows/release-backend.yml
worker@1.2.3           → .github/workflows/release-worker.yml
osrm@1.2.3             → .github/workflows/release-osrm.yml
graph-cycle@1.2.3      → .github/workflows/release-graph-cycle.yml
graphhopper@1.2.3      → .github/workflows/release-graphhopper.yml
```

The glob is `<app>@*`, so any suffix works — `1.2.3`, `1.2.3-rc.1`,
`2.0.0-beta.4`. The workflow parses the suffix as the `versionName` and
derives a monotonic `versionCode` from `git rev-list --count HEAD`.

**Apple Watch ships inside the iOS app.** A `mobile_ios@*` release archives
the phone app with the watch app embedded ([decisions § 1679](../architecture/decisions.md)),
signs each with its own App Store profile, and uploads the one `.ipa` to
TestFlight ([§ 1701](../architecture/decisions.md)). That is why `watch_ios@*`
runs a build smoke-check only -- no artifact, nothing written back to the
Release.

That bundling is real as of 2026-09-18 and was not before —
`Runner.xcodeproj` referenced nothing under `apps/watch_ios/` until
[decisions § 1679](../architecture/decisions.md) added a `WatchApp`
target and an Embed Watch Content phase. **Verified on this Mac** (Xcode
26.4): `flutter build ios --release --no-codesign` puts
`Runner.app/Watch/WatchApp.app` in place with `CFBundleDisplayName =
Threkir`, `WKCompanionAppBundleIdentifier = com.threkir.app`, all seven
`.lproj` compiled, and the same `0.1.0` version on both bundles — that
last one matters, because Apple rejects an upload whose watch app and
companion disagree. **Not verified yet:** the signed archive,
which `release-ios.yml` builds for the first time on the first `mobile_ios@*`
release (§ 1701), and -- device-gated -- one run syncing end to end from a
paired physical watch, which is § 1256 step 5 and the one checkbox nobody has
been able to tick. Test that one on TestFlight before approving a release:
the approval is now the last human step before App Review
([decisions § 2040](../architecture/decisions.md)).

## Cutting a release

```bash
# Make sure main is green, then publish a GitHub Release. `gh release
# create` creates the tag AND the Release in one step; publishing it is
# what triggers the deploy. Don't edit pubspec.yaml / build.gradle.kts
# manually — the workflow reads the version from the tag name.
git checkout main && git pull
gh release create mobile_android@1.2.3 --title "Android 1.2.3" --generate-notes --notes "## What's New

- Training plans can follow one another.
"
```

**An Android, Wear OS or iOS Release needs a `## What's New` section in its body.**
On Android and Wear OS it becomes the en-US Play
release notes, at most 500 characters; `release-android.yml` and
`release-watch-wear.yml` fail in their first minute without it (see *What the Android promotion does* below: the same run
also sends the build to production at 1%, not only to Internal). On iOS it is
the note App Store users read, so the owner writes it; the generated notes below it are a
developer changelog and are never used in its place. `release-ios.yml` fails in
its first minute, before the build, when the section is missing, empty (an HTML
comment alone counts as empty) or over App Store Connect's 4000 characters.
The heading is level 2 and reads `What's New` (any case, either apostrophe); the
section runs to the next level-1 or level-2 heading, so `### Fixed` inside it is
kept. Fix the Release body and re-run the job: it reads the body live, not
from the publish event. **Until the app's first App Store version is
released** nothing submits a note, so a missing section is allowed then (one
that is present is still checked), and the submission step ends green with a
notice that the build is in TestFlight for the manual first submission
(#1113). If App Store Connect cannot be read to tell, the strict rule applies.

```bash
gh release create mobile_ios@1.0.12 --title "iOS 1.0.12" --generate-notes --notes-start-tag mobile_ios@1.0.11 --notes "## What's New

- Training plans can follow one another.
- Fixes distance under tree cover.
"
```

`--notes` with `--generate-notes` puts the owner's text first and the
generated list after it, under its own `## What's Changed` heading, which is
where the What's New section ends.

You can also publish from the **Releases → Draft a new release** UI (pick
or type the `<app>@<version>` tag, write notes, **Publish**), or via the
`/release` skill. A plain `git push origin <tag>` does **nothing** now —
the workflow only fires on `release: [published]`.

`on: release` fires for every published Release in the repo, so each
`release-*.yml` job is guarded to its own `<app>@` tag prefix; publishing
a `web@*` Release runs only `release-web` (the other eight jobs evaluate
their `if:` to false and are skipped). So every Release starts a run of
every `release-*.yml` on the same commit; to find the one that deploys, match
the run's title to the Release title (`gh run list --workflow release-web.yml
--json displayTitle`), not the commit. The artifact-building workflows
(android, iOS, Wear, web) then attach their build output **back onto that
same Release** for rollback; the deploy-only workflows (backend, worker,
osrm, graph-cycle) don't write anything back — the Release is purely
their trigger.

**Every prod release job pauses for approval first** (added 2026-07-11):
the deploy jobs declare the `production` GitHub environment, whose
required-reviewer rule (repo Settings → Environments) holds the run at
"Waiting for review" until an approver clicks **Approve and deploy** in
the run's page. So a prod deploy now needs **two** deliberate acts — a
published Release *and* an environment approval. `release-web`'s preview
leg resolves to the ungated `preview` environment instead, so continuous
preview deploys stay approval-free. A run nobody approves within GitHub's
30-day wait window just expires — re-run the workflow to try again.

### What gets published where

The "Release" that triggers each row is published by a human (`gh release
create` / UI / `/release`). The last column is what the workflow attaches
**back** onto that Release afterward.

| Release tag | Runs | Signs | Publishes to | Attaches back to the Release |
|---|---|---|---|---|
| `mobile_android@*` | ubuntu-latest | release keystore from secrets | Play Internal track, then Production for review as a staged rollout at 1%; `play-rollout.yml` widens it daily to 100% ([§ 2478](../architecture/decisions.md)) | `.aab` |
| `watch_wear@*` | ubuntu-latest | the phone's release keystore | Play Wear OS internal track of `com.threkir.app`, then Wear OS production for review as a staged rollout at 1%; `play-rollout.yml` widens it daily to 100% ([§ 2529](../architecture/decisions.md), [§ 2659](../architecture/decisions.md)) | `.aab` |
| `mobile_ios@*` | macos-latest | Apple Distribution certificate + one App Store profile each for the phone and watch apps, from secrets | TestFlight, then App Store review; on approval it releases itself as a 7-day phased release ([§ 2040](../architecture/decisions.md)) | — |
| `watch_ios@*` | macos-latest | — | — (build smoke-check only) | — |
| `web@*` | ubuntu-latest | — | AWS S3 + CloudFront + Lambda (`prod` env at `threkir.com` / `www.threkir.com`) | build zip |
| `backend@*` | ubuntu-latest | — | Supabase (migrations, then the production state sync, then functions on linked project) | — |
| `worker@*` | ubuntu-latest | — | Fly.io `job_worker` app via `flyctl deploy --remote-only` | — |
| `osrm@*` | ubuntu-latest | — | Fly.io `osrm` app (image only — graph on the volume rides along) | — |
| `graph-cycle@*` | ubuntu-latest | — | Fly.io `graph-cycle` app (image only — OSM PBF stays on the `graph_cycle_data` volume; reparsed on boot) | — |
| `graphhopper@*` | ubuntu-latest | — | Fly.io `graphhopper` app (image only — the PBF + built `graph-cache/` stay on the `graphhopper_data` volume) | — |

**Why a Play upload was refused with a 403 naming a declaration.** Play answers a missing App content declaration (a foreground service type, Data safety, Health Connect) with the same `403 PERMISSION_DENIED` as a service account without access; `scripts/play_release.mjs` tells them apart by Play's message. Play only offers the declaration for a new type once a bundle carrying it has been uploaded, and the workflow's upload is the thing it refuses, so: upload the `.aab` attached to the GitHub Release by hand (Play Console → Test and release → the track → Create release, and save), complete the declaration under Policy and programs → App content, then re-run the job. Record the result in [`store_declarations.json`](../compliance/store_declarations.md).

<a id="plays-symbol-warnings"></a>**Play's symbol warnings.** Play Console can flag an Android bundle with "There is no deobfuscation file associated with this App Bundle" and "This App Bundle contains native code, and you've not uploaded debug symbols". Nothing is uploaded beside the AAB for either: since AGP 4.1 Play reads the R8 mapping (`BUNDLE-METADATA/com.android.tools.build.obfuscation/proguard.map`) and the native symbol tables (`BUNDLE-METADATA/com.android.tools.build.debugsymbols/<abi>/*.so.sym`, from `ndk.debugSymbolLevel = "SYMBOL_TABLE"` on the release build type) out of the bundle itself ([Google's guide](https://support.google.com/googleplay/android-developer/answer/9848633), [AGP's](https://developer.android.com/build/include-native-symbols)). `mobile_android@*` carries both (R8 is on through the Flutter Gradle plugin; `libapp`, `libflutter`, `libdartjni` symbols), and its release job fails if either goes missing. `watch_wear@*` carries the R8 mapping (R8 is on for its release build, [decisions § 3602](../architecture/decisions.md)) and its release job fails without one. It carries no symbol tables, and Play's debug-symbols warning on it is expected: its native libraries (Sentry, DataStore, `androidx.graphics`) arrive prebuilt and already stripped, so AGP has nothing to extract, and that cannot be cleared from this repo.

**Why an iOS upload failed.** The upload runs through `altool`, so Apple's validation errors (ITMS codes) are in the Release iOS run's "Upload to TestFlight" step, not only in an email. The default `appstore-api` backend validated out of band: `mobile_ios@1.0.0` uploaded, never appeared in App Store Connect and sent no email, leaving no reason anywhere.

**What the iOS submission does, and when it stops.** After the upload,
`scripts/asc_submit.mjs` waits up to an hour for Apple's processing, then puts
the build on the App Store version whose number is the tag's (creating it when
no version is in progress), writes the Release's What's New into every
localization that version has, sets it to release automatically after approval
as a 7-day phased release, and submits it for review. Re-running is safe: a
build App Store Connect already holds is not uploaded again, and each step is a
no-op when already done. It fails the job, changing nothing it cannot finish,
when another version is in progress under a different number, when App Review
returned a rejection that is waiting for a reply, or when a submitted version
holds another build. The app's first version is left to the owner, because
Apple takes no What's New on it: while nothing is released, the step ends
green with a `::notice::` saying so, not red. Pause the rollout with **Pause Phased
Release** on the version page in App Store Connect. The runbook is
[`apps/mobile_ios/deployment.md`](../../apps/mobile_ios/deployment.md#app-store-submission).

**Where the signed IPA is if TestFlight refuses it.** `mobile_ios@*` attaches
nothing back to the Release; the signed `.ipa` is kept as a workflow **artifact**
named `mobile_ios@<version>-ipa` on the release run, for 90 days. Open the run
under Actions and download it from the Summary page. It moved off the Release so
the job needs no `contents: write` at all ([decisions § 1720](../architecture/decisions.md)) --
which also means it is no longer a signed production binary anyone on the
internet can download from a public repo. `mobile_android@*` and `watch_wear@*`
still attach their `.aab`, so the table above is the authority per tag, not this
paragraph generalised.

**What a backend release does last.** After the migrations and the Edge
Functions, the "Sync production state" step (`apps/backend/scripts/sync-production-state.sh`, stages in
`scripts/prod_sync/run.mjs`, [decisions § 2429](../architecture/decisions.md))
runs over the migration step's connection, with no secret of its own. Its
first stage loads every committed park catalogue through
`private.load_park_catalogue` and writes a created / updated / unchanged /
closed row per course to the job's step summary; read it on the release run.
An unchanged catalogue writes nothing. The rest apply
[`apps/backend/ops/prod_config.json`](../../apps/backend/ops/README.md)
([decisions § 2430](../architecture/decisions.md)): feature flags, allow-listed
Edge Function toggles (`supabase secrets set`, compared by digest), cron URL
entries in Vault (each newly armed one invoked once and required to answer
2xx), and the one-off tasks in `apps/backend/ops/tasks/`, each run once
against the `private.ops_task_runs` ledger (after the functions deploy, which
is what `20271219001313_rematch_segments_matcher_v3` relies on: it re-matches
every open park segment under matcher v3 and fails, staying pending, if the
migration that defines `private.global_segment_course_closed` has not
applied; [decisions § 2465](../architecture/decisions.md)). The same stage
retires the Edge Functions and secrets listed under `retired_functions` /
`retired_function_env`; the one-time `parkrun-import` retirement and its
check are in [deployment.md § Retired scraper functions and secrets](deployment.md)
([decisions § 2467](../architecture/decisions.md)). Last, it publishes the official
content catalogue (`scripts/official/`, [decisions § 2446](../architecture/decisions.md),
[official_content.md](../features/official_content.md)) through
`private.load_official_catalogue`: library plans, gym routines and challenge
boards as the official club, a created / updated / unchanged / retired / held
row each, race courses `gated` while `official_race_courses` is off. The file's `web_env` flags are
applied by the next `web@*` release instead, when `release-web.yml` writes
`apps/web/.env`. An entry absent from the file is left untouched, so a release
with nothing declared changes nothing. The config is guarded before any stage
runs, and the cron and Edge Function stages commit as they go, so a failure
there says what was already applied. It runs last so a sync failure can
never leave migrations applied and functions undeployed: each stage is one
transaction, and a failed stage rolls back and fails the job loudly, with
the schema and functions already live; fix the cause and re-run the sync
with a dispatch. To preview it without releasing, run **Release Backend** by hand
(Actions, Run workflow): that runs only the sync, behind the `production`
approval, with `dry_run` on by default (every stage rolled back). A dispatch
with `dry_run` off commits, and is refused anywhere but `main`; it is how a
merged `prod_config.json` change goes live without cutting a release. A dry
run never sets a function secret or sends a cron request; it runs pending ops
tasks and rolls them back, so their results preview in the summary.

**What the Android promotion does, and when it stops.** After the Internal
upload, `scripts/play_release.mjs promote` puts the version code on the Play
production track with the Release's `## What's New` (at most 500 characters,
never truncated, no fallback to generated notes) as its en-US notes, as a
staged rollout at 1%, and commits the edit, which sends it for review. The
`production` environment approval the job already waits on is the human gate,
as on iOS ([decisions § 2478](../architecture/decisions.md), [§ 2040](../architecture/decisions.md)).
Re-running is safe: an upload Play already holds is skipped, and production
already carrying the build is a no-op. When Play is busy, because other
changes are already in review (a Wear OS release, a listing change) or a
different build is still rolling out on production, the step ends green with
a notice, changes nothing, and leaves the build on Internal: it never cancels
a review to send its own. The Internal upload names its release with the tag
and stores the What's New on it, and `play-rollout.yml`'s `promote-pending`
sends that build to production with those notes once Play is free, the same
way the Wear OS path works below ([decisions § 2687](../architecture/decisions.md)).
It promotes only an Internal release named with a `mobile_android@` tag, so a
build added to Internal by hand in Play Console never reaches production from
the daily job. The app's first production release goes out in
full, because Play offers staged rollouts for updates only. Once Play has
published the release, `play-rollout.yml` moves it 1% → 2% → 5% → 10% → 20%
→ 50% → 100%, one step a day at 15:00 UTC, mirroring Apple's 7-day phased
release; it skips a day while anything is in review, and a **Halt rollout**
in Play Console stops it for good, since nothing here resumes a halt. To send
a build Play already holds to production without rebuilding it, run
**Release Android** by hand with the tag (Actions → Run workflow); that job
waits for the same approval, and fails rather than defers when Play is busy,
because whoever dispatched it is watching. The runbook is
[`apps/mobile_android/deployment.md`](../../apps/mobile_android/deployment.md#release-workflow--mobile_android).

The Wear OS release (`watch_wear@*`) goes to the Wear OS internal track of
the same app, `com.threkir.app`: Wear OS is a form factor of the phone's
listing (decisions § 2529). Its version code is the commit count plus
1,000,000,000, so it never collides with the phone's. Then `play_release.mjs
promote --form-factor wear` sends it to Wear OS production (`wear:production`)
the way the phone's goes to production: the Release's `## What's New` as its
en-US notes, a staged rollout at 1% (in full for that track's first release),
behind the same `production` approval, and `play-rollout.yml` walks it up the
same ramp on its own track ([decisions § 2659](../architecture/decisions.md)).
The phone and the watch share one app and every commit uses
`ERROR_IF_IN_REVIEW`, so when the phone's release is in review, or the last
Wear rollout is still running, the promote step ends green with a notice and
leaves the build on the internal track; `play-rollout.yml`'s
`promote-pending --form-factor wear` sends it, with the notes the upload stored
on the internal release, once Play is free. It promotes only an internal
release named with its GitHub tag, which the release job sets, so a build put
on the Wear internal track by hand in Play Console never reaches production
from the daily job. The upload itself still fails
while a phone release is in review; re-run it once the review clears.

**After Google rejects a submission.** While a rejection is open, Play takes
no change for review from the API: every commit is refused until the pending
changes are sent by hand. The release jobs do not fail on this. `upload` and
`promote` save the build in Play unsent and the step ends green with a
warning annotation (*"saved on … but NOT sent for review"*); nothing is with
Google yet. To send it: Play Console → Publishing overview → **Send changes
for review**, which sends everything waiting there in one go, so a phone and
a watch build saved while the rejection was open go together. Re-running the
job adds nothing. The daily `play-rollout.yml` saves nothing while the
rejection is open: a rollout already under way stays at its percentage, with
a warning on each day's run, and moves again once the sent changes are
approved ([decisions § 2885](../architecture/decisions.md)). One step is not
covered yet: the phone's Internal upload is made by a third-party action with
its own commit, and it fails while a rejection is open. Upload the `.aab`
attached to the GitHub Release by hand (Play Console → Test and release →
Internal testing → Create release, named with the tag), then re-run the job;
it skips the upload and saves the promotion unsent.

**Approving a phone and a watch release together is safe.** Both can be cut
from one batch and approved minutes apart. Whichever promote commits first
goes to review; the other ends green with a notice (*"Google Play has other
changes in review … stays on the internal track"*) and waits. The daily
`play-rollout.yml` run at 15:00 UTC advances both rollouts first, then runs
the phone's `promote-pending`, then Wear's: when both are waiting, the phone
goes first and the watch finds it in review and waits for a later day, which
costs a day, never a cancelled review. To tell a build is waiting: its
release run's promote step shows that notice, Play Console shows the version
on the internal track (Wear: the Wear OS internal track) and not on
production, and each daily run's `promote-pending` step logs *"Version code N
(the tag) is on the internal track and not yet on production"* until it is
sent. To send it sooner, once the review clears, re-run the release job's
failed or deferred promote, or dispatch **Release Android** with the tag.

### Asking old builds to update (minimum and recommended version)

The phone app reads a per-platform version policy on launch and on a resume
after 30 minutes or more in the background ([decisions § 2874](../architecture/decisions.md)).
A build below the **recommended** version sees a banner offering the update,
once per recommended version (a Play flexible update on Android, the App Store
on iOS). A build below the **minimum** sees a page it cannot leave until it
updates (a Play immediate update on Android, the App Store on iOS). Neither
shows while a run is recording, and a failed read shows nothing.

The values live in `apps/backend/ops/prod_config.json`, section
`app_versions`, and the next `backend@*` release writes them (or a Release
Backend dispatch from `main`):

```json
"app_versions": {
  "android": { "minimum": "1.30.0", "recommended": "1.37.0" },
  "ios": { "minimum": null, "recommended": "1.0.36", "signoff": "https://github.com/jaredhoward-dev/threkir/issues/<n>" }
}
```

- **Only name a version every user can already install.** Android ships as a
  1% staged rollout widened daily, iOS as a 7-day phased release. Raise
  `recommended` once the release has reached 100% of users (Play Console's
  rollout at 100%, App Store Connect's phased release complete), or the banner
  offers an update the store does not yet show. Raise `minimum` later still,
  and only to a version that has been fully available for a while: a blocked
  build whose update the store cannot serve has no way on.
- The versions are store versions (`1.37.0`, `1.37`), never build numbers.
  Android and iOS number independently, so each platform names its own.
  `recommended` may not be below `minimum`; the guard and the database both
  refuse it.
- `null` means none: no floor, or no prompt. A platform absent from the
  section is left as production has it, so deleting a platform does not clear
  it; write `null` for both versions instead.
- Raise the minimum for a reason: a build that writes data the server now
  refuses, or a security fix. Say which in the PR, and link the issue as
  `signoff`.

## Required GitHub Secrets

Configure at **Settings → Secrets and variables → Actions**.

### Android

| Secret | What |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | `base64 -i upload-keystore.jks` output |
| `ANDROID_KEYSTORE_PASSWORD` | store password |
| `ANDROID_KEY_ALIAS` | alias inside the keystore |
| `ANDROID_KEY_PASSWORD` | key password (often same as store) |
| `PLAY_SERVICE_ACCOUNT_JSON` | Google Play service-account JSON key, with "Release to production, exclude devices, and use Play App Signing" and "Release apps to testing tracks" on `com.threkir.app`. A copy also lives on the reviewer-less `play-rollout` environment (restricted to `main`) for the daily rollout step |
| `SENTRY_DSN` | Sentry mobile project DSN. Passed as `--dart-define=SENTRY_DSN=...` at build time; empty disables (`sentry_flutter` init in `lib/main.dart` is gated). |
| `APP_RELEASE` | `mobile_android@<version>` tag — passed as `--dart-define=APP_RELEASE=...` so Sentry events are tagged with the release. Defaults to `dev` when unset. |

Creating the keystore (one-time):
```bash
keytool -genkey -v -keystore upload-keystore.jks -alias upload \
  -keyalg RSA -keysize 2048 -validity 10000
base64 -i upload-keystore.jks -o upload-keystore.jks.b64
# Paste the b64 contents into the secret.
```

Creating the Play service account (one-time): Play Console → Users and
permissions → Invite new users → "API access" → create a service
account in Google Cloud → download the JSON key → paste into
`PLAY_SERVICE_ACCOUNT_JSON`. Grant "Release manager" on the app.

### Wear OS

The Android secrets above, nothing of its own for signing or upload: the
watch ships under the phone's package, so it signs with the phone's upload
keystore (`ANDROID_KEYSTORE_*`) and uploads with the same
`PLAY_SERVICE_ACCOUNT_JSON` (decisions § 2529). The job runs in the
`production` environment, so those must be **environment** secrets there
(`gh secret set NAME --env production`); a repo-level copy is not read. The
`WATCH_WEAR_KEYSTORE_*` / `WATCH_WEAR_KEY_*` secrets of the retired
`com.threkir.watchwear` listing are read by nothing and are the owner's to
delete.

| Secret | Scope | What |
|---|---|---|
| `WATCH_WEAR_SENTRY_DSN` | `production` | optional. Sentry watch_wear project DSN, passed as `-PSENTRY_DSN`. Unset leaves Sentry off (decisions § 1763) |
| `PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY`, `PUBLIC_MAPTILER_KEY` | repo | shared with web and Android, passed as `-P` flags |

`APP_RELEASE` is not a secret: the workflow passes the release tag
(`watch_wear@<version>`) as `-PAPP_RELEASE`.

`PLAY_SERVICE_ACCOUNT_JSON` can be shared with the Android release if
the service account has Release-manager on both apps.

### iOS

The first step of `release-ios.yml` fails in seconds, naming every required
secret that is unset. [`apps/mobile_ios/deployment.md`](../../apps/mobile_ios/deployment.md)
is the runbook for making each one.

| Secret | What |
|---|---|
| `IOS_BUILD_CERTIFICATE_BASE64` | base64 of the Apple Distribution certificate + private key, exported as a `.p12` |
| `IOS_P12_PASSWORD` | the `.p12` export password |
| `IOS_PROVISIONING_PROFILE_BASE64` | base64 of the App Store profile for `com.threkir.app` |
| `IOS_SHARE_PROVISIONING_PROFILE_BASE64` | base64 of the App Store profile for `com.threkir.app.ShareExtension`, the share extension the phone app embeds; its App ID must carry the `group.com.threkir.app.share` App Group |
| `IOS_RUN_ACTIVITY_PROVISIONING_PROFILE_BASE64` | base64 of the App Store profile for `com.threkir.app.RunActivity`, the Live Activity widget extension the phone app embeds |
| `IOS_WATCH_PROVISIONING_PROFILE_BASE64` | base64 of the App Store profile for `com.threkir.app.watchapp` |
| `IOS_WATCH_COMPLICATION_PROVISIONING_PROFILE_BASE64` | base64 of the App Store profile for `com.threkir.app.watchapp.widget`, the WidgetKit complication the watch app embeds |
| `APP_STORE_CONNECT_API_KEY_ID` | App Store Connect API key id (App Manager role) |
| `APP_STORE_CONNECT_API_ISSUER_ID` | that key's issuer id |
| `APP_STORE_CONNECT_API_PRIVATE_KEY` | the key's `.p8` file contents as they are -- **not** base64; the upload action reads PKCS#8 text |
| `GOOGLE_SERVICE_INFO_PLIST_BASE64` | base64 of `GoogleService-Info.plist` from the Firebase project's `com.threkir.app` iOS app |
| `MOBILE_REVENUECAT_API_KEY_IOS` | RevenueCat's Apple app key (`appl_…`). Optional: unset, Pro is not for sale on iOS, because iOS may not fall back to the web checkout ([decisions § 1700](../architecture/decisions.md)) |
| `WATCH_IOS_SENTRY_DSN` | `production` environment. Optional: the Apple Watch Sentry project's DSN, written into the embedded watch app (below). Unset leaves the watch's Sentry off, as `WATCH_WEAR_SENTRY_DSN` does on Wear OS ([decisions § 1819](../architecture/decisions.md)) |

The runtime config otherwise reuses the Android release's secrets:
`PUBLIC_SUPABASE_URL`, `PUBLIC_SUPABASE_ANON_KEY` and `PUBLIC_MAPTILER_KEY`
(required), `MOBILE_OSRM_URL`, `PUBLIC_SENTRY_DSN`, `MOBILE_LIVE_HUB_URL` and
`MOBILE_STRAVA_CLIENT_ID` (optional). The signing secrets go in the
`production` environment, beside Android's keystore. `APP_RELEASE` is the tag's version.
There is no keychain-password secret: the runner generates one per run. The
team id is not a secret either -- it is read out of the five profiles.

`PUBLIC_SUPABASE_URL` and `PUBLIC_SUPABASE_ANON_KEY` also reach the embedded
Apple Watch app, which cannot read `dart_defines.json`: the workflow writes
them into the untracked `apps/mobile_ios/ios/Flutter/WatchRuntime.xcconfig`
and then fails unless the built IPA's `WatchApp.app/Info.plist` carries both
([decisions § 1810](../architecture/decisions.md)). That step also refuses a
URL that is not an https origin and an anon key that is not a client key
(`sb_publishable_…` or an anon-role JWT), so a misfiled `sb_secret_` key
fails the release instead of shipping.

The same file and the same post-build check carry the watch's Sentry config
([decisions § 1819](../architecture/decisions.md)). `RunApp.init()` reads
`SENTRY_DSN` and `APP_RELEASE` from the watch's Info.plist, which expands them
from build settings of the same names. `SENTRY_DSN` comes from
`WATCH_IOS_SENTRY_DSN` and is optional: unset, the file defines it as empty and
the watch starts no Sentry; set, it must be a Sentry DSN
(`https://<32-hex key>@<host>/<project id>`, no legacy `key:secret` form) or the
release fails. `APP_RELEASE` is the release tag itself, `mobile_ios@<version>`
-- the watch has no tag of its own and ships only inside that one. The check
fails if a set DSN is missing, unexpanded or different in the built watch app,
or if the watch carries a DSN the release did not set; it prints lengths only.
**The DSN is not yet sufficient on its own:** the init is gated on
`canImport(Sentry)`, and no target that builds the watch links the
`sentry-cocoa` package (the phone's copy arrives through Flutter's plugin
package, for iOS only), so the init compiles out until that package is added
to the `WatchApp` target in both Xcode projects (`followups.md`).

### Web (AWS deploy)

The web workflow assumes an IAM role via GitHub OIDC — there is **no** `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` long-lived secret. The role ARN points at the deploy role provisioned by the Terraform `github-oidc` stack (see [`apps/web/deployment.md`](../../apps/web/deployment.md)). Build-time `PUBLIC_*` env vars are written into `apps/web/.env.production` before `npm run build` and inlined into the static bundle.

| Secret | What |
|---|---|
| `AWS_DEPLOY_ROLE_ARN_PROD` | IAM role ARN assumed via OIDC for prod deploys (tag `web@*`). Trust policy scoped to `repo:<owner>/<repo>:ref:refs/tags/web@*`. |
| `AWS_DEPLOY_ROLE_ARN_PREVIEW` | Same shape for the preview env (push to `main`). Trust policy scoped to `:ref:refs/heads/main`. |
| `PUBLIC_SUPABASE_URL` | Production Supabase REST URL — the raw `https://<ref>.supabase.co` (`api.threkir.com` is a Pro-only custom domain, not provisioned on the current Free tier). Inlined into the build. |
| `PUBLIC_SUPABASE_ANON_KEY` | Supabase **publishable** key. Inlined into the build. |
| `PUBLIC_MAPTILER_KEY` | MapTiler key shared with mobile + Wear OS. Inlined into the build. |
| `PUBLIC_REVENUECAT_WEB_CHECKOUT_URL` | RevenueCat hosted Web Paywall Link (`https://pay.rev.cat/<token>`). Inlined into the build. Optional: unset with `PUBLIC_COACH_ENABLED` / `PUBLIC_ROUTE_GEN_ENABLED` on is the app-only storefront (Pro sold in the iPhone app, decisions § 1826) and the prod-env guard prints a `::notice::`; a value that is set must be `https://pay.rev.cat/<token>` or the guard fails the release. |
| `PUBLIC_REVENUECAT_WEB_PORTAL_URL` | RevenueCat no-code customer-portal link. Optional — empty degrades the manage-subscription button to a hint. |
| `PUBLIC_SENTRY_DSN` | Frontend Sentry DSN. Optional — empty disables client-side capture. |
| `APP_RELEASE` | `web@<version>` tag — passed as `PUBLIC_APP_RELEASE` for Sentry release tagging. Defaults to `dev`. |

Server-only secrets (`ANTHROPIC_API_KEY`, server-side `SENTRY_DSN`) live **sops-encrypted in the PRIVATE estate repo** at `../infra-secrets/threkir/<env>.sops.yaml` (never in this public repo — see the secrets row in the root CLAUDE.md), with one AWS KMS key per env decrypting them. Terraform reads them at apply time (via the `carlpett/sops` provider). Non-credential values (`SENTRY_DSN`, the coach's provider/endpoint/model config) go into the Lambda's `environment.variables` block as plain env vars; **the credentials do not** — `lambda:UpdateFunctionCode` returns a function's environment to anything that can deploy, so they are re-encrypted into an `aws_kms_ciphertext` blob per function and decrypted by the handler at cold start ([decisions § 1671](../architecture/decisions.md)). One `kms:Decrypt` per cold container, none per request. Rotation is `AWS_PROFILE=threkir sops ../infra-secrets/threkir/<env>.sops.yaml` → save → commit in the estate repo → `bin/deploy-<env>.sh` (the apply re-encrypts the blobs and repoints the `live` aliases) — **the apply is not optional for a credential**, because the blob is a resource and a function holding the old one decrypts the old value. No secret values touch GitHub Secrets.

For the AWS-side deploy + rotation flows (preflight, orchestrated apply, sops bootstrap, post-deploy health check, interactive disaster recovery) see [`bin/README.md`](../../bin/README.md).

### Backend

| Secret | What |
|---|---|
| `SUPABASE_ACCESS_TOKEN` | CLI personal access token |
| `SUPABASE_PROJECT_REF` | target project's ref (e.g. `abcd1234xyz`) |
| `SUPABASE_DB_URL` | Session-pooler connection string; the migration apply and the production state sync both use it, with its password stripped |
| `SUPABASE_DB_PASSWORD` | Postgres password the migration apply and the production state sync authenticate with (`PGPASSWORD`); also read by `scripts/parks/survey_pull.mjs` on the operator's machine (decisions § 2929) |
| `SENTRY_DSN` | Sentry backend project DSN. Set via `supabase secrets set` against the linked project; the EFs' `_shared/sentry.ts` no-ops when unset. |
| `APP_RELEASE` | `backend@<version>` tag for Sentry release tagging. Set alongside `SENTRY_DSN` via `supabase secrets set`. |

### Worker + OSRM + graph_cycle (Fly.io)

| Secret | What |
|---|---|
| `FLY_API_TOKEN` | Fly.io API token scoped to the `project-running` org. The org keeps that name: Fly org slugs are embedded in billing and token scoping, so they are painful to change (see `apps/job_worker/deployment.md`). It no longer matches the AWS account, which is `Threkir` as of 2026-09-14 — account `374902171933`, previously carrying the auto-generated name `Unabashed6416` rather than the `project-running` this line used to claim. Same token covers the `worker@*`, `osrm@*`, `graph-cycle@*`, and `graphhopper@*` workflows. |

## Rollback

- **Android / Wear OS:** the Play Console has a "Halt rollout" button on
  any release. Use it, then push a fresh patch tag (`mobile_android@1.2.4`)
  with the fix — you can't re-use a `versionCode`, so rolling back is
  always a roll-forward with higher numbers.
- **Web:** two paths depending on which half is broken. Static-site
  rollback: download the previous tag's `web-build-<version>.zip` from
  its GitHub Release, unzip, and `aws s3 sync ./build/ s3://<bucket>/
  --delete` against the prod bucket, then `aws cloudfront create-
  invalidation --distribution-id <id> --paths "/*"`. Coach Lambda
  rollback: every `lambda update-function-code` produces a numbered
  version, and Terraform creates a `live` alias — `aws lambda update-
  alias --function-name web-coach-prod --name live --function-version
  <previous>` retargets traffic in seconds. Full procedure in
  [`apps/web/deployment.md` § Rollback](../../apps/web/deployment.md#rollback).
- **Backend:** Edge Functions can be rolled back by re-deploying the
  previous tag's function code (`supabase functions deploy <name>
  --project-ref ... --tag <ref>` — or just push a new tag with the old
  code reverted). Migrations are one-way — don't try to "roll back" a
  migration; write a compensating forward migration.

## Local dev path (explicitly NOT release)

Everything below produces unsigned or debug-signed artifacts that
cannot be promoted to users. If a laptop gets a release keystore, the
whole "keys stay in one place" story breaks.

```bash
# Mobile Android — debug-signed, installs as an update to existing debug.
flutter run -d <device>

# Wear OS — debug-signed, installs to an emulator or connected watch.
cd apps/watch_wear/android && ./gradlew installDebug

# Web — served at :7777 for dev, :8888 for preview build.
npm run dev --workspace=apps/web

# Backend — runs entirely against the local Supabase stack.
cd apps/backend && supabase start
```

If you catch yourself running `flutter build apk` + `adb install`
against a physical device you use normally, stop. The release APK is
signed with a key your laptop doesn't have; it'll install as a *second*
app alongside the Play Store one and won't sync the same installation.
Use `flutter run` (or `./gradlew installDebug` for Wear) for testing.

Every release workflow attaches an `.aab` and never a `.apk` — a bundle
isn't directly installable, so there is nothing on a GitHub Release to
`adb install`. That's deliberate: see the registration gate below. To
test the exact signed build that shipped, join the Play Internal track
and install from there.

## Before cutting a release

- `main` is green in CI.
- The app compiles locally — don't rely on CI to catch build breakage.
- **The store consoles declare what the build requests.** The
  `store-declarations` CI job compares
  [`docs/compliance/store_declarations.json`](../compliance/store_declarations.md)
  with every shipped manifest, plist and HealthKit request. When it fires,
  update the console first (the failing line names the form), then the
  registry. Before tagging a `mobile_android@*`, `watch_wear@*` or
  `mobile_ios@*` release, run `node scripts/check_store_declarations.mjs` and
  clear every `[OWNER TO CONFIRM]` line that touches what this release adds.
  Play refused `watch_wear@1.1.0` for an undeclared foreground service type
  ([decisions § 2543](../architecture/decisions.md)).
- Schema changes: if you deployed `backend@X`, apps that depend on the
  new schema should tag after (or at least not ahead of) `backend@X`.
- <a id="the-worker-goes-first"></a>**The worker goes first.** When a backend
  release adds a job kind, the `worker@*` that handles it is released before
  the `backend@*` that queues it, because an older worker fails each such job
  as an unknown kind and nothing queues it again. Release Backend checks this
  before it touches production ([decisions § 3164](../architecture/decisions.md)):
  `scripts/prod_sync/check_released_worker.mjs` compares the kinds
  `jobs_kind_chk` admits at the release's tag with the cases in the deployed
  worker's `dispatch`, and fails naming the kinds and both tags. The deployed
  worker is the one whose Release worker run last succeeded, so a published
  worker still waiting for its approval does not count: let its run finish,
  then re-run the backend's. To ask before tagging (read-only, needs `gh`
  signed in and `git fetch --tags`):
  `node scripts/prod_sync/check_released_worker.mjs`.
  - A `workflow_dispatch` that commits is checked only when `main` holds an ops
    task newer than the deployed backend. A dry run is never checked.
  - It compares kinds, not payload shapes or email templates. A new shape of an
    existing kind, or a new `security_email` template, still needs its own item
    below.
  - It does not run on a worker release. Before rolling a worker back, check
    that the older tag's `dispatch` has every kind the deployed backend queues.
  - The other direction has no check: a worker that reads a column or calls a
    function only a later backend creates must work without it until then.
- **The job_worker that reads `distance_step_over_chord_m` ships before the
  first watch build that writes it** (GPS distance spec v1.7, [decisions
  § 2444](../architecture/decisions.md)). A `watch_wear@*` or `watch_ios@*`
  release from v1.7 on is recomputed on arrival; a worker that predates the
  key credits the run's gaps by the run-total rule, stamps it, and the run is
  never queued again. Check the deployed worker carries `gapStepCreditM`
  before tagging the first such watch release; after that, nothing to do.
- **A new route guide step kind ships in the clients before the catalogue
  carries it** (the `turnaround` step, [decisions
  § 2655](../architecture/decisions.md)). The backend release's catalogue
  sync writes every committed guide; a reader that predates a kind used to
  hide the whole guide on every course using it. From the release that
  carries § 2655 the readers skip a kind they do not know, so the order is:
  1. **`web@*` and `mobile_android@*` / `mobile_ios@*`** with the new kind's
     templates and the skipping reader.
  2. **Then the `backend@*`** whose migration widens
     `private.park_course_route_guide_ok` and whose sync loads the guides.

  Phones that have not updated to step 1 still hide the guide on those
  courses until they do: hidden, never shown with a step missing, and the
  course, its map, Run this course and the GPX stay. Later kinds cost
  nothing on builds from step 1 on, which show the rest of the guide.
- **GPS distance spec v1.8 ships in three steps: the job_worker that reads
  the segment marks, then the phone builds that keep them, then the watch
  builds that write them** (issue #1361, [decisions
  § 2466](../architecture/decisions.md)). A v1.8 watch marks each segment's
  first stored fix `segmentStart`, saves the count as
  `metadata.distance_segments`, and banks each segment's
  `distance_step_over_chord_m` whole, which is exact only when the replay
  ends each segment at its own last fix.
  1. **`worker@*` first.** A worker that predates the marks replays the
     track as one stream and ignores the count, so it credits the chord of a
     gap still open at a pause or a Wear OS source switch on top of those
     steps (a handover in a gap: 285.52 m against the wrist's 238.00 m),
     stamps the run, and it is never queued again. Confirm the deployed
     worker's `replayRecordedTrack` reads `SegmentStart` and its
     `gapStepCreditM` reads `distance_segments`.
  2. **Then the phones** (`mobile_android@*`, `mobile_ios@*`) whose watch
     ingest keeps `segmentStart` and forwards `distance_segments`. A watch run
     that reaches Storage through an older phone loses both, and the worker
     keeps the run-total rule for it: never long, but short of the wrist where
     its gaps fall on both sides of their chords, and stamped. `mobile_ios@*`
     carries the Apple Watch app too, so the watchOS half of step 3 can ship
     in the same release.
  3. **Then the watches** (`watch_wear@*`, and the watchOS app). Wear OS
     uploads directly, so only step 1 gates it.

  After the first release of each, nothing to do.
- **`race_finish v3` and the result course lock ship with the `backend@*`
  release before any client build that reads them** (migrations
  `20271222002471`, `20271222002472` + `…012472`, decisions § 2471 / § 2472).
  A v3 client reads `race_session_courses.finish_lap_count`, which exists
  only after the migration; the migration backfills sessions still `armed`
  whose live lines match the frozen copy, and any other race without a
  count falls back to scaling by the runner's own measured lap on the
  device. An older client keeps working against the
  new database: it never reads the column, and the only change it meets is
  the course/distance refusal after the 24 h window, which it surfaces as
  the window-closed error it already handles. Order: `backend@*`, then
  `web@*`, the store builds and the Wear build in any order.
- **`file_event_result` ships with the `backend@*` release before any
  client build that calls it, and the last `event_results` column revoke
  waits for the minimum supported builds** (migration `20271225000100`,
  [decisions § 2474](../architecture/decisions.md)). A web, phone or Wear
  build that files a result through the RPC gets PostgREST's `PGRST202`
  (404) against a database without it, so the order is `backend@*`, then
  `web@*`, the store builds and the Wear build in any order. If a phone or
  Wear build reaches runners first anyway, a queued finisher time is kept,
  not lost: both clients treat `PGRST202` as retryable (unlike every other
  404) and replay it once the backend release lands. Web keeps no queue, so
  a web result filed in that gap fails in front of the runner. Released builds
  still file with the merge upsert, which needs SELECT on the eight columns
  it writes back from `EXCLUDED`, so those stay granted to `authenticated`.
  **Trigger for the revoke:** once the minimum supported `mobile_android@*`,
  `mobile_ios@*` and `watch_wear@*` builds (the force-update floor, or the
  oldest build still reporting in) all call `file_event_result` — watchOS
  relays its finish to the phone and needs nothing of its own — ship a
  migration with exactly:
  `revoke select (age_grade_pct, note, run_id, start_at, finish_at, start_detection, finish_detection, clock_offset_ms) on public.event_results from authenticated;`
  and in the same change move those eight into the `authenticated` withheld
  set of `column_grant_lockdown_registry_test.sql` and flip
  `event_results_column_lock_test.sql`'s upsert case to a refusal. A build
  older than that floor then fails every result it files with
  `42501 permission denied for table event_results`.
- **The job_worker that handles `duration_repair` ships before the
  `backend@*` release carrying `20271218000001`–`…03`** (issue #1300 § 5,
  [decisions § 2464](../architecture/decisions.md)). `…02` caps every run
  stored above ten days and enqueues one `duration_repair` job per capped run
  that has a track; a worker without the handler fails each one as an unknown
  kind, and nothing enqueues them again. Order: tag `worker@*` (the
  job_worker's release tag, `release-worker.yml`), confirm the deployed
  worker's dispatch has `case "duration_repair"`, then tag `backend@*`. `…03` validates `runs_duration_s_max_check` in the same
  release; it does not wait for the jobs, because the cap alone satisfies
  it. After the release, a capped run with no usable track keeps the cap and
  `metadata.duration_repaired` until its owner edits the duration; to see
  which remain:
  `select id, user_id, metadata->>'duration_s_original' from runs where metadata ? 'duration_repaired';`
  (read-only).
- **The issue #1672 release (the Claude connector round) ships in three
  steps: `worker@*`, then `backend@*`, then `web@*` and the phones**
  ([decisions § 3112](../architecture/decisions.md)). The clients in it call
  what only its migrations create, so a client ahead of the database fails
  for the runner:
  1. **`worker@*`**, with `case "run_climb"` and `case "run_motion"` in its
     dispatch (the next two items: the backend's triggers queue both kinds at
     once, and an older worker fails each as an unknown kind), and with the `app_connected`
     `security_email` template (issue #1672 K1): migration `20280319100000`
     queues one when a runner connects an app, and an older worker drops it
     as an unknown template, so that runner is never told.
  2. **Then `backend@*`**, migrations and functions. Each of these is called by
     the new clients:
     - `food_log.product_ref` (`20280304100000`): a new web or phone build
       sends it with every logged food, and PostgREST refuses an insert naming
       a column the table lacks, so food logging fails.
     - `save_session_plan` (`20280306120000`): the routine editors save
       through it, and an older database answers 404, so no routine saves.
     - `merge_my_settings` merging `run_goals` goal by goal and applying
       `new_weekly_goal` (`20280308100200`): the old function replaces
       `run_goals` whole, so a save naming one goal deletes the others, and
       it stores the `new_weekly_goal` request as a setting instead of
       acting on it, so a weekly goal set on web or a new phone never reaches
       `weekly_mileage_goal_m`.
     - `plan_workout_date` (`20280308100100`): harmless either way, since an
       older matcher ignores the key, but a run saved before it lands can
       still complete a moved workout.
     - `water_intake`, `adjust_water_intake` and `import_device_water`
       (`20280318100000`, decisions § 3121): a new web or phone build reads
       and writes the day's water there. Against an older database a tap
       fails and is kept on the device, and the device's own counts stay on
       it, until the migration lands; both are sent then. `adjust_water_intake`
       takes a request id with every tap; no released build calls it, so there
       is no form without one.
  3. **Then `web@*`, `mobile_android@*` and `mobile_ios@*`**, in any order.
     Older clients keep working against the new database: they never send
     the new keys, and an older phone's whole-bag writes never named
     `run_goals`.

  After this release, nothing to do.
- **The connector's goal tools need `backend@*` before the `mcp` function
  is used against it** (issue #1672 B5/C5, [decisions
  § 3119](../architecture/decisions.md)). Migration `20280316100000` adds
  `mcp_get_goals` and `mcp_set_goals` and a `goal_write` key in
  `mcp_tool_flags()`. The release applies migrations before it deploys
  functions, so no window misbehaves: the previous `mcp` function never
  calls the new functions and ignores the new key. `mcp_goal_write` is off in
  `apps/backend/ops/prod_config.json`; turn it on only in a later release,
  after the new function is live and the sign-off is linked. No web or phone
  build depends on it.
- **The connector's training load, badge and challenge reads need `backend@*`
  before the `mcp` function is used against it** (issue #1684 P5.1 and P5.10,
  [decisions § 3203](../architecture/decisions.md)). Migration
  `20280422130000` adds `mcp_training_load`, `mcp_badges_and_streaks` and
  `mcp_challenges` and a `training_load_read` key in `mcp_tool_flags()`; it
  goes after `20280422105000`, whose `gym_log_write` key it keeps. The
  previous `mcp` function never calls them and ignores the new key.
- **The data export's course claims and Strava notice need `backend@*` before
  the `worker@*`** ([decisions § 3397](../architecture/decisions.md),
  [§ 3404](../architecture/decisions.md)). The worker reads
  `park_course_claims` (`20280627120000`) and
  `integrations.end_dismissed_for` (`20280627110000`); against a database
  without them every export fails. No job kind is new, so the check that the
  worker goes first has nothing to say here. Web and the phones come last.
- **The data export's jobs summary needs `backend@*` before `worker@*`**
  ([decisions § 3423](../architecture/decisions.md)). The worker counts a
  runner's jobs with `export_job_counts` (`20280629130000`). On an older
  database the export is still made, without `jobs_summary.json`, and its
  manifest lists `jobs_summary` as incomplete. An older worker runs on the new
  database unchanged.
- **The connector's saved route tools need `backend@*` before the `mcp`
  function is used against it** (issue #1684 P5.5,
  [decisions § 3218](../architecture/decisions.md)). Migration
  `20280427100000` adds `mcp_list_saved_routes`, `mcp_rename_saved_route` and
  `mcp_link_run_to_route`; it goes after `20280422190000`, which holds the
  switch, the page and the level it asks. The previous `mcp` function never
  calls them.
- **The connector's settings tools need `backend@*` before the `mcp`
  function is used against it** (issue #1684 P5.9,
  [decisions § 3269](../architecture/decisions.md)). Migration
  `20280527100000` adds `mcp_list_settings` and `mcp_request_setting_change`,
  a `settings` key in `mcp_tool_flags()` and the `setting` kind of
  `change_requests`; it goes after `20280507100000`, whose four kind
  functions it replaces. The previous `mcp` function never calls them and
  ignores the new key. A web or phone build from before it shows a `setting`
  request as "Something you logged" and says part of it cannot be shown.
- **The connector's saved meal tools need `backend@*` before the `mcp`
  function is used against it** (issue #1684 P5.7,
  [decisions § 3228](../architecture/decisions.md)). Migration
  `20280503100000` adds `mcp_list_saved_meals` and `mcp_log_saved_meal`; it
  goes after the migration that holds the `mcp_saved_meals` switch. The
  previous `mcp` function never calls them.
- **Water from a connected app needs `backend@*` before `worker@*`** (issue
  #1684 P5.6, [decisions § 3227](../architecture/decisions.md)). The worker's
  data export reads `water_app_additions`, which migration `20280502100000`
  adds with the three functions the `mcp` tools call. No web or phone build
  depends on it.
- **Waiting for you needs `backend@*` before `web@*`, the phone builds and
  `worker@*`** (issue #1684 P3.3, [decisions § 3221](../architecture/decisions.md)).
  Migration `20280430100000` adds `change_requests`, which the worker's data
  export reads, and the functions both screens call. On an older database the
  screens stay hidden.
- **Park and course group runs and the alerts activity page need `backend@*`
  before `web@*` and the phone builds**
  ([decisions § 3339](../architecture/decisions.md),
  [§ 3344](../architecture/decisions.md)). Web and phone list a park's and a
  course's group runs through `park_course_group_runs` (migration
  `20280614100000`); on an older database the list fails to load. The web
  parser for `/admin/park-alerts/activity` requires `close_enabled` and
  `would_close` (migration `20280615100000`) and shows its load error without
  them. The connector's `list_food_log` needs `mcp_list_food_log` (migration
  `20280613100000`), which ships in the same backend release as the function.
- **Plan copies and the park alerts page need `backend@*` before `web@*` and
  the phone builds** ([decisions § 3207](../architecture/decisions.md),
  [§ 3210](../architecture/decisions.md)). Web and phone write
  `plan_workouts.advice` (migration `20280422180000`); an older database
  refuses the unknown column, so making or copying a plan fails. "Close
  course" on `/admin/park-alerts` sends `p_reopens_on`, and
  `/admin/park-alerts/activity` calls a function only migration
  `20280422140000` has.
- **Goal times in plan changes and older gym sets need `backend@*` before
  `web@*` and the phone builds** ([decisions § 3229](../architecture/decisions.md),
  [§ 3230](../architecture/decisions.md)). Both read `goal` on `plan_changes`
  and `plan_change_drafts` (migration `20280504100000`); an older database
  refuses the unknown column, so the list of app changes fails to load. The
  gym records and exercise pages call `gym_exercise_sets` (migration
  `20280505100000`) once an account has a hundred workouts; without it they
  show a notice and Retry.
- **Recently deleted needs `backend@*` before `worker@*`**
  ([decisions § 3202](../architecture/decisions.md)): the data export reads
  `deleted_items` (migration `20280422110000`).
  The same holds for runs (decisions § 3224): the worker calls
  `trashed_runs_for_health_erase` in every `health_hr_erase` job (migration
  `20280501100000`), so on an older database those jobs fail and retry.
- **Web's deletes need `backend@*` before `web@*`**
  ([decisions § 3225](../architecture/decisions.md)): deleting a food entry,
  gym workout, gym routine or session plan calls `move_to_trash` or
  `delete_for_good` (migration `20280422110000`) even while the switch is off.
  On an older database the call fails and nothing can be deleted.
- **The phone's deletes need `backend@*` first too**
  ([decisions § 3226](../architecture/decisions.md)): on a database without
  `20280422110000` a food, workout or routine delete stays queued on the phone
  and is retried. Run deletes need `20280501100000` as well, on both clients
  (§ 3237): without it web cannot delete a run and the phone keeps the delete
  queued. From decisions § 3408 a run's delete names the version it read and
  calls `delete_run_for_good` (migration `20280628120000`), so both clients need
  that backend first, for the same reason. Older clients keep working on it.
- **Paid seats and donation records ship whole in `backend@*`**
  ([decisions § 3406, § 3407](../architecture/decisions.md)): the migrations run
  before the functions, which need their columns for every refund. Arm
  `events-refund-sweep` when payments go live, not before.
- **Gym edits, late account deletions and returned payments need `backend@*`
  before `web@*` and the phones** ([decisions § 3420 to § 3422](../architecture/decisions.md)).
  On an older backend: `save_gym_workout_edit` and `restore_gym_workout_row`
  (migration `20280629110000`) are missing, so a gym edit or a restored workout
  fails; the `deletion-status` function is missing, so a phone gets no ticket and
  can ask after a deletion only while its session lasts; `my_returned_payment`
  (`20280629150000`) is missing, so the event page reports a failed read.
  Migration `20280726200000` ([§ 3533](../architecture/decisions.md)) replaces
  `save_gym_workout_edit` with one that takes two more, optional, arguments:
  older clients call it as before, and newer ones fall back without it.
  Migration `20280805110000` ([§ 3658](../architecture/decisions.md)) adds
  `create_gym_workout` and `discard_gym_session`: installed apps go on inserting,
  and newer clients fall back to that, and to a plain delete, without it.
- **The stray run file sweep is armed after the backend release**, once its
  dry-run counts have been read ([decisions § 3408](../architecture/decisions.md)).
- **Strava edits and deletions need `backend@*` before `worker@*`**
  ([decisions § 3412](../architecture/decisions.md)): every Strava update or
  delete event calls functions from migration `20280628140200`, so on an older
  database those jobs end as failed and are not retried (`jobs-failed-alert`
  raises them). An update still narrows who can see the run first; its edit is
  taken with the activity's next event. The time between the two releases loses
  no deletion the `strava-webhook` function receives: it is kept in
  `private.reported_strava_deletions` and queued again each hour until the new
  worker takes it up. The receiver inside an older worker drops deletions, so
  if Strava posts there, release the two back to back. No job kind is new. Web
  and the phones
  follow, since they word the `strava_run_removed` notice; removing runs stays
  off until its switch
  ([deployment.md](deployment.md#strava-deletes)). The phones also read
  `run_deletions.gone_on_strava` (migration `20280629140100`, decisions § 3425):
  on an older database Keep on a Strava run says to try again, and a pushed
  Strava run the account does not show waits for the next sync.
- **Matching a deleted run by distance needs `backend@*` before `web@*` and the
  phones** (migration `20280702100000`, decisions § 3432). On an older database
  `list_deleted_items` gives no `distance_m`, and an import only recognises a
  deleted run it can name or that started in the same second.
  The same goes for the duration (`duration_s`, migration `20280708100000`,
  decisions § 3469): without it a short lap can still be left out as a copy of
  a deleted one.
- **The refund policy kept on an order needs `backend@*` before `web@*`**
  (migration `20280721100000`, decisions § 3504). On an older database the new
  web finds no policy on an order and tells every paid buyer to contact the host.
- **The live race board needs `backend@*` before `web@*`** (migration
  `20280718100000`, decisions § 3489). The new web sends `p_limit` to
  `latest_race_pings`; on an older database the board shows a failed read. An
  older web on the new database keeps working. The read of changes
  (`race_board_changes`, `20280726700200`, decisions § 3544) needs no order: on
  a database without it the page reads the whole board each time.
- **The policy change notice has its own order** (backend, worker, web, then
  the phones): [email.md § Policy change notice](../features/email.md#policy-change-notice).
  `mcp_training_load_read` is off in `apps/backend/ops/prod_config.json`;
  turn it on only in a later release. No web or phone build depends on it.
- **The connector's shoe and bike tools need `backend@*` before the `mcp`
  function is used against it** (issue #1684 P5.4, [decisions
  § 3198](../architecture/decisions.md)). Migration `20280412100000` adds
  `mcp_list_gear`, `mcp_add_gear`, `mcp_retire_gear` and `mcp_tag_run_gear`
  and the `gear` and `gear_edit` keys in `mcp_tool_flags()`. The release
  applies migrations before it deploys functions, so no window misbehaves:
  the previous `mcp` function never calls the new functions and ignores the
  new keys. `mcp_gear` and `mcp_gear_edit` are off in
  `apps/backend/ops/prod_config.json`, and the second is held off there.
  No web or phone build depends on it.
- **In the same release, the Claude connector misbehaves between the
  migrations and the `mcp` function deploy** (issue #1672, [decisions
  § 3105](../architecture/decisions.md)). The release applies migrations
  before it deploys functions, so for those minutes the previous `mcp`
  function runs against the new database:
  - Migration `20280301100000` hides from the connector's role every plan
    whose name, and every planned workout whose pace zone or race name,
    mentions heart rate (an "FC" or "MAF" race, a "HR zone 2" pace zone). The
    old function reads those tables directly, so it silently loses those whole
    plans and workouts: weekly plan totals and race countdowns read low, and a
    plan whose name matches reads as "no active plan". It ends when the new
    function is deployed; nothing to undo.
  - `mcp_log_manual_run` (`20280310110000`) now returns a `refusal` row for a
    run that clashes with one already logged. The old function does not read
    that column and reports the refusal as a logged run. `mcp_training_write`
    is off in `apps/backend/ops/prod_config.json` today; **do not turn it on
    in this release**, only in a later one, after the new `mcp` function is
    live.
  - Migration `20280315100000` (decisions § 3118) adds the gym reads and the
    `gym_write` key to `mcp_tool_flags()`. The old function drops a key it
    does not know and lists no gym tools, so nothing misbehaves in between;
    the gym tools appear when the new function is deployed. `mcp_gym_write`
    stays off in `prod_config.json` until its own sign-off.
  - `create_training_plan` gains `p_confirmed` (`20280312100000`, decisions
    § 3115): the three-argument form is dropped. A `web@*` or phone build from
    before this release still calls it with three arguments, which PostgREST
    resolves to the new function with `p_confirmed` null. Null counts as the
    runner's yes, because that build showed its own overlap dialog, so its
    "replace" and "trim" keep working; only an explicit `false` is refused
    with `PLNC1`.
  - The same function now refuses, for old and new builds alike, a plan with
    a workout that cannot be run (over 300 km, a distance and duration that
    do not fit) or that sits outside its week (`PLNR1`). How fast the weeks
    grow does not refuse the runner's own plan: the app's ramp check warns
    and Save works, as before. Only a plan a connected app drafts is held to
    the load limit (owner, 2026-12-21).
  - `20280319100000` installs the app-connected notice's trigger on Auth's
    `oauth_consents`. Where Auth has no such table, or does not grant it, the
    release goes on and its log says `app_connected notice not installed`. To
    check afterwards (read-only): `select tgname from pg_trigger where tgname
    = 'oauth_consents_app_connected';`.

  - A new `web@*` or phone build against a database still on the old
    `merge_my_settings` (before `20280308100200`) loses a new weekly goal: the
    old function stores the `new_weekly_goal` request as an ordinary settings
    key instead of applying it to `weekly_mileage_goal_m`, so the goal the
    runner set never takes effect.
  - Phone builds older than this release still clear an easy run's steps when
    the runner edits only its note.

  Both are why `backend@*` ships before `web@*` and the phones (step 2 above).
  Migrations `20280805100100` and `20280805100200`, in a later release, dropped the two row policies
  and revoked the column grants they stood in for ([decisions
  § 3629](../architecture/decisions.md)).
- **The job_worker that handles `run_climb` ships before the `backend@*`
  release carrying `20280303100000`–`…100310`** (issue #1672 A2, [decisions
  § 3107](../architecture/decisions.md)). The triggers queue a `run_climb` job
  for each run that lands with a track and no climb, and the release's ops task
  `20280303100400_backfill_run_climb` queues the first backfill page; a worker
  without the handler fails each as an unknown kind, and the walk never starts.
  Order: `worker@*`, then `backend@*`, which [checks it](#the-worker-goes-first).
  Phone and Wear OS builds ship in any order. The walk is done when
  no `run_climb` job with `payload ? 'backfill'` is queued or running; runs
  still null then have no altitude in their track. If it stopped on a failed
  job, or the order was missed, add a new ops task with the same body: it fills
  only nulls. The task's result states how many runs it will visit and the most
  climb badges it can award. `backend@1.0.57` went out ahead of the worker, so
  `20280331100000_backfill_run_climb_after_worker` starts the walk again.
- **The job_worker that handles `run_motion` ships before the `backend@*`
  release carrying `20280320100000`–`…100410`** (issue #1672 B7, [decisions
  § 3123](../architecture/decisions.md)). The triggers queue a `run_motion`
  job for each finished run with a track and for each track uploaded again, and
  the release's ops task `20280320100500_backfill_run_motion` queues the first
  backfill page; a worker without the handler fails each as an unknown kind.
  Order: `worker@*`, then `backend@*`, which [checks it](#the-worker-goes-first),
  then the Edge Functions (the connector calls `mcp_run_motion`,
  which only the migration creates, so a connector ahead of it fails
  `get_run` and `list_recent_runs`). No phone or watch build is involved: the
  server computes the figures for every source. The walk is done when no
  `run_motion` job with `payload ? 'backfill'` is queued or running; restart it
  with a new ops task of the same body, which skips runs already done.
  `20280331100100_backfill_run_motion_after_worker` is that restart for
  `backend@1.0.57`, which went out ahead of the worker.
- **The job_worker that sends `p_axis_distance_m` ships before the `backend@*`
  release carrying `20280525100000`** ([decisions
  § 3262](../architecture/decisions.md)). The migration replaces
  `record_run_motion` with one that takes that argument, so an older worker's
  call answers 404 and its `run_motion` jobs fail. The new worker stores against
  either database. The kind is not new, so the release check does not catch this
  order. The release's ops task `20280525100100_backfill_run_motion_axis` works
  the older rows out again; until its walk reaches a recorded run, the connector
  answers that run without moving time or splits.
- **The job_worker that knows the route coverage payloads ships before the
  `backend@*` release carrying `20280216110000`–`…110500`** (issue #1636 § 11,
  [decisions § 3011](../architecture/decisions.md)). The migrations queue
  `segment_match` jobs shaped `{coverage_run_id}` and `{coverage_route_id}`;
  an older worker refuses them before it calls the function. Order:
  1. **`worker@*`**, whose `segmentMatchSelectors` lists `coverage_run_id`.
     Nothing queues the new shapes yet, so it changes nothing on its own.
  2. **Then `backend@*`**: migrations, functions, then the ops task
     `20280216110000_rescore_route_coverage`, which queues every route with a
     linked run and so also covers a job the previous function refused between
     the first two steps.

  The other way round loses nothing: `finish_job` recognises the old worker's
  refusal and queues the job again every 15 minutes until a newer worker takes
  it. Until then route attempts and times on a route's segments are missing.
  Rolling the worker back later is safe for the same reason; rolling the
  `segment-match` function back is not, as its 400 is final, and needs
  `private.enqueue_route_coverage_backfill()` run again by a new ops task.
- **`insert_strava_run` ships `backend@*`, then `worker@*`** (migration
  `20280704100000`, [decisions § 3439](../architecture/decisions.md)). A new
  worker on the old database saves no Strava activity: each event waits and is
  tried again until the function is there, for up to about 32 hours. An old
  worker on the new database saves them as before, without the lock. The same
  order and the same outcome hold for its fourth argument (migration
  `20280714100000`, [decisions § 3484](../architecture/decisions.md)): an old
  worker on the new database goes on adding a run that is in Recently deleted.
- **`save_imported_runs` ships `backend@*` first, but no order loses a run**
  (migration `20280706100000`, [decisions § 3448](../architecture/decisions.md)).
  A web or phone importer that does not find it saves as before, without the
  lock.
- **The import changes of issue #1638 ship `worker@*`, then `backend@*`**
  (migrations `20280217100000`–`…150000`, [decisions
  § 3018](../architecture/decisions.md)). It is the order route coverage
  already needs, so one worker release covers both. Either order is safe:
  1. A new worker on the old database claims as before: its second loop asks
     for `lane:urgent`, which matches no job. A Strava webhook run (neither
     receiver is configured today) would keep its row and lose its track until
     the runner's next sync, because `settle_strava_track` does not exist yet.
  2. An old worker on the new database claims in lane order; a safety message
     then waits at most for the job already running.

  The release's ops step runs `20280217150000_preview_misfiled_strava_activities`,
  which only counts. Read its numbers in the step summary before adding the
  live task.
- **Health Connect permission changes block the Android release.** If the
  diff since the last `mobile_android@*` tag adds or removes an
  `android.permission.health.*` entry in `AndroidManifest.xml` /
  `res/xml/health_permissions.xml`, update the Play Console **Health apps
  declaration** to cover the new data-type set *before* tagging. The
  declaration is per-package and version-independent, so an unchanged
  permission set needs nothing — but a changed one fails the release at
  the very last step. Details + the API-vs-Console trap in
  [`apps/mobile_android/deployment.md` § Health Connect permission
  changes](../../apps/mobile_android/deployment.md#health-connect-permission-changes-gate-the-release).
- **Android developer verification — gates any non-Play distribution.**
  From **2026-09-30** (Brazil, Indonesia, Singapore and Thailand first;
  global through 2027) an Android app must be registered by a verified
  developer to install on certified devices. Distributing through Play
  registers a package automatically: `com.threkir.app` has been
  registered since 2026-07-14, and the Wear OS app ships under that
  same package (decisions § 2529), so there is no second package to
  register. The gate is the other direction: **do not attach an
  installable `.apk` to a GitHub Release, or ship through any non-Play
  channel, until that package is registered by hand** in the Android
  Developer Console, which needs an APK signed with the release key.
  This is why every workflow attaches an `.aab` only. `adb install` for
  local development stays exempt. Confirm the second row appears on the
  Play Console verification page after the first Wear release.
- No uncommitted secrets. `grep -r SUPABASE_SERVICE_ROLE_KEY apps/` and
  friends should return only `.env.example` hits.
- **The `backend@*` release carrying `20280818100000` ships before the `web@*`
  and phone builds that save settings in order** (decisions § NUM-SETTINGS).
  They call `settings_clock_us` and `merge_my_settings_in_order`, which an older
  database does not have. Builds already out keep working against the new one.
- **The one-off SPA-shell cutover gates the next `web@*` release, per
  environment.** Since [decisions § 1268](../architecture/decisions.md) the
  SPA shell is `build/200.html` and `build/index.html` is the prerendered
  landing page. The repo half is merged and guarded; the live distributions
  have to be walked through a three-step order separately, and `prod` and
  `preview` are independent. Publishing a `web@*` Release to an environment
  that has not been through it makes CloudFront serve the *landing page* as
  the body of every deep link -- broken, since its asset URLs resolve under
  the deep link's own directory -- until the `terraform apply` catches up.
  Check before tagging, don't assume:
  `aws cloudfront get-distribution-config --id <DIST_ID> --query 'DistributionConfig.CustomErrorResponses.Items[?ErrorCode==`403`].ResponsePagePath' --output text`
  -- `/200.html` means done, `/index.html` means do the cutover first.
  **`prod` was cut over on 2026-09-10 and `web@1.5.0` shipped on top of it**,
  so it needs nothing further; the check above still costs one command and is
  still worth running, because this note is a record of one distribution's
  state and not a guarantee about it. `preview` has never been cut over and
  cannot be: the account holds exactly one distribution and
  `preview.threkir.com` resolves to nothing, so that environment is unbuilt
  rather than pending. The order, its rollback and the claim in it that is now
  measured rather than derived are in [`deployment.md` § One-off: the
  SPA-shell cutover from
  `index.html` to `200.html`](deployment.md#one-off-the-spa-shell-cutover-from-indexhtml-to-200html).
- **Supabase Auth URL configuration (every release, web or mobile).**
  In the hosted project's dashboard, confirm **Authentication → URL
  Configuration**: **Site URL** is the prod origin (`https://threkir.com`,
  never the `http://localhost:3000` default), and **Redirect URLs**
  contains `https://threkir.com/auth/callback`,
  `https://threkir.com/auth/reset`, `com.threkir.app://login-callback`,
  and the preview origin. A wrong Site URL or a missing allow-list entry
  lands a signup confirmation on `/?code=…` instead of `/auth/callback`,
  which used to mint a live session with an unstamped GDPR Art 8 consent
  record. The app fails closed in code (issue #363), but this is a
  privacy-boundary config gate — verify it, don't assume the guard.
  Details: [web_app_auth.md § Production setup](../features/web_app_auth.md).
- **Supabase Auth email confirmations.** **Authentication → Providers →
  Email → Confirm email** is **ON** in prod (`enable_confirmations =
  true`). Local config keeps it off on purpose; prod must not. Closes the
  sign-up account-existence oracle (issue #399).
- If this is a first release on a new device, the test plan section in
  `apps/<app>/local_testing.md` has been smoke-run.
