---
description: Pre-release readiness gate for one app. Reads origin/main (CI green on the head commit, twin parity, schema drift, last-tag delta, worker and backend release order) and reports a green/red checklist. Read-only; never tags or publishes.
argument-hint: [app] (mobile_android | mobile_ios | watch_wear | watch_ios | web | backend | worker | osrm)
---

Run a pre-release readiness audit for one of the per-app release workflows. Report a green/red checklist; never tag, push, or publish anything. The user publishes the Release after they've reviewed the report.

## Why this exists

Every app ships on its own cadence via `<app>@<version>` Releases ([docs/ops/releasing.md](../../docs/ops/releasing.md)). Publishing one triggers an irreversible deploy (Play Internal, Lambda update, Supabase migrate, Fly deploy). A bad release means rollback work — easy to avoid by checking the obvious gates first.

The gates are scattered (CI status, twin invariant, schema codegen, release order, last-tag commit window) and the human-eyeball version is unreliable. This command runs them in one shot.

## When to use

**Right fit:** you're about to cut a release and want a single yes/no.

**Wrong fit — refuse:**
- Argument doesn't match a known app from [docs/ops/releasing.md](../../docs/ops/releasing.md).

## Procedure

### 1. Validate the argument

Accept exactly one of: `mobile_android`, `mobile_ios`, `watch_wear`, `watch_ios`, `web`, `backend`, `worker`, `osrm`.

If `$ARGUMENTS` is empty, ask the user which app — don't guess.

### 2. Read `origin/main`, never the checkout

A release is cut from the commit `origin/main` points at. The local checkout is shared by several sessions and is routinely behind, so every gate below reads the remote ref. Do not switch branches, pull, or write into the checkout.

```
git fetch origin --tags
HEAD_SHA=$(git rev-parse origin/main)
```

Use `origin/main` (or `$HEAD_SHA`) wherever a ref is needed, and `git show origin/main:<path>` to read a file. A gate that needs a built tree (the web Lambda build) runs in a throwaway detached worktree beside the repo (`git worktree add --detach ../threkir-readiness origin/main`), removed afterwards.

### 3. Run the universal gates (every app)

For each, mark **green** / **red** and capture a one-line reason for any red.

#### 3a. Nothing local is waiting to ship

```
git status --porcelain
git rev-list --count origin/main..HEAD
```

Both empty / `0` → green. Uncommitted files or local commits not on `origin/main` → **note, not red**: they are not part of the release. Say so, in case the user expected them to be ("local work not in this release: <files or commit count>"). Being behind `origin/main` is normal and is not reported.

#### 3b. CI is green on the head commit

`--limit 1` on the branch returns whichever workflow ran last (often a scan), so ask for the `CI` workflow on the exact commit:

```
gh run list --workflow ci.yml --commit "$HEAD_SHA" --json databaseId,status,conclusion,event
```

A `push` run with `status=completed` and `conclusion=success` → green. Queued or in progress → red ("CI on `<sha>` is still running — wait for it"). Failed → red; name the failed jobs (`gh run view <id> --json jobs`). A job cancelled with "The job was not acquired by Runner" is runner starvation, not a code failure: say so and suggest `gh run rerun <id> --failed`.

If `gh` isn't logged in, recommend `gh auth login` and skip — don't fail the whole report.

#### 3c. Twin invariant intact

Compare the tree hashes on `origin/main`; no checkout needed:

```
for d in lib test integration_test; do
  [ "$(git rev-parse origin/main:apps/mobile_android/$d)" = "$(git rev-parse origin/main:apps/mobile_ios/$d)" ] || echo "differs: $d"
done
diff <(git show origin/main:apps/mobile_android/pubspec.yaml | grep -vE '^(name|description):') \
     <(git show origin/main:apps/mobile_ios/pubspec.yaml | grep -vE '^(name|description):')
```

No output → green. Any drift → red, list the diverged paths (`git diff --stat origin/main:apps/mobile_android/lib origin/main:apps/mobile_ios/lib`).

