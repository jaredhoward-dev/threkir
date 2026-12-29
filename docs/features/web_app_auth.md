# Web app — authentication

How sign-in works in the SvelteKit web app: providers, the auth store, identity linking, and how to test it locally.

---

## Overview

The web app uses **Supabase Auth** end-to-end. There is no demo / mock login — sign-in always goes through Supabase, whether you're on `localhost:7777` against a local Supabase stack or on the deployed site against a hosted Supabase project.

Supported sign-in methods:

- **Email + password** (sign-up via `/login`'s "Sign up" toggle, sign-in via the same form). Sign-up asks for the password twice — see [Password confirmation](#password-confirmation) below.
- **Google OAuth** (`signInWithOAuth({ provider: 'google' })`) — gated behind the fail-closed `PUBLIC_GOOGLE_AUTH_ENABLED` flag (`apps/web/src/lib/core/google_auth_flag.ts`). When the flag is off (the default until the Supabase `google` provider is configured) the button renders behind a "Soon" pill and clicking it surfaces the `login.googleSoon` notice instead of starting a redirect. Flip the flag (set truthy) the same day you enable the provider; local dev + e2e turn it on in `.env.development`. On mobile the equivalent gate is the presence of `GOOGLE_WEB_CLIENT_ID` — an unconfigured build shows `googleSignInSoon` on tap. Provisioning — the consent screen Google renamed to Google Auth Platform, the three OAuth clients, and which of them Supabase's Authorized Client IDs actually wants — is in [`google_provisioning.md`](../ops/google_provisioning.md).
- **Apple OAuth** (`signInWithOAuth({ provider: 'apple' })`) — the same shape behind `PUBLIC_APPLE_AUTH_ENABLED` (`apps/web/src/lib/core/apple_auth_flag.ts`), with one deliberate difference: it stays **unset in `.env.development` too**, because GoTrue validates `apple` against the real provider and the local stack's `[auth.external.apple]` is disabled, so an enabled dev button would produce exactly the opaque error the flag prevents. The enabled path therefore has no e2e — `src/lib/core/oauth_provider_gates.test.ts` reads the page source instead, and pins that both providers run `checkSignUpGates` before any redirect. Provisioning — the Services ID, the Sign-in-with-Apple key, and the six-month client secret Supabase actually wants (not the `.p8` itself) — is in [`apple_provisioning.md`](../ops/apple_provisioning.md).
- **Both flags must be listed in `release-web.yml`** — it writes `apps/web/.env` from its own `env:` block and the build reads nothing else, so a flag missing there is permanently off however the repo secret is set ([decisions § 1683](../architecture/decisions.md)). `ci_workflow_guards.test.ts` derives the set from the `*_flag.ts` modules and fails the PR on a gap.

Any one user can have **multiple identities linked**. A user who signed up with email can attach Google from `/settings/account` so the same account is reachable from either method. Apple identity linking will follow once the Apple provider is configured on the Supabase side and `PUBLIC_APPLE_AUTH_ENABLED` is flipped; on mobile Apple Sign-In runs through the native `sign_in_with_apple` SDK (`apps/mobile_android/lib/screens/sign_in_screen.dart`), which needs the same Apple-side artifacts.

---

## Auth store

**Location:** `src/lib/stores/auth.svelte.ts`

A Svelte 5 runes module that wraps Supabase's `supabase.auth.*` and exposes a reactive `user` / `loggedIn` / `loading` triple. Import it anywhere:

```typescript
import { auth } from '#lib/stores/auth.svelte';
```

### Reactive properties

| Property | Type | Description |
|---|---|---|
| `auth.user` | `User \| null` | Current user profile (null while loading or signed out) |
| `auth.loggedIn` | `boolean` | Whether a Supabase session exists |
| `auth.loading` | `boolean` | True during the initial `getSession()` round-trip |
| `auth.signInUnread` | `boolean` | A stored sign-in expired and could not be refreshed, so who is here is unknown. Clears by itself when a later refresh lands or is refused ([decisions § 3506](../architecture/decisions.md)) |
| `auth.profileFailed` | `boolean` | The first profile read for a signed-in session failed, or was still unanswered after 10 s, with no profile hydrated. Releases the layout's shell hold (below); it never routes anyone to a gate |

### `User` shape

```typescript
interface User {
  id: string;
  email: string;
  display_name: string | null;
  avatar_url: string | null;
  parkrun_number: string | null;
  preferred_unit: 'km' | 'mi';
  subscription_tier: 'free' | 'pro' | 'lifetime';
}
```

The shape is hydrated from `user_profiles` on every sign-in. If the row doesn't exist yet (first-ever sign-in), the store inserts one with `subscription_tier: 'free'` and the unit the browser's locale uses (`defaultUnitForLocale`: miles for US, GB, LR and MM, km otherwise). It is a plain insert, not an upsert, because the column lockdown refuses the upsert; when another tab created the row first (23505) the store reads that row instead.

### Methods

| Method | Description |
|---|---|
| `auth.signInWithGoogle()` | Kicks off Google OAuth via Supabase; redirects to the provider |
| `auth.signInWithApple()` | Same shape for Apple. The login page's Apple button calls it when `PUBLIC_APPLE_AUTH_ENABLED` is on; with the flag off the button shows a "coming soon" toast |
| `auth.refreshSession()` | Re-reads the Supabase session (useful after OAuth return) |
| `auth.logout()` | `supabase.auth.signOut({ scope: 'local' })` + clears local state — the sidebar's Sign out. Only invalidates this browser context; swallows the provider error. |
| `auth.logoutEverywhere()` | `supabase.auth.signOut({ scope: 'global' })` + clears local state — the `/settings/account` "Sign out everywhere" affordance. Revokes every refresh token (mobile + watch + other browsers), so a suspected-stolen token stops working. **Fails closed**: throws on a revocation error before the local teardown, so a failed global sign-out never masquerades as success. Both methods route through the `signOutWithScope` seam in `stores/sign_out.ts`, which first commits a delete still inside its undo window (`undoStore.flush`) while the session that made it exists; a failure there is logged and never stops the sign-out, and neither does a commit that has not answered after `SIGN_OUT_SETTLE_TIMEOUT_MS` (5 s): the sign-out logs it and proceeds, while the request already in flight keeps the token it was sent with and may still land. If that request (or any held delete's commit) fails after the account that queued it is gone, the undo queue logs it and shows no "couldn't delete" toast and restores nothing (`owner` in `core/undo_queue.ts`). |

Email/password sign-in is wired directly in `/login/+page.svelte` via `supabase.auth.signInWithPassword(...)` and `supabase.auth.signUp(...)` — it doesn't go through the store.

The store also installs `supabase.auth.onAuthStateChange(...)` on first import so any future sign-in (an OAuth round-trip, an identity link, a token refresh) re-hydrates `auth.user` automatically.

---

## Route protection

**Location:** `src/routes/+layout.svelte`

A single `$effect` redirects unauthenticated visitors to `/login` for any non-public route:

```typescript
$effect(() => {
  if (browser && !auth.loading && !auth.loggedIn && !auth.signInUnread && !isPublic($page.url.pathname)) {
    goto('/login');
  }
});
```

The condition is `mustSignIn` (`stores/auth_ready.ts`) and the address `signInUrl` (`core/post_auth_route.ts`), which carries the page as `return_to`. While `auth.signInUnread` is set, a page that needs a sign-in shows `SignInUnread.svelte` instead: Try again, and a Sign in link for someone who would rather start over. Public pages open as a visitor sees them, except the ones whose answer depends on who is asking (`asksWhoIsHere` in `core/public_paths.ts`: clubs, events, invites, `/onboarding`, `/auth/confirm-age`), which show it too, so a member is never offered Join or told a private club is not there ([decisions § 3535](../architecture/decisions.md)). Try again reloads the page, because supabase-js answers a failed refresh from memory for a minute and only a new client asks at once; offline it asks in place, so the page is not lost. The library also keeps trying by itself, and the page opens when it succeeds. A refused refresh is a sign-out and goes to `/login` ([decisions § 3506](../architecture/decisions.md)).

Public routes (no auth, no sidebar):

- `/` — landing page
- `/login` and `/auth/callback`
- `/share/run/[id]/`, `/share/route/[id]/`
- `/live/...` — public spectator pages
- `/clubs/join/[token]/` — public invite-link landing
- `/challenges/join/[token]/` — challenge invite-link landing (decisions § 2261)

Public routes that keep the sidebar for a signed-in visitor (`isAnonAllowed` in `core/public_paths.ts`, which the root layout gates on) also include the legal pages, `/compare`, `/segments`, public clubs and events, `/fundraisers/[id]`, the Coach's fuelling plan `/nutrition/fuel` (decisions § 1975: the mobile Coach opens it on the web host), and the help centre `/help`, `/help/[id]`, `/help/search` (decisions § 1866: the public live-event page links spectators into it).

Everything else renders inside the authenticated app shell (sidebar + main content).

---

## Identity linking

The "Sign-in Methods" card on `/settings/account` lists every identity attached to the current user (one per provider) and lets the user link a missing one or unlink an existing one.

### Wire format

- **Read**: `supabase.auth.getUserIdentities()` → `{ identities: [{ provider, identity_data, created_at, ... }] }`
- **Link**: `supabase.auth.linkIdentity({ provider, options: { redirectTo: '/auth/callback' } })` — kicks off an OAuth round-trip identical to fresh sign-in. On return, the new identity is attached to the existing `user_id`. Before the redirect the card stashes the provider under `oauth_link_provider` in `sessionStorage` (`OAUTH_LINK_STASH_KEY`, `lib/core/auth_redirect_error.ts`), which is how the callback tells a link from a sign-in: a link returns to `/settings/account#sign-in-methods`, refused or not, instead of `/dashboard`. An OAuth sign-in button clears a stale marker an abandoned link left behind.
- **Unlink**: `supabase.auth.unlinkIdentity(identity)`. Supabase blocks unlinking the last remaining identity; the UI also disables the button client-side with a "you need at least one" tooltip.

### Supabase prerequisites

Identity linking is **opt-in** in Supabase. If `linkIdentity()` returns `manual_linking_disabled`, flip on **Auth → Settings → Allow manual linking** in the dashboard, or set `enable_manual_linking = true` under `[auth]` in `apps/backend/supabase/config.toml` for local. Without this flag the link buttons surface the error inline; nothing else breaks.

### UI

`apps/web/src/routes/settings/account/+page.svelte`:

- Brand-true SVG icons for Google (4-colour G) and Apple (white-on-black wordmark), reused from `/login`
- Provider rows show provider label + email from `identity_data` + linked-on date
- Per-provider unlink button, disabled when only one identity remains
- A refused link's reason, above the identity list (see below)

### Refused OAuth redirects

GoTrue refuses an OAuth sign-in or an identity link by redirecting to `/auth/callback` with `error`, `error_code` and `error_description` instead of a `code` — in the query for PKCE, in the fragment for the implicit flow. supabase-js's own URL detection keeps an existing session through such a refusal, so the callback used to fail the exchange, find the runner's still-valid session, call it success and navigate on: a refused link was a silent redirect. The callback now parses the refusal first (`authRedirectError`, query overriding fragment per key, as supabase-js does), strips it from the address bar, and never exchanges or consults the session for success:

- **A link** (the `oauth_link_provider` marker is present and a session exists): the refusal is handed to the account page under `oauth_link_refusal` and shown in the Sign-in methods card, read once. The message is chosen by code (`lib/core/link_refusal_message.ts`, the code strings from `@supabase/auth-js` `lib/error-codes.d.ts`):
  - `identity_already_exists` → `settingsAccount.linkIdentityTaken`: that Google / Apple account already signs in to a different Threkir account; to link it, sign in with it, take a **Download full backup** there, **Delete Account**, then sign back in here and link again. The provider and the two button labels are interpolated, so the steps name what the page actually shows.
  - `identity_not_found` → `settingsAccount.linkIdentityNotFound`; `single_identity_not_deletable` → `settingsAccount.needOneMethod`; `manual_linking_disabled` → `settingsAccount.linkingDisabled`.
  - anything else → `settingsAccount.linkFailed` with GoTrue's description.
- **A sign-in** (no marker, or no session): the callback shows `authCallback.failed` with the description and the Back to login link.
- **An expired email link** (`error_code=otp_expired`, or a `verifyOtp` that fails with it): the callback shows `login.errorLinkExpired` ("That link has expired or was already used. Request a new one to continue.") instead of GoTrue's own text, with the same Back to login link. The classification is the `linkExpired` kind in `lib/core/auth_errors.ts`, mirrored by mobile's `auth_error.dart`. On mobile, supabase_flutter delivers the same refusal as an error on `onAuthStateChange`. The app root's listener shows it as a top banner through `showAuthStreamError` (`lib/auth_stream_error.dart`), and every other subscriber handles the error rather than letting it reach `PlatformDispatcher.onError` as a fatal crash (decisions § 2243). Pinned by `tests-e2e/auth/expired-email-link.spec.ts`, `test/auth_stream_error_test.dart` and `packages/api_client/test/auth_user_changes_test.dart`.

There is no automatic fix for `identity_already_exists`: the identity belongs to another user, and moving it would leave that account's runs behind a login nobody can use (decisions § 2119). Pinned by `lib/core/auth_redirect_error.test.ts` and `tests-e2e/auth/oauth-redirect-refusal.spec.ts`.

---

## Threkir as an OAuth server: the consent screen (issue #1650)

Supabase Auth's OAuth 2.1 server (`[auth.oauth_server]` in `config.toml`) lets an outside app such as Claude's connector sign a runner in. Its authorize endpoint sends the browser to `/oauth/consent?authorization_id=…` (`authorization_url_path`), which the web app serves (decisions § 3032):

- **Sign-in first.** The route is not anon-allowed, so the root layout's guard sends a signed-out visitor to `/login?return_to=/oauth/consent?authorization_id=…` and the request survives the sign-in. A session that still owes the consent or onboarding gate goes through it first: each gate redirect carries the page as `return_to` (`gateUrl` in `lib/core/post_auth_route.ts`, validated by `safeReturnTo`), and `/auth/confirm-age` and `/onboarding` hand it back once passed (`gateReturnTarget`), so a runner who signs up from Claude lands back on the request. `tests-e2e/settings/oauth-consent.spec.ts` walks a brand-new account through both gates back to the request, and checks that neither gate follows an off-site `return_to`.
- **Adults only.** Before it offers Allow, the page asks `connector_age_state()` (decisions § 3114). An account whose birth date is under 18, or with no age confirmation, sees why and one button back to the app, which denies the request. A failed check offers no Allow either. The database refuses such an account's token by itself, so skipping the page gains nothing.
- **What it shows.** `getAuthorizationDetails` (supabase-js, the runner's own session, never the service key) gives the client's name and registered `redirect_uri`. Dynamic registration is open, so the name is whatever the registrant typed: the page shows the host it will return to beside it, and checks a name that claims a known brand against that host (`checkNameHost`, `lib/oauth/consent.ts`; [the rules](#which-apps-can-sign-in)). The access is described in plain words because Auth refuses custom scopes such as `training:read` (supabase/auth#2977), so every grant carries the same access and the screen names all of it, under a heading of "{name} wants to read your training": what it can read (run summaries, weekly totals, plan, races, PRs, follow-along sessions), what it can change, and what it cannot (GPS tracks, heart rate, Apple Health / Health Connect data, and changing, adding or deleting anything not listed under "It can change", `oauthConsent.cannotChange`, so a new write adds its own line without rewording that one). The one access description is `TRAINING_READ` in `lib/oauth/consent.ts`, an `AccessLine` with `can`, `change` and `cannot` lists.
- **The "It can change" lines.** Each is shown whatever its flag says, for the food log line's reason below: Auth does not ask again when a flag flips, so a runner who connects while writes are off has already been told they may come.
  - `oauthConsent.changeSessionPlans`: only once Threkir switches it on, the runner's own personal session plans, which a connected app can create, edit and delete; club plans stay as they are. The connector's `create_session_plan`, `update_session_plan` and `delete_session_plan` tools are behind the off-by-default `mcp_plan_write` flag in `private.feature_flags` and write only a plan the caller authored outside any club (decisions § 3042).
  - `oauthConsent.changeFoodLog`: only once Threkir switches it on and only with health-data consent, adding food log entries (one meal a call) and changing or deleting entries the connector itself logged in the last 30 days, never one the runner logged (decisions § 3109). `log_food`, `update_food_entry` and `delete_food_entry` are registered only while both `mcp_food_write` and the read's `mcp_food_log` flag are on, and refuse a runner without health-data consent (decisions § 3044). A `request_id` that logged a meal stays used for 30 days after the meal is deleted, and a food name that mentions heart rate is null in what a change or a delete returns, as in the list (decisions § 3368).
  - `oauthConsent.canMore` (badges, streaks and challenges) and `oauthConsent.canMoreHealth` (readiness and training load scores, with health-data consent): built behind `mcp_training_load_read` as `list_badges_and_streaks`, `list_challenges` and `get_training_load`, and off (decisions § 3203). `canMore` also names the runner's saved routes, by name and distance and never the map: built behind `mcp_saved_routes` as `list_saved_routes`, and off (decisions § 3218). A route comes back as its id, name and distance and nothing else, as this line and the Privacy Policy say. `canMore` also names the runner's units, first day of the week and default activity: built behind `mcp_settings` as `list_settings`, five settings and no other, and off (decisions § 3269). `canMoreHealth` also names saved meals and recipes: built behind `mcp_saved_meals` as `list_saved_meals`, and off (decisions § 3228). `canMoreHealth` also names the nutrition plan: built behind `mcp_food_log` as `get_nutrition_plan`, and off (decisions § 3285). The guard names no switch for the other reads of either line (`moreReads`, `moreHealthReads`), so both keep "only once Threkir switches it on".
  - `oauthConsent.changeGymRoutines`: only once Threkir switches it on (`mcp_gym_write`, decisions § 3118), creating gym routines with their exercises, sets, reps and loads, and deleting the ones it created; never the runner's own routines. `oauthConsent.canGym` names the gym log reads.
  - `oauthConsent.changeTraining`: only once Threkir switches it on, logging a run the runner says they did (no GPS or heart rate) and changing planned workouts (drafted and checked first, undoable, § 3113). `log_manual_run` and the plan change tools are behind `mcp_training_write`; a logged run is saved with the runner's default visibility, as every run-creation path does (decisions § 3045). `undo_manual_run` takes back a run the same app logged while nothing on it has changed; the line named that from page version 4 on, so an app approved on an older page must be approved again before it can (decisions § 3384). The run, gym workout and session reads carry `can_undo`, true for what this app logged and could take back now; the page does not name it, because it tells an app only about its own writes, which the undo it was approved for answers already (decisions § 3387).
  - `oauthConsent.changeGymWorkouts`: only once Threkir switches it on (`mcp_gym_log_write`, decisions § 3201), logging a gym workout the runner says they did, private, and removing one it logged that is unchanged since. The line also names a finished follow-along session: `log_session` logs one done from the runner's own session plan behind the same switch, and `undo_gym_workout` takes it back (decisions § 3283), so the switch turns both on together.
  - `oauthConsent.changePlanUpkeep`: only once Threkir switches it on (`mcp_plan_upkeep`, decisions § 3219), marking a planned workout done or not done, and pausing, resuming, renaming or ending the runner's own plan; it cannot delete one. Each writes what the app's own button writes. A run is unlinked, a skip cleared, or weeks moved by a resume only after the runner has agreed to that, and an end only as `completed` or `abandoned`, whichever they chose. The line also names a plan's races and goal time, which are drafted behind `mcp_race_write` and saved behind `mcp_training_write` (decisions § 3229), so it keeps its "only once" until all three switches are on; `connector_wording_guard.test.ts` holds it to that.
  - `oauthConsent.changeNutrition`: adding water is built behind `mcp_water_write` as `add_water` and `correct_added_water`, and off (decisions § 3227). Logging a saved meal or recipe is `log_saved_meal`, off behind `mcp_saved_meals` and only while the food log's two flags are on as well (decisions § 3228). Changing a saved meal or a day's water total is only asked for, at the "Add, edit and delete" level (decisions § 3235). The nutrition plan the line also names is `get_nutrition_plan` and `set_nutrition_plan`, built behind `mcp_food_log` and `mcp_food_write` with the save-only `log_body_weight` (decisions § 3285); the line still covers three switches. The Privacy Policy gives each its own item (`ai-connector-writes-water`, `-saved-meals`, `-nutrition-plan`) and `connector_wording_guard.test.ts` names each one's switches (`water`, `savedMealLog`, `nutritionPlan`), so one item can lose its "only once" alone. The consent line itself is one sentence until the next page version, because splitting it changes what the page lists; until then it keeps its condition while any of the three is off (decisions § 3551).
  - `oauthConsent.changeBodyWeight` and `changeGear`, and the read line `canRunNotes`: named before they were built (issue #1684, decisions § 3157), so the notice period can run first. `changeGear` and the shoes-and-bikes part of `canMore` have their tools behind `mcp_gear`, off (decisions § 3198). `changeBodyWeight` is `log_body_weight`, which saves a weight the runner states and never reads one back; it has no flag of its own and is offered only while `mcp_food_log` and `mcp_food_write` are both on (decisions § 3285). `canRunNotes` is also each app's own choice, below.
- **An app gets only what its page listed.** Pressing Allow records `CONSENT_PAGE_VERSION` (`lib/oauth/consent.ts`) for that app, through `record_connector_consent()` in the runner's own session, after Auth holds the approval and before the browser leaves with the code; an app approved before records it again when the runner allows it again. Deny records nothing. The database checks the version on every read and write, and an app with none on record gets what the first published page listed (decisions § 3189). A record that fails twice does not block the connection, which then has the first page's access. Once a web release has shown the lines, changing what they say means a new version, here and in `private.mcp_newest_consent_page()`; `consent.test.ts` pins a digest of the English lines to the version and compares the two numbers.
- **Editing and deleting what the runner entered is not part of a grant.** `oauthConsent.cannotEditOwn` says so under "It cannot see or do", and that the runner can allow it per app, when connecting or later in Settings, only once Threkir switches it on (decisions § 3157). The first built are `rename_route` and `link_run_to_route` (decisions § 3218); both ask `private.mcp_require_level('edit')`, so an app needs the "Add, edit and delete" level (decisions § 3216). `connector_wording_guard.test.ts` fails when a line for an ability that is not on for everyone loses its "only once Threkir switches it on", in any language, or when a new write line names no switch.
- **Reading run titles and notes is each app's own choice (issue #1684 P4.1b, decisions § 3551).** A note can hold health details, so no app reads titles or notes until the runner turns that on for it, whatever its level. `ConnectorRunNotesChoice.svelte` is one checkbox with one sentence under it (`connectedApps.runNotesLabel`, `runNotesHint`), on the consent screen for an app asking for the first time and per app on the Connected apps card. `list_connector_run_notes()` answers which connections have it on; `0A000` or a function the backend does not have yet reads as "no choice to show" (`readConnectorRunNotes()`), and only a `true` counts as on.
  - On the consent screen the box is never ticked for the runner, so connecting again does not turn it on. Allow saves it after the level (`connectAtLevel()`, `set_connector_run_notes()`): ticked saves on; empty writes nothing, except for an app that had it on, which is turned off because off is what the page showed (`runNotesToSave()`). A save that fails revokes the approval and the page says the app was not connected (`notesNotSaved`); if the revoke fails twice it says so and where to remove the app (`notesNotUndone`). An unsaved choice is off, so nothing has to be in the database before Auth is asked. An app approved before gets no box, as it gets no picker.
  - On the card the box saves to every connection behind the app name and says what it did. It is shown ticked when any connection may read, so the card never shows less than the app can reach and one click stops them all; a line says when only some may. A save that fails says so and asks the database what holds now. A list that cannot be read says so with a retry and shows no box; the level and Remove access do not wait on it.
  - The line `oauthConsent.canRunNotes` under "It can see" is unchanged, because changing a listed line means a new page version; the checkbox carries the rest. It keeps "only once Threkir switches it on", as do the hint, the Privacy Policy item and the help guide, until the guard's `runNotes` names a switch that is on for everyone.
- **How much each app may change (issue #1684 P3.2, decisions § 3216).** Read only, Add new things, or Add, edit and delete: `ConnectorLevelPicker.svelte`, on the consent screen for an app asking for the first time and per app on the Connected apps card. Shown only while `connected_app_levels` is on for the runner; `list_connector_levels()` answers `0A000` otherwise and `readConnectorLevels()` reads that as "no choice to show". An app approved before is shown the level it is at now, which the page does not change: `connector_request_app_level()` answers for the app behind that request alone, and when it can't be read the page says so (`oauthConsent.levelUnread`) with a retry, never a level (`requestAppLevel`, decisions § 3543).
  - The consent screen selects Add new things, or Read only for an app already made read-only, and never Add, edit and delete. Allow holds the choice first when it is Read only, approves, records the page, saves the level, then leaves (`connectAtLevel()`). If the level is not saved the approval is revoked, the one-time code is dropped, and the page says the app was not connected; if the revoke fails twice it says so and where to remove the app. An app approved before gets no picker, because the page learns the asking app's name and not its id; the screen shows the level the database gives when every connected app is at the same one, and no level otherwise.
  - "Read only" is in the database before Auth is asked to approve: `hold_connector_read_only()` finds the app from the runner's own waiting request and stores the level, and if it can't, nothing is approved. So a page closed or reloaded at any point after Allow leaves the app at read-only or not connected, whichever browser asks next (decisions § 3236). The other two choices need no such step, because an app with no level saved is at Add new things.
  - On the card, "Add, edit and delete" asks first (`ConfirmDialog`, the phone's words). The other two do not.
  - The card shows one choice per app name and saves it to every connection behind it. Connections set differently show nothing selected and a line saying so.
  - An app approved on an older page says it can see and change less than the list, and how to connect it again. Add, edit and delete cannot be chosen until every connection of that app is on a page that offered it (`EDIT_LEVEL_PAGE`, `private.connector_edit_page()`).
  - The three labels and their hints are part of the page's text, so the digest in `consent.test.ts` covers them.
- **The plan line.** `oauthConsent.canPlan` names the plan's past and upcoming workouts with their steps and notes, how each was completed, and who wrote the plan, and says a note that mentions heart rate is held back: `mcp_plan_workouts()` withholds it in the database whatever the runner's health-data consent, because the screen's `cannotHeartRate` line promises the assistant never sees heart rate (decisions § 3105).
- **The check-in line.** `oauthConsent.canSessionCheckin` reads "Only if you've given health-data consent: the check-in score (0 to 10) you gave before a follow-along session, with its question". A pre-session pain or readiness score is health data, so `mcp_session_workouts()` returns it only while `has_health_data_consent()` holds, and `list_workout_sessions` / `get_workout_session` carry it only then (decisions § 3041).
- **The food log line.** The list ends with a line worded as conditional on health-data consent ("Only if you've given health-data consent: your food log …", `oauthConsent.canFoodLog`, in every locale), because the food log is special-category health data. The line also names the daily nutrition targets and the weight, height, age and sex behind them, which `get_nutrition_targets` reads behind the same flag and consent (decisions § 3109). The connector's `list_food_log` tool, and the `mcp_connector` role's read of `food_log` itself, are behind one off-by-default feature flag (`mcp_food_log` in `private.feature_flags`) and, even on, read nothing for a runner without health-data consent; the line is shown whatever the flag says, because Auth does not ask again when the flag flips later, so a runner who connects while the tool is off has already been told it may come (decisions § 3038). An app approved on a page without the current line does not get it.
- **"Only once Threkir switches it on" can mean testers first.** The switch behind each of those lines is off, on for testers (accounts in `app_admins`) or on for everyone, and the database answers for the account in the token (`private.feature_flag_on_for()`, decisions § 3158). The consent screen shows everyone the same lines and never says which state a switch is in.
- **What a connected app deletes.** While the `recently_deleted` flag is on for the runner, `delete_session_plan`, `delete_food_entry`, `delete_gym_routine` and `undo_gym_workout` put the item (and `undo_manual_run` its run, while the `recently_deleted_runs` flag is on too) in Recently deleted, whole, for 28 days; off, they delete for good. The refusals are the same either way. A run or gym workout the runner restored from there can no longer be taken back by the app that logged it: the restore says they want it (decisions § 3384). Each reply carries `restorable_until` (null when it is gone for good), because the switch is per runner and the tool descriptions promise neither. Only the runner can list, restore or delete for good what is there: the connector role runs none of those functions (migration `20280425100000`, decisions § 3215).
- **What a connected app may ask to change.** Behind `mcp_own_data_write`, an app the runner lets edit can ask to edit or delete one gym workout the runner logged (`request_gym_workout_edit`, `request_gym_workout_delete`), to set a day's water total (`request_water_total`, which also needs `mcp_water_write` and `mcp_food_log`) to change a saved meal or recipe (`request_saved_meal_edit`, which also needs `mcp_saved_meals`) or delete one (`request_saved_meal_delete`, the same switches; approved, it goes to Recently deleted with its foods, where the runner's undo restores it; refused while `recently_deleted` is off; migration `20280728100000`, decisions § 3562), to correct or delete a food log entry the runner logged (`request_food_entry_edit`, `request_food_entry_delete`, which also need `mcp_food_write`, `mcp_food_log` and health-data consent, read on every call; decisions § 3284), or to change a run's title, notes, activity type or did-not-finish (`request_run_edit`; a run the phone changed meanwhile is left as the phone has it, and the app is never sent the title or notes; a title or note it sends that matches what the run holds is still shown to the runner, with "No change" beside it, so the card is never empty, decisions § 3248; for a run the runner typed in it can also ask to correct the distance, time or start, with a recorded or imported run, an impossible pace and an overlap with another activity refused, decisions § 3280), to delete one run (`request_run_delete`; once the runner approves, the run leaves their lists, totals and `public_runs` in that transaction and goes to Recently deleted, where their undo restores it; refused while `recently_deleted` or `recently_deleted_runs` is off, and at most 10 runs a day, migration `20280602100000`, decisions § 3281), or to change or delete a gym routine they made (`request_gym_routine_edit`, `request_gym_routine_delete`; one shared in the public library, a club's or one a club class follows is refused, decisions § 3282), or to change one of five display settings (`request_setting_change`, which also needs `mcp_settings`; decisions § 3269), and see what is still waiting (`list_waiting_changes`). Asking changes nothing: the request holds the exact values before and after, and only `answer_change_request()`, which refuses any token with a `client_id`, applies it, within 24 hours and only if the item is as it was and a workout would not overlap another. Removing the app, or lowering its level, closes what it has waiting. The runner can undo it with `undo_change_request()` until the item changes again, at most 28 days. The app is told which fields a request would change and never what they hold (migrations `20280430100000` and `20280507100000`, decisions §§ 3221, 3235).
- **Threkir's own question in the chat (built, off).** With the function's `MCP_QUESTION_STATE_KEY` set and `mcp_chat_question` on, `request_food_entry_edit` and `request_food_entry_delete` also show the runner the stored request as a form in the chat (`mcp/change_question.ts`). A yes or no there goes through the same approval as Waiting for you; a client that cannot show a form, a closed form or a late answer leaves the request waiting. The text the form shows is never in a reply. Both tools are labelled for it whether the switches are on or off: `destructiveHint: true`, and a description that says a change happens only after the runner approves, in the chat or in Threkir; `tool_hints_guard.test.ts` fails a tool named in `QUESTION_TOOLS` that says it only asks (decisions § 3568). Both switches are off; the other request tools still only wait ([connector_question_spike.md § Built, switched off](../testing/connector_question_spike.md#built-switched-off-how-mcp-asks), decisions § 3563).
- **What waits for the runner's answer.** `/settings/account/waiting` lists the changes connected apps ask to make to things the runner logged, with Approve and Refuse, and the ones already made, with Undo. It reads `list_change_requests` and answers through `answer_change_request` and `undo_change_request` (`lib/settings/change_requests_api.ts`); the token of a connected app runs none of the three. Home shows a card only while something waits, and the Account page a row while the `mcp_own_data_write` flag is on for the runner; `0A000` from the list hides both (decisions § 3222).
- **What the token can do.** The token Auth issues the client is signed like a first-party session, so two things narrow it. Auth's custom access token hook (`private.custom_access_token_hook`) gives any token carrying a `client_id` the role `mcp_connector`, so PostgREST, Storage and Realtime run it as a read-only role holding only the columns the connector's tools read, its own user's rows only while the grant's session lives (decisions § 3036); its only writes go through definer functions: the session plan writes above, `mcp_log_food`, `mcp_update_food_entry`, `mcp_delete_food_entry`, `mcp_log_manual_run`, `mcp_undo_manual_run`, `mcp_create_gym_routine`, `mcp_delete_gym_routine`, `mcp_log_gym_workout`, `mcp_undo_gym_workout`, `mcp_request_gym_workout_edit`, `mcp_request_gym_workout_delete`, `mcp_request_water_total` and `mcp_request_saved_meal_edit` (which store a request and change nothing), the plan upkeep functions (`mcp_mark_planned_workout`, `mcp_pause_training_plan`, `mcp_resume_training_plan`, `mcp_rename_training_plan`, `mcp_end_training_plan`), `mcp_log_saved_meal`, `mcp_add_water`, `mcp_correct_added_water`, `mcp_set_nutrition_plan`, `mcp_log_body_weight` (decisions § 3285), `mcp_rename_saved_route`, `mcp_link_run_to_route`, the gear functions (`mcp_add_gear`, `mcp_retire_gear`, `mcp_tag_run_gear`, decisions § 3198) and the plan change functions (`mcp_draft_plan_change`, `mcp_save_plan_change`, `mcp_undo_plan_change`), and the per-user tool-call ceiling, 30 a minute and 1000 a day (decisions § 3043). Realtime gives it no row: none of the tables it reads is published, and on every published table it holds only the key behind a restrictive `using (false)` policy, so no INSERT or UPDATE reaches it; a DELETE's key reaches every subscriber of a published table, this token and any signed-in session alike, a platform behaviour tracked separately (decisions § 3046). And every Edge Function but `mcp`, and every web server handler that reads a bearer, refuses it with 403 `connector_token_not_allowed`, so it cannot export data, delete the account or start a checkout (decisions § 3039). The hosted project must enable the hook before the OAuth server is turned on ([deployment.md](../ops/deployment.md)).
- **Answering.** Approve and Deny are one guarded pair (both disabled while either runs) and call `approveAuthorization` / `denyAuthorization` with `skipBrowserRedirect`, so the page follows the returned URL itself, and only to `https:` or loopback `http:`. An app must be confirmed each time it returns to an address, so an app approved before gets the same question, the same age check and the same warnings, a host line that says where Allow leads (`oauthConsent.sendsToIfAllowed`), and the page leaves only on Allow (`kind: 'confirm'` in `loadConsentRequest`, decisions § 3156). Auth's answer for such a request carries no app name, so the page asks `connector_request_app_name()`, which answers for the runner's own approved, unexpired and unused request and refuses every other id alike (decisions § 3405). If it can't be read, the page says it can't tell which app it is (`oauthConsent.unknownApp`). Deny there sends nothing and leaves the app connected, and the page says so. Allow reads the grant list again first (`checkBeforeLeaving`): if it changed since the page opened, or could not be read then, the request is refused and the runner starts again from the app; if it can't be read now, the page stays put with the network message and Allow can be pressed again. The extra click is rare: an app keeps its access through refresh tokens, and one that is added again usually registers as a new client, which is asked about anyway.
- **Failures.** Auth answers `oauth_authorization_not_found` for an unknown id, an expired request and a request made for another account alike, so they share one message; a request that can't be used again (already answered, or an approved one reloaded or returned to with Back, since Auth hands out its answer once), an ended session, a network failure and a refused redirect each have their own. Only the network and unclassified failures offer a retry.
- **Origin.** Auth's consent endpoint refuses a browser `Origin` that is not the Site URL or on the redirect allow-list, so every origin that serves the page (prod, preview) must be there, as for `/auth/callback`.
- **Revoking.** Settings, Integrations has a Connected apps card (`ConnectedAppsCard.svelte`) listing `listGrants` and removing one with `revokeGrant` behind a confirm dialog: there is no undo, since the client has to run its sign-in again. The MCP function checks every token against `GET /auth/v1/user`, so a removed grant stops at once.
- **What each tool is labelled as.** A connected app may use a tool's hints to decide whether to ask before running it. Claude's Auto mode, for one, still checks a tool marked destructive after the runner has chosen "Always allow". So `destructiveHint` is true on every connector tool that changes or deletes something, and a test holds each label to what the tool's SQL function writes (decisions § 3159, `mcp/test_tool_effects.ts`).
- **Wording for any assistant.** Nothing the runner or the connected assistant reads assumes which assistant it is (decisions § 3152). Where the app's own name is known it is shown: the consent screen, the Connected apps rows and their remove dialog, and the plan's "Made with {app}" lines all print the name the client registered. Where it is not known the text says "a connected app", or "an AI assistant" when it gives an example: the connector's tool titles, descriptions, notices and refusals, its reply fields (`made_by_connected_app`, `logged_by_connected_app`), the Connected apps card's own copy, the session plan "saved somewhere else" notice, the help guide's general sections and the Coach's prompt. Claude is named only where the text is about Claude: the help guide's set-up steps, the plugin under `integrations/claude/`, the legal pages' example and the Coach's own feature description. `supabase/functions/mcp/tool_text_guard.test.ts` reads everything `tools/list` and `initialize` serve with every tool flag on, every non-comment line of code in the function's folder, and every string in the SQL functions the connector calls and the functions those call, each as last defined by the migrations. It fails on an assistant's name (in the folder's code, outside an allowlist whose entries must each still match a line) and on selling words such as a paid tier, a price, a subscription or an upgrade (OpenAI's rules refuse a tool that sells). It matches a fixed list of names and words, so it does not judge other wording, and it does not read this page, the app's own copy or the help guide.

The route is robots-disallowed and classified in `lib/seo/route_registry.ts`. Pinned by `src/lib/oauth/consent.test.ts` and `tests-e2e/settings/oauth-consent.spec.ts`. Web only (decisions § 24): Auth sends the browser here whichever device started the connection, so the phone needs no consent screen. The phone has the Connected apps list too (Settings → Integrations, `ConnectedAppsSection`), making the same two Auth calls over HTTP (`GET` / `DELETE /auth/v1/user/oauth/grants`), since the Dart SDK has no wrapper for them (decisions § 3117). While the `connected_app_levels` switch is on, each row there also shows how much the app may change and opens a choice of three levels, read and set through `list_connector_levels` and `set_connector_level`. Raising to Add, edit and delete asks once more, naming the app; the row always shows the level the server returned; and an app approved on an older consent page says so. While the switch is off, or on a server without those functions, the section shows none of this.

Under each app's level the phone also has a switch for whether that app may read run titles and notes (issue #1684 P4.1b): off until the runner turns it on, with one sentence saying notes can hold health details. It reads `list_connector_run_notes` and saves through `set_connector_run_notes`, once per connection behind the row (`ConnectedAppRunNotesTile`, `appRunNotes` in `connected_apps.dart`). The switch moves only after the server has taken the change; a failed save leaves it where it was, says so and reads the choices again. A row with several connections reads as on when any of them is, says they differ, and one flip sets them all. When the list cannot be read (offline, or a server error) the row shows "Not available right now." with no switch, so it never reads as off, a Try again row follows, and the apps, their levels and Remove access carry on working. A server that answers `0A000` (switched off) or `PGRST202` (no such function yet) draws nothing about it, the same as the levels and the web. Pinned by `apps/mobile_android/test/connected_app_run_notes_test.dart` and `connected_apps_api_test.dart`.

### Which apps can sign in

What each app's own documentation says about how it reaches the connector (checked 2026-12-22, decisions § 3156). "Not documented" means the page does not say; nothing in the code is a guess.

| App | Calls the MCP server from | Browser `Origin` | Redirect address |
|---|---|---|---|
| Claude (web, desktop, phone) | Anthropic's servers | not documented | `https://claude.ai/api/mcp/auth_callback` ([authentication](https://claude.com/docs/connectors/building/authentication)) |
| ChatGPT | OpenAI's servers, from [published addresses](https://developers.openai.com/api/docs/guides/ip-addresses) | not documented; the [quickstart](https://developers.openai.com/plugins/build/app-quickstart) says the server connection needs no allowed-origins entry for its tunnel address | `https://chatgpt.com/connector/oauth/{callback_id}`, one per connection, or `https://chatgpt.com/connector_platform_oauth_redirect` when the authorization server sends `iss` ([authentication](https://developers.openai.com/plugins/build/auth)) |
| Grok app (grok.com) | ["Grok's servers"](https://docs.x.ai/grok/connectors/custom-mcp-tunneling) | not documented | not documented |
| Grok Bot | [published static addresses](https://docs.grok.com/grok-bot/mcp), so servers, not the reader's browser | not documented | not documented |
| Grok Build (xAI's coding app) | not documented | not documented | `https://www.cursor.com/agents/mcp/oauth/callback` and `http://localhost:8787/callback` ([MCP](https://docs.grok.com/build/agents-window/mcp)) |

- **The origin check is for browsers, not a sign-in.** The [MCP transport spec](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/streamable-http) requires a 403 for a present but invalid `Origin`. The `mcp` function lets a request with no `Origin` through to the token check, does the same for a listed one, and answers any other 403 before the token is read. An allowed origin with no token, or with a first-party session's token, is still a 401. The metadata document is public and skips the check.
- **No origin was added for ChatGPT or Grok.** ChatGPT, the Grok app and Grok Bot call from servers, and no source names a browser origin for any of them. The default stays `https://claude.ai` and `https://claude.com` (`DEFAULT_ALLOWED_ORIGINS` in `mcp/index.ts`). `MCP_ALLOWED_ORIGINS`, comma-separated, replaces the whole list; set but empty it allows no browser. If an app is ever refused with `origin_not_allowed`, read the origin off that request in the browser's network panel rather than guessing it: the function does not log it.
- **Nothing here lists redirect addresses.** Auth (v2.200.0 source) registers any `https` or custom-scheme address and loopback `http`, up to ten a client, then requires an exact match at authorize and again at the code exchange. The consent page is stricter: it follows `https` and loopback `http` only, so an app that returns to a custom scheme (`someapp://…`) gets the unsafe-redirect message. Every documented address above passes both.
- **Which ChatGPT address applies.** Auth v2.200.0 neither advertises nor sends `iss`, so ChatGPT uses the per-connection address. If a later Auth version adds `iss`, ChatGPT moves to the stable one by itself; dynamic registration carries either.
- **A borrowed brand name.** `checkNameHost` compares the name a client registered with the host it returns to, matching each listed host and its subdomains:
  - Threkir (`threkir.com`), Claude or Anthropic (`claude.ai`, `claude.com`, `anthropic.com`) and ChatGPT (`chatgpt.com`): anywhere else shows the red `oauthConsent.mismatch` warning, because their return addresses are all documented.
  - OpenAI without "ChatGPT" (`chatgpt.com`), Grok and xAI (`www.cursor.com`): anywhere else shows `oauthConsent.unconfirmed`, "Threkir can't confirm that {host} is {name}'s address. Only allow this if you just started connecting from {name} yourself." The Grok app and Grok Bot document no address, so "not Grok's address" could be false on the real app, and showing nothing would help an impostor. When xAI documents them, add the hosts and set `complete`.
  - The name is read as the eye reads it: case, spacing, accents, styled letters, characters that draw nothing, digits standing for letters and the common Cyrillic, Greek and stroked Latin lookalikes are folded, for every brand, and a word such as "Bot" joined to the name does not hide it. The name check is a help, not a guarantee; the address is always shown.
  - Ordinary names are left alone: "Philanthropic", "Claudette", "Claudel" and "Open Air", and Claude as part of a double given name or a town ("Jean-Claude", "Marie-Claude", "Saint-Claude") unless a word for an assistant follows ("Jean-Claude AI"). A person called Claude alone cannot be told from the app, so "Claude Dubois Coaching" does get the warning.
  - A loopback address is never judged: the code goes to a program on the runner's own computer, and any local program can use any port, so the name proves nothing there. The page shows the loopback host and the usual "Only allow this if you started connecting from" line.
- **Tests.** `connector_e2e.test.ts` signs in at each documented address (`APP_REDIRECTS`): registration, consent, exchange with PKCE, a tool call, and a refusal for any other address. `mcp/handler.test.ts` covers the origin rules and `lib/oauth/consent.test.ts` the page's redirect and brand-name rules, neither needing a stack. None of them is a real ChatGPT or Grok client.

---

## Login page

**Location:** `src/routes/login/+page.svelte`

Three sign-in methods, all hitting Supabase Auth:

1. **Continue with Google** — `startOAuthSignIn('google')` when `PUBLIC_GOOGLE_AUTH_ENABLED` is truthy; otherwise `showProviderSoon('login.googleSoon')` (the fail-closed "coming soon" notice)
2. **Continue with Apple** — `startOAuthSignIn('apple')` when `PUBLIC_APPLE_AUTH_ENABLED` is truthy; otherwise `showProviderSoon('login.appleSoon')`. Both providers share one handler because both CREATE an account on first sign-in, so both owe the sign-up gates and the consent stash
3. **Email + password** — toggles between sign-in and sign-up; both call `supabase.auth.*` directly

OAuth flows redirect to `/auth/callback`, which calls `auth.refreshSession()` and routes to `/dashboard`.

**In-app browsers (Facebook, Instagram, Threads, ...).** Google refuses OAuth inside an embedded webview (`403 disallowed_useragent`), and the social apps open a tapped link in exactly that. On mount, `/login` reads `navigator.userAgent` through `detectInAppBrowser` (`lib/core/in_app_browser.ts`, tokens and sources in its header: `FBAN`/`FBAV`/`FB_IAB`, `Instagram`, `Barcelona` for Threads, `LinkedInApp`, `musical_ly`/`BytedanceWebview`, `Twitter for`/`TwitterAndroid`, and Android's generic `; wv)`). When one matches and Google is enabled, the Google button is replaced by a note naming the app ("Google sign-in doesn't work inside the Facebook app's browser"), pointing at Apple (only when `PUBLIC_APPLE_AUTH_ENABLED` is on) or email, with a **Copy link** button. The copied link is `externalBrowserLink(location.href, firstTouch, app)`: the system browser opens it in a fresh tab with no referrer, so the tab's `signup_source` first touch is carried over as `utm_source` / `utm_medium` / `utm_campaign` (or `utm_source=<app>&utm_medium=in-app-browser` when the first touch was `direct`). If the clipboard write fails, the link appears in a read-only field to long-press. A bare iOS WKWebView with no app token is indistinguishable from Safari and keeps the normal button. Web only: the phone apps sign in natively, no Dart twin. Server markup (prerendered) keeps the plain button; the swap happens after hydration. [decisions.md § 2580](../architecture/decisions.md).

**Layout.** `/login` (sign-in, sign-up and the reset request), the three pages a new account walks through next — `/auth/reset`, `/auth/confirm-age`, `/auth/callback` — and `/onboarding` (with `wide`, for its choice grid) all mount `lib/components/auth/AuthShell.svelte`: a form card beside a fixed plum brand panel with the rendered terrain art, which collapses to a short band the card rides over on a phone. Each page still owns its `<main id="main-content" class="auth-card">` and passes it in as children (`shellless_landmark_guards` reads the landmark from the page source). `/login` passes the panel copy as a `panel` snippet; the `/auth/*` pages leave it out for a brand-only panel. The shell's motion plays once and ends — see [conventions § Web motion](../architecture/conventions.md#web-motion--the-resting-state-is-the-markups-own) and [decisions § 1626](../architecture/decisions.md). Pinned by `tests-e2e/auth/shell.spec.ts`.

The panel paints `--brand-ramp`, the one declaration the marketing hero paints too ([decisions.md § 1627](../architecture/decisions.md)), and every ink on it is measured at every stop under the panel's own veils in `gradient_foreground_guard.test.ts`. Its logo link is the page's only link home at every width, and it is never `aria-hidden`: hiding a focusable subtree leaves the link focusable but nameless (axe `aria-hidden-focus`, WCAG 4.1.2 + 2.4.3). `/login`'s panel opens on the landing page's eyebrow rather than repeating the card's own kicker. A separate brand canvas for `/login` alone, built on a parallel branch, was retired when the two met ([decisions.md § 1633](../architecture/decisions.md)); `shell.spec.ts` kept its screen-level assertions.

---

## Auth error surfacing

Supabase's raw `err.message` ("AuthApiException…", "Failed to fetch") is unlocalized developer jargon. Every rendered `error =` on `/login` routes through `classifyAuthError` + `authErrorMessageKey` in `lib/core/auth_errors.ts`, which maps the failure to one of `offline` / `invalidCredentials` / `rateLimited` / `emailExists` / `emailNotConfirmed` / `weakPassword` / `generic` and resolves the matching `login.error*` i18n key (every web locale). Classification is **structural** — it reads the error's `code` + `status` first (supabase-js `AuthApiError` carries both) and falls back to matching the message, so a plain `TypeError: Failed to fetch` classifies too. Mobile mirrors the branches in `apps/mobile_android/lib/auth_error.dart` (`classifyAuthError` / `friendlyAuthError`) — **keep the two in sync**.

**Unconfirmed email (issue #486).** A user who signs up but never clicks the confirmation link can't sign in. GoTrue signals this two ways: the dedicated `email_not_confirmed` code, **or** the OAuth-style `invalid_grant` error carrying the descriptive message `"Email not confirmed"`. The classifier checks the specific email-not-confirmed condition (code **or** message) **before** the generic `invalid_credentials`/`invalid_grant` branch — the ordering matters, because that branch also matches `invalid_grant`, so a message-only signal would otherwise fall through to a misleading "wrong password" banner. On this classification `/login` sets `resendFor` to the attempted email, which renders a **Resend confirmation email** button inside the error banner; clicking it calls `supabase.auth.resend({ type: 'signup', … })` and shows the privacy-preserving `login.confirmationResent` copy ("If that email is registered, we've sent a new confirmation link.") — deliberately non-committal so it isn't a user-enumeration oracle (matches the reset-request posture; see issue #454 on enumeration). Note local Supabase runs with `enable_confirmations = false`, so this path only fires against the hosted project — see "Email confirmation redirect" below.

Mapping pinned in `lib/core/auth_errors.test.ts` (incl. the `invalid_grant` + "Email not confirmed" ordering case); surfacing pinned in `tests-e2e/auth/email-not-confirmed.spec.ts` (intercepts the token endpoint, asserts the specific banner + resend button).

---

## Sign-up with confirmation pending

With confirmations ON (prod), `supabase.auth.signUp` resolves with a user and **no session** — there is nothing to navigate to until the mailed link is followed. `/login` used to answer that by setting the `login.checkEmail` banner and returning, which left the filled-in sign-up form mounted underneath it: on prod the page read as "nothing happened".

`showConfirmationPending(address)` in `login/+page.svelte` is now the single landing for that outcome. It sets the banner, flips `isSignUp` back to false (so the sign-in form is what's under the notice — the next thing this user does, after the mail, is sign in), clears both password fields while **keeping** the address, resets the age + ToS checkboxes (consent is affirmed per sign-up attempt, never carried across one), and `replaceState`s `?signup=1` off the URL so a refresh doesn't restore the form.

**Both callers must use it.** The other is the `emailExists` collapse below — a fresh sign-up and an already-registered address that differed in any observable way would put the account-existence oracle straight back. Mobile reaches the same end by another route: `sign_up_screen.dart` swaps the whole form for a dedicated check-your-email scaffold whose back button pops without a result, so its form state is discarded rather than reset.

Pinned in `tests-e2e/auth/signup-confirmation-pending.spec.ts` — two tests that intercept `/auth/v1/signup` with production's two shapes (the session-less user row, and the `user_already_exists` 422) and assert an identical resulting page. Local Supabase has `enable_confirmations = false`, so neither shape occurs here for real.

---

## Password confirmation

All three surfaces that **mint** a password — sign-up (`/login?signup=1`), reset (`/auth/reset`), and change-password (`/settings/account`) — take it in two fields and validate the pair through `checkPasswordPair` in `lib/core/auth_gates.ts` (change-password reaches it via `changePassword`, which runs the pair check first and then the current-password step-up below). Sign-in and the reset-*request* form don't mint a password and take one field / none. **If you add a fourth, route it through the same helper.**

On mobile the password-minting surfaces are sign-up (`sign_up_screen.dart`) and the change-password dialog on `settings_account_screen.dart` — there is no reset screen — and sign-up routes through the Dart twin `auth_gates.dart` (whose `minPasswordLength` re-exports `kPasswordMinLength` from `auth_validation.dart`). **The two helpers are a TS↔Dart parity pair: keep the rule in lockstep.**

The rule: at least `MIN_PASSWORD_LENGTH` (a re-export of `PASSWORD_MIN_LENGTH` from `auth_rules.ts` — 8, enforced server-side via `minimum_password_length` in `config.toml`, prod via the dashboard Auth settings), then exact equality. Length is reported first so two matching-but-too-short entries name the fixable problem. **Neither side is trimmed** — whitespace is a real password character and is exactly the typo class the confirmation catches.

**Why this exists.** Sign-up used to take the password in a single field. A typo there is silently baked into the account: GoTrue hashes what was typed, the confirmation email arrives and gets clicked, and the account is then unreachable by its owner. Nothing errors on either side — to the user it's indistinguishable from a forgotten password, and the only tell on our side is a **confirmed account whose `last_sign_in_at` stays null**. That signature cost a real user on 2026-07-16; if a support case looks like it, this is the first thing to check. The gap existed because sign-up and reset were written independently and only reset grew a confirmation, which is why both now share the one helper.

Contract pinned in `lib/core/auth_gates.test.ts` (precedence, exactness, the length boundary); wiring pinned in `tests-e2e/auth/signup-confirm-password.spec.ts` and `tests-e2e/settings/account.spec.ts`. The settings tests exercise the rejection branches only — a successful save there would rotate the shared fixture user's password out from under every other spec.

On mobile the contract is pinned in `test/auth_gates_test.dart` (17 mirror cases, one per web case) and the wiring in `test/sign_up_screen_test.dart`. Mobile has no e2e tier by design (`docs/testing/testing.md § What's not covered`), so the widget test is the wiring pin.

## Change password requires the current password (issue #381)

`/settings/account` used to call `supabase.auth.updateUser({ password })` straight off the ambient session. Every path that yields a live access token for a signed-in user — `localStorage` copied off an unlocked device, an XSS anywhere in the authenticated app, a debugging token pasted into a ticket — was therefore a **permanent account takeover**: the holder sets a new password, and the owner is locked out of their own account with no knowledge of the old one required (OWASP ASVS V2.1.14 / CWE-620). The `password_changed_notification` mail is detection after the fact, not prevention.

The section now takes a **Current Password** field and proves it before the write. The rule lives in `lib/core/password_change.ts` (`changePassword`), which the page drives with two injected effects so the ordering and the fail-closed posture are unit-testable:

1. `checkPasswordPair(new, confirm)` — the same local check as every other minting surface, run first so a typo in the new field never burns a sign-in attempt against GoTrue's rate limit.
2. A non-empty current password (`current_missing`).
3. `verifyCurrentPassword` → `supabase.auth.signInWithPassword({ email, password: current })`. **Only an error-free response counts as proof.** A rejection, a thrown network error, and a session carrying no email all resolve the same way: `current_invalid`, and `updateUser` is never reached.
4. `updateUser({ password })`.

`/auth/reset` deliberately does **not** come through here. That flow is already gated by a single-use recovery token mailed to the address on file — the same proof, by another route — and adding a current-password field there would break the one flow a user reaches *because* they don't know their password.

**Accounts with no password.** A Google / Apple signup has nothing to prove, and there is no client-side signal that reliably says so (GoTrue does not add an `email` identity when an OAuth account later sets a password, so inferring from `getUserIdentities()` would fail *open* for exactly those accounts). Rather than guess, the section carries an **Email me a reset link** button — `resetPasswordForEmail(auth.user.email)` → `/auth/reset`. Possession of the mailbox is the alternative proof, and unlike the session it isn't something the token holder has. That keeps the documented "set a password so you can sign in on the Wear OS watch app" path working without an exception in the step-up.

Contract pinned in `lib/core/password_change.test.ts` (7 cases: the happy path, wrong password, empty current, a verifier that throws, pair-check precedence over the network call, the length/mismatch precedence, and a failed update). Wiring pinned in `tests-e2e/settings/account.spec.ts` (`change password — step-up + validation`), which additionally aborts `PUT /auth/v1/user` so a regression can't rotate the shared fixture user's password out from under every other spec.

**Mobile still has the hole.** `settings_account_screen.dart`'s change-password dialog calls `ApiClient.updatePassword` (→ `updateUser`) off the ambient session with no current-password field, exactly as web did. Web is canonical (§24) so the rule landed here first; porting `changePassword` to Dart — at which point `password_change.ts` becomes a parity pair — is tracked in [`followups.md § Mobile`](../product/followups.md). Until then it is web-only and `auth_gates` remains the only shared half.

## Change email

A signed-in user can migrate their account to a new address from `/settings/account` (issue #245) — the escape hatch for someone who has lost access to their sign-up mailbox and would otherwise have to delete + re-register, losing all history. The email field stays read-only; a **Change email** affordance reveals a new-address input that calls `supabase.auth.updateUser({ email }, { emailRedirectTo: ${origin}/auth/callback })`. This starts GoTrue's **secure email change**: a confirmation link goes to **both** the current and the new address, and `auth.user.email` does not flip until both are followed. Because the SDK writes its returned user back into the session store, the "old address" shown in the pending note is **snapshotted at request time** (`pendingOldEmail`), not read back off the store. The UI validates the new address client-side first (loose `<input type="email">`-shape check, must differ from the current one — the server stays the authority) and, on a successful request, collapses the editor and shows a persistent **confirmation-pending** banner naming both inboxes.

The confirmation mails themselves are rendered by the `auth-email` Edge Function's `email_change` (to the new address) + `email_change_current` (to the current address) catalogue keys — present in all six locales, with the secure double-send fan-out handled by `planSends` in `functions/auth-email/lib.ts`. No backend change was needed for #245; the templates already existed.

Wiring pinned in `tests-e2e/settings/account.spec.ts` (`change email — request path`): the reject branch (unchanged/invalid address, no request fired) and the request branch (PUT `/auth/v1/user` **stubbed** so USER_A's real address isn't rotated out from under the other specs, then asserting the pending state).

**Mobile** mirrors this: a **Change email** tile on `settings_account_screen.dart` opens a dialog with the same validation → `ApiClient.updateEmail(newEmail)` (`updateUser` with `emailRedirectTo: kAuthDeepLinkRedirect`) → a persistent pending note on the tile subtitle. Pinned in `test/settings_account_email_test.dart`. The `looksLikeEmail` shape check reuses `auth_validation.dart`.

## Password visibility toggle

Every obscured web password field carries a show/hide eye toggle — the password that mints an account shouldn't be typed blind. The toggle is a shared `components/PasswordInput.svelte` (issue #487, extending the original `/login`-only #225 work): `/login` sign-in + sign-up (password + confirm), `/auth/reset` (new + confirm), and the `/settings/account` change-password fields all use it. It flips the input between `type='password'` and `type='text'`, carries a state-tracking localized `aria-label` (`login.showPassword` / `login.hidePassword` in every web locale) plus `aria-pressed`, and exposes a `toggleDisabled` prop the `/login` form binds to `!hydrated` — a pre-hydration click would silently do nothing, same treatment as the submit button. Wiring pinned in `tests-e2e/auth/password-visibility.spec.ts` (`/login` sign-in + sign-up independence, and the `/settings/account` change-password field).

On mobile every obscured field routes through `widgets/password_field.dart` (`PasswordField`) — sign-up (password + confirm), sign-in, and the settings change-password dialog — with the `authShowPassword` / `authHidePassword` ARB keys as the toggle's tooltip / a11y label. Pinned in `test/password_field_test.dart` plus the independent-toggles case in `test/sign_up_screen_test.dart`.

---

## Email confirmation redirect (signup gap)

Every auth flow that mails a link passes an explicit `emailRedirectTo` / `redirectTo` **except signup**:

| Flow | redirect passed | source |
|---|---|---|
| OAuth (Google/Apple) | `${origin}/auth/callback` | `stores/auth.svelte.ts` |
| Password reset | `${origin}/auth/reset` | `login/+page.svelte` (`resetPasswordForEmail`) |
| Email change | `${origin}/auth/callback` | `settings/account/+page.svelte` |
| **Signup confirmation** | **none** | `login/+page.svelte` (`supabase.auth.signUp`) |
| **Signup (mobile)** | **none** | `packages/api_client/lib/src/api_client.dart` |

When the client sends no redirect, GoTrue falls back to the hosted project's **Site URL** for the confirmation link's landing. On a project whose Site URL is still the Supabase default (`http://localhost:3000`), the confirmation email redirects to `http://localhost:3000/?code=<pkce>` — wrong host, and the app **root** rather than `/auth/callback`.

**Why this is invisible locally / in CI:** `apps/backend/supabase/config.toml` sets `enable_confirmations = false`, so local signup sends no confirmation email at all — the confirm-email redirect path only exists on the hosted project (confirmations ON). Reset-password *does* mail locally and *does* pass a redirect, so it works; the signup gap surfaces only in production.

**Why landing on `/auth/callback` matters (not cosmetic):** the callback page (`auth/callback/+page.svelte`) redeems the emailed token hash (or, for OAuth, exchanges the PKCE code), then replays an OAuth sign-up's age/terms stamps via `confirm_age_and_terms` and runs the GDPR Art 8 consent gate. A password sign-up has no session until confirmation, so it cannot call the RPC. Instead it sends the stamps (and the locale's unit) in the sign-up `data`, and a trigger on `auth.users` (`private.stamp_signup_consent()`, migration `20271023000001`, #1229; behind the `signup_consent_from_metadata` row in `private.feature_flags`, off in prod until the sign-off in [deployment.md](../ops/deployment.md)) writes them to `user_profiles` when `email_confirmed_at` is first set. That happens wherever the link is opened, so an email sign-up is not asked again. A confirmation that lands on `/` (root) skips the callback's gate check; `detectSessionInUrl` may still exchange the code, and the root layout's hydration check is then the backstop.

**The link itself is device-independent (decisions §1618).** The `auth-email` Edge Function does not mail GoTrue's `/auth/v1/verify?token=…` hop for a web landing. That hop confirms the token and then hands the session back as a PKCE `?code=`, exchangeable only by the browser that started the flow — which is never the one the mail is opened in (iOS Mail's in-app browser, webmail in a second browser, another device). It mailed a confirmed account a "PKCE code verifier not found in storage" dead end. The link is now `{redirect_to}?token_hash=…&type=…` and the landing redeems it with `verifyOtp`, which needs no verifier; the landing then replaces the one-time hash out of the address bar with `replaceState` from `$app/navigation` (the history API directly would leave SvelteKit's router on the URL that carried it). `/auth/callback` keeps `exchangeCodeForSession` for OAuth (one browser start to finish), and the mobile custom-scheme deep link keeps the verify hop for the same reason — see `buildActionUrl` in `functions/auth-email/lib.ts`.

**A complete fix is three parts:**
1. **Code — the redirect (shipped)** — web `signUp` sends `emailRedirectTo: ${origin}/auth/callback`. Mobile `signUp` (`packages/api_client`) sends the custom-scheme deep link `com.threkir.app://login-callback` (`ApiClient.kAuthDeepLinkRedirect`), registered as an Android intent-filter (`MainActivity`) + an iOS `CFBundleURLTypes` scheme; `supabase_flutter`'s `app_links` listener completes the PKCE session in-app. Mobile `sendPasswordResetEmail` sends `${WEB_BASE_URL}/auth/reset` (reset stays on web — mobile hosts no reset form).
2. **Code — the fail-closed guard (shipped, issue #363)** — see "A stray confirmation landing fails closed" below. The redirect above is a *request*; the allow-list decides whether GoTrue honours it, so the app can never assume it was honoured.
3. **Dashboard — a PRE-DEPLOY CHECKLIST ITEM, not a follow-up** — set Site URL to the prod origin and add every redirect target to the allow-list: `https://threkir.com/auth/callback`, `https://threkir.com/auth/reset`, and `com.threkir.app://login-callback` (+ preview origin). Verified at every release, not once at first setup — see Production setup below and [releasing.md § Before cutting a release](../ops/releasing.md#before-cutting-a-release).

---

## A stray confirmation landing fails closed (issue #363)

The redirect above is a request the hosted project can silently refuse: a Site URL still on the Supabase default, or an allow-list missing `/auth/callback`, lands the confirmation on the Site URL instead (`/?code=<pkce>`). `detectSessionInUrl` still exchanges the code there, so the user ends up **signed in** while the `confirm_age_and_terms()` retry and the Art 8 gate never ran — `age_confirmed_at` / `terms_accepted_at` stay null on a live account. A dashboard setting must not be able to drop a consent stamp silently, so the app defends itself in code (`lib/core/auth_confirmation.ts`):

- **`strayConfirmationTarget(pathname, search, hash)`** — a `token_hash` or a PKCE `?code=` (or an implicit-flow `#access_token=`) arriving on any route that does **not** own one is routed to `/auth/callback` with the query and hash carried through, so the callback still runs the redemption + stamp retry + gate. Three routes own their own code and are exempt: `/auth/callback`, `/auth/reset` (password recovery), and `/settings/integrations` (the Strava OAuth return). `+layout.svelte` snapshots the URL **during hydration**, before supabase-js' async bootstrap can consume the code and rewrite the address bar, so the hop happens even when that exchange wins the race.
- **`verifyConsentStamped(readProfile)`** — the fail-closed profile check the callback already ran, extracted so `/login` can run it too. Every ambiguity (missing row, null stamp, failed read, thrown error) returns `needs-consent` → `/auth/confirm-age`; `confirm_age_and_terms()` is idempotent, so an already-consented user pays at most one extra click. `/login`'s sign-up path needs it because with `enable_confirmations = false` a session is issued immediately — there is no callback hop on which a silently-failed stamp RPC would be retried.

- **`emailOtpLink(search)`** — reads the `token_hash` + `type` pair off an auth-email landing and rejects a `type` outside GoTrue's email set. Used by `/auth/callback` and `/auth/reset` to pick the `verifyOtp` branch over the PKCE one.

Pinned by `lib/core/auth_confirmation.test.ts` (24 unit tests) + `tests-e2e/auth/stray-confirmation-landing.spec.ts`. Decisions §279.

## Every session meets the consent gate, not just the sign-in hop (issue #1065)

The redirects above fire only on the sign-in hop — `/auth/callback` and `/login`'s sign-up branch. An account that reaches the app any other way kept a live session with no recorded consent: a tab closed on `/auth/confirm-age`, a password sign-in for an account whose stamp never ran, or an Apple / Google sign-in from a client that never asked. So the root layout carries a **consent gate** ahead of the onboarding gate: `auth.user.consent_recorded` (both `age_confirmed_at` and `terms_accepted_at` present, `consentRecorded()` in `lib/core/auth_confirmation.ts`) is computed on every profile hydration, and when it is false any route outside the anon-allowed set redirects to `/auth/confirm-age`. The legal pages stay reachable so the terms can be read before they are accepted, and the onboarding gate waits until consent is recorded. `/auth/confirm-age` re-hydrates the auth store after stamping, so the gate does not bounce the user straight back.

Mobile carries the same gate: `HomeScreen` pushes `ConfirmAgeScreen` (the twin of `/auth/confirm-age` — two checkboxes, Continue, or Sign out; the back gesture cannot dismiss it) whenever the signed-in profile records no consent, before the setup wizard. The sign-up screen's Apple / Google buttons collect the affirmation before the tap, so they pass `affirmedAgeAndTerms: true` and `ApiClient` stamps it inside the sign-in call; the gate awaits `ApiClient.consentStampSettled` before reading, so it never re-asks someone who just answered. An email sign-up is stamped by the `auth.users` confirmation trigger from the sign-up `data` (#1229), so its first sign-in after confirming does not meet the gate either; `ApiClient.signUp` calls the RPC itself only when sign-up returned a session.

Pinned by `tests-e2e/auth/consent-gate.spec.ts` (web), `test/home_screen_test.dart` + `test/confirm_age_screen_test.dart` (mobile). Decisions §1758.

---

## Post-auth routing: no app page paints before the gates resolve

Both layout gates (consent, then onboarding) can only decide once the profile has hydrated, and `auth.loading` turns false as soon as the session is known, a round-trip before that. A brand-new account signing in therefore used to land on `/dashboard`, paint it inside the app shell, and only then bounce to `/onboarding`. Two pieces, both reading the pure `lib/core/post_auth_route.ts`, now close it:

- **The sign-in hops pick the destination.** `/login` (its post-sign-in `$effect` and both submit branches) and `/auth/callback` navigate to `postAuthDestination(auth.user, target)`, and the `/login` effect waits for the profile before it fires. The default landing (`/dashboard`) is diverted to `/auth/confirm-age` or `/onboarding` when the profile owes one (`pendingGate`); an explicit `return_to` is left alone, because it may name a surface the layout exempts from the gates (a club invite, a share page) and a gated one is covered by the hold below. A profile that failed to load diverts nowhere, so a read failure never sends an onboarded account through the wizard.
- **A `return_to` survives a sign-up that leaves the page** (decisions § 2261). The email confirmation link and the OAuth round trip land on `/auth/callback`, which carries no `return_to` of its own, so an invite a visitor signed up from used to be dropped for `/dashboard`. `/login` now stashes the validated target in localStorage (`lib/core/pending_return.ts`, `threkir.pending_return_to`, one-day expiry, re-checked by `safeReturnTo` on the way out) before the confirmation-pending state and before the OAuth redirect; the callback takes it once and uses it in place of the default. A confirmation opened on another device finds nothing and lands on the default, as before.
- **A sign-up records where its tab first arrived from** (decisions § 2350). The root layout keeps the first touch in sessionStorage (`lib/core/signup_source.ts`, `threkir.signup_source`: UTM params, else the referrer host's platform, else `direct` / `other`; never overwritten; nothing for a navigation from threkir.com or an `/auth/*` hop). The email sign-up sends it as `signup_source` metadata and an OAuth sign-up writes it with `updateUser` on its first callback, beside `signup_share`, both only while the `signup_source` gate is open (`signupSourceFor`). The `auth.users` trigger records it once per confirmed account; see [api_database.md § First-touch sign-up source](../backend/api_database.md).
- **The layout holds the shell.** For a signed-in session on any path outside `isAnonAllowed`, `holdAppShell` renders the existing loading screen (`data-testid="app-shell-hold"`) instead of the shell and page while the profile is unknown or owes a gate, so a reload, a deep link or a second tab cannot flash a page either. Signed-out visitors and every anon-allowed surface (landing, `/login`, `/learn`, `/share`, legal pages, public clubs) render immediately as before. The gates navigate with `replaceState`, so the held URL leaves no history entry to bounce back through.

The hold is fail-safe: `auth.profileFailed` releases it when `get_my_profile` or the bootstrap insert fails, a profile load throws, or no answer arrives within 10 s. The shell then renders as it did before the hold existed (the profile-load toast, the gates no-op on a null user), rather than stranding the user on a spinner.

Pinned by `src/lib/core/post_auth_route.test.ts` and `tests-e2e/onboarding/no-dashboard-flash.spec.ts`, which observes the DOM from before the first page script and fails if `.app-shell` is ever attached on the way to the wizard. Decisions § 2149.

---

## Consent is enforced server-side, not just by the client redirect (issue #382)

The Art 8 age/terms gate above (`confirm_age_and_terms` + the `/auth/confirm-age` redirect, and its mobile twin `ConfirmAgeScreen`) is a **client-side UX layer**. On its own it was bypassable: a direct `curl` to GoTrue `/auth/v1/signup`, or closing the tab before `/auth/callback` replays the stamp, yields an `authenticated` account whose `user_profiles.age_confirmed_at IS NULL` — and until now every RPC/RLS was silent on the column, so that account had full functional use of the app. Art 8 consent is invalid when the controller can't show the affirmative act happened, and the downstream Art 9 processing (location traces, workouts, food, body metrics) is then unlawful ab initio.

The enforcement beneath the redirect is a **fail-closed `BEFORE INSERT` trigger** (`private.enforce_consent()`, migration `20270424000004_consent_write_gate.sql`) on the core personal-data content tables — `runs`, `gym_workouts`, `food_log`, `body_metrics`, `routes`. An `authenticated` caller (a user JWT) cannot insert their first row of activity/health data until `confirm_age_and_terms()` has stamped `age_confirmed_at`; the guard raises `42501`. The reusable helper is keyed on `auth.uid()` (the RLS insert check already forces `new.user_id = auth.uid()`), so the caller's stamp is the row's stamp.

Two carve-outs keep legitimate flows working:

- **The consent-stamping path is never gated.** `user_profiles` carries no consent-write trigger, so `confirm_age_and_terms()` (which creates/updates the profile row) and the `auth.users` confirmation trigger `private.stamp_signup_consent()` (#1229) always succeed — a brand-new user stamps, then writes. The confirmation trigger trusts sign-up metadata only when both stamps parse and sit between a day before and an hour after `auth.users.created_at`; anything else leaves the columns NULL and this gate applies.
- **A null `auth.uid()` (service_role / backend jobs) passes through.** Async importers/webhooks (the Strava webhook runs as service_role) have no interactive consent context; gating them would break ingestion. The bypass this closes is an `authenticated` account with no stamp, which always has a non-null `auth.uid()`. The user-JWT importers (`race-results-import`, `strava-import`) are gated too — and pass for the consented users who reach them.

**Prod deploy is gated on CISO / legal sign-off** (privacy-boundary change) per the compliance-sign-off rule — the code lands now, fail-closed, behind that deploy gate. Pinned by `apps/backend/supabase/tests/consent_write_gate_test.sql`.

---

## Sign-up must not be an account-existence oracle (issue #399)

A sign-up form that tells you "that email already has an account" is a **user-enumeration oracle** — anyone can probe whether an address is registered. GoTrue only hides this when **email confirmations are ON**: a duplicate `signUp()` then returns a session-less success that is byte-for-byte identical to a fresh sign-up needing confirmation. With `enable_confirmations = false` a duplicate instead throws `422 user_already_exists`, which classifies as `emailExists` and would otherwise render the distinct "that email already has an account" message.

Whether prod has confirmations on is **dashboard-managed and invisible from the repo**, so the security property must not depend on it. Two independent layers hold it closed:

1. **Code (defence-in-depth, shipped).** The sign-up call site neutralises the reveal in `login/+page.svelte`: on an `emailExists` outcome it routes through the **same `showConfirmationPending` landing** a fresh sign-up takes (§ Sign-up with confirmation pending) — same `login.checkEmail` banner, same drop back to the sign-in form — instead of the distinct error. The decision is the pure `signUpErrorRevealsAccountExistence(kind)` predicate in `core/auth_errors.ts` (unit-tested in `auth_errors.test.ts`; the wiring is pinned by `tests-e2e/auth/login.spec.ts`). **Login is deliberately untouched** — an existing email on the sign-in form classifies as `invalidCredentials`, which is the standard, non-enumerable response. The `emailExists` kind + `login.errorEmailExists` copy still exist for any non-sign-up surface; only the sign-up context is neutralised. **Mobile carries the same defence** (issue #454): `sign_up_screen.dart`'s catch block folds an `emailExists` outcome into the same neutral check-your-email state a fresh confirmation-pending sign-up shows, via the twinned `signUpErrorRevealsAccountExistence(kind)` predicate in `auth_error.dart` (unit-tested in `auth_error_test.dart`, wiring pinned by `sign_up_screen_test.dart`); the iOS twin is byte-identical.
2. **Deploy gate (the real fix — pre-deploy security checklist item).** **Production GoTrue MUST run with `enable_confirmations = true`.** With it off, a confirmed-immediately sign-up also leaks existence through timing/side-channels the neutral banner can't fully mask, and the whole confirmation-redirect + Art 8 consent-gate path above assumes confirmations are on. This is a **pre-deploy gate, verified in the Supabase dashboard**, not a code toggle — see Production setup below.

**Local config stays `enable_confirmations = false` on purpose.** Flipping it locally would break the e2e sign-up flow (`tests-e2e/auth/login.spec.ts` signs a fresh user up through the UI and expects an immediate session → `/onboarding`; that only works when sign-up returns a session with no email-click step) and add a Mailpit round-trip to every local ad-hoc sign-up. The code defence-in-depth makes the enumeration property hold regardless of the toggle, so local dev keeps the frictionless path and prod carries the gate.

---

## Session persistence

Sessions are managed by `@supabase/supabase-js` itself:

- The session is stored in cookies, not `localStorage`, under the Supabase-managed key (`sb-<project-ref>-auth-token`): `createBrowserClient` from `@supabase/ssr` ignores any other storage
- On reload, the store reads the session (`readSession` in `core/session.ts`) and hydrates from any saved token
- An expired token that could not be refreshed (a laptop waking offline) is not a sign-out. supabase-js answers a null session with an error beside it, so browser code asks who is signed in through `core/session.ts` only: `sessionUserId()`, `sessionAccessToken()` and `currentSession()` throw that failure and answer null only for a viewer who is signed out. `readSession()` hands it back instead, for a public page that must still open; `session_guard.test.ts` lists the files that may use it. supabase-js remembers a failed refresh for a minute, so a Retry in place within that minute fails again, and `errorCopy` says so wherever that failure is shown ([decisions § 3486](../architecture/decisions.md), [§ 3506](../architecture/decisions.md))
- While that refresh is failing, supabase-js would send every request with the anon key, and row-level security would answer nothing without an error. The browser client's `fetch` (`core/visitor_fetch.ts`) refuses instead, with the code `sign_in_unread`: every read, write, RPC, Storage and Edge Function request on a page that needs a sign-in, and on a page open to visitors only a write to a table and a delete. A page whose answer depends on who is asking (`asksWhoIsHere`) counts as one that needs a sign-in. When the server refuses the refresh, supabase-js signs the viewer out and would send the same request with the anon key; a write to a table or a delete is then refused too, with the code `signed_out`, because no table takes a write from a visitor. Auth requests, and a signed-out visitor's reads and RPCs, are never held. A reader on a public page therefore still gets a visitor's answer and has to ask `core/session.ts` when that matters. On the phone the same refused write throws (`SignedOutWriteGuard` in `packages/api_client`) ([decisions § 3527](../architecture/decisions.md), [§ 3535](../architecture/decisions.md))
- Token refresh happens automatically; `onAuthStateChange` fires when the user object changes
- On logout, `supabase.auth.signOut()` clears those cookies and broadcasts SIGNED_OUT to all tabs

There is **no app-level `auth_token` key**. The app trusts the SDK to manage session storage.

---

## Local testing

Sign-in always uses Supabase, even locally — there is no demo mode. The seeded user `runner@test.com` / `testtest` is the standard baseline.

```bash
cd apps/web
pnpm install
pnpm dev   # → http://localhost:7777
```

### Email + password (no provider config needed)

1. Visit `/login` → enter `runner@test.com` / `testtest` → click **Sign In**
2. The seed user already has runs, routes, and an active plan, so the dashboard is populated immediately

### OAuth providers

Local OAuth requires the provider's client ID + secret to be set in `apps/backend/supabase/config.toml` (`[auth.external.google]` / `[auth.external.apple]`). The provider's allowed redirect URIs need to include both `http://localhost:7777/auth/callback` and Supabase's own callback (`http://localhost:24321/auth/v1/callback`).

For step-by-step OAuth setup + identity-link test paths, see [`apps/web/local_testing.md` § Testing external integrations](../../apps/web/local_testing.md#testing-external-integrations).

---

## Production setup

For the deployed web app, the same code points at a hosted Supabase project. Set in the deploy environment:

```bash
PUBLIC_SUPABASE_URL=https://<project-ref>.supabase.co
PUBLIC_SUPABASE_ANON_KEY=<anon-key>
```

Supabase Auth dashboard:

- **Pre-deploy consent gate:** set **Authentication → URL Configuration → Site URL** to the prod origin (`https://threkir.com`). A fresh project defaults this to `http://localhost:3000`; leaving it there sends every fallback redirect (notably signup confirmation — see "Email confirmation redirect" above) to localhost.
- **Pre-deploy consent gate:** add **every** redirect target to **Redirect URLs**: `https://threkir.com/auth/callback`, `https://threkir.com/auth/reset`, and the mobile deep link `com.threkir.app://login-callback` (+ the preview origin). The allow-list is enforced — a redirect not on it falls back to the Site URL. Getting either of these two wrong used to hand out a live session with an unstamped GDPR Art 8 consent record; the app now fails closed in code (issue #363, "A stray confirmation landing fails closed" above), but that guard is the safety net, **not** a licence to skip the config — verify both at every release.
- Enable Google and Apple providers under **Authentication → Providers** — the console + client half of each is [`google_provisioning.md`](../ops/google_provisioning.md) / [`apple_provisioning.md`](../ops/apple_provisioning.md)
- Enable **Allow manual linking** under **Authentication → Settings** so `linkIdentity()` works
- Mirror the same redirect URI in each external provider's app config
- **Pre-deploy security gate:** confirm **Authentication → Providers → Email → Confirm email** is **ON** (`enable_confirmations = true`). This closes the sign-up user-enumeration oracle (issue #399, see "Sign-up must not be an account-existence oracle" above). The code neutralises the distinct account-exists message regardless, but the durable fix is confirmations enabled in prod — verify it as part of the release checklist, not just at first setup.

Email confirmations and rate limits are configured in the same dashboard. For the auth-email localization hook + custom SMTP (the sender address), see [email.md § Production ops](email.md).

---

## Pro-tier checks

Tier gating is owned by [paywall.md](paywall.md), not this doc — see it for the tier model, the `is_pro()` RPC, the per-tier coach daily caps, the `features.ts` / `<ProGate>` client gate, and the `BYPASS_PAYWALL` local-dev flag (with its exact `NODE_ENV` + local-Supabase-URL guards — do not copy a looser version of that flag from memory).

The one auth-relevant note: `subscription_tier` is read from `user_profiles` and exposed as `auth.user?.subscription_tier`, and `/api/coach/+server.ts` calls the no-arg `is_pro()` RPC (which gates internally on `auth.uid()`). The earlier `is_user_pro(uuid)` variant was dropped in migration `20260516_001_drop_is_user_pro.sql` because the user-id parameter let any authenticated caller probe another user's tier.

---

*Last updated: April 2026 — rewritten against the current auth store; demo-login mode is gone, identity linking documented.*
