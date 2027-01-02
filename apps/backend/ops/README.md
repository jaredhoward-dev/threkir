# Production config as code

`prod_config.json` is the reviewed, committed state of the production switches
that used to be flipped by hand in the SQL Editor (issue #1350, decisions
§ 2430). Every `backend@*` release applies it in its last step, "Sync
production state" (`scripts/prod_sync/run.mjs`, after the park catalogue), and
writes what each entry did to the job's step summary. A `workflow_dispatch` of
Release Backend applies it on its own, with `dry_run` defaulting to true; a
committing dispatch runs only from `main`. Both wait on the `production`
environment's approval. A committing dispatch that would run an ops task newer
than the deployed backend is refused while the deployed job worker lacks a
handler for a job kind that backend can queue
([releasing.md § The worker goes first](../../../docs/ops/releasing.md#the-worker-goes-first)).

**An entry absent from the file is left untouched.** The file was committed
empty, so its first release changed nothing; production's values stay what
they were until someone declares one here.

## Turning something on (or off)

Open a PR that edits `prod_config.json`, with the sign-off link in the entry.
When it merges, the next backend release (or a dispatch from `main`) applies it
and reports `created` / `updated` / `unchanged`. Turning a switch off is the
same edit with `"enabled": false`. Deleting an entry does **not** turn it off;
it stops the release managing it.

Turning a flag off stops what it gates from here on; it does not undo what
users already made while it was on. `clubless_group_runs` is the sharp case:
off refuses new posts and drops posted runs from discovery, but a run already
posted stays reachable by its link with its public meeting point until the
poster deletes it or an admin hides it (`/admin/reports`, decisions § 2982).

### On for testers only

A `private.feature_flags` switch is off, on for testers, or on for everyone (decisions § 3158), and one that is on for testers can also be on for new accounts (decisions § 3755):

| In `prod_config.json` | In the row | Who has it |
|---|---|---|
| `{ "enabled": false }` | `enabled` false, `testers` false | nobody |
| `{ "enabled": false, "testers": true, "signoff": "…" }` | `enabled` false, `testers` true | testers |
| `{ "enabled": false, "testers": true, "new_accounts_from": "2027-01-02", "signoff": "…" }` | `testers` true, `new_accounts_from` that day | testers, and accounts created from 00:00 UTC that day |
| `{ "enabled": true, "signoff": "…" }` | `enabled` true, `testers` false | everyone |

A tester is an account in `app_admins`; `private.is_feature_tester()` is the
only place that says so. The repo is public, so **never write an account id
here**: the file says a switch is on for testers, the database knows who they
are. Taking an account off `app_admins` shuts its switches on the next request.

`new_accounts_from` opens a connector switch to people who signed up after its
wording was live, without the 30 days: they agreed to that wording, so no change
was made on them. The guard refuses a connector switch a day before
`CONNECTOR_WORDING_LIVE` in `scripts/prod_sync/lib/prod_config.mjs`; move that
day forward when the wording changes in substance. Leave the day where it is
once released: a later one takes the tools away from people who have them.

`enabled` stays `false` for testers on purpose, so code that reads `enabled`
alone sees the switch as off. The guard refuses `testers` beside
`"enabled": true`, under `function_env` or `web_env` (those switches have no
account to ask about), and on a flag whose `private.<flag>_enabled()` gate does
not ask `private.feature_flag_on_for()`: testers would find it off. Every
`mcp_*` flag asks it.

`signoff` is required whenever `enabled` or `testers` is `true`. It is the URL of the GitHub
issue, PR or comment that records the approval (for example the #1097
checkpoint comment), in a `jaredhoward-dev` repo (a link under the old
`Absence0760` owner is refused, decisions § 2575), or a `reviews/` or `docs/`
`.md` path. A `docs/` path must
exist; `reviews/` is gitignored, so prefer a link.

### The notice date on a connector switch

`notice_sent_on` is the UTC day the policy change notice finished sending, the
`sent_on` of `private.policy_notice_status()` (below). A connector switch needs
it to be on for everyone, and the guard refuses the entry until 30 full days
have passed: `"notice_sent_on": "2027-01-05"` opens it from 2027-02-05. A date
that is malformed or in the future is refused anywhere, and a date on any other
switch is held to the same 30 days. Off, and on for testers, need no date.

A connector switch is an `mcp_*` flag, or one that a connector function in the
migrations asks about (`connected_app_levels`, `recently_deleted`); nobody has
to list a new one (decisions § 3234,
[deployment.md § The notice comes first](../../../docs/ops/deployment.md#the-notice-comes-first)).

```json
{
  "feature_flags": {
    "live_overlay": { "enabled": true, "signoff": "https://github.com/jaredhoward-dev/threkir/issues/1097#issuecomment-…" }
  },
  "function_env": {
    "EXAMPLE_TOGGLE_ENABLED": { "enabled": true, "signoff": "https://github.com/jaredhoward-dev/threkir/issues/<n>#issuecomment-…" }
  },
  "web_env": {
    "PUBLIC_COURSE_DRIVE_ENABLED": { "enabled": false }
  },
  "cron_urls": ["race_listings_sweep", "club_verification_recheck"],
  "retired_functions": ["parkrun-import"],
  "retired_function_env": ["PARKRUN_EVENTS_ENABLED", "PARKRUN_USER_AGENT", "ULTRASIGNUP_RESULTS_ENABLED"],
  "app_versions": {
    "android": { "minimum": "1.30.0", "recommended": "1.37.0" },
    "ios": { "minimum": null, "recommended": "1.0.36" }
  }
}
```

## The sections

| Section | What it sets | Applied by |
|---|---|---|
| `feature_flags` | A `private.feature_flags` row. The name must be one a migration reads or seeds. May be on for testers only (above). | The backend release, through `private.apply_feature_flag_state`. |
| `function_env` | An Edge Function secret, only from the allow-list of boolean toggles in `scripts/prod_sync/lib/prod_config.mjs` (today `MCP_CONNECTOR_ENABLED`, the Claude connector's gate, off until its owner + CISO + counsel sign-off, [deployment.md § Claude connector](../../../docs/ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off); its food log tool is the `mcp_food_log` row under `feature_flags` instead, because the database policy reads the same switch; `PARKRUN_EVENTS_ENABLED` went with the parkrun events leg, decisions § 2467, and `EXAMPLE_TOGGLE_ENABLED` above is a placeholder), written as `true` / `false`. | The backend release, with `supabase secrets set`. It reads the current value only as the CLI's digest and never prints one. |
| `web_env` | A `PUBLIC_*` gate a `*_flag.ts` module reads. It replaces that flag's repo secret in the web build. | The next **web** release (`release-web.yml` runs `scripts/prod_sync/web_env.mjs`). The backend release only validates it. |
| `cron_urls` | The `<fn>_url` Vault entry `public.invoke_<fn>()` reads, built from the project ref as `https://<ref>.supabase.co/functions/v1/<fn-with-dashes>`. | The backend release, through `private.arm_cron_url`. It requires the `cron_secret` entry (checked by name, never read). For an entry it created or changed it invokes the function once and fails the step unless the response is 2xx. |
| `retired_functions` | Edge Functions that must no longer be deployed (`parkrun-import` today). `supabase functions deploy` never deletes one, so a function whose directory was removed keeps serving until it is named here. | The backend release's *Retired Edge Functions and secrets* stage, after Deploy Edge Functions: `supabase functions delete` for each one still deployed. The guard refuses a name that still has a directory under `supabase/functions/`. |
| `app_versions` | Per platform (`android`, `ios`), the oldest store version the phone app may still run (`minimum`) and the version it recommends (`recommended`), each a version like `1.37.0` or `null` for none, plus an optional `signoff`. The app blocks below the minimum and offers the update once below the recommended version ([releasing.md § Asking old builds to update](../../../docs/ops/releasing.md), decisions § 2874). `recommended` may not be below `minimum`. A platform absent from the section is left untouched; write `null` to clear one. | The backend release, through `private.apply_app_version_policy`. |
| `retired_function_env` | Edge Function secrets to unset (`PARKRUN_EVENTS_ENABLED`, `PARKRUN_USER_AGENT`, `ULTRASIGNUP_RESULTS_ENABLED` today). | The same stage: `supabase secrets unset` for each one still set. The guard refuses a name an Edge Function still reads with `Deno.env.get`, or one `function_env` also sets. |

The retired stage reports one row per name: `deleted` / `unset`, `absent` when it is already gone (idempotent, so the names can stay listed), or `would delete` / `would unset` on a dry run. A `failed` row fails the step; the manual fallback is in [deployment.md § Retired scraper functions and secrets](../../../docs/ops/deployment.md#retired-scraper-functions-and-secrets).

**Removing an Edge Function = delete its directory and add its name to `retired_functions` in the same PR**, plus any secret only it read to `retired_function_env`. Without the entry, production keeps serving the deleted code.

Not here, because a backend release cannot reach them:

- the coach Lambda's `AI_PLAN_ENABLED`, `AI_PLAN_EDIT_ENABLED`, `PLATE_PHOTO_ENABLED` and `COACH_FUEL_ENABLED` (the sops file's `coach_config_keys`, applied by Terraform). The guard refuses them under `function_env` and names where they go, and notes the other half when you declare their `PUBLIC_*` twin.
- `STRIPE_FORMER_HOSTS`, which is a list of hosts and is set once, by hand, when production moves to another Supabase project ([deployment.md § Real-incident playbook](../deployment.md#real-incident-playbook)).
- the mobile dotenv toggles (`ADAPTIVE_FITNESS_GATE`, `WEIGHT_FLUID_ENABLED`, `--dart-define`s), which ship in a store build.
- the hosted project's Auth OAuth server (on, consent path `/oauth/consent`, dynamic client registration) and its JWT signing keys. They are dashboard settings the owner makes once before `MCP_CONNECTOR_ENABLED` is turned on ([deployment.md § Claude connector](../../../docs/ops/deployment.md#claude-connector--after-the-owner--ciso--counsel-sign-off)); `config.toml`'s `[auth.oauth_server]` reaches only the local stack.
- any credential. `cron_secret` and every key stay operator-held secrets, `MCP_QUESTION_STATE_KEY` among them: it signs the connector's chat question, and unset it keeps the question off whatever `mcp_chat_question` says ([connector_question_spike.md § Built, switched off](../../../docs/testing/connector_question_spike.md#built-switched-off-how-mcp-asks)).

## One-off tasks

`tasks/<14-digit timestamp>_<snake_name>.sql` runs once, in its own
transaction, and is recorded in `private.ops_task_runs` with its sha256 and
result. See [tasks/README.md](tasks/README.md).

## Sending a policy change notice

Merging or releasing the code sends nothing. Each step below is a task file, so
each is reviewed and runs once. Read
[email.md § Policy change notice](../../../docs/features/email.md#policy-change-notice)
first: it has the order of releases and who gets what.

A test, to the only `app_admins` account (with none or several it refuses):

```sql
select private.set_ops_task_result(private.send_policy_notice_test('connector_changes'));
```

The send, once that email has arrived and been read:

```sql
select private.set_ops_task_result(
  private.start_policy_notice(
    'connector_changes', '<GitHub link to the sign-off>', p_new_accounts_from => '2027-01-02')
);
```

`p_new_accounts_from` is the earliest `new_accounts_from` of the connector
switches above. An account created at or after 00:00 UTC that day agreed to the
new wording at sign-up, so it gets neither the inbox row nor the email. The
start is refused without a day, unless it says
`p_include_new_accounts => true` instead, which leaves nobody out; that is only
right when no switch is on for new accounts. Neither can change once the notice
has started (decisions § 3757).

Both are written out, with their comments, in [`drafts/`](drafts/): copy one into
`tasks/` under a timestamp to run it. The sync reads `tasks/` only, so a file in
`drafts/` never runs. The owner's steps, in order, are in
[deployment.md § The notice comes first](../../../docs/ops/deployment.md#the-notice-comes-first).

Every sync ends its prod config stages with a "Policy change notices" table:
each notice's `state`, `sent_on`, `new_accounts_from`,
`new_accounts_included`, `left_out` (how many accounts the day left out),
`accounts_left`, `test_emails_sent` and email
counts. A dry-run dispatch prints it without changing anything, which is how to
check that a test arrived or how far a send has got.

A dry-run dispatch rolls both back and sends nothing. The rest, when needed:

| Call | What it does |
|---|---|
| `private.policy_notice_status('connector_changes')` | Read-only progress: `state` (`not_started`, `sending`, `paused`, `needs_attention`, `sent`), `new_accounts_from`, `accounts_left`, `counts` (`left_out` among them), and `sent_on`, null until everyone has been dealt with. Safe to run by hand. |
| `private.set_policy_notice_paused('connector_changes', true)` | Holds it; `false` goes on from where it stopped. In an emergency run it by hand, as under Emergency fallback. |
| `private.retry_policy_notice_failures('connector_changes')` | Tries the `failed` emails again, after five refusals each. |
| `private.give_up_policy_notice_failures('connector_changes')` | Counts them as not reached, so the notice can finish. |

`sent_on` is the notice date. The 30 days count from it, never from the day the
task ran. The sync's first prod config stage, "Notice dates", fails when a
`notice_sent_on` in `prod_config.json` is not the `sent_on` of a notice that
finished sending, before any switch is written (decisions § 3574).

Neither stage sends or writes anything. Their SQL is built in
`scripts/prod_sync/lib/config_stages.mjs` and nowhere else:
`apps/backend/supabase/tests/prod_config_notice_stages_test.sql` runs each
statement against a database from a generated block. After changing either
stage, run `node scripts/prod_sync/gen_notice_stage_pgtap.mjs` and commit the
block; `scripts/prod_sync/lib/notice_stage_pgtap.test.mjs` fails in CI when it
is stale or when a statement is copied into that file by hand (decisions
§ 3619). Who gets a notice, and only once, is
`apps/backend/supabase/tests/policy_notice_test.sql`.

## Checks

`node scripts/prod_sync/check_prod_config.mjs` (in CI beside the parks checks,
and again by the release before any stage runs) checks the shape, the
sign-offs, the notice date on a connector switch, that every name exists where it is read, the `function_env`
allow-list, paired web flags, cron invokers and task file names. Its tests are
`scripts/prod_sync/lib/prod_config.test.mjs` and
`scripts/prod_sync/lib/config_stages.test.mjs`; the database half is
`apps/backend/supabase/tests/prod_config_sync_test.sql` for the functions the
stages call and `prod_config_notice_stages_test.sql` for the two notice stages'
own SQL.

The sync also checks, read-only, that production's PostgREST `max_rows` (the
Data API "Max rows" setting, read from the Management API by
`scripts/prod_sync/postgrest_max_rows.mjs`, which prints only that integer)
is at least the `[api] max_rows` that `apps/backend/supabase/config.toml`
pins. The clients' keyset walk ends on a page shorter than that pin without a
confirming read, so a lower production cap would cut every walk short while it
reported itself complete; the stage fails the release instead and names the
value to raise. Its tests are `scripts/prod_sync/lib/postgrest_cap.test.mjs`.

## Emergency fallback

If a release cannot run, the SQL each stage calls works by hand in the SQL
Editor as the service role, for example
`select private.apply_feature_flag('live_overlay', false);` (`false` also
turns off a switch that was on for testers). Commit the same
change to `prod_config.json` straight after, or the next release puts the
committed value back.