(This applies to every release — even a `web` release: a stale twin will fail the next mobile release CI, and it's cheaper to fix here.)

#### 3d. Schema codegen is in sync

Do not run the generators here: they write into the checkout. CI runs both on every commit, so read their jobs from the run found in 3b:

```
gh run view <id> --json jobs --jq '.jobs[] | select(.name | test("Codegen drift|Schema / type drift")) | "\(.name): \(.conclusion)"'
```

Both `success` → green. Either failed → red ("generated row classes or `database.types.ts` differ from the migrations"). Run still going → pending, with 3b.

### 4. Run app-specific gates

Find the last tag from the remote ref, and count only the commits that touch the app:

```
LAST=$(git describe --tags --match "<app>@*" --abbrev=0 origin/main)
git rev-list --count "$LAST"..origin/main -- <paths>
git log --oneline "$LAST"..origin/main -- <paths>
```

Zero commits → red ("no new commits since `<last-tag>` — nothing to release"). The log is the **changelog draft** in the report.

Then read the release-order items in [docs/ops/releasing.md](../../docs/ops/releasing.md) that name anything in this delta (`git show origin/main:docs/ops/releasing.md | grep -n -iE "ships before|before \`(backend|worker|web)@|needs \`backend@"`) and list each one that applies under **Release order** in the report. When two items ask for opposite orders, say so plainly and put the choice to the user; do not pick silently.

#### `mobile_android` and `mobile_ios`

- Paths: `apps/<app>`, `packages/`.
- Migrations the build may depend on that production does not have yet: list `apps/backend/supabase/migrations/` files added since the last `backend@*` tag (`git diff --name-only --diff-filter=A <last-backend-tag> origin/main -- apps/backend/supabase/migrations/`). Any → **migration ordering concern** if the user is about to ship `<app>` ahead of `backend`.
- Run `node scripts/check_store_declarations.mjs` and report every `[OWNER TO CONFIRM]` line that touches what this release adds.
- Store rollouts are not visible from here. Add a **manual** row: confirm the previous release has finished its staged rollout (Play) or cleared review (App Store) before cutting the next.

#### `watch_wear` and `watch_ios`

Same as above but scoped to `apps/<app>`. `watch_ios@*` is a build smoke-check only; the Apple Watch app ships inside `mobile_ios@*`.

#### `web`

- Paths: `apps/web`.
- Migrations added since the last `backend@*` tag, as for mobile: web calls into the new schema.
- In the detached worktree, run `node apps/web/lambda/coach/build.mjs` (success → green). The release workflow re-runs this; failing here is a pre-flight catch.
- Note: production is `threkir.com` / `www.threkir.com` (per [`apps/web/deployment.md`](../../apps/web/deployment.md)), preview at `preview.threkir.com`. Mention which one this release deploys to.

#### `backend`

- Paths: `apps/backend`.
- New migrations since the last tag: `git diff --name-only --diff-filter=A "$LAST" origin/main -- apps/backend/supabase/migrations/`. List them — these will run on the linked project.
- Flag any migration whose name or body suggests destructive changes (`drop`, `delete`, `revoke`, `truncate`) as a **review carefully** entry. Don't block; let the user judge.
- Ops tasks and Edge Functions changed since: the same listing for `apps/backend/ops/` and `apps/backend/supabase/functions/`.
- **The worker goes first.** Run `node scripts/prod_sync/check_released_worker.mjs` (read-only; run it from a tree at `origin/main`). It fails when this release admits a job kind the deployed worker's dispatch lacks → red, naming the kinds. It compares kinds only: a changed function signature or payload shape the worker calls still needs the release-order read above.

#### `worker` and `osrm`

- Paths: `apps/job_worker/` (worker) or `apps/osrm/` if it exists.
- The deployed worker is the last `worker@*` whose Release worker run succeeded: `gh run list --workflow release-worker.yml --limit 40 --json headBranch,conclusion --jq '.[] | select(.headBranch | startswith("worker@"))'`. If the last tag's run did not succeed, say which tag is really deployed.
- New job kinds this worker handles: compare `case "<kind>"` lines in `apps/job_worker/internal/worker.go` at `$LAST` and at `origin/main`. List them; production may already be queuing kinds the deployed worker refuses.
- **What the new worker needs that production does not have.** Nothing checks this direction. Collect the functions and tables created by migrations added since the last `backend@*` tag, and report each one the worker's non-test Go code names (`git grep -n '"<name>"' origin/main -- apps/job_worker ':!*_test.go'`). For each hit, say whether the caller tolerates its absence (a 404 / 400 fallback next to the call) or fails the job. Any failing caller → **Release order** entry: the worker would need `backend@*` first, or a short window between the two releases.

### 5. Build the report

```
# Release readiness — `<app>@<proposed-version>`

Head: `<sha>` on origin/main

## Universal gates

| Gate | Status | Detail |
|---|---|---|
| CI green on the head commit | ✓ / ✗ | ... |
| Twin invariant | ✓ / ✗ | ... |
| Schema codegen (Dart, Kotlin, TS) | ✓ / ✗ | from CI's two drift jobs |
| Local work not in this release | — / ⚠ | ... |

## App-specific (`<app>`)

| Gate | Status | Detail |
|---|---|---|
| Last tag | — | `<app>@<x.y.z>` (<n> days ago) |
| Commits since last tag | ✓ / ✗ | <count> commits |
| ...app-specific extras... | | |

## Release order

- <each item from releasing.md or the worker check that applies, and any conflict between them>

## Changelog draft (commits since `<app>@<x.y.z>`)

- abcd123 commit subject
- ...

## Verdict

<ALL GREEN — ready to publish `<app>@<version>` at `<sha>`>
or
<NOT READY — fix the red items above first>
```

### 6. Hand off

A bare tag push deploys nothing: every release workflow runs on a published GitHub Release. End with the command, pinned to the commit the report read:

> If everything's green, the next step is:
> ```
> gh release create <app>@<version> --target <sha> --title "<App> <version>" --generate-notes
> ```
> I won't run that — it's your call.

**Do not tag, do not publish, do not auto-fix any of the red gates.** This command is read-only.

## Notes

- The whole thing should take under a minute, apart from waiting on CI. If a gate hangs (e.g. `gh run list` on a slow connection), skip it with a `⚠ skipped — <reason>` row rather than blocking the report.
- `gh` is required for the CI-status check. If unavailable, fall back to a one-line note: "install `gh` to auto-check CI; manual: open the Actions tab and confirm green on the head commit".
- This command does NOT replace [`docs/ops/releasing.md`](../../docs/ops/releasing.md). It's a pre-flight, not the release procedure itself.
