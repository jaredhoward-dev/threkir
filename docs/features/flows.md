# End-to-end flows

Traces of the user journeys that cross multiple files, packages, or platforms. Each section points you at the code that actually runs so you can skip straight past the architecture doc to the lines you need to edit.

**This doc rots faster than anything else in the repo.** Flow docs describe runtime behaviour, which changes without a single file showing a diff. If you're updating one of the flows below, update this file in the same change. If you notice a flow here that doesn't match the code, fix one of them — don't leave both live. See the root [`CLAUDE.md`](../../CLAUDE.md) § "Docs hygiene".

## Table of contents

- [Sign in — web](#sign-in--web)
- [Sign in — Android](#sign-in--android)
- [Sign in — Apple Watch](#sign-in--apple-watch)
- [Record a run (Android)](#record-a-run-android)
- [Sync (Android offline → cloud)](#sync-android-offline--cloud)
- [Spectator live tracking](#spectator-live-tracking)
- [AI Coach and a coach-approved plan change](#ai-coach-and-a-coach-approved-plan-change)

---

## Sign in — web

**Owning doc:** [web_app_auth.md](web_app_auth.md) — this section is a summary.

The web app has **one login path**:

1. **Supabase Auth**: Google or Apple OAuth. Redirect lands at `/auth/callback`, which exchanges the code and populates the Supabase session in `localStorage`.

### Runtime sequence

```
User → /login                     src/routes/login/+page.svelte
  click "Continue with Google"
  → auth.signInWithGoogle()       src/lib/stores/auth.svelte.ts
  → supabase.auth.signInWithOAuth({ provider: 'google', redirectTo: /auth/callback })
  → browser redirects to Google
Google → /auth/callback?code=…    src/routes/auth/callback/+page.svelte
  → supabase.auth.exchangeCodeForSession(code)
  → session stored in localStorage
  → goto('/dashboard')
/dashboard                        src/routes/+layout.svelte
  $effect checks auth.loggedIn — now true — renders sidebar + content
```

### Guard pattern

Every protected route relies on a root-layout `$effect` that calls `goto('/login')` when `auth.loggedIn` is false, unless the stored sign-in could not be refreshed (`auth.signInUnread`), when the layout shows a Retry screen in the page's place. Individual `+page.svelte` files never re-check — trust the layout. If you're adding a new protected route, do **not** add your own redirect; let the layout handle it.

### Watch out

- `apps/web/src/lib/core/supabase.ts` is the only Supabase client. It is a browser-side client (`createBrowserClient` from `@supabase/ssr`). There is no SSR client; the app is fully static (`adapter-static` with `fallback: index.html`). The JWT lives in `localStorage`.

---

## Sign in — Android

**Owning files:** `apps/mobile_android/lib/screens/sign_in_screen.dart`, `packages/api_client/lib/src/api_client.dart`.

Two supported paths, plus a third that's scaffolded but not wired:

1. **Email/password** — `supabase_flutter`'s `signInWithPassword`. The seed user `runner@test.com` / `testtest` works for local testing.
2. **Google Sign-In** — native `google_sign_in` package driving the Google picker, then we hand the ID token to Supabase via `signInWithIdToken`.
3. **Apple Sign-In** — built against the native `sign_in_with_apple` SDK, gated by `appleSignInAvailable()` in `apple_auth.dart`. There is no `_kAppleSignInEnabled` constant; the gate is asymmetric by platform. **iOS returns true unconditionally** (native flow, and `Runner.entitlements` declares `com.apple.developer.applesignin`), so it waits only on the portal App ID capability. **Android** needs the `APPLE_SERVICE_CLIENT_ID` + `APPLE_REDIRECT_URI` dart-defines, which `release-android.yml` does not yet pass — a code change, not a secret. Web is its own flag, `PUBLIC_APPLE_AUTH_ENABLED`. Ledger: [`apple_provisioning.md`](../ops/apple_provisioning.md).

### Runtime sequence (Google)

```
User → SignInScreen                  apps/mobile_android/lib/screens/sign_in_screen.dart
  taps "Sign in with Google"
  → GoogleSignIn().signIn()          native Google chooser
  → idToken from GoogleSignInAccount.authentication
  → ApiClient.signInWithGoogleIdToken(idToken, accessToken)
                                     packages/api_client/lib/src/api_client.dart
  → supabase.auth.signInWithIdToken(provider: google, idToken, accessToken)
  → Supabase session established; SupabaseClient.currentUser populated
  → navigator pushes HomeScreen
```

### Watch out

- The platform channel for `google_sign_in` requires a Google Cloud Console OAuth client matching the app's package signature. See [../apps/mobile_android/local_testing.md](../../apps/mobile_android/local_testing.md) for the setup steps.
- The `ApiClient` is a **static singleton** after `ApiClient.initialize(url: ..., anonKey: ...)` runs in `main.dart`. Do not instantiate `ApiClient()` and pass it around — all screens read the same global session via `Supabase.instance.client`.
- **Email sign-up asks for consent once.** `ApiClient.signUp` sends the 16+ and Terms stamps in the GoTrue `data`; with email confirmation on there is no session, and the `auth.users` confirmation trigger stamps `user_profiles` from that metadata (#1229), so the first sign-in after confirming does not push `ConfirmAgeScreen`. Apple / Google from the sign-in screen still meet it, since they carry no sign-up metadata.
- When the user signs out, `ApiClient.signOut()` just calls `supabase.auth.signOut()`. It does **not** clear the local `LocalRunStore` — offline data survives sign-out by design. Everything the phone holds that is not tagged with its owner goes instead; [retention.md](../compliance/retention.md#on-the-runners-own-devices) lists both.
- Deleting the account is the exception: once the server confirms, `AccountErasure` signs out and removes that account's runs, routes and everything else sign-out keeps, and finishes at the next start if the app is killed (decisions § 3177; the list is in [retention.md](../compliance/retention.md#on-the-runners-own-devices)).

---

## Sign in — Apple Watch

**Owning files:** `apps/watch_ios/WatchApp/SupabaseService.swift`, `apps/watch_ios/WatchApp/WatchConnectivityManager.swift`.

The watch **does not run a sign-in UI.** Credential entry on a 1.9" screen is a worse experience than every alternative. Instead, the watch receives a Supabase access token from the paired iOS phone app over `WCSession`:

```
iOS phone app signs in normally (user + password or Apple ID)
  → phone app holds a Supabase session
Watch launches
  → WatchConnectivityManager.shared.requestSessionToken()
  → phone receives WCSessionMessage, responds with { access_token, user_id, expires_at }
  → watch's SupabaseService stores the token and uses it on every REST call
```

If the phone isn't reachable (out of range / not yet paired / not signed in), the watch shows a "Sign in on your iPhone" placeholder and all backend-touching features are disabled.

### Watch out

- The watch has its own Supabase client (`SupabaseService.swift`) that does not share code with `packages/api_client`. Any schema change that affects a column referenced from Swift must be ported by hand; the schema generators do not cover Swift. See [apps/watch_ios/CLAUDE.md](../../apps/watch_ios/CLAUDE.md).
- Token expiry handling on the watch is minimal. If the phone-side token refresh hasn't landed yet (`refresh-tokens` Edge Function), expect the watch to start returning 401s ~1 hour after sign-in. Resolution: re-launch the phone app, which will refresh and re-push the token.

---

## Record a run (Android)

**Owning doc:** [run_recording.md](run_recording.md) — the full state machine and filter chain. This section is the cross-file summary.

### Runtime sequence

```
1.  Home screen → tap Start
      apps/mobile_android/lib/screens/home_screen.dart
2.  _confirmStartWithoutGps() — a Start asks at most one question:
      the system's FINE_LOCATION prompt when it has not been answered
      (anything but a grant holds the start), otherwise, with location off or
      blocked, Open settings / Record time only / Cancel before the
      countdown; only Record time only starts. Notifications, Physical
      activity, "Allow all the time" and battery optimisation are the
      idle page's warning line, not Start's.
3.  Navigator pushes RunScreen
      apps/mobile_android/lib/screens/run_screen.dart
4.  initState: 3-second countdown begins, _preload() runs in parallel
      - RunRecorder instantiated (packages/run_recorder)
      - RunRecorder.prepare() flips _prepared = true, starts the GPS
        retry loop, then tries to open the GPS stream. Throws
        LocationServiceDisabledError / LocationPermissionDeniedError on
        failure but _prepared stays true — the run remains usable.
      - pedometer subscribed; wakelock acquired
      - GPS fixes during countdown drive the blue dot but don't accumulate
5.  Countdown hits 0 → _begin()
      - Awaits _prepareFuture — on error, _notifyGpsUnavailable shows a
        snackbar with a Settings shortcut (unless time only was already
        chosen at START); the run continues as a time-only indoor session
      - RunRecorder.begin() flips recording on, starts the Stopwatch
      - Stable run id generated (uuid v4)
      - Incremental-save timer starts (every 10s → runs/in_progress.json)
      - GPS-lost and permission watchdogs start (gated behind first real
        fix, so indoor runs don't nag)
6.  Each GPS fix:
      - accuracy > 20 m → dropped
      - delta/dt > maxSpeedMps → dropped (implausible)
      - delta > minMovementMetres → appended to track, distance added
      - RunSnapshot emitted → screen updates, auto-pause checks fire
7.  User holds Stop for 800 ms → _stop()
      - RunRecorder.stop() closes the stream and returns a Run
      - activity_type / is_dnf columns set; metadata bag populated: steps, laps (if any)
      - in_progress.json cleared
      - LocalRunStore.save(run) → on-disk file in the runs/ dir
      - SyncService._trySync() kicks off a push attempt if online
8.  Navigator pops back to HomeScreen; dashboard rebuilds from LocalRunStore
```

### Watch out

- **`RunRecorder` is in a package, not the app.** All the filter / auto-pause / state-machine logic lives in `packages/run_recorder/lib/src/run_recorder.dart`. The `apps/mobile_android/lib/screens/run_screen.dart` file is only UI + lifecycle + screen state. If you're fixing a recording bug, start in the package.
- **Auto-pause has been moved from live-state to derived-from-track.** See [decisions.md § 4](../architecture/decisions.md). Don't add a live "is paused" bit to the recorder — the correct way to know moving time is `movingTimeOf(run)` after the fact.
- **Metadata on the saved run** is the bag described in [metadata.md](../backend/metadata.md). `activity_type`, `steps`, `laps`, and (via `LocalRunStore`) `last_modified_at`. The `in_progress_saved_at` key is written during recording and cleared on the final save; `recovered_from_crash` is written when `main.dart` recovers a crashed session on next launch.
- **Crash recovery path**: if the app dies mid-run, `in_progress.json` survives. Next launch, `apps/mobile_android/lib/main.dart` reads it, promotes the partial to a completed run, stamps `recovered_from_crash = true`, saves via `LocalRunStore`, and shows a snackbar. The user never goes through `RunScreen` for the recovery.

---

## Sync (Android offline → cloud)

**Owning files:** `apps/mobile_android/lib/sync_service.dart`, `apps/mobile_android/lib/local_run_store.dart`.

### The model

Every run the Android app handles lives in `LocalRunStore` first. The store is the source of truth on device; Supabase is the source of truth across devices. Reconciliation between the two is the sync service's job.

- **Push-side** is driven by `SyncService._trySync()`: take `LocalRunStore.unsyncedRuns`, run it through `filterRunsForCurrentUser(unsynced, api.userId)` (drops runs whose `metadata.created_by_user_id` names a *different* user — the shared-device owner-tag guard, see [decisions.md § 67](../architecture/decisions.md#67-offline-saved-runs-carry-a-created_by_user_id-owner-tag--defends-shared-device-sign-out--sign-in)), call `ApiClient.saveRunsBatch(filtered)`, mark synced on success. It's best-effort — failures arm an exponential backoff (60 s → 2 min → … capped at 30 min) but don't surface to the UI. `saveRunsBatch` returns a two-state `RunPushOutcome`: `retryable` failures come back next cycle and arm the backoff, while a `blocked` run is **parked** — `LocalRunStore.markBlocked` records it in the `blocked_runs.json` sidecar, it leaves `unsyncedRuns` and the residency invariant, and no drain sends it again until the runner resolves it (the History app bar names it, run detail explains it and offers `dropTrack`). The reasons are `trackTooLarge`, `durationOutOfRange`, `deletedElsewhere` (*Runs deleted elsewhere*, below), `alreadyInAccount` (the account has the activity as another run) and `otherCopyInTrash` (that other run is in Recently deleted, so the account skips this one until it is deleted for good; the card opens the list, decisions § 3389); see [decisions.md § 1070](../architecture/decisions.md) and [§ 1009](../architecture/decisions.md).
  One refused row never holds back the rest: a statement Postgres refuses over a row's own values or owner is halved until only that row is left out, at a cost of at most `kMaxRefusalProbes` requests a push. A refused run is never parked: it stays in `unsyncedRuns` and reads as not synced, but `LocalRunStore.noteRefused` keeps automatic pushes from sending it again for an hour, doubling to a day while the reason is the same (`pushableRuns`); "Sync all" or an edit tries it at once, and its stored track is not uploaded again. Every run in `RunPushOutcome.retryable` is also named by why it stayed behind: `trackFailed`, `refused`, `unsent`, `unconfirmed` or `uncompared`, or all of them by one `interruptedBy`. "Sync all" says that reason (`syncProblem` in `sync_problem.dart`), or only the total when there are more than two (decisions § 3389). And a run whose `event_id` or `route_id` names something the server does not have lands without that link.
- **Routes go up before runs**, because `runs.route_id` is a foreign key. `drainUnsyncedRoutes` INSERTs routes that have never been pushed (`LocalRouteStore.unsyncedRoutes`); a star, visibility or tag change to a route the server holds is a separate state (`pendingEdits`, the `pending_route_edits.json` sidecar) and `pushPendingRouteEdits` sends it as an UPDATE of those columns. A run that still lands without its route's link, because that route's own push failed, has the link queued as a run edit (`RouteLinkKeeper` → `LocalRunStore.queueRouteLink`) and gets it back once the route lands; if the route is deleted first the link is given up. A run from the watch is not in `LocalRunStore`, so its link waits in the watch queue instead: `WatchIngestQueue` replaces the run's file with one holding only the link and makes it (`ApiClient.linkRunToLandedRoute`, only on a run that has none) once the route is there (decisions § 3438). A route whose id another account's row holds can never land under it (`RouteIdTakenException`, decisions § 3421), so the app's own cycle gives it an id of the account's (`LocalRouteStore.giveNewId`), moves the runs, race plan, offline tiles, pin, markers and edits that named the old one, and sends it then (decisions § 3435). `moved_route_ids.json` in the routes folder is written first, so a move cut short is finished by the next cycle, and until it is finished the route is not sent. While a route waits to be sent, a run on it goes up without the link (`ApiClient.runRouteLinkWaits`), which follows once the route lands: the id may be another account's row, and the foreign key would accept it. A route deleted before it was sent is remembered (`deleted_unsent_route_ids.json`), with the old id of a deleted one that had moved, and no run is sent naming either. Its queued delete asks for a row of the account's own only (`ApiClient.deleteOwnRoute`), because the id can be a club member's route that a club admin may delete. The background task and a cycle during a run leave the route where it is, unsent, and that does not count as a failure. After the list of sent routes was unreadable, a route the server cannot match to an account is never sent on a guess: the routes page asks the runner about it (`LocalRouteStore.unplacedRoutes`, `UnplacedRoutesSheet`, decisions § 3536).
- **Routes deleted elsewhere** are learned by `reconcileServerRoutes` (`server_route_reconcile.dart`), at the head of a cycle at most every 15 minutes, on a manual sync and when Routes opens. It reads the ids the caller owns and drops a local route only when it is this account's, marked synced, has nothing waiting to go up, is not pinned offline, and is known to have been on the server (`LocalRouteStore.isServerCopy`). A route marked synced without that evidence was only ever marked by an older build's "Save for offline", so it is queued for its first push instead. `LocalRouteStore.wasDeleted(id)` tells a screen that still holds the route.
- **Route ids are uuids.** File imports once used the clock time, which the server refuses; `legacy_route_id.dart` derives the replacement from the old id, so route files, sidecars, tile packs, saved runs and the run in progress each reach the same new id with no mapping to keep.
- **Edit push** (`pushPendingRunEdits` / `pushPendingRunEdit` in `sync_service.dart`, called by both the foreground cycle and the WorkManager cycle, and straight away by run detail's edit dialog). An edit to a run the server already holds does not un-sync it: `LocalRunStore.update()` records a `PendingRunEdit` — the fields it changed (`changedRunFields`) and the server `updated_at` of the copy it was made on — in the `pending_edits.json` sidecar. The push is `ApiClient.updateRunFieldsIfUnchanged`: an UPDATE of only those columns filtered on `id`, `user_id` and `updated_at = <base>` (the server's own string, microseconds intact), returning the row. A row back clears the edit and is adopted; zero rows means the row moved, so it is re-read, the edit re-based onto it (its fields over the server's, every other server change kept) and swapped once more; still losing leaves it pending for the next cycle; a row the server no longer has parks the run with its edit for the runner to decide (*Runs deleted elsewhere*, below). Never throws. An edit to a run never pushed stays a whole-row upsert ([decisions.md § 2147](../architecture/decisions.md)).
- **Pull-side** runs from the Runs tab (`RunsScreen._fetchRemote`, on mount and on pull-to-refresh) in two steps, and the first step alone runs at launch, on resume and on any pull to refresh through `ServerRefresh` (below), both sharing one read (`pullChangedRuns` in `missing_run_pull.dart`). First a delta by the server's own modification clock: `ApiClient.getRunsModifiedSince(runsSyncCursor)` walks every owned run whose `runs.updated_at` — stamped by a trigger on every insert and update, whoever writes it — is later than the cursor minus a five-minute overlap, keyset-paged on `(updated_at, id)`, and the newest `updated_at` it read becomes the next cursor (a server instant, never the device clock). With no cursor (first sign-in, or the upgrade off the old device-clock `runs_last_fetched_at` watermark) it walks every owned row, which is what heals copies a phone held of runs edited on web before the trigger existed ([decisions.md § 2118](../architecture/decisions.md)). The rows fold in through `LocalRunStore.saveManyFromRemote()` (batched, out-of-window copies kept out of the resident window) under the pending-edit merge below, which no device clock takes part in ([decisions.md § 2147](../architecture/decisions.md)); queued remote deletes are skipped. Then a **membership reconcile** (`missing_run_pull.dart`): `fetchOwnedRunIds()` walks the owned id set, and `getRunsByIds()` fetches only the ids the device does not hold (minus queued remote deletes) — the net for a row already behind the cursor that the phone lacks ([decisions.md § 2116](../architecture/decisions.md)). Load more hides once a full walk or a reconcile has completed.

### Runs deleted elsewhere

A run deleted on web, on another phone or by the server leaves this phone too ([decisions.md § 3160](../architecture/decisions.md)). `pullChangedRuns` ends with `dropRunsDeletedElsewhere` (`missing_run_pull.dart`), so launch, resume, pull to refresh and History all do it, after the changed rows have landed.

- **It acts on the server's record, never on absence.** `public.run_deletions` holds the ids, written by a trigger on `runs`. `ApiClient.getRunDeletionsSince` reads them from `Preferences.runDeletionsCursor`, the newest `deleted_at` the server sent, minus a day of overlap. The cursor moves only after every id read has been dealt with, and a sign-out clears it.
- **It asks once more before removing.** `fetchRunOwners` says which of those ids the server holds after all (restored or saved again since); those stay.
- **Never removed** (`LocalRunStore.deletableElsewhere`, asked again on the store's own chain when it is applied): a run the server has not confirmed (unsent, a queued import, a parked run), the run being recorded, and another account's run on a shared phone. While a run is being started, recorded or saved neither `ServerRefresh` nor History's own refresh reads, and one that starts during a read stops it; the refresh is made when the run ends.
- **An edit not sent yet** parks the run as `RunPushBlockReason.deletedElsewhere`, edit included. It is not pushed, which would bring it back unasked. The row's mark, History's sync button, the sync banner and run detail say it was deleted on another device; run detail offers **Keep this run** (`keepDeletedElsewhere`: it is queued and saved to the account whole, which clears the server's record) and **Delete**. Keep withdraws a delete this phone had queued and settles the run's files first: a trace the phone does not hold is read from the server, as recorded and without the smoothed positions the map draws, and goes back with the run; one deleted with the run is dropped from it and the runner told, the same for an indoor run's heart rate; one that cannot be read leaves the run parked, with the reason. Delete asks the server first whether the run is back (restored, or kept on another phone). Back, it is deleted like any other; gone, or offline, only the copy here goes and nothing is queued, so offline a restored run returns with the next pull, which the dialog says. An edited run this phone was already told to delete goes without asking. Editing it again does not answer the question. An edit push that finds its row gone parks the run the same way.
- **A delete made here** is a record in the delete log (next section), so a request still on its way never takes a run kept since, and a run deleted is never uploaded again.
- **What goes:** the run file with its trace, the index row, every sidecar entry and any queued delete. No run photo is ever stored on the phone (they are signed URLs in the in-memory image cache). History, Today and the totals are computed from the store and follow; the plan is read again (`landed`), and the home-screen widget and both watches follow the plan. The watches hold no copy of a phone run.
- **Limits.** The record goes back a year and starts with migration `20280329100000`: a run deleted before that, or while a phone was away longer, stays on the phone until it is deleted there. The WorkManager task does not do this: it keeps its own copy of the store beside the open app's.
- **Failures** are logged and change nothing; the next refresh asks again from the same cursor. A run whose file cannot be removed is put down as `done` in the delete log and forgotten; the file is tried again at each sync and start, and is never read back as a run (`deleteMany`, for every caller).
- **An open run page.** A page left open on a run that is then dropped cannot save an edit to it, and says the changes were not saved.
- **The Wear OS watch** keeps no run history, only the summary of the last run it recorded, for its face and tile. After the drain at a session restore and at the Sync chip it reads its own `run_deletions` row for that one run, checks `runs` no longer has it, and clears the summary; a failed read or a run still in its upload queue leaves it ([decisions.md § 3621](../architecture/decisions.md)). The Apple Watch keeps no last run.

### Deleting a run on the phone: the delete log

Run detail and History's bulk delete share `deleteRunsEverywhere` (`run_deletion.dart`), and the sync's `drainPendingDeletes` sends through the same `sendRunDelete`. The state of each delete is one record on disk, `RunDeleteLog` (`run_delete_log.dart`, `runs/deletes/`), read and written by the app and by the WorkManager task, which each keep their own `LocalRunStore` ([decisions.md § 3160](../architecture/decisions.md)). A record is an empty file whose name is the record, and a change of state is a rename, so when both act on one state only one succeeds.

| State | Meaning | Copy here | Uploaded? | Leaves it |
|---|---|---|---|---|
| no record | an ordinary run | stays | yes | `ask`: the runner deletes |
| `asked` | wanted, no request out | stays until the server answers | no | `send`: the app or the task; `keep`: the runner (no record); `settle`: the server says it is gone already |
| `sent` | a request is out, held by a token, for 2 minutes renewed at each step | stays | no | `finish` (`done`) or `fail` (`asked`): only the holder; `keep` (`kept`); `send` again by either once its time is up |
| `kept` | kept while a request was out | stays | once the request ends or its time is up | the holder ends the request, or time (no record); `ask` |
| `done` | deleted | dropped by every store that has one | never | saved again under the id (restore, import, pull), or 30 days |

- **Whoever uploads asks first.** `LocalRunStore.syncDeletes` reads the log and drops copies of `done` runs; it runs at the head of a sync cycle, the WorkManager cycle, "Sync all" and each import batch. `unsyncedRuns` leaves out every run with a record. An upload that lands after its run was deleted turns `done` back into `asked`.
- **A bulk delete** records all of them before it sends the first. After a request with no answer in 15 s the rest go to the sync, which is started; the slow one settles itself. A sign-out part way leaves the rest queued under the account that asked.
- **The server's side** is `ApiClient.moveToTrash('run', id)`, or `ApiClient.deleteRunById` for a delete with no way back. Each reads the run's `updated_at` and names it, and the server does nothing when the run is no longer that version, so a request that arrives late never touches a run that was kept and uploaded again; a stamp a job moved on is read again, three times at most, asking each time whether the run is still wanted gone. No client removes the files of a run it is deleting: `delete_run_for_good` lists them for the worker in the transaction that deletes the row ([decisions § 3408](../architecture/decisions.md)). A run the server never had is `not_found`, and only then are its files removed by id, since its map may have gone up without its row.
- **Whose delete it is.** A record names the account that asked. Another account, or nobody signed in, neither takes it over, sends it nor calls it done, and is told the run is queued. The client checks that the same user is signed in before each step, and a row delete that removed nothing counts as done only when the run can no longer be read either (row-level security answers a refused delete with success and no rows).
- **What is left.** A kept run waits for the request that was out, so these need that wait to end too early. They cannot touch the run uploaded since. One that lands before that upload still deletes the row, or puts it in Recently deleted, and the copy kept here goes up again once its files are erased:
  - a request still delivered more than 2 minutes after it was sent, by a process that was killed or a connection that dropped; or a phone clock moved on by that much;
  - an app suspended with a request handed to the system, which sends it on waking, after the background task has let the run go;
  - a gateway that gives up (502, 504) on a delete the server still carries out: not taken as an answer, so the run waits, but only the same 2 minutes;
  - a Storage delete whose reply was lost, for a run the account never had: file cleanup is best effort, and a run kept and uploaded in that moment can lose its new trace, not the run.
- The queue older builds kept in `pending_remote_deletes.json` is moved into the log at the next start.

### Coming back to the app: `ServerRefresh`

`server_refresh.dart` owns "the app came back, read again" for what more than one screen shows, so a change made on web, by a coach or by a connected assistant arrives without a relaunch ([decisions.md § 3112](../architecture/decisions.md)). `main.dart` starts one; it runs on resume and on a pull to refresh on Today, Progress, Runs, Plans and plan detail (`pullToRefresh`):

- **Settings** (`SettingsSyncService.refresh`): both bags are read again and laid over the phone's copies, goals included. A change the runner makes while the read is out, or one still queued offline, is never undone by it (`SettingsService.load`).
- **Runs** (`pullChangedRuns`): the delta above, from the saved cursor. The same read then drops the runs deleted elsewhere (*Runs deleted elsewhere*, above).
- **Plan**: once either read answers, `TrainingService.serverMayHaveChanged` tells every plan surface to read its own: Today, the Run tab, Plans, an open plan or workout, and the shell's overview, which feeds the runner menu behind the centre button, the home-screen widget and both watches.

Each read has its own catch and timeout. A resume within a minute of the last answered refresh does nothing; a pull always reads; an unanswered one does not count. Nothing is read while a run is being started, recorded or saved (`runSessionBusy`), so the recorder keeps what it started with, and one refresh follows when it ends.

A change the runner makes on the server from the phone (an Undo, a Start plan, removing an app, an answer under Waiting for you) asks for the same refresh at once (`refreshAfterServerChange`). When the change is itself one of the reads, the caller asks which with `refreshAnsweringAfterServerChange`: an approved or undone `setting` request waits for that refresh's settings read and for nothing else, makes no read of its own, and says so when the phone could not load it. A run being recorded, or being signed out, answers "not loaded" without a read.

### Triggers for a push

```
SyncService listens for:
  - app lifecycle resumed → _trySync('foreground')
  - connectivity changed to online → _trySync('connectivity')
  - startup → _trySync('startup')
  - manual "Sync all" tap on runs_screen → triggerSync('manual')
  - main.dart auth-state listener fires signedIn → triggerSync('signin')

Each _trySync:
  - if already syncing: return                (reentrancy guard)
  - if reason ∉ {'manual', 'signin'} and in backoff: return
  - if apiClient.userId == null: return       (not signed in, stay offline)
  - filter unsyncedRuns by metadata.created_by_user_id
  - reconcileServerRoutes                     (at most every 15 min)
  - if filtered.isEmpty + no pending deletes / edits + no unsynced routes: return
  - drainUnsyncedRoutes, pushPendingRouteEdits
  - api.saveRunsBatch(filtered) → park outcome.blocked, drop the phone's copy
    of any outcome.alreadyStored (an import the account has from another
    source, decisions § 3211) or park it when dropping it would lose a trace,
    a route, a name, notes or an edit, settle an import whose own upload
    landed with its answer lost (decisions § 3415), then mark only the ids in NONE of the sets
    as synced; arm backoff on a RETRYABLE failure
    only (a parked run has nothing to come back for)
```

`{'manual', 'signin'}` is the bypass set: a user-initiated retry from the runs screen always fires, and a fresh auth session is a strong signal that any prior auth-rejection backoff is stale (the session that produced the 401 is gone). Without the signin bypass, a user who signs out, the queue piles up, then signs back in is stuck waiting out a 30-min window from the dead session — their freshly-recorded offline run sits unsynced.

### Pending-edit merge (pull side)

```
for each pulled row (track empty; lazy-loaded later):
  LocalRunStore._mergeRemote(remote):
    local copy exists but is not synced (never pushed, parked):
      keep local                              # its own upsert carries it
    local copy has a pending edit:
      merged = remote with the edit's fields from local
      re-base the edit onto remote.updated_at, keep it pending
    otherwise:
      merged = remote                         # the server row wins outright
    if remote.track.isEmpty and local.track.isNotEmpty:
      keep local track                        # preserve local GPS
    save merged to disk, mark synced
```

No device clock decides anything here: `metadata.last_modified_at` was the old tie-breaker, and two devices whose clocks disagreed could make a newer edit lose ([decisions.md § 2147](../architecture/decisions.md)). The track-preservation step is because cloud rows have empty `track` arrays (tracks live in Storage; see [decisions.md § 2](../architecture/decisions.md)).

### Watch out

- **`metadata.last_modified_at` decides nothing across devices any more.** The phone still stamps it locally, where it orders the summary index between the app's two isolates, and strips it from every row it writes; web no longer writes it. Edits made elsewhere reach the phone through the server-stamped `runs.updated_at` delta, and a conflict is resolved by the server's arrival order of compare-and-swaps ([decisions.md § 2147](../architecture/decisions.md)).
- **Pending remote-deletes are per-user tagged, for both runs and routes.** `LocalRunStore.markManyPendingRemoteDelete(ids, ownerUserId: api.userId)` / `LocalRouteStore.markManyPendingRemoteDelete(ids, ownerUserId: api.userId)` stamp each queued failure with the user_id who queued it. `SyncService._trySync` filters via `(run|route)Store.pendingRemoteDeletesForUser(api.userId)` so on a shared device, User A's queued deletes aren't attempted under User B's session (RLS would reject every one and the queue would get stuck failing forever). Untagged entries (legacy / queued-while-signed-out) adopt to whichever user is signed in next, mirroring the run owner-adoption rule. The persistence file upgrades from the legacy `{"ids": [...]}` shape to `{"deletes": {id: owner_or_null}}` on the next mutation. `LocalRouteStore` mirrors `LocalRunStore`'s queue shape exactly (issue #674 — the route store previously had no retry queue at all: `routes_screen._deleteSelected` dropped a failed `api.deleteRoute` silently, leaving the route intact locally with no retry path). Pinned by `architecture_guards_test.dart#_drainPendingDeletes uses the per-user filter` + `runs_screen passes the current user id when queuing pending deletes`.
- **A run or route already queued for deletion is never (re-)pushed, even if it was never synced** (issue #675). The push step filters `unsyncedRuns`/`unsyncedRoutes` against the pending-delete queue before uploading — without this, a run or route deleted offline before its first push would have its full data uploaded (re-creating the row the user just asked to delete) moments before the delete drain removed it again; a partial-cycle failure right after the upload left the re-created row stranded until a later cycle's drain caught up. The run-side filter lives in `SyncService._trySync` + `background_sync.dart#runBackgroundSyncCycle` (both call sites, since the run push isn't a shared free function); the route-side filter lives inside the shared `drainUnsyncedRoutes` so the two sync paths can't drift.
- **WorkManager-based periodic sync is live** (`background_sync.dart`, hourly with a network constraint). A run made offline with the app force-killed still syncs without a manual relaunch, though the hourly cadence means there may be up to 1 hour of delay. Foreground + connectivity-change triggers still cover the fast path. The WorkManager cycle drains the same local queues the foreground `SyncService` does, in the same order — unsynced routes and route edits, unsynced runs and run edits, then the pending remote-deletes of both — reusing the shared `drainUnsyncedRoutes` / `pushPendingRouteEdits` / `drainPendingDeletes` / `drainPendingRouteDeletes` free functions so the two paths can't drift (issue #385; before that fix the background cycle pushed runs only, so an offline delete or offline-built route never made progress while the app was backgrounded). Each queue is wrapped in its own try/catch so a failure draining one doesn't abort the others. The run queue routes through `filterRunsForCurrentUser` so the background path applies the same shared-device owner-tag guard as the foreground `SyncService` — without that mirror, the periodic fire would push User A's runs under User B's account on a shared device. Pinned by `architecture_guards_test.dart#background_sync applies the owner-tag filter before push`.
- **No push from web or watch**. The web app writes directly to Supabase via `supabase-js`; it has no local store, so "sync" doesn't apply. The watch writes directly via `SupabaseService.swift`. Both rely on real-time connectivity and have no offline queue.
- **Pull currently has no auto-trigger.** It only runs when the user taps the History screen's pull button. If you're debugging "why haven't I seen the web's new run on Android?", the answer is almost certainly "pull hasn't been triggered."

---

## Spectator live tracking

**Status:** shipped on Supabase Realtime today; the WebSocket transport on the Go worker is code-complete and awaits a Fly deploy + DNS flip. The transport is selected by env at runtime — see "Switching transports" below. The pre-start share flow (mint `run_id` on share button so the link is stable across "share now → tap GO later") is live across web + mobile per [decisions.md § 25](../architecture/decisions.md#25-live-spectator-tracking-uses-supabase-realtime-not-a-custom-websocket-service).

### Runtime sequence (default — Supabase Realtime)

```
Runner (mobile or web) taps "Share live link" (pre-start or in-run)
  → run row created with is_live = true, run_id stable for the link
  → during recording, every GPS fix INSERTs into live_run_pings
    (mobile: apps/mobile_android/lib/live_broadcaster.dart;
     web: inline in apps/web/src/routes/live/[id]/+page.svelte)

Spectator → /live/{run_id}
  apps/web/src/routes/live/[id]/+page.svelte
  → MapLibre GL JS map mounts
  → supabase.channel(`live:{run_id}`).on('postgres_changes', ...)
    subscribes to inserts on live_run_pings filtered by run_id
  → each ping moves the runner dot, extends the trace
  → privacy-zone segments clipped via clip_track_for_user RPC
    before the row reaches the spectator (decisions §33)
```

### Runtime sequence (opt-in — Go WebSocket hub)

```
Runner client reads PUBLIC_LIVE_HUB_URL / LIVE_HUB_URL
  unset → Supabase Realtime (above)
  set   → POST https://<hub>/v1/live/{run_id}/push (apps/job_worker/internal/livehub/)
            • SupabaseZoneFetcher fetches the runner's privacy zones once
              on join, applies clipping per ping before broadcasting
            • RedisHub (Upstash) fans out across hub replicas for late joiners

Spectator client reads PUBLIC_LIVE_HUB_URL (same envs)
  unset → Supabase Realtime
  set   → wss://<hub>/v1/live/{run_id}/subscribe  (GET; /snapshot for last-known JSON)
```

### Switching transports

Both runner + spectator must agree. Flip both envs (`PUBLIC_LIVE_HUB_URL` on web, `LIVE_HUB_URL` on mobile) in the same release. See `apps/job_worker/deployment.md § Live spectator hub` for the cutover walkthrough. The Realtime path is the rollback target — kept live until the hub deploy is stable.

### Run conclusion

When a live-broadcast run stops, the recorder stamps `runs.concluded_at` (`concludeLiveBroadcast` in `packages/api_client`, owner-scoped via RLS) rather than deleting the spectator's pings. The positive terminal marker replaces the old inference of "finished" from `started_at + duration_s` staleness plus ping-absence. The pings survive under the existing 48 h `cleanup-stale-live-run-pings` retention cron (issue #613, migration `20270427_001`; the column is exposed through `public_runs`).

**Visibility ends with the live window (issue #664, decisions §434).** The stop path no longer re-asserts `is_public=true`: the saved run follows the runner's default visibility, and the recorder's post-stop dialog makes keeping it public an explicit choice (decline / dismiss → `makeRunPrivate`, which also clears the public stub when the cloud save failed). Consequence for spectators: `concluded_at` is stamped *before* the flip so an open page's ~15 s poll can catch the conclusion card, but once the run is private the link goes dead on reload (`public_runs` and the `live_run_pings` SELECT policy both key off `is_public`) — correct for a safety share. The frozen-trace-on-reload behaviour above survives only while the run stays public (a `public` privacy default, or an explicit "Keep public").

Both spectator surfaces — web `/live/[id]` and mobile `live_spectator_screen.dart` — read `concluded_at` from `public_runs`: on load it wins over the duration inference, and while live a ~15 s poll flips a mid-watch run to the conclusion view the moment the marker appears (transport-agnostic — same for Supabase Realtime and the Go hub). A concluded run renders a **conclusion card** ("Run complete" + a "view the full run" CTA → web `/share/run/[id]`, mobile `PublicRunScreen`); web also frames the whole trace on the map. **`concluded_at` on a row whose `duration_s` is still 0 ends the share, not the run** (`liveEnding` in the `live_freshness` pair, decisions § 3522): Stop sharing and a sign-out stamp it while the recording goes on, so the page says sharing has ended and turns to the conclusion card only when the saved result arrives. The same goes for a run that stops being public under an open page. While the run is still live, the page carries a **recent-pace** tile (distinct from the cumulative average) and, when the run follows a known route, a **course-progress** bar.

**Safety-contacts link (decisions § 1964).** A run whose automatic share runs on the safety-contacts audience is private (`runs.safety_audience`, no `is_public` flip), so the plain `/live/{run_id}` link shows "not broadcasting" to everyone but the runner. When the overdue scan or the off-route escalation fires it mints one link per confirmed contact and emails each their own `/live/{run_id}#k=<token>`. Web `/live/[id]` reads the fragment, loads the run through `safety_live_run` and the pings through `safety_live_pings` (POST, token in the body), polls every 5 s instead of subscribing (realtime and the Go hub both authorise on `is_run_visible_to`, which refuses a private run), shows a "Safety contacts only" notice, and switches to a closed-link state once the token stops admitting (run saved or concluded, contact removed, gate closed, 48 h elapsed). Mobile `live_spectator_screen.dart` has no token path: contacts arrive from an email in a browser, and `/live/` is not an app link.

**How a spectator reaches the tracker (issue #666).** On web the `/live/[id]` URL the runner shared is itself the entry — paste it in a browser and it works. On mobile it was not: the shared link opens the web page in a browser, and nothing in the app pushed `live_spectator_screen.dart`, so the screen was an orphan reachable only from its own tests. Both platforms now also surface the run *while it is live* on the public run surface — web `/share/run/[id]`, mobile `PublicRunScreen` — with a "Watch live" CTA. The detection is the shared `isLiveBroadcast` predicate (`apps/web/src/lib/runs/live_broadcast.ts` ↔ `apps/mobile_android/lib/live_broadcast.dart`): `concluded_at` first, then a zero `duration_s`, failing closed when the duration is absent. Before this, an in-progress broadcast — a stub row until the recorder saves — presented on both surfaces as a finished run of 0 km in 0:00.

### The live run carries its route and its true start

`beginLiveBroadcast` writes the followed route's id on the stub, and a link shared before Start is moved to the run's real start and the route chosen since (`updateLiveBroadcastStart`) when the recording begins: the race clock and every clock-time cut-off are measured from `started_at`, which used to be the moment of the share tap. Before this no real live run had a `route_id`, so neither viewer could draw the course or the next cut-off; the tests passed because they inserted the run with the route already set (decisions § 3012). A route the server does not hold is dropped and the broadcast still starts.

What a viewer is handed is unchanged and fail-closed: `public_runs` and `safety_live_run` return `route_id` only for a public route, the line itself comes through `clip_route_for_viewer`, and the markers through `route_markers_for_viewer`. A run following a private route shows the dot and the trace and nothing of the course. The cross-client live round-trip pins all three cases (public route, private route, a route the server lacks) through the real Dart call, read back signed out.

### Predictive next cut-off ("will they make it?")

When the live run is linked to a **public route that carries cut-off markers** ([route_markers.md](route_markers.md)), the spectator page fuses the live feed with the roadbook cut-off math ([race_roadbook.md](race_roadbook.md)) and answers the spectator personas' real question — *"is my person going to make the next cut-off?"* — not just *"where is the dot?"*. Shipped web (`/live/[id]` next-cut-off card) + mobile (`live_spectator_screen.dart`), 2026-06-14.

```
each ping → place the runner on the planned line
  coursePlaceAfter(place, line, { lat, lng, ranM, approximate })
      → { alongM, offRouteM }                      (live_cutoff_eta pair,
                                                    over route_follow)
  recentPaceSecPerKm = Δdist / Δtime over the last ~5 pings
  legs = buildRoadbook(waypoints, markers, …)   (cut-off limits only; goal-independent)
  → nextCutoffEta({ distAlongRouteM, elapsedS, recentPaceSecPerKm, legs, stale, offRoute })
      (live_cutoff_eta pair)
  → { checkpoint, distanceToM, projectedArrivalElapsedS, marginS, offRoute, status }
       status ∈ on | tight | behind | unknown
```

**Off the route.** A viewer has no track, so the runner's place is kept from fix to fix: on the line it is where the position and the distance run put them; more than 40 m off it, the place is held where they left the line and the distance off is reported. Both views then say "Off the route, about 120 m away", and the cut-off card names the checkpoint with "No estimate while off the route": no arrival, no margin, no distance to go and no required pace, because none of them is known from ground that is not the course. A coarse (privacy-zone) or weak-GPS fix is too loose to judge and changes nothing, and a stale fix is never called off route. The recorder's own card withholds the same way.

The card shows the next cut-off's name, distance to go, projected arrival, and a green/amber/red margin chip. **The staleness contract is the whole point:** when `live_freshness` flags the last fix as stale (or pace is unknown), the helper returns `status: 'unknown'` — the card still names the checkpoint + distance but shows "waiting for a fresh signal" and **suppresses the verdict**, never fabricating an ETA off an 18 h-old fix. Projection is flat recent pace (grade-adjusted remaining deferred, mirroring `checkpoint_projection`). All reads, works logged-out. See [predictive_live_tracking.md](predictive_live_tracking.md) + [decisions.md § 156](../architecture/decisions.md#156-predictive-live-tracking-reuses-the-roadbook-cut-off-legs-and-fails-to-unknown-when-the-fix-is-stale).

### Streamer overlay

A creator streaming a run adds `/live/overlay` to OBS (or a streaming app) as a browser source (#1273 item 3, decisions § 2265). It is chromeless and transparent: the root layout drops its toasts, undo bar, offline and cookie banners on that one path, and the page loads no map tiles.

```
Creator, web Settings → Privacy & Sharing (or the phone's live-share sheet)
  → create_live_overlay_token()            one token per user, rate-limited 10/h
  → update_live_overlay_settings(delay, trace, heart rate)
  → copies  https://<host>/live/overlay?stats=…&units=…&layout=…[&map=1]#<token>

OBS browser source (no session)
  → live_overlay_enabled()                 'unavailable' while the gate is closed;
                                           a failed read is also 'unavailable' and is
                                           asked again every 5 s, never the feed
  → every 5 s: live_overlay_feed(token, since)   POST; the token is the capability
       server: token → owner → newest in-progress, unconcluded stub
               → pings with at <= now() - delay_s
               → lat/lng only with show_map (never for a coarse row)
               → bpm only with show_heart_rate AND health-data consent
  → every 12th poll reads without a cursor: an empty answer means the run ended
```

- **The token is per user, not per run.** A browser source is set up once; a per-run token would mean a new URL in OBS after every start. It resolves to whichever live stub the owner has open, so a run does not need to be public to be streamed. Replacing it kills the old URL at once; turning it off deletes it.
- **The delay is the server's.** Rows newer than `delay_s` never leave the database, so nobody with the link can see further ahead than the creator chose. A public run is still watchable in real time on `/live/[id]`; the overlay does not change who can see a public run.
- **The URL decides only the look.** Stats, units and layout ride in the query string so one token can serve several sources. The fragment carries the token, which the browser never sends to a server, so it stays out of CDN and request logs (the safety-contact link does the same). The browser's error reporter does see `location.href` whole, so `redactUrl` in `lib/sentry/redact.ts` replaces every URL fragment with `#[redacted]` in `request.url`, breadcrumbs and span names before an event leaves.
- **The cursor is `at`, and the server owns it.** A ping a client writes has its `at` stamped to its arrival (`live_run_pings_stamp_at_before_insert`), so a late upload lands after the cursor the overlay already holds instead of behind it, where it would never be shown. The service role keeps the `at` it writes.
- **Pace is the last minute's,** from `overlayPaceSpan` in `lib/runs/live_overlay.ts`, falling back to the whole-run average until a minute of running with at least 20 m of movement exists.

### Heart rate on live surfaces

`live_run_pings.bpm` is Art 9 health data. It is stored only for an owner with `health_data_consent_at` on record while the `live_overlay` gate is open: the `live_run_pings_strip_bpm_before_insert` trigger nulls it otherwise, and the Go hub asks the service-role-only `live_heart_rate_shared(user_id)` before it fans a ping out (cached per owner for at most 5 s, apart from the room's minute-long run-meta cache). `/live/[id]` and the phone's spectator screen show a Heart rate tile whenever the newest ping carries one, and the overlay shows it only when the creator has also switched it on. Withdrawing consent stops it on the overlay at the next poll, in `live_run_pings` on the next insert, and on the hub within 5 s.

### Watch out

- **Privacy-zone clipping must happen before the spectator sees the ping.** Realtime path: the RLS policy on `live_run_pings` invokes `clip_track_for_user`. WS path: `SupabaseZoneFetcher` clips on the hub before broadcast. Both routes are owner-blind by design (decisions §33).
- **The next cut-off card fails to `unknown`, never to a guess.** A stale fix or unknown pace suppresses the verdict (see "Predictive next cut-off"). Don't "fix" a missing chip by defaulting it to on-pace — `unknown` is the correct, honest state.
- **Live tracking battery drain** is the main risk of this feature. Every-3-second GPS → INSERT/send ≈ 5% extra battery per hour. Roadmap § "Open risks" says the feature must be opt-in per run, never on by default.
- **The public `/live/{run_id}` page works without auth.** No user JWT, no session cookie. The hub treats `run_id` as a bearer token; the Realtime channel name is `live:{run_id}` (anyone with the run id can subscribe — shareability is the feature).

---

## AI Coach and a coach-approved plan change

The AI Coach is one row of the Messages inbox ([decisions § 2227](../architecture/decisions.md)). A change to a plan a coach assigned can go to that coach for approval ([decisions § 2382](../architecture/decisions.md)). AI text and human messages never share a thread. What crosses between the two people is a structured change set.

```
Athlete (web)                     Supabase                              Coach (web or mobile)
  /messages → pinned "AI Coach" row
    → /messages/coach?plan=<id> (CoachChat; /coach redirects here)
  asks for a change → Coach reply carries [Adjust my plan]
    → CoachPlanEditCard (or Adjust with AI on /plans/<id>)
       POST /api/coach/plan-edit → validated ops → graded diff
  plan.assigned_by_coach_id + active coach_athletes link?
    no  → Apply → apply_ai_plan_edits
    yes → "Send to <coach> for approval"
          → propose_plan_change ────► dry run of the apply (rolled back, PC001)
                                      insert plan_change_requests (pending)
                                      notification plan_change_request ──► bell / email / push
                                                                            → /plans/<id> or /messages/<athlete>
                                                                            PlanChangeRequestCard:
                                                                              before = plan rows now
                                                                              after  = stored change
                                      plan_change_request_warnings ◄──────── load warnings, graded on the plan as it is
                                      decide_plan_change ◄───────────────── Approve (ticked lines) / Decline + note
                                        approve → private.apply_plan_edit_changes(athlete, …)
                                      notification plan_change_decision
  ◄── bell / email / push → card shows Approved / Approved in part / Declined + note
  pending, the athlete can instead:
    Withdraw (confirm) → withdraw_plan_change
    Apply it myself    → apply_plan_change_myself → coach gets plan_ai_edit
```

- **A race or goal time** comes from a connected app (`mcp_save_plan_change`), not from this screen, and is approved whole; the approval is refused (`55000`) when that part of the plan changed since (decisions § 3543).
- **Fail-closed.** No active link, or no assigning coach, means no Send button. `propose_plan_change` refuses with `42501` all the same. A coach whose link has ended cannot decide.
- **What an approval writes is what the card shows.** "Before" is read when the card renders, and the RPC re-checks every line against the rows as they stand when the coach acts. A plan that has moved on since the suggestion (a workout now in the past or done) refuses the whole approval rather than half-applying it.
- **Nothing new goes to Anthropic.** The request holds plan ids and numbers. The only free text is the coach's own note to their athlete.

### Sharing an AI answer with the coach (issue #1215 Phase 3)

```
Athlete (web or mobile)                Supabase                              Coach
  /messages/coach → an AI answer → [Share with coach]
    (shown only while coach_share_enabled() and an active coach link exist)
    pick paragraphs (coachAnswerParagraphs) + coach
      → share_coach_message(answer, coach, [indexes])
           gate coach_share open?                 else 0A000
           answer is the caller's assistant row?  else P0002
           coach is active, no block, not declined? else 42501
           copy the paragraphs server-side (private.coach_answer_paragraphs)
           insert direct_messages kind=coach_share ──► notification message ──► bell / email / push
                                                                            /messages/<athlete>
                                                                            CoachShareCard: AI avatar,
                                                                            "AI Coach answer", AI tag,
                                                                            text drawn as typed blocks
  card in the thread: "You shared this…", Open in AI Coach (sender only)
```

- **What is labelled AI is AI text.** The server copies the paragraphs by index out of the athlete's own assistant row; a client cannot insert a `coach_share` or edit one.
- **Text, never HTML.** Both clients draw the card from `parseSharedMarkdown` blocks (bold, italic, code, list items, headings; a link keeps only its text), so AI output that crosses users cannot become stored XSS (decisions § 110).
- **An active coaching link is a message edge.** The card is an ordinary message the coach is notified of and can answer, with no follow edge between the pair.

### The coach assistant (issue #1215 Phase 4, built and off)

```
Athlete (/coaching)                    Supabase                      Coach (web /messages/<athlete>)
  "Let <coach> use AI assistance" ──► set_coach_ai_assist_consent
                                       coach_athletes.ai_assist_consent_version = 1
                                                                       [Draft with AI] (PUBLIC_COACH_ASSIST_ENABLED,
                                                                         active coach of the partner)
                                                                       POST /api/coach/assist {athlete, mode, request}
                                       COACH_ASSIST_ENABLED? coach v7 disclosure? link active + athlete consent?
                                       Pro? rate slot? → context through COACH_ASSIST_REGISTRY → Anthropic
                                                                       ◄── draft (not stored, coach only)
                                                                       Use draft → edit → Send
                                       insert direct_messages kind=ai_assisted (only from an active coach, with consent)
  message marked "AI-assisted" ◄─────────────────────────────────────── marked on both sides
```
