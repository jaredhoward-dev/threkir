# Backup and restore

Lossless round-trip for a user's run history. Works cross-device — a backup
created on web restores on Android and vice versa.

## Why a dedicated format

Settings → Account → Your data has two rows on web and phone
([decisions § 3083](../architecture/decisions.md)): **Import runs**, where
**Restore a copy** now lives beside the Strava and Garmin imports, and
**Download my data**, with two choices and one button: **Everything** (the
server's account archive below, with a start page, a runs list and a GPX
folder added, § 3082) and **A list of my runs** (the runs CSV). The older
downloads are under **Other formats** on the same screen.

On web and on the phone the screen is in one of five states, decided by
`downloadScreen` (web `backup/download_screen.ts`, phone `download_screen.dart`,
a parity pair) from the latest export job and whether the last request was
refused: idle (the choices and Download), getting ready (a count
and "You can close Threkir"), ready (Save to my computer, Share, the size, the
date it goes, what is inside, the Strava steps), failed (the reason in words
and Try again) and expired (Make a new one). A request the service refuses
before a job exists (the hourly limit, an expired session) is a failure that
stays on the screen, except that it never hides a download that is building
or ready; beside one of those the refusal is a lasting line, with its own Try
again on web (decisions § 3638) and until the next request on the phone
(decisions § 3636). A failed "A list of my runs" stays too, on web (decisions
§ 3626) and on the phone (§ 3636): in the failed state with Try again, which
repeats the list, or as a line under a download that is building or ready,
with its own Try again on web. On web a full backup or a JSON file that
fails under Other formats stays as a line with Try again beside those buttons,
and never turns the main card into a failed one. Where each web failure shows and
what its Try again repeats is `failurePlace`, `retryRequest` and
`cardRetryRequest` in the web-only `backup/download_failures.ts`: a line's Try
again repeats the request that failed, and the card's repeats only a failure the
card shows, so with a failed job on the card and a JSON file or full backup
failed under Other formats it asks for a new server export. Try again does
nothing while any download is running. The web card and its lines sit inside a live region that is on the page
before it has anything to say, and Other formats has one of its own, so each
failure is announced (decisions § 736). `downloadPrimary` names the one filled button each state has. The phone
says Save to my phone, and a stalled build there offers Try again like any
other failure. When
`PUBLIC_EXPORT_HUB_URL` is unset the screen has no job to watch: Everything
opens the deprecated Edge Function's archive in a new tab, which has no start
page, runs list or GPX folder, and none of the four later states appear.

The runs CSV ("A list of my runs") is a summary for a spreadsheet. It has no GPS
traces, laps or notes, and no route library.

One builder pair writes it (`backup/runs_csv.ts` ↔ `runs_csv.dart`): `date,
distance_m, duration_s, pace_s_per_km, source, activity_type, title,
elevation_gain_m, avg_bpm, run_id, external_id`, and from Download my data six
more after them: `local_date, local_time` in the device's zone and `distance,
unit, time, pace` in the runner's unit. `avg_bpm` is empty unless the
account has health-data consent. The phone reads the whole account from the
server and adds the runs only it holds, never `LocalRunStore.runs`, which is a
window of the newest 200. If the account cannot be read, no file is made: a CSV
has nowhere to say that it is short. The JSON file follows the same rule.

On the way back in (phone, Import runs → CSV) a run the account already has is
skipped and counted, matched on `run_id`, on `external_id`, or for an older file
on start second, length and time.

The web has no CSV import, and the screen says so: the choice's own hint reads
that the list is for reading and cannot be restored here, and names Everything
as the copy that can. Under **Other formats** one line says that only the full
backup can be restored, and that the JSON file and the GPX zip are for other
apps and tools. What each download can do on the web:

| Download | Back into Threkir on the web |
|---|---|
| Everything (the account archive) | Import runs → Restore a copy |
| Full backup (Other formats) | Import runs → Restore a copy |
| A list of my runs (CSV) | No. The phone's CSV import reads it |
| Export All Runs (JSON) | No |
| Cloud export (GPX zip) | Not as a restore. It is for other running apps |

The Garmin file import reads any `.gpx` inside a zip, so it will take the GPX
zip, and the Everything zip, as runs with `source = 'garmin'`. It was not built
for these files and is not tested on them. A run already in the account is
skipped by its start and distance (`isImportDuplicate`), and a run without a
map has no GPX file to read. That is not a restore and the screen does not
offer it as one.

Other formats on the web also offers **Export All Runs (JSON)** — a single
`threkir-runs-{date}.json` file with every Run row, `user_id` stripped, in the exact
shape used by the `runs.json` entry inside a Full backup ZIP (so scripts that
consume one consume the other). It carries the full per-run metadata bag but
no GPS traces — for a lossless copy with tracks, use the Full backup ZIP
defined below.

The backup format defined here captures everything the client needs to
reconstruct the user's run history on a fresh Supabase project, a new
account, or after a deletion.

## File layout

A backup is a single `.zip` file with this structure:

```
threkir-full-backup-{DATE}.zip       # threkir-account-{DATE}.zip from the server
├── manifest.json              # format version + export metadata
├── runs.json                  # every Run row, minus user_id
├── routes.json                # every Route the user owns (optional)
├── goals.json                 # training goals from Preferences (optional)
├── profile.json               # user_profiles row + user_settings.prefs
└── tracks/
    ├── {run_id}.json.gz       # gzipped GPS trace for run_id, same
    │                          # format as runs/{user_id}/{run_id}.json.gz
    │                          # in Supabase Storage
    └── ...
