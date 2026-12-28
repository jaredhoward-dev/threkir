# Group runs without a club

Issue #1623 (split from #1596), decisions § 2982. A runner posts a public recurring group run without creating a club, the way "Add a race" accepts an unverified listing. It is what fills Near you where no club is on Threkir yet. Linking a run to a park course is #1627.

A run deleted or hidden while its page is open keeps its page, on web and phone: the page says it was deleted or can no longer be seen, holds what would write, and Retry or coming back brings it back if it can be read again. Only a read that worked and found no run counts. That includes a blocked runner who has just dropped out, whose place is what kept the run readable ([decisions § 3480](../architecture/decisions.md)).

## What the runner sees (owner, 2026-12-14: direction A plus a public-place tick)

- **Posting** is one form, "Post a group run", reached from Near you's empty state (beside "Add a race"), the Clubs tab and Explore. Fields: name, weekday, time, how often (every week, every 2 weeks, once), distance or pace (optional), meeting point (a place name plus a pin), and a box the host must tick: "This is a public place, not a home". Post stays disabled until it is ticked. The form says the run shows as Unverified with the host's name, that anyone can report it, and the posting limit. Under the pin, when posting and when the host edits the run later, one line says who can see it: "Anyone can see this meeting point, signed in or not" (`groupRun.meetPublicHint` on web, where the tick box is described by it; `groupRunMeetPublicHint` on the phone, under the pin row, in all seven locales with web's wording).
- **Reading** a posted run is an ordinary event row everywhere events appear (Near you, This week near you, Explore's Events layer, discover events): the event icon, an **Unverified** tag, and "Hosted by <name>" where a club event names its club. The detail page says "Posted by a runner, not a club" and "The host made this meeting point public", shows the pin, and has I'm going and Report.
- **Reports** use the existing event report sheet and its five reasons.
- **Mockups:** the Design canvas linked from #1623 (the "Chosen" row is clickable).

## Data shape: one host club per posted run

A posted run is an ordinary `events` row inside a hidden club of a new kind, `clubs.kind = 'host'`, created by the posting RPC and owned by the poster. One host club holds exactly one event (the run's series).

Why (the inventories on PR #1626):

- **Not `events.club_id` nullable.** About 30 policies and 15 functions reach an event through its club. A clubless row fails closed everywhere (invisible even to its author, no RSVP notification, no meeting point, no thread), and two `c.id IS NULL` branches (`event_results_insert_self`, SECURITY DEFINER `claim_event_result`) would open to any signed-in user.
- **Not a separate table.** RSVPs, recurrence, cancellations, the waitlist, notifications, reports and four discovery RPCs would each need a second copy, behind hard FKs to `events`.
- **One club per run, not per runner.** Discovery pins a club event at `clubs.location_point` (the meeting point itself is never read there). A runner's three runs can meet in three places, so each run needs its own club point.
- The club is also the only moderation lever there is (`shadow_hidden`); events have none. Hiding a run is hiding its host club.
- "Turn this into a club" later is a change of `kind` plus a real name and slug (not in v1).

### Columns and constraints

- `clubs.kind text not null default 'club' check (kind in ('club', 'host'))`. Registered in `apps/web/scripts/check_constraint_unions.mjs` (`clubs.kind`), with every client rail that enumerates it.
- `kind` joins `freeze_club_managed_columns()`: `anon` and `authenticated` cannot set or change it. Only the posting RPC (SECURITY DEFINER) creates a host club. The same trigger keeps a host club's whole row for any client update (name, slug, `is_public`, `join_policy`, location, description, avatar, links): the host edits the run, never its club.
- Host club: `name` = the host's display name at posting time (what "Hosted by" shows), `slug` = `host-` plus a random suffix, `is_public = true`, `join_policy` that admits nobody, `location_point` = the run's meeting point, `location_label` = the place name.
- The event: `category = 'run'`, `is_public = true`, `timezone` from the poster, recurrence from "how often", `meet_label` the place name, `meet_lat` / `meet_lng` the pin.

### Posting RPC `post_group_run(...)`

SECURITY DEFINER, authenticated only. In one transaction: refuse unless the flag is on; refuse unless `p_public_place_ack` is true; validate the fields (title length, a real weekday and time, a pin on the globe, cadence in the allowed set); refuse when the caller already has the posting limit of live host runs; create the host club and the event; return the event id. The club rate limit trigger (5 creations an hour) still applies.

- **Posting limit:** 3 live host runs per account (a host club not shadow-hidden whose series has an occurrence today or later). Owner decision recorded here; change it in the RPC's constant. A hidden run does not count, so each hide gives its host one more post (pinned by `clubless_group_runs_moderation_test.sql`); nothing in the posting RPC stops a host whose runs keep being hidden, beyond the club rate limit.
- **Edit and delete:** the host edits or deletes their run through the existing event paths (they are the host club's owner, so `is_event_organiser` passes). When the event's `meet_label` / `meet_lat` / `meet_lng` change, a trigger sets the host club's `location_label` / `location_point` to them, so the discovery pin follows. The run's event cannot be made members-only (`host_run_public`) or lose its meeting point (`host_run_meeting_point_required`; the place name stays within 80 characters, the club label's limit). Deleting the event deletes its host club (a trigger, so no empty host club lingers).

### Meeting point

`get_event_meet_point` is members-only today. It gains one branch: an event in a host club that is public and visible to the caller returns its point to anyone who can see the event, because the host made it public at posting time.

### Hide (moderation)

`admin_hide_target(kind, id)`, admin only: for `event`, it shadow-hides the event's club when the club is a host club (a club event is moderated through its club, as today); for `club`, `route`, `user` it sets `shadow_hidden` like `auto_hide_target`. The admin reports page gets a Hide action beside the Unhide it already has. Existing readers already drop shadow-hidden clubs and their events. `private.report_target_shadow_hidden('event', id)` answers true when the event's club is a shadow-hidden host club (false for a club event), so the queue shows a hidden run as hidden after a reload.

### Flag

`private.feature_flags` row `clubless_group_runs`, default off (a missing row is off), read by `public.clubless_group_runs_enabled()`; `prod_config.json` holds it `false`; `seed.sql` turns it on locally and in CI. While off: the posting RPC refuses, the posting entry points are hidden, and discovery leaves host runs out. A run already posted stays reachable by its link.

### Before the flag goes on

The code is on `main` behind the flag; these are deploy-time sign-offs (CLAUDE.md § Compliance sign-offs gate prod, not code), recorded on #1097 before `clubless_group_runs` is set `true` in `prod_config.json`:

- [ ] Owner, as controller, approves the public meeting point: the poster's tick ("This is a public place, not a home") is the only check that a pin is not a home, and a pinned run is readable by anyone, signed out included ([dpia.md § Posted group runs](../compliance/dpia.md#posted-group-runs-issue-1623)).
- [ ] The report and hide path works end to end in production: a report reaches `/admin/reports`, Hide removes the run from every discovery read, Unhide restores it.
- [x] Blocking (owner, 2026-12-14: fill the gap): the discovery reads (`happening_near`, `public_events_in_bbox`, `search_public_events`) leave a posted run out for a caller blocked either way with its host (the host club's owner), through `private.viewer_blocks`, so a signed-out caller, who holds no blocks, still sees every run. Club events are not filtered by their author's blocks (decisions § 2993). Migration `20280214150000`, pinned by `clubless_group_runs_blocks_test.sql`. The run's own page, reached by its link, follows the same block since `20280618100000` (decisions § 3367): the `events` policy leaves the row out both ways, so web and the phone show their not-found state, and the meeting point and the RSVPs go with it. The host, a site admin, a signed-out reader and a runner whose going, maybe or waitlisted RSVP is ahead (or began in the last 24 hours), and within 366 days of the block or of the run's first start (decisions § 3409), still read it; a past or declined RSVP does not keep it, and a blocked runner cannot add an RSVP for another date or take up a dropped one. Their own past RSVPs and results stay readable and deletable to them, and they can still report the run. A club event's page still checks no blocks. Pinned by `posted_run_page_blocks_test.sql`. The hidden club's own row, which holds the host's name and the meeting point, follows the same rule since `20280624100200` (decisions § 3382), pinned by `host_club_row_blocks_test.sql`.
- [ ] Turning the flag off again stops new posts and hides runs from discovery, but a run already posted stays reachable by its link and its pin stays public until it is hidden or deleted; the ops runbook says so.

## Where a host club must not appear (the leak inventory)

Every reader that lists, searches, counts, suggests or picks **clubs** adds `kind = 'club'`. Every reader that lists **events** keeps host runs, but labels them as hosted by a person and links to the event, never to a club page.

SQL: `search_clubs` (its hand-written column list gains `kind`, or every call fails), `clubs_in_bbox`, `happening_near` (club arm filtered; event arm adds `host_run` and the host label to `details`), `explore_nearest` (its club-event arm returns the club, so host runs leave it), `public_events_in_bbox` and `search_public_events` (flag the row as a host run), `admin_near_you_supply` (club count), `admin_new_account_activation_weeks` (posting a run is not joining a club).

Web and mobile: the Clubs tab (discover and my clubs), every `fetchMyClubs` picker, Explore club pins, Near you club rows, the sitemap, `/share/club`, the club page itself (a host club's page redirects to its run), the event page's club back-link, `/share/event`'s "hosted by", notification links, deep links, the dashboard's next-RSVP link, people suggestions ("clubs together"), the Strava clubs section.

Event links: a host run's link is `/events/<id>`. Its canonical page renders without a club header: the event's own page, with "Hosted by <name>", Unverified, the public meeting point and Report. Nothing a club page has (join, invite, members, posts, chat, roles) is shown.

## Gotchas

- **A posted run can name a park course, through its event row.** `events.park_course_id` (issue #1627, decisions § 3023) is not one of the columns `events_guard_host_club` freezes, so the host sets or clears it with an ordinary event update, and the live-course trigger applies to them as to any organiser. `post_group_run` takes it as `p_park_course_id` (migration `20280223100500`, decisions § 3054), put in its `insert into events`, where the same trigger checks it: a course that is not live is refused with 23514 `event_park_course_not_live` and the refused post leaves no host club behind. On web the form (`GroupRunForm.svelte`), posting and editing, carries the club event editor's `EventParkCoursePicker` and shows that refusal beside the field. The phone's form (`group_run_form_screen.dart`) carries the same picker (`EventParkCoursePicker`), posting through `post_group_run` and editing through the event row. The run's own page (`GroupRunView.svelte`) shows the course block a club event shows (`EventParkCourse.svelte`): "Runs <course>", the course's length when the run gives no distance, a closed or seasonal-closure line, and "Course times from this run". The page has no occurrence picker, so it shows the occurrence that started in the last 24 hours, else the next one, else the last (`courseTimesOccurrence`); a weekly run keeps this morning's times for a day before the list moves to next week.
- **A posted run that names a park course is listed on that course's page and its park's page** (web, issue #1627, decisions § 3028; [park_courses.md § Group runs on a course](park_courses.md#group-runs-on-a-course-issue-1627-decisions--3023)): "Posted by <host>" with the Unverified tag, linking `/events/<id>`. The list reads `park_course_group_runs` (migration `20280614100000`, decisions § 3339), which applies the discovery rules on the server: no posted run while the flag is off, and none when the reader and the host are blocked either way, as the SQL discovery reads filter.
- **No club feature takes a host club.** `private.is_host_club(uuid)` is the one test, and a trigger refuses a host club id (`host_club_not_allowed`) in every client-written club column: `challenges.club_id`, `challenge_participants.team_club_id`, `club_photos`, `club_posts`, `gym_routines`, `session_plans`, `training_plans`, `routes` (`club_id`), `race_listings.organiser_club_id` (claims), `club_verification_requests.club_id`, `reports.organiser_club_id` (organiser disputes) and `course_alerts.club_id`. A client picker that lists the caller's clubs must still leave host clubs out, or the runner meets the error. The segment leaderboards' club scope is a read gated on membership, so a host club scope returns only the owner's own efforts; it is not refused.

- **Unverified races stay out of Near you** (`happening_near` filters `is_verified`); host runs are the deliberate exception the issue asks for, and the tag says so.
- **Data export.** Today no `events` row a user authored is in the Art 20 export. Host runs are the user's own content, so `export-data` gains the events they authored.
- **Account deletion** cascades (`clubs.owner_id` and `events.author_id` are `on delete cascade`), so a host's runs leave with the account.
- **No Strava club.** `set_club_strava_link` is SECURITY DEFINER, so the row freeze does not reach it and a host club's owner passed its owner/admin check: a runner who admins a Strava club could have claimed it for their run's host club (the column is unique). It answers `not_club_admin` for a host club (`20280214100008`).
- **No thread.** `club_posts.club_id` is required and a host club has no members to post, so a host run has no discussion thread in v1.
- **RSVP notifications** go to the host (the host club's owner), as for a club organiser.
- **A called-off run takes no RSVP** (decisions § 3176). The run is an ordinary event, so the server's `event_attendees_called_off_guard` covers it, and I'm going asks again first when the page could not read the cancellations ([clubs.md](clubs.md)).
- **A block reaches the checkout** (decisions § 3386). A host with a payout account can price a posted run through the API, so `events-checkout` and the order row refuse a blocked runner every date but one they already hold. An RSVP must also name a date the run has, so one on a made-up date can no longer keep the page open to a blocked runner.
- **Third-party event names** (decisions § 2460) bind Threkir's own course surfaces; a posted title is user content and goes through reports. #1627 checks titles of runs linked to a park course.
- **The name shown** is the host's display name when they posted; a later rename does not follow (v1).
- **Parity:** `nearYouHref` and any other helper that builds an event link is a declared TS↔Dart pair; both halves change together.
- **i18n:** every new string ships in all six non-English locales on web and in every ARB, in the same change.

## Status

| Piece | Status |
|---|---|
| Mockups and owner pick | Done (2026-12-14) |
| Data shape, RPC, flag, leak filters, meet point, hide | Backend done (migrations `20280214100000` .. `20280214100008`, `clubless_group_runs_test.sql`). Web filters done: `browseClubsWithError` and `fetchMyClubsWithError` (the Clubs tab and every club picker) read `kind = 'club'`, people suggestions count club memberships only, `/share/club` and the sitemap leave host clubs out. Mobile filters done: `browseClubs` and `fetchMyClubs` (the Clubs tab, every club picker and the Strava clubs section) read `kind = 'club'` and `ApiClient.fetchSuggestedPeople` counts club memberships only (`host_club_leak_filters_test.dart`); Explore's club pins are `clubs_in_bbox`, filtered on the server |
| Posting flow, web | Done: `/group-runs/new` (`GroupRunForm.svelte` over `MapPointPicker.svelte`), shown from Near you's fallback and the Clubs tab while the flag is on; every refusal in words (`groupRunRefusalKey` in `social/group_run.ts`). Explore has no add menu; its way in is the sheet of an empty view with the Events layer on, where "Post a group run" sits beside "Build a route here" while the flag is on (`explore-post-group-run`, `tests-e2e/social/group-run-explore-entry.spec.ts`), and the form opens its pin map on the view Explore was left at. A wide screen under the Routes tab draws the list column in the sheet's place, and its empty state carries the same link under the same two conditions (the same test id, in `explore-list-empty`) |
| Posting flow, mobile | Done: Post a group run in Near you's fallback, the Clubs tab's ⋮ and Explore's empty view while the Events layer is on (an outlined button beside "Build a route here", `explore-post-group-run`, `explore_screen_test.dart`), each only while the flag is on (`group_run_form_screen.dart`; the pin dropped on its own map page, `group_run_pin_screen.dart`, decisions § 2990); every refusal in words (`groupRunRefusal`, the `group_run` parity pair). The run's page is `GroupRunScreen`, the phone's stable-id event page: Unverified, posted by a runner, hosted by, the public meeting point (`EventMeetPoint`, shared with the club event page), I'm going; Report for a stranger, Edit and Delete for the host in the overflow, the page shown only once the meeting point is in. A host club's page and a host run's club event page forward to it |
| The run's page, web | Done: `/events/[id]` renders a posted run (`GroupRunView.svelte`): Unverified, "Posted by a runner, not a club", Hosted by, the public meeting point (`EventMeetPoint.svelte`, shared with the club event page), I'm going, Report; Edit and Delete for the host. `/clubs/{host-slug}` and `/clubs/{host-slug}/events/<id>` redirect to it |
| Near you, This week, Explore, discover events, web | Done: Unverified tag and "Hosted by <name>", every link `/events/<id>` (`eventPath`), and the same for notifications, the next-RSVP card and `/share/event` (organizer a Person, no club link) |
| Near you, This week, Explore, discover events, mobile | Done: the Unverified tag and "Hosted by <name>", and every link through `openEventPath` over the Dart `eventPath`: Near you and This week, Explore's Events layer (the run its own pin, named by the run, Open the run; the `club_events` pair passes `hostRun`), Discover events, notifications, pushes (`fetchEventClubRef`) and the next-RSVP card |
| Moderation: report path, hide, posting limit | Done: `admin_hide_target` behind Hide on `/admin/reports` (undoable, no dialog); the queue reads a hidden run back as hidden (`private.report_target_shadow_hidden`'s `event` arm, `20280214100007`). The path as one journey (a stranger reports a posted run, a moderator hides it, a stranger then reads neither the run nor its point and a new report answers "not found", the host still reads both, a hidden run frees a place under the limit, unhide restores it, and a run stays readable by its id with the flag off) is pinned by `clubless_group_runs_moderation_test.sql` |
| Sitemap and search engines | Posted runs are left out of the sitemap while they are unverified and reachable by link; `/share/event/<id>` carries `noindex` for them (`buildEventShareRobots`, [seo.md](seo.md)); `/events/<id>` is under robots.txt's `Disallow: /events` |