```

The server's archive (the Go worker's `backup` format, which the download
screen calls "Everything") also carries three files for a person rather than
for a restore ([decisions § 3082](../architecture/decisions.md)): `START-HERE.txt`,
first in the zip, says what each part is for in the account's language;
`runs.csv` is the runs as a list in the server's own columns (`id, started_at,
...`, not the columns of "A list of my runs"); and `gpx/` holds
one GPX file per run whose track can be drawn, named
`gpx/<date>-<time>-<title>.gpx` as in the GPX export, counted as `gpx` in the
manifest. Each names its run, so an import can tell a run that was deleted
(`docs/features/integrations.md`, decisions § 3417). Restores read neither. The deprecated `export-data` Edge Function's
archive does not carry them.

The phone's Import > CSV reads the download's `runs.csv` as well as "A list of
my runs": each run comes in as a summary (start, distance, time, source,
activity, title, climb, average heart rate, did-not-finish, route, its external
id, its event and race links, and the whole `metadata` cell) with no map; the
best-effort times, audience settings and finish time in the file are not read,
and a run the account already holds is skipped by its id, its external id, or
its start, length and time. A run in Recently deleted, found by its id or by its
start and distance (within 180 s and 5 %, and under way at the same moment,
decisions § 3469), is left there and counted, and one that
was deleted on Strava is counted on a line of its own (decisions § 3432).
Like a restore, it drops the link to an event the account cannot see and to a
race that is gone, never the run. No run is saved under the file's own id: signed
in it takes the id a backup of the same account would give it, so importing the
CSV and later restoring the backup lands on one run and adds the map. Such a copy
only gains the map, heart rate, route and race links it lacks: an edit made to it
is kept, and a copy in Recently deleted stays there and is counted. When Recently
deleted cannot be read, the restore stops before it writes anything. A run keeps
its route only when the account holds that route or the file brings it. A CSV read
signed out takes that id when an account first uploads it
([decisions § 3378](../architecture/decisions.md)). Pinned by
`apps/mobile_android/test/csv_everything_export_import_test.dart`
([decisions § 3240](../architecture/decisions.md)).

Every key inside the archive is UTF-8 JSON. Tracks are pre-gzipped so the
archive can be uploaded straight into the `runs` Storage bucket on restore
without a re-encode step.

## `manifest.json`

```json
{
  "format": "run-app-backup",
  "version": 1,
  "exported_at": "2026-04-15T12:34:56.000Z",
  "exported_by_user_id": "uuid",
  "exported_from": "web" | "mobile_android" | "mobile_ios" | "go-service" | "edge-function",
  "counts": { "runs": 47, "routes": 3, "goals": 2, "tracks": 45 },
  "complete": true,
  "incomplete": []
}
```

Version number is checked on import. A version bump means the reader must
know how to interpret the new layout — older clients reject newer backups
rather than lose data silently.

### `missing` — which files

The Go worker also writes `missing`, one entry per file it should hold and
does not: `{file, run_id, started_at, title}`. A track, heart-rate file or photo
that cannot be fetched is listed there, names its section in `incomplete`, and
makes `complete` false. The GPX zip has a `manifest.json` of its own with the
same three fields (`format: "threkir-gpx"`), from the worker and from the older
`export-data` Edge Function path alike (`gpxManifest` in its `render.ts`).

### `complete` / `incomplete` — the honesty pair

`complete` is a boolean; `incomplete` is the sorted list of section names
(`runs`, `routes`, `tracks`, `hr_series`, …) that came up short of what the
writer asked for. `complete` is exactly `incomplete.length == 0`. Every writer
that emits either emits both.

**Only an explicit `complete: false` claims a shortfall.** An archive with no
`complete` key says nothing about its own completeness — every mobile or web
archive built before 2026-08-18 carries no such field, and warning on all of
those would be its own dishonesty. Readers mirror
`ServerBackupSummary.fromJson` / `cloudExportShortfall` /
`noteIncompleteArchive` on this.

What can make each writer short:

| Writer | Can come up short on | Why |
|---|---|---|
| `go-service` | any section whose paging genuinely failed mid-read, blobs | **No run cap and no row ceiling** since [decisions § 708](../architecture/decisions.md) — the archive streams into the `exports` bucket in 6 MiB tus chunks and every section is serialised page by page, so nothing but a failed page can shorten it. `counts` for a short *paged* section publishes the **database's** own total, so a file short of it reads as a shortfall rather than as the whole set |
| `edge-function` | any section the 120 s wall-clock budget cut short, blobs | **No run cap and no row ceiling** since [decisions § 703](../architecture/decisions.md) — the archive streams into the `exports` bucket in 6 MiB tus chunks, so only the platform's request clock can shorten it, and `incomplete` names exactly which sections it reached. (The artifact moved off the `runs` bucket in migration `20270602_001`: `file_size_limit` is per bucket and `runs` caps an object at 25 MB, which was a tighter ceiling on a full-history archive than either removed cap) |
| `mobile_android` / `mobile_ios` | `tracks`, `hr_series` | The row reads are paged and **uncapped**, so the runs and routes in the archive are the whole account. Only a blob download that failed can leave the file short, and the writer swallows that per-blob so one dead download can't sink the archive |
| `web` | `runs`, `routes`, `tracks` | Same per-track swallow as mobile. The row reads walk by keyset cursor through `walkKeyset` ([decisions § 1936](../architecture/decisions.md)) and are **uncapped**, so `runs` / `routes` appear only when a page genuinely failed mid-read; a `runs` read that returned nothing at all raises instead of writing a file (decisions § 675) |

The **mobile local writer carries no run ceiling**, deliberately. It streams to
disk and downloads tracks in bounded batches ([decisions.md § 66]), so peak heap
is `O(concurrency × avg-track-size)` and does not grow with run count; the only
per-run cost held in memory is the already-fetched `runs.json` row list, a few
hundred bytes each. A cap would buy nothing and would reintroduce the silent
truncation this pair exists to remove. The **Go** server no longer carries one
either ([decisions § 708](../architecture/decisions.md)): it streams the archive
into Storage the same way, so the mobile fall-through to the local writer is now
a failure path rather than the long-tail path it used to be.
The **Edge Function** no longer has one — it streams into a chunked tus upload
([decisions § 703](../architecture/decisions.md)) and is bounded only by its
150 s request clock — so the two server writers are deliberately no longer in
lockstep on this.

The two server writers (`go-service` — the Go worker's queued rail with
`format: 'backup'` — and `edge-function` — the deprecated `export-data`
rollback path) emit the same layout plus the Art 20 extras clients don't
fetch: `hr/{run_id}.hr.json.gz` sidecars, `photos/` image bytes, the
`avatar.{ext}` profile picture, one `{table}.json` per personal-data
table (see `exportPersonalDataSpecs` in
`apps/job_worker/internal/supabase.go` / `backup_spec.ts` in the EF),
and a `storage/{bucket}/...` orphan sweep — a prefix walk of the user's
folders in the `runs` + `run-photos` buckets that archives every object
no DB row references (CAS-orphaned matched tracks, legacy tracks, photo
thumbnails), deduped against the row-driven entries and skipping
`{user_id}/exports/`. Readers ignore entries they don't know, so
restore works unchanged.

## `runs.json`

Array of `RunRow`-shaped objects. Keeps the server's column names (snake
case) for forward compatibility with the generated row types. `user_id` is
**omitted** — on restore we stamp it with the importing user's id so the
same archive can re-home runs to a different account.

`track_url` is rewritten on restore to point at the new user's bucket path.

On mobile the array is the union of the server's rows and the local store's
**unsynced** runs — a run that hasn't drained (the drain in backoff, a failed
track upload, a long offline stretch) exists only in `<appDocs>/runs/<id>.json`,
and an archive that omits it is a backup of the cloud rather than of the phone
(decisions § 311). A local-only run's track is gzipped from memory into the same
`tracks/<id>.json.gz` entry and counted in `manifest.counts.tracks`; its row
carries no `track_url`. The server-built archive (the Go service) can only see
cloud rows, so mobile skips that path entirely while anything is local-only.

A run the server refused (a trace over the storage limit) is not in
`unsyncedRuns`, so the phone writer adds `blockedRuns` as well: no other copy
of it exists.

Nor is a run a bulk import saved that is still queued to upload
(`queuedImportIds`, decisions § 3019). The phone writer adds those too, and
the phone's CSV of runs does the same. A queue can be a whole history, so each
queued run's track is read from disk again as it is written rather than held
for the length of the backup; one that cannot be read leaves `tracks` in the
manifest's `incomplete` list. The account export's "hasn't synced yet" notice
counts them, since the server cannot see them either.

A treadmill run from a Strava archive can have its heart rate still waiting on
the phone (decisions § 3174). The phone writer adds it as
`hr/<id>.hr.json.gz`, the entry a stored series uses, for the account being
backed up and only when that account has health-data consent on record; one
that cannot be read leaves `hr_series` in `incomplete`. A signed-in restore
uploads it (with consent) and a signed-out one puts it back to wait for the
run, as it does every `hr/` entry in the archive. One the server keeps refusing
is parked, not deleted, and is still in the backup (decisions § 3185). History
says how many wait that way; "Sync all" tries them again, and each gets one more
try by itself a week later (decisions § 3415).

## `gym_workouts.json`, `gym_sets.json`, `food_log.json`

Plain rows of those three tables, without `user_id` in phone and web backups. The
phone lays its unsent changes over the server's rows. Phone backups made before
2026-12-17 wrapped each entry as the phone's own store does (`{row, sets,
sync_state}`); both readers take either.

The export worker and its Edge Function fallback write no `gym_sets.json`:
each workout carries its own sets in `sets`. Both readers take that too.

`"gym_history_complete": true` in the manifest says the archive holds every gym
workout, with its sets, that its writer could see on the day it was made. Every
backup writer adds it, and only when it is so (decisions § 3454): the phone and
the web when both gym reads reached the end, the phone also having laid its
unsent work over them, and the worker and the Edge Function when the workouts
were read whole and no workout's sets fill the 1,000 rows one answer can carry.
A missing key, or any value but `true`, means not known.

No restore acts on it. A signed-out restore on the phone shows all-time records
from what it restored, since there is no account to compare with. From the
moment the runner is signed in, or a restored workout has been sent, the account
may hold more than the archive did, so all-time records wait for a refresh or
for the older workouts to be read. An online restore writes to the account, not
the store.

A workout already held is left as it is, with one exception: one with no sets at
all, at the very `last_modified_at` the file has it at with sets, gets them.
Restores on a phone before decisions § 3454 lost the sets of an "Everything"
file, and restoring the file again mends that (decisions § 3464). Every change to
a workout's sets moves the stamp, so at any other stamp the runner may have taken
them away and nothing is written. The account checks both under the row's lock,
so a second restore, or another device, adds nothing twice.

A food entry's catalogue product is `product_ref`. Files made before migration
`20280304100000` hold it in `external_id`, and it moves across on restore, so a
product logged since does not block the old rows.

## Which id a restored row gets

`exported_by_user_id` names the account every id in the archive belongs to.

- **The same account**: a row keeps its id, so it lands on itself.
- **Another account**: the database refuses a second row under an id, so the
  row goes in as a copy. Its id is a version-5 UUID of the destination and the
  original (`restoredCopyId`, the same on web and phone), so restoring the file
  again lands on the same copies. A run's `route_id` follows the copied route,
  and a copied route leaves its slug, club and featured mark behind. The
  confirmation says so before it starts.
- An id the destination already holds is never changed. A run whose
  `external_id` the account already has under another id is skipped and counted.
  So is a run the account has from another source, by start and
  distance ([integrations.md](../features/integrations.md#cross-provider-near-duplicate-guard)).
- A run a restore brings back is stamped `metadata.restored_at` (and keeps
  that stamp when the same file is restored again), so the
  database treats it as an import: followers and safety contacts are not told
  about it again and it takes no default shoe (decisions § 3209, § 3211).
- On the phone, a run or route the account still holds keeps who can see it
  now: `is_public`, `followers_only` and `safety_audience` are left out of the
  upsert. A row the restore adds takes the file's.

Routes are written before runs, because the database refuses a run whose route
is not there. A route, race listing or event that is gone costs the run that
link, not the run. Gym and food rows already in the account are left alone.
Heart-rate files and the food log are restored only into an account with
health-data consent. When an archive holds health data that is left out, the
phone says so at the top of the result, says whether consent was not given or
could not be read, and that restoring the same file again brings it back
(decisions § 3185).

Before signing in, the phone restores into its own stores under the archive's
ids, because there is no account to derive new ones from yet. A run the phone
has from another source is skipped, a route already there keeps who can see it,
and when the runs go up after signing in each is compared with the account
(decisions § 3211). A gym workout goes up as a restore the first time it is
sent, so one deleted for good within the last hour is put back; sent again
after that, it is an ordinary first save, which a later delete stops (decisions
§ 3545).

**Member names on the phone.** The phone finds every member of a backup by its
`/`-separated name: a `\` in a member's name is read as `/`, so a backup that
was unpacked and zipped again by a Windows tool that writes
`tracks\<id>.json.gz` restores its tracks and heart rate as the original does.
The first of two members that fold to one name is the one read. Case and `..`
segments are not folded: `Tracks/…` or `x/../tracks/…` is not the member, and
the run restores without that file. Web folds the same way in `openZip`
(`core/zip_archive.ts`), so a `\`-named backup restores there too. A backup
zipped inside one folder (`my-backup/manifest.json`) is read from that folder
on web and phone alike (§ Every download and its way back in, decisions § 3309).
A member may unpack to 512 MB on either; past that the restore stops and says a
file is too large (integrations.md § How much a zip may unpack to).
The phone skips a run, route, gym workout or food entry whose id holds `/`, `\`
or a control character, or is `.` or `..`, with a warning that the app can't use
its id, because the id becomes a file name there
([decisions § 3267](../architecture/decisions.md), § 3417). Its stores refuse
such an id themselves too, whoever hands it to them, along with one that is the
name of a file the store keeps for itself (`row_file.dart`, § 3335, § 3421): a
single save throws and writes nothing, and a batch of routes from the server
skips that row and keeps the rest.

## `routes.json`, `goals.json`, `profile.json`

Optional. Readers must tolerate them being absent. Same shape / semantics
as their DB rows.

`profile.json` carries `{profile, settings_prefs}`. The `profile` half is a
`user_profiles` row with `id` stripped (the archive is re-homeable; restore
stamps the new owner's uid) and is the ONLY path by which that table reaches
the archive, so its projection is guarded column by column against the
migrations — see `personal_data_export_profile_guard_test.go` and
`docs/compliance/data-subject-rights.md`.

The profile row never restores a consent or its stamp (`health_data_consent_at`,
`coach_consent_at`, `ai_disclosure_version`, `age_confirmed_at`,
`terms_accepted_at`) or a server-owned column (`subscription_*`,
`parkrun_number`, `handle`, `billing_issue_at`, `tier_updated_event_ts`,
`shadow_hidden`): consent is given in the app, not from a file. A refused stamp
used to fail the whole row, and a null health stamp went through as a
withdrawal that erased the account's health data. `height_cm` and `gender`
restore only into an account with health-data consent.

`settings_prefs` restores whole into an account with health-data consent.
Into one without it (or when the consent state cannot be read) the keys in
`private.health_consent_pref_keys()` are left out and the rest restores: the
database refuses a weight without consent, and that one key used to fail the
whole bag (decisions § 2542).

## Round-trip guarantees

- Run count is preserved (counts.runs == imported runs).
- GPS traces are byte-for-byte the same files the Storage bucket holds.
- `metadata` jsonb bag is preserved verbatim — `event_id`,
  lap arrays, and every future key survives (`activity_type` / `is_dnf` are now
  real columns, `20261207_001`, also preserved). Callers must not whitelist
  known keys when reading.
- `source` is preserved. A Strava-imported run stays `source = 'strava'`
  after a round-trip; an `app` run stays `app`. This matters for dashboard
  counts and integrations.
- `event_id` is preserved but verified — on restore we only keep it when
  the target DB still has the event row. Otherwise we null it so the
  import doesn't 400 on the foreign key.
- Run IDs are **preserved** by default (imported runs keep their original
  UUID). A "keep originals" upsert path means re-importing the same backup
  is idempotent. Pass `generate_new_ids = true` to the importer to mint
  fresh UUIDs (useful when copying runs to a different account that
  already contains the originals).
- Timestamps (`started_at`, `created_at`) are preserved.

## What's intentionally *not* preserved

- In-flight recording state (`LocalRunStore`'s in-progress file). The
  backup captures finished runs only.
- Device-local settings like `device_id` or cached session tokens.
- Realtime objects: pending club RSVPs, event results that were
  auto-submitted, race ping rows. Those re-materialise as the user
  re-engages with their clubs, and coupling them to the backup would
  make backups dependent on the state of other users' accounts.

## Every download and its way back in

Issue #1638, "Every export can be brought back in, or says plainly that it
cannot". Each row is a file the app can hand the runner; the last two columns
are where it can be brought back, or that it cannot and where the app says so.

| Download | Offered on | What it is | Back in on web | Back in on the phone |
|---|---|---|---|---|
| **Everything** | web and phone, Download my data | server-built zip, `manifest.format = 'run-app-backup'`, with `START-HERE.txt`, `runs.csv` and `gpx/` for a person | Yes: Settings > Account > Your data > Import runs > Restore a copy | Yes: Import runs > Full backup ZIP |
| **Full backup** | web and phone, Download my data > Other formats | device-built zip, `run-app-backup` | Yes: Restore a copy | Yes: Full backup ZIP |
| **A list of my runs** | web and phone, Download my data | one CSV, a row per run | No. The choice says so and points to Everything | Summaries only: Import runs > CSV brings each row back as an entry with no map. The choice says so and points to Everything |
| `runs.csv` inside Everything | inside the zip | the runs as a list, server columns | No | Summaries only: Import runs > CSV |
| **Cloud export (GPX zip)** | web, Other formats | server-built zip, `manifest.format = 'threkir-gpx'`, one GPX per run at `runs/<run id>.gpx`. One downloaded before #1639 has no manifest and is known by its files (below) | No. Other formats says only the full backup restores; Restore a copy names the file and points to Everything or a full backup; the Garmin and Strava imports refuse it by name, with or without its manifest | No, and not offered here. Full backup ZIP names the file and points to Everything or a full backup, with or without its manifest |
| **Export All Runs (JSON)** | web, Other formats | one JSON file of run rows | No. Other formats says so | No, and not offered here |
| `gpx/` files inside Everything | inside the zip | one GPX per run, for other running apps | Not as runs. One file can be imported as a route (Routes > Import) | Not as runs. One file can be imported as a route |
| One run as GPX | web run page, phone run share sheet > Export | one GPX file | Not as a run; as a route through Routes > Import. The download says so (`runDetail.downloadGpxNote`) | Not as a run; as a route. The Export menu says so under GPX (`shareCardExportGpxNote`) |
| One route as GPX | web route page, phone route screen | one GPX file | Yes: Routes > Import | Yes: route import |

A full copy (Everything or Full backup) is read wherever its manifest sits: at the top of the zip, or one folder down, which is what zipping the unpacked folder produces on a Mac or on Windows, with `/` or `\` in the member names. Two folders that each hold a manifest, or a manifest deeper than one folder, are refused as not a backup.

The rule for the folder is `backupRoot` on both platforms
(`apps/web/src/lib/backup/backup_reader.ts`, `apps/mobile_android/lib/backup.dart`):
`''` when `manifest.json` is at the root, `name/` when exactly one folder
other than `__MACOSX` holds one directly, otherwise no backup. Every member
(`runs.json`, `tracks/…`, `hr/…`) is then read from that folder, and the
question "is this from another account" reads the same manifest. Web folds
`\` in member names in `openZip` (`core/zip_archive.ts`), the phone in
`_members`. Pinned by `backup_reader.test.ts` and `backup_test.dart`.

The GPX-only zip is refused by Restore under its own sentence
(`settingsAccount.restoreGpxOnly` on web, `importRefusedGpxDownload` on the
phone) instead of a raw format string. No importer takes it:
it has no way back in, and the sentence sends the runner to Everything or a
full backup.

A GPX-only zip downloaded before #1639 has no `manifest.json`. It is
recognised by `isManifestlessGpxDownload` on both platforms
(`backup_reader.ts`, `backup.dart`): a member named `runs/<run id>.gpx`, at
the root or one folder down, whose `<gpx>` element carries the `creator` the
download's writers used (`Runonward` until #1639, `Threkir` since). Both must
hold. The creator alone is not enough, because a Strava or Garmin export can
hold a GPX this app wrote that the runner once uploaded there, and that
export still imports. Restore answers such a zip with the GPX-only sentence,
and web's Garmin and Strava imports refuse it through `ownDownloadFormat`.

The probe opens one file and reads little of it. It takes the first member
with that name, leaves it alone when the zip declares it larger than 16 MiB
(`GPX_PROBE_MAX_MEMBER_BYTES`, `kGpxProbeMaxMemberBytes`) and reads its first
4096 bytes, where the root element is. Web stops the inflate there
(`ZipArchive.head`); the phone's zip library inflates a member whole, so there
the declared size is the bound. A member over the bound is not recognised and
the zip is refused as no backup, as it was before the probe.

What Restore says to a file it cannot take, on web:

| The file | Sentence |
|---|---|
| not a zip (a `.gpx`, a `.csv`, a photo, an empty file), or a zip that cannot be opened | `settingsAccount.restoreNotZip`: it is not a zip, and Restore takes the zip Download my data saves |
| a zip with no manifest, a manifest that is not an object, or one naming another format | `settingsAccount.restoreNotBackup`: it was not saved by Download my data, and Restore takes Everything or a full backup |
| a GPX-only download, with or without its manifest | `settingsAccount.restoreGpxOnly` |

None of them shows a file name inside the zip or the manifest's format
string; those stay in the error's log message. The phone's equivalents
(`importRefusedNotBackup`, `importRefusedGpxDownload`) already named neither.

## Where it's wired today

- **Web** → `/settings/account` → "Download full backup" + "Restore from
  backup". Implemented in `apps/web/src/lib/backup/backup.ts`. Uses `@zip.js/zip.js`
  both ways (`ZipWriter` to write, `openZip` in `core/zip_archive.ts` to read).
  Both paths require an authenticated session — there's no local
  persistence to stage into.
- **Mobile Android** → You → Account → Download my data → Other formats → "Full backup"; restore from Import runs → "Full backup ZIP".
  Implemented in `apps/mobile_android/lib/backup.dart`. Uses the
  `archive` package. **Restore works offline** — if the user isn't
  signed in, runs + routes are hydrated into `LocalRunStore` /
  `LocalRouteStore` and `SyncService` pushes them to Supabase on the
  next sign-in. Profile and `user_settings` keys are skipped in that
  mode with a warning; they need a user id to attach to. Export still
  requires sign-in since the canonical source of truth is the server.
  Since [decisions § 724](../architecture/decisions.md) the two archives are
  two choices, because they are two archives; since § 3083 they live on
  Download my data. **Everything** enqueues the
  server's Art 20 build (`POST /v1/export/jobs`), watches it, and resumes from
  `GET /v1/export/jobs/latest` on mount — so an app the OS killed between
  asking and finishing finds the export waiting, with nothing persisted on the
  device. **Full backup**, under Other formats, is the on-device writer: runs, routes, profile,
  prefs, gym and food, but NOT the account-record set, and it says so in a
  persistent notice once it has produced one. The old silent fall-back from
  the first to the second is deleted — a refused server export is surfaced,
  never quietly answered with the narrower archive. The server cannot see a
  run that has not drained, so the account-export tile discloses how many are
  outstanding rather than switching rails behind the runner's back. The local
  writer's completeness verdict still surfaces as a banner plus a persistent
  notice under the Full backup tile. The build belongs to `FullBackupJob`, not
  to the screen: leaving the screen no longer throws it away, the tile counts
  the GPS files collected, and the finished file is offered there until it is
  replaced or the account changes. It does not survive the app being closed.
- **Mobile iOS** shares the code — `lib/` is byte-identical (decisions § 39),
  neither tile carries a `Platform` gate, `BackupService` names no `Platform`,
  and `archive` / `file_picker` / `share_plus` / `path_provider` all declare
  iOS. `parity.md`'s iOS backup + restore cells read `Partial` on that basis:
  wired, never exercised on a Mac (decisions § 707). What is still owed is the
  device run, tracked by the single iOS-verification item in `followups.md` —
  not a build.
- The watch apps do **not** offer backup — too much UI for a small screen. Use
  the phone or the web.

## Implementation notes

- Both clients stream tracks — a 10-hour run's track is multi-megabyte,
  and holding every track for a heavy user (hundreds of runs) in memory
  during export is a hazard. zip.js's `ZipWriter` writes incrementally; the Dart
  `archive.writeZipBytes` also accepts a streaming builder.
- Restore is **additive**. It never deletes runs that aren't in the
  archive, and (offline path, `generateNewIds: false`) it never overwrites a
  run already present locally — the on-device copy can hold a richer track
  than the archive, since `createBackup` only logs a failed track download.
  Pass `generateNewIds: true` to import the archive's copy alongside. Users who
  want to wipe-and-restore should delete their account first (Danger Zone in
  Settings) and import into the fresh one.
- **A restore never changes who can see a row the account still holds** (web;
  decisions § 3193). For a run or route already in the account, `is_public`,
  `followers_only` and `safety_audience` are left out of the upsert, so a run
  made private after the download was taken is not shown again by restoring
  that download. Its other columns are still written from the file. A row the
  restore adds, into the same account or as a copy in another, takes the
  file's audience and nothing wider.
- **The web restore is tested on the server builder's own output.**
  `apps/job_worker/internal/dataexport/testdata/everything_export.zip` is one
  made-up account's Everything download; `everything_fixture_test.go` fails
  when the builder stops writing it, and says how to rebuild it.
  `apps/web/src/lib/backup/everything_roundtrip.test.ts` restores that file
  into a second account and checks that the same runs come back (start,
  distance, time, kind, audience), that a second restore adds nothing, that a
  run already there from Strava is not doubled, and that the track the export
  could not fetch is reported while its run still lands.
- Restore is **resumable on conflict**. An `ON CONFLICT (id) DO UPDATE`
  upsert means an interrupted restore can be re-run and will converge.
- **A run's row goes first, then its files, then the row is linked to them**
  (decisions § 3403). A run the account skips (Recently deleted, found by its
  external id) or refuses gets no file at all, and a restore cut off part way
  leaves at worst a run without its map, which restoring again adds. The first
  write leaves `track_url` / `hr_series_url` out rather than nulling them:
  PostgREST only `SET`s the columns it is handed, so a run already held keeps
  the ones it has.
- **A run or route whose id can't be used is left out before anything is sent**
  (web and phone; decisions § 3417). An id becomes part of a file name, so one
  with a `/` or `\` in it gets its own warning, apart from a row that has no id
  at all. In another account's backup such a row used to be saved
  under an id made from it. The phone does the same for a gym workout or food
  entry, with one warning for an id that is missing or can't be used (§ 3421).
- **A column this build's schema has no home for is dropped, not sent.** (web
  only so far — see the followup for the Dart half.) PostgREST refuses a
  payload naming a column the table does not have for the whole row, so an
  archive written before `runs.kind` was dropped (`20261206_001`) used to fail
  every run it carried — one 400 at a time, each after that run's track blob
  had already been uploaded to Storage. `restore_columns.ts` filters each row
  against the generated `Insert` keys before it is sent and reports the dropped
  names as ONE warning per section (`profile` / `runs` / `routes`) rather than
  one per row. The allowlists are `satisfies Record<keyof Insertable<T>, true>`,
  so a column a migration ADDS fails the build until the restore is taught
  about it — silently discarding a new column off every archive that carries it
  is the failure mode that check exists to prevent. Value types are still the
  server's to refuse: a `distance_m` of `"far"` comes back as a 400 into
  `result.warnings`.
- **The archived `handle` is not claimed by the restore.** `20270424000002`
  makes `user_profiles.handle` a public identity claimed through
  `set_my_handle` — SECURITY DEFINER, and named there as the ONLY write path —
  because that function is what enforces the format and the case-insensitive
  uniqueness and tells a caller which of the two it failed. Upserting the
  column directly answers neither: into a DIFFERENT account it always collides
  with `user_profiles_handle_lower_key`, into a FRESH one it silently re-claims
  a name the deleted account released or collides with whoever took it since,
  and either way it arrives as a 23505 that fails the whole profile row. It is
  stripped beside `subscription_tier` / `subscription_at` / `parkrun_number`,
  so the rest of the profile lands; the archive still CARRIES the handle, and
  re-claiming it goes through the normal flow, which is the only path that can
  say whether it is still free.
- **An archive that declares itself incomplete says so at restore time.**
  `RestoreResult.archiveIncomplete` + `archiveIncompleteSections` carry the
  manifest verdict, and both Settings → Account surfaces render a persistent
  notice under the Restore tile. Mobile additionally inserts a first warning
  naming it; web keeps the verdict out of `warnings` (which it renders as a
  bare count) and localizes the notice from the two fields instead. Nothing is lost either
  way (restore is additive), but a runner about to wipe a phone on the strength
  of the file needs to know it is not the whole history.
- **A restore warning is data, not a sentence.** `RestoreResult.warnings` is a
  list of `RestoreWarning` on both platforms (`restore_warning.dart`,
  `restore_orchestrator.ts`): a kind, the archive's own row id or position,
  the dropped column names, and the caught failure in `error`. The failure is
  logged (`debugPrint` on mobile, `console.warn` on web, both through the
  `loggable_message` parity pair) and never rendered as text. Both logs become
  Sentry breadcrumbs once the reader consents, and the archive is a file
  anyone can edit, so the log line carries nothing the archive wrote: an id
  only when it is uuid-shaped (else `<invalid>`), a COUNT of dropped columns
  rather than their names, and the scrubbed failure (`restoreWarningLogFields`
  on web, `RestoreWarning.toString` on mobile). The mobile import screen shows each warning
  through `restoreWarningText`, whose only route from `error` to the sentence
  is `importErrorText`, and web shows the count. Each used to be
  `'run <id>: <exception>'`, which put PostgREST's English (table and
  constraint names) on the import screen in every locale.
  `raw_error_copy_guard_test.dart` pins `RestoreWarning`'s field set and the
  `warnings` type, so a free-text field cannot come back.
- A backup contains PII (the user's own data only). It is not encrypted
  at rest — callers should treat the file as sensitive.
