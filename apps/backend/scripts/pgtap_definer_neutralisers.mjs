#!/usr/bin/env node
// Permissive replacements for the relations that filter in their OWN SQL.
//
// The sibling guard's first operator widens row-level security for the span of
// one assertion. That reaches the whole of the mechanism behind a base table
// read - but a `security definer` view and a SECURITY DEFINER function already
// run as their owner, so RLS was never what was hiding anything from them. They
// filter in their own WHERE. Widening RLS leaves their result identical, so
// every refusal assertion that reads only through one would "survive" for a
// reason that says nothing about the assertion.
//
// The operator for that class is a permissive replacement per relation:
// `create or replace` the view or function, inside a savepoint, with the same
// signature and projection and WITHOUT the predicates that decide whether the
// caller may see the rows. The savepoint is rolled back after the assertion,
// so the real definition is restored before the next one runs.
//
// The line every replacement is drawn on, and the reason a false KILL is the
// dangerous direction here:
//
//   Keep every predicate that says WHICH rows the assertion is asking about -
//   the arguments, the join keys, the subject's own identity. Drop every
//   predicate that says WHETHER THE CALLER MAY SEE THEM - ownership, consent,
//   opt-in, blocks, shadow-hiding, the minor floor, `is_*_visible_to`.
//
// Dropping too little leaves the mutation inert, and an inert mutation makes a
// good assertion look vacuous - loud, and safe. Dropping a SUBJECT SELECTOR
// instead reveals rows the assertion never asked about, which makes a VACUOUS
// assertion look good - silent, and the exact false green the guard exists to
// find. So each entry also carries a witness: a subject the real relation
// provably hides, which the replacement must provably reveal. A replacement
// that reveals nothing is reported as an instrument failure rather than
// trusted, because §741's lesson is that a mutation operator is only as honest
// as what it is run against.

// Every entry: `sql` is the replacement, `why` names the access control it
// drops, `subject` names the relation its revealed rows come from, and
// `witness` proves the replacement has teeth. `witness.setup` makes a subject
// the real relation must hide; `witness.probe` counts that subject through the
// relation and must read 0 before the replacement and more than 0 after.

// Restrict a replacement to the rows THIS transaction wrote.
//
// A permissive replacement drops the predicate that decides whether the caller
// may see a row - so it reveals every row in the table, not only the one the
// test filed. Where the assertion's own selector is narrow enough to name the
// test's subject that is the same thing, and where it is not it is emphatically
// not: `gym_exercise_set_history('Bench Press')` normalises the name, and
// seed.sql commits six `Bench press` sets, so the mutation kills that assertion
// whether or not the test inserted anything at all. The kill would then say a
// subject exists in the database rather than that the test built one, which is
// § 741's inversion one remove further out - deterministic here, because the
// seed is committed and reproducible, but still a subject the test did not file.
//
// `xmin` is the handle, and it is sound only when it is pointed at the right
// relation: not the one carrying the access control that was dropped, but the
// one the replacement's rows COME FROM. For `public_run_gear` those are
// different tables - the predicate dropped is a visibility check on `runs`,
// while the rows returned are `run_gear` joined to `gear` - and scoping the
// access-controlled table would restrict nothing the caller ever sees. So each
// entry names its own alias, beside the `why` that names what it drops.
//
// An UPDATE writes a new row version, so a test that establishes its subject by
// mutating a seed row ("make this profile shadow-hidden") is transaction-local
// too. What is left outside is a row the test only ever SELECTed, which is
// exactly the exposure.
//
// § 751 spelled the test `xmin = pg_current_xact_id()::xid` and recorded what
// that misses: pgtap's `lives_ok` and `throws_ok` run their payload in a
// SUBtransaction, so a fixture filed the idiomatic pgtap way carries the
// subtransaction's xid and reads as foreign. It called that the safe direction -
// the mutation goes inert, the assertion survives and the guard reports it by
// name rather than passing it silently - and so it is, but it is still a wrong
// answer, and operator 1's population is full of them: three of
// `public_recaps_rls_test`'s refusals rest on one `lives_ok(... update ...)`.
//
// It also recorded why the exact test was out of reach: `pg_xact_status` is
// superuser-only and these predicates run as `authenticated`. A SECURITY DEFINER
// wrapper owned by `postgres` is the answer to that, and it makes the test exact
// rather than approximate. Given a row the caller can already SEE, an xmin still
// IN PROGRESS can only be this transaction's own - every other in-progress
// transaction's rows are invisible under MVCC - so "visible and in progress" is
// precisely "written here", subtransactions included.
//
// `pg_xact_status` takes an xid8 and `xmin` is a bare 32-bit xid, so the epoch
// has to be put back: `c - c::xid` is the current xid8 less its own low 32 bits.
// Anything this transaction wrote shares that epoch, because a wraparound needs
// 2^32 transactions. The `w >= c` guard is what keeps the reconstruction honest:
// an xid older than ours may be from an earlier epoch and may have had its clog
// truncated, and it is never one of ours, so it is answered without asking.
export const TRANSACTION_LOCAL = 'pgtap_guard_transaction_local';

export const TRANSACTION_LOCAL_SQL = `create function public.${TRANSACTION_LOCAL}(x xid)
 returns boolean language sql stable security definer set search_path to pg_catalog
as $pgtap_guard$
  select w >= c and pg_xact_status(w) = 'in progress'
    from (select pg_current_xact_id() as c) t,
         lateral (select (t.c::text::numeric - t.c::xid::text::numeric
                          + x::text::numeric)::text::xid8 as w) l;
$pgtap_guard$;
`;

/** @param {string} alias */
export const mine = (alias) => `${TRANSACTION_LOCAL}(${alias}.xmin)`;

// The five owner-scoped gym RPCs share one witness, because they read the same
// two tables and their access control is the same `gw.user_id = auth.uid()`.
// It files its own workout and set rather than pointing at the seed's: a
// witness whose subject is committed data proves the replacement reveals the
// database, which is the very thing `mine` exists to stop it doing. The name is
// one no seed row carries, so the probe cannot be answered by anything else.
const GYM_WITNESS_SETUP = `insert into gym_workouts (id, user_id, title, started_at)
   values ('00000000-0000-0000-0000-00000000c001',
           (select id from auth.users order by id limit 1), 'guard witness', now());
 insert into gym_sets (workout_id, set_index, exercise_name, reps, weight_kg)
   values ('00000000-0000-0000-0000-00000000c001', 0, 'Pgtap Guard Witness', 5, 60);`;

export const DEFINER_NEUTRALISERS = new Map([
  [
    'public_routes',
    {
      why: 'drops `is_public = true and shadow_hidden = false`; keeps the projection, including the club-visibility mask on club_id',
      sql: `create or replace view public.public_routes as
 select id, user_id, name, distance_m, elevation_m, surface, is_public, slug,
        created_at, updated_at, tags, is_featured, featured_at, run_count,
        case when is_public_club_by_id(club_id) then club_id else null::uuid end as club_id,
        (club_id is not null and private.is_official_publisher(club_id, user_id)) as is_official,
        official_distance_m
   from routes r
  where ${mine('r')};`,
      subject: 'routes r — the route whose publicness was dropped',
      witness: {
        setup: `update routes set is_public = true, shadow_hidden = true
                 where id = (select id from routes order by id limit 1);`,
        probe: `select count(*) from public_routes
                 where id = (select id from routes order by id limit 1);`,
      },
    },
  ],
  [
    'public_profiles',
    {
      why: 'drops `shadow_hidden = false`',
      sql: `create or replace view public.public_profiles as
 select u.id, u.display_name, u.avatar_url from user_profiles u
  where ${mine('u')};`,
      subject: 'user_profiles u',
      witness: {
        setup: `update user_profiles set shadow_hidden = true
                 where id = (select id from user_profiles order by id limit 1);`,
        probe: `select count(*) from public_profiles
                 where id = (select id from user_profiles order by id limit 1);`,
      },
    },
  ],
  [
    'public_gym_workouts',
    {
      why: 'drops `is_public = true` and the private-profile clause (an approved follower or the owner)',
      sql: `create or replace view public.public_gym_workouts as
 select id, user_id, started_at, title, duration_s, is_public, set_count, volume_kg, created_at
   from gym_workouts w
  where ${mine('w')};`,
      subject: 'gym_workouts w',
      witness: {
        setup: `update gym_workouts set is_public = false
                 where id = (select id from gym_workouts order by id limit 1);`,
        probe: `select count(*) from public_gym_workouts
                 where id = (select id from gym_workouts order by id limit 1);`,
      },
    },
  ],
  [
    'public_gym_sets',
    {
      why: "drops the parent workout's `is_public = true` and its owner's private-profile clause; keeps the set→workout join, which is structure rather than access control",
      sql: `create or replace view public.public_gym_sets as
 select s.id, s.workout_id, s.set_index, s.exercise_name, s.reps, s.weight_kg, s.duration_s
   from gym_sets s
   join gym_workouts w on w.id = s.workout_id
  where ${mine('s')};`,
      subject: 'gym_sets s — the rows the view returns, not the parent workout carrying the dropped `is_public`',
      witness: {
        setup: `update gym_workouts set is_public = false
                 where id = (select workout_id from gym_sets order by workout_id limit 1);
                update gym_sets set set_index = set_index
                 where workout_id = (select workout_id from gym_sets order by workout_id limit 1);`,
        probe: `select count(*) from public_gym_sets
                 where workout_id = (select workout_id from gym_sets order by workout_id limit 1);`,
      },
    },
  ],
  [
    'public_profile_by_id',
    {
      why: 'drops `shadow_hidden = false`, the mutual-block check and the private-profile clause; keeps `u.id = p_id`, which is the subject selector',
      sql: `create or replace function public.public_profile_by_id(p_id uuid)
 returns table(id uuid, display_name text, avatar_url text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select u.id, u.display_name, u.avatar_url
  from user_profiles u
  where u.id = p_id
    and ${mine('u')};
$neutralised$;`,
      subject: 'user_profiles u',
      witness: {
        setup: `update user_profiles set shadow_hidden = true
                 where id = (select id from user_profiles order by id limit 1);`,
        probe: `select count(*) from public_profile_by_id(
                  (select id from user_profiles order by id limit 1));`,
      },
    },
  ],
  [
    'search_user_profiles',
    {
      why: 'drops `shadow_hidden = false`, the `discoverable_in_search` opt-out and the under-18 floor; keeps the name/handle match and the limit, which are what the caller asked for',
      sql: `create or replace function public.search_user_profiles(p_query text, p_limit integer default 60)
 returns table(id uuid, display_name text, avatar_url text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select u.id, u.display_name, u.avatar_url
  from user_profiles u
  where (
      u.display_name ilike '%' || p_query || '%'
      or (
        u.handle is not null
        and ltrim(p_query, '@') <> ''
        and starts_with(u.handle, lower(ltrim(p_query, '@')))
      )
    )
    and ${mine('u')}
  order by u.display_name
  limit least(greatest(coalesce(p_limit, 60), 1), 200);
$neutralised$;`,
      subject: 'user_profiles u',
      witness: {
        setup: `update user_profiles set shadow_hidden = true
                 where id = (select id from user_profiles
                              where display_name is not null order by id limit 1);`,
        probe: `select count(*) from search_user_profiles(
                  (select display_name from user_profiles
                     where display_name is not null order by id limit 1))
                 where id = (select id from user_profiles
                              where display_name is not null order by id limit 1);`,
      },
    },
  ],
  [
    'public_run_gear',
    {
      why: 'drops `private.is_run_visible_to(p_run_id, auth.uid())`; keeps `rg.run_id = p_run_id` and the gear join',
      sql: `create or replace function public.public_run_gear(p_run_id uuid)
 returns table(id uuid, kind text, name text, brand text, model text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select g.id, g.kind, g.name, g.brand, g.model
  from run_gear rg
  join gear g on g.id = rg.gear_id
  where rg.run_id = p_run_id
    and ${mine('rg')}
  order by g.kind, g.name;
$neutralised$;`,
      subject: 'run_gear rg — the link rows the RPC returns; the dropped predicate guards the RUN, which is a different table',
      witness: {
        setup: `update runs set is_public = false
                 where id = (select run_id from run_gear order by run_id limit 1);
                update run_gear set gear_id = gear_id
                 where run_id = (select run_id from run_gear order by run_id limit 1);`,
        probe: `select count(*) from public_run_gear(
                  (select run_id from run_gear order by run_id limit 1));`,
      },
    },
  ],
  [
    'plan_calendar_feed_status',
    {
      why: 'drops `f.user_id = auth.uid()`, the whole access control here; the function takes no argument, so there is no subject selector to keep',
      sql: `create or replace function public.plan_calendar_feed_status()
 returns table(created_at timestamptz, last_fetched_at timestamptz)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select f.created_at, f.last_fetched_at
  from public.plan_calendar_feeds f
  where ${mine('f')};
$neutralised$;`,
      subject: 'plan_calendar_feeds f',
      witness: {
        setup: `insert into plan_calendar_feeds (user_id, secret_hash)
                 values ((select id from auth.users order by id limit 1),
                         sha256(convert_to('pgtap guard witness', 'UTF8')))
                 on conflict (user_id) do update set secret_hash = excluded.secret_hash;`,
        probe: `select count(*) from plan_calendar_feed_status();`,
      },
    },
  ],
  [
    'live_overlay_feed',
    {
      why: 'drops the token match, the live_overlay gate, the in-progress / not-concluded live-stub pick and the delay cutoff, the whole access control here; keeps the `p_since` cursor. The function takes no run argument, so the rows come from every ping this transaction wrote',
      sql: `create or replace function public.live_overlay_feed(p_token text, p_since timestamptz default null)
 returns table(at timestamptz, elapsed_s integer, distance_m double precision, lat double precision, lng double precision, bpm integer)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select p.at, p.elapsed_s, p.distance_m::double precision, p.lat, p.lng, p.bpm
    from live_run_pings p
   where (p_since is null or p.at > p_since)
     and ${mine('p')}
   order by p.at asc
   limit 1000;
$neutralised$;`,
      subject: 'live_run_pings p',
      witness: {
        setup: `insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
                 values ('00000000-0000-0000-0000-00000000c0e1',
                         (select id from auth.users order by id limit 1),
                         now(), 0, 0, 'app', false, '{"in_progress": true}');
                insert into live_run_pings (run_id, user_id, lat, lng)
                 values ('00000000-0000-0000-0000-00000000c0e1',
                         (select id from auth.users order by id limit 1), 10.5, 20.5);`,
        probe: `select count(*) from live_overlay_feed('pgtap-guard-not-a-token');`,
      },
    },
  ],
  [
    'get_live_overlay',
    {
      why: 'drops `t.user_id = auth.uid()` and the live_overlay gate, the whole access control here; the function takes no argument, so there is no subject selector to keep',
      sql: `create or replace function public.get_live_overlay()
 returns table(token text, delay_s integer, show_map boolean, show_heart_rate boolean, created_at timestamptz, heart_rate_consent boolean)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select t.token, t.delay_s, t.show_map, t.show_heart_rate, t.created_at, false
    from private.live_overlay_tokens t
   where ${mine('t')};
$neutralised$;`,
      subject: 'private.live_overlay_tokens t',
      witness: {
        setup: `insert into private.live_overlay_tokens (user_id, token)
                 values ((select id from auth.users order by id limit 1), 'pgtap-guard-witness')
                 on conflict (user_id) do update set token = excluded.token;`,
        probe: `select count(*) from get_live_overlay();`,
      },
    },
  ],
  [
    'my_pending_safety_requests',
    {
      why: "drops the `lower(contact_email) = lower(me.email)` match against the caller — the whole access control here — and the `auth.users` join that carries it; keeps `confirmed_at is null`, which is what makes a request pending",
      sql: `create or replace function public.my_pending_safety_requests()
 returns table(id uuid, owner_name text, has_phone boolean, created_at timestamptz)
 language sql security definer set search_path to 'public'
as $neutralised$
  select sc.id,
         coalesce(p.display_name, ''),
         sc.contact_phone is not null,
         sc.created_at
  from safety_contacts sc
  left join user_profiles p on p.id = sc.owner_id
  where sc.confirmed_at is null
    and ${mine('sc')};
$neutralised$;`,
      subject: 'safety_contacts sc',
      witness: {
        setup: `insert into safety_contacts (owner_id, contact_email)
                 values ((select id from auth.users order by id limit 1),
                         'pgtap-guard-witness@example.invalid');`,
        probe: `select count(*) from my_pending_safety_requests();`,
      },
    },
  ],
  [
    'safety_live_run',
    {
      why: 'drops `private.safety_link_admits` — the token, the gate, the safety_audience mark, the live-stub and contact checks and the 48 h window, which together are the whole access control; keeps `r.id = p_run_id`, the subject',
      sql: `create or replace function public.safety_live_run(p_run_id uuid, p_token uuid)
 returns table(started_at timestamptz, duration_s integer, distance_m double precision, route_id uuid, owner_name text)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select r.started_at, r.duration_s, r.distance_m::double precision,
         case when is_public_route_by_id(r.route_id) then r.route_id else null end,
         coalesce(p.display_name, '')
    from runs r
    left join user_profiles p on p.id = r.user_id
   where r.id = p_run_id
     and ${mine('r')};
$neutralised$;`,
      subject: 'runs r',
      witness: {
        setup: `insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
                 values ('00000000-0000-0000-0000-00000000c5a1',
                         (select id from auth.users order by id limit 1),
                         now(), 0, 0, 'app', false, '{"in_progress": true}');`,
        probe: `select count(*) from safety_live_run('00000000-0000-0000-0000-00000000c5a1',
                                                     '00000000-0000-0000-0000-00000000c5a2');`,
      },
    },
  ],
  [
    'safety_live_pings',
    {
      why: 'drops `private.safety_link_admits`, the whole access control (token, gate, safety_audience, live stub, confirmed contact, 48 h); keeps `p.run_id = p_run_id` and the `p_since` cursor, which select the rows asked about',
      sql: `create or replace function public.safety_live_pings(p_run_id uuid, p_token uuid, p_since timestamptz default null)
 returns table(lat double precision, lng double precision, distance_m double precision, elapsed_s integer, at timestamptz, coarse boolean, weak_gps boolean)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select p.lat, p.lng, p.distance_m::double precision, p.elapsed_s, p.at, p.coarse, p.weak_gps
    from live_run_pings p
   where p.run_id = p_run_id
     and (p_since is null or p.at > p_since)
     and ${mine('p')}
   order by p.at desc
   limit 1000;
$neutralised$;`,
      subject: 'live_run_pings p',
      witness: {
        setup: `insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
                 values ('00000000-0000-0000-0000-00000000c5a3',
                         (select id from auth.users order by id limit 1),
                         now(), 0, 0, 'app', false, '{"in_progress": true}');
                insert into live_run_pings (run_id, user_id, lat, lng)
                 values ('00000000-0000-0000-0000-00000000c5a3',
                         (select id from auth.users order by id limit 1), 10.5, 20.5);`,
        probe: `select count(*) from safety_live_pings('00000000-0000-0000-0000-00000000c5a3',
                                                       '00000000-0000-0000-0000-00000000c5a2');`,
      },
    },
  ],
  [
    'discoverable_runners_near',
    {
      why: "drops the caller's own `discoverable_nearby` opt-in, the other runner's two opt-outs, `shadow_hidden`, the under-18 floor and the block check; keeps `discoverable_area is not null` (a runner with no location was never a candidate) and the self-exclusion. The radius goes with the caller's opt-in: an opted-out caller has no `discoverable_area`, so there is no origin left to measure a distance from",
      sql: `create or replace function public.discoverable_runners_near(
   p_radius_m double precision default 25000, p_limit integer default 60)
 returns table(id uuid, display_name text, avatar_url text, bucket integer)
 language sql stable security definer set search_path to 'public', 'extensions'
as $neutralised$
  select u.id, u.display_name, u.avatar_url, 4
  from user_settings s
  join user_profiles u on u.id = s.user_id
  where s.discoverable_area is not null
    and u.id is distinct from auth.uid()
    and ${mine('s')}
  limit least(greatest(coalesce(p_limit, 60), 1), 200);
$neutralised$;`,
      subject: 'user_settings s — a runner with no settings row was never a candidate, so the settings row is what makes one discoverable',
      witness: {
        setup: `insert into user_settings (user_id, prefs, discoverable_area)
                 values ((select p.id from user_profiles p order by p.id limit 1),
                         '{}'::jsonb,
                         extensions.ST_SetSRID(extensions.ST_MakePoint(0, 0), 4326)::geography)
                 on conflict (user_id) do update
                   set discoverable_area = excluded.discoverable_area,
                       prefs = '{}'::jsonb;`,
        probe: `select count(*) from discoverable_runners_near();`,
      },
    },
  ],
  [
    'segment_leaderboard_tiered',
    {
      why: "drops the route-visibility gate, the per-effort `is_run_visible_to`, the block check, the club-membership gate, the shadow-hidden name masking and the `health_data_consent_at` requirement on the age band; keeps the segment id, the gender filter and the age arithmetic itself, which are the query the caller asked for",
      sql: `create or replace function public.segment_leaderboard_tiered(
   p_segment_id uuid, p_gender text default null::text, p_age_band text default null::text,
   p_limit integer default 50, p_club_id uuid default null::uuid)
 returns table(effort_id uuid, user_id uuid, run_id uuid, time_seconds integer,
               started_at timestamptz, display_name text, avatar_url text,
               gender text, age integer)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select distinct on (se.user_id)
    se.id, se.user_id, se.run_id, se.time_seconds::integer, se.started_at,
    up.display_name, up.avatar_url, up.gender,
    case when up.date_of_birth is not null
      then extract(year from age(up.date_of_birth))::integer end
  from public.segment_efforts se
  join public.user_profiles up on up.id = se.user_id
  where se.segment_id = p_segment_id
    and (p_gender is null or up.gender = p_gender)
    and (
      p_age_band is null
      or (
        up.date_of_birth is not null
        and extract(year from age(up.date_of_birth))::integer between
              (case when p_age_band = '75+' then 75
                    when p_age_band ~ '^[0-9]+-[0-9]+$'
                      then split_part(p_age_band, '-', 1)::integer end)
          and (case when p_age_band = '75+' then 200
                    when p_age_band ~ '^[0-9]+-[0-9]+$'
                      then split_part(p_age_band, '-', 2)::integer end)
      )
    )
    and ${mine('se')}
  order by se.user_id, se.time_seconds asc, se.started_at asc;
$neutralised$;`,
      subject: 'segment_efforts se',
      witness: {
        setup: `insert into segments (id, route_id, name, start_distance_m, end_distance_m)
                 values ('00000000-0000-0000-0000-0000000f0001',
                         (select id from routes order by id limit 1), 'guard witness', 0, 100);
                update routes set is_public = false
                 where id = (select id from routes order by id limit 1);
                insert into segment_efforts (segment_id, run_id, user_id, time_seconds, started_at)
                 values ('00000000-0000-0000-0000-0000000f0001',
                         (select id from runs order by id limit 1),
                         (select user_id from runs order by id limit 1), 100, now());
                select set_config('request.jwt.claims',
                         json_build_object('sub', (select id from auth.users order by id desc limit 1))::text,
                         true);`,
        probe: `select count(*) from segment_leaderboard_tiered(
                  '00000000-0000-0000-0000-0000000f0001'::uuid);`,
      },
    },
  ],
  [
    'global_segment_leaderboard',
    {
      why: "the catalogue twin of `segment_leaderboard_tiered`: drops `gs.is_active`, the per-effort `is_run_visible_to`, the block check, the club-membership gate, the shadow-hidden name masking and the `health_data_consent_at` requirement on the age band; keeps the segment id, the gender filter, the age arithmetic itself, the park-timezone season and month (decisions § 2383, § 2426) and the verified-only filter (decisions § 2702), which are the query the caller asked for",
      sql: `create or replace function public.global_segment_leaderboard(
   p_segment_id uuid, p_gender text default null::text, p_age_band text default null::text,
   p_limit integer default 50, p_club_id uuid default null::uuid,
   p_season integer default null::integer, p_month integer default null::integer,
   p_verified_only boolean default false)
 returns table(effort_id uuid, user_id uuid, run_id uuid, time_seconds integer,
               started_at timestamptz, display_name text, avatar_url text,
               gender text, age integer, verified boolean)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select distinct on (se.user_id)
    se.id, se.user_id, se.run_id, se.time_seconds::integer, se.started_at,
    up.display_name, up.avatar_url, up.gender,
    case when up.date_of_birth is not null
      then extract(year from age(up.date_of_birth))::integer end,
    private.effort_is_verified(se.id)
  from public.global_segment_efforts se
  join public.user_profiles up on up.id = se.user_id
  where se.global_segment_id = p_segment_id
    and (p_gender is null or up.gender = p_gender)
    and (
      p_age_band is null
      or (
        up.date_of_birth is not null
        and extract(year from age(up.date_of_birth))::integer between
              (case when p_age_band = '75+' then 75
                    when p_age_band ~ '^[0-9]+-[0-9]+$'
                      then split_part(p_age_band, '-', 1)::integer end)
          and (case when p_age_band = '75+' then 200
                    when p_age_band ~ '^[0-9]+-[0-9]+$'
                      then split_part(p_age_band, '-', 2)::integer end)
      )
    )
    and (
      p_season is null
      or extract(year from (se.started_at at time zone coalesce(
           (select p.timezone from public.park_courses pc join public.parks p on p.id = pc.park_id
             where pc.global_segment_id = p_segment_id), 'UTC')))::integer = p_season
    )
    and (
      p_month is null
      or extract(month from (se.started_at at time zone coalesce(
           (select p.timezone from public.park_courses pc join public.parks p on p.id = pc.park_id
             where pc.global_segment_id = p_segment_id), 'UTC')))::integer = p_month
    )
    and (not p_verified_only or private.effort_is_verified(se.id))
    and ${mine('se')}
  order by se.user_id, se.time_seconds asc, se.started_at asc;
$neutralised$;`,
      subject: 'global_segment_efforts se',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
                 values ('00000000-0000-0000-0000-0000000f0002', 'guard witness',
                         '[{"lat":40.0,"lng":-73.0},{"lat":40.002,"lng":-73.0}]', 400, false);
                insert into global_segment_efforts
                       (global_segment_id, run_id, user_id, time_seconds, started_at)
                 values ('00000000-0000-0000-0000-0000000f0002',
                         (select id from runs order by id limit 1),
                         (select user_id from runs order by id limit 1), 100, now());
                select set_config('request.jwt.claims',
                         json_build_object('sub', (select id from auth.users order by id desc limit 1))::text,
                         true);`,
        probe: `select count(*) from global_segment_leaderboard(
                  '00000000-0000-0000-0000-0000000f0002'::uuid);`,
      },
    },
  ],
  [
    'global_segment_completions',
    {
      why: 'the most-completions board beside `global_segment_leaderboard` (decisions § 2383): drops `gs.is_active`, the per-effort `is_run_visible_to`, the block check and the shadow-hidden name masking; keeps the segment id, the park-timezone season and month (decisions § 2426) and the distinct-local-day count, which are the query the caller asked for',
      sql: `create or replace function public.global_segment_completions(
   p_segment_id uuid, p_season integer default null::integer, p_limit integer default 50,
   p_month integer default null::integer)
 returns table(user_id uuid, completions integer, last_completed_at timestamptz,
               display_name text, avatar_url text)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  with tz as (
    select coalesce(
      (select p.timezone from public.park_courses pc join public.parks p on p.id = pc.park_id
        where pc.global_segment_id = p_segment_id), 'UTC') as v
  )
  select se.user_id,
         count(distinct (se.started_at at time zone tz.v)::date)::integer,
         max(se.started_at), max(up.display_name), max(up.avatar_url)
  from public.global_segment_efforts se
  cross join tz
  join public.user_profiles up on up.id = se.user_id
  where se.global_segment_id = p_segment_id
    and (p_season is null
         or extract(year from (se.started_at at time zone tz.v))::integer = p_season)
    and (p_month is null
         or extract(month from (se.started_at at time zone tz.v))::integer = p_month)
    and ${mine('se')}
  group by se.user_id;
$neutralised$;`,
      subject: 'global_segment_efforts se',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
                 values ('00000000-0000-0000-0000-0000000f0003', 'guard witness',
                         '[{"lat":40.0,"lng":-73.0},{"lat":40.002,"lng":-73.0}]', 400, false);
                insert into global_segment_efforts
                       (global_segment_id, run_id, user_id, time_seconds, started_at)
                 values ('00000000-0000-0000-0000-0000000f0003',
                         (select id from runs order by id limit 1),
                         (select user_id from runs order by id limit 1), 100, now());
                select set_config('request.jwt.claims',
                         json_build_object('sub', (select id from auth.users order by id desc limit 1))::text,
                         true);`,
        probe: `select count(*) from global_segment_completions(
                  '00000000-0000-0000-0000-0000000f0003'::uuid);`,
      },
    },
  ],
  [
    'global_segments_in_bbox',
    {
      why: 'the server and web candidate lookup (decisions § 2392): drops `gs.is_active`, the one rule that hides a pulled catalogue segment; keeps the bounds validation, the padded-extent overlap and the limit, which are the query the caller asked for',
      sql: `create or replace function public.global_segments_in_bbox(
   p_min_lat double precision, p_min_lng double precision,
   p_max_lat double precision, p_max_lng double precision,
   p_pad_m double precision default 50, p_limit integer default 1000)
 returns setof public.global_segments
 language sql stable security definer set search_path to 'public', 'private', 'pg_temp'
as $neutralised$
  select gs.*
    from public.global_segments gs
   where private.waypoints_box(gs.waypoints)
         && private.pad_box(box(point(p_min_lng, p_min_lat), point(p_max_lng, p_max_lat)), p_pad_m)
     and ${mine('gs')}
   order by gs.id
   limit least(greatest(coalesce(p_limit, 1000), 1), 2000);
$neutralised$;`,
      subject: 'global_segments gs',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
                 values ('00000000-0000-0000-0000-0000000f0004', 'guard witness',
                         '[{"lat":-60.0,"lng":-140.0},{"lat":-60.002,"lng":-140.0}]', 400, false);`,
        probe: `select count(*) from global_segments_in_bbox(-60.003, -140.001, -59.999, -139.999)
                 where id = '00000000-0000-0000-0000-0000000f0004';`,
      },
    },
  ],
  [
    'global_segments_held_by_run',
    {
      why: 'the held-segment candidates both scorers add to the bbox lookup (decisions § 2944): drops `auth.uid() is null or e.user_id = auth.uid()`, the one rule that keeps a signed-in caller to runs of their own; keeps the run id, `gs.is_active` and the closed-course filter, which are the candidate lookup\'s own rules and the query the caller asked for',
      sql: `create or replace function public.global_segments_held_by_run(p_run_id uuid)
 returns setof public.global_segments
 language sql stable security definer set search_path to 'public', 'private', 'pg_temp'
as $neutralised$
  select gs.*
    from public.global_segments gs
   where gs.is_active = true
     and gs.id in (select e.global_segment_id
                     from public.global_segment_efforts e
                    where e.run_id = p_run_id
                      and ${mine('e')})
     and not private.global_segment_course_closed(gs.id)
   order by gs.id;
$neutralised$;`,
      subject: 'global_segment_efforts e',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
                 values ('00000000-0000-0000-0000-0000000f0006', 'guard witness',
                         '[{"lat":-62.0,"lng":-142.0},{"lat":-62.002,"lng":-142.0}]', 400, true);
                insert into global_segment_efforts
                       (global_segment_id, run_id, user_id, time_seconds, started_at)
                 values ('00000000-0000-0000-0000-0000000f0006',
                         (select id from runs order by id limit 1),
                         (select user_id from runs order by id limit 1), 100, now());
                select set_config('request.jwt.claims',
                         json_build_object('sub', (select id from auth.users
                                                    where id <> (select user_id from runs order by id limit 1)
                                                    order by id desc limit 1))::text,
                         true);`,
        probe: `select count(*) from global_segments_held_by_run(
                  (select id from runs order by id limit 1));`,
      },
    },
  ],
  [
    'segment_backfill_runs',
    {
      why: 'the launch-backfill batch (decisions § 2392): drops `gs.is_active`, which hides a pulled segment from any backfill; keeps the cursor, the stored-track and half-length prefilters, the extent overlap and the limit, which say which runs the batch is asking about',
      sql: `create or replace function public.segment_backfill_runs(
   p_segment_id uuid, p_after_run_id uuid default null::uuid, p_limit integer default 25)
 returns table(run_id uuid)
 language sql stable security definer set search_path to 'public', 'private', 'pg_temp'
as $neutralised$
  select r.id
    from public.global_segments gs
    join public.runs r on true
    left join public.run_track_extents x on x.run_id = r.id
   where gs.id = p_segment_id
     and r.track_url is not null
     and r.track_url <> ''
     and r.id > coalesce(p_after_run_id, '00000000-0000-0000-0000-000000000000'::uuid)
     and r.distance_m >= gs.distance_m * 0.5
     and (x.run_id is null
          or box(point(x.min_lng, x.min_lat), point(x.max_lng, x.max_lat))
             && private.pad_box(private.waypoints_box(gs.waypoints), 50))
     and ${mine('r')}
   order by r.id
   limit least(greatest(coalesce(p_limit, 25), 1), 100);
$neutralised$;`,
      subject: 'runs r',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
                 values ('00000000-0000-0000-0000-0000000f0005', 'guard witness',
                         '[{"lat":-61.0,"lng":-141.0},{"lat":-61.002,"lng":-141.0}]', 400, false);
                update runs
                   set track_url = user_id::text || '/' || id::text || '.json.gz',
                       distance_m = greatest(distance_m, 1000)
                 where id = (select id from runs order by id limit 1);`,
        probe: `select count(*) from segment_backfill_runs(
                  '00000000-0000-0000-0000-0000000f0005'::uuid, null, 100);`,
      },
    },
  ],
  [
    'route_coverage_run_source',
    {
      why: 'the route a run is scored against (decisions § 3011): drops `private.is_route_visible_to`, which keeps a link to a route the runner cannot see from being measured; keeps the run id and the link join, which say which run the pass is asking about',
      sql: `create or replace function public.route_coverage_run_source(p_run_id uuid)
 returns table(route_id uuid, waypoints jsonb, line_start_m double precision, line_md5 text, segments jsonb)
 language sql stable security definer set search_path to 'public', 'private', 'pg_temp'
as $neutralised$
  select ro.id,
         ro.waypoints,
         0::double precision,
         md5(ro.waypoints::text),
         coalesce((
           select jsonb_agg(
                    jsonb_build_object(
                      'id', s.id,
                      'start_distance_m', s.start_distance_m,
                      'end_distance_m', s.end_distance_m)
                    order by s.start_distance_m, s.id)
             from public.segments s
            where s.route_id = ro.id
         ), '[]'::jsonb)
    from public.runs r
    join public.routes ro on ro.id = r.route_id
   where r.id = p_run_id
     and ${mine('r')};
$neutralised$;`,
      subject: 'runs r',
      witness: {
        setup: `insert into routes (id, user_id, name, waypoints, distance_m, is_public)
                 values ('00000000-0000-0000-0000-0000000f0011',
                         (select id from auth.users
                           where id <> (select user_id from runs order by id limit 1)
                           order by id desc limit 1),
                         'guard witness',
                         '[{"lat":-61.0,"lng":-141.0},{"lat":-61.002,"lng":-141.0}]', 222, false);
                update runs set route_id = '00000000-0000-0000-0000-0000000f0011'
                 where id = (select id from runs order by id limit 1);`,
        probe: `select count(*) from route_coverage_run_source(
                  (select id from runs order by id limit 1));`,
      },
    },
  ],
  // ── Relations Postgres calls SECURITY INVOKER that still filter for
  // themselves ──
  //
  // The catalogue's `prosecdef` says which privileges a routine runs with, not
  // whether it carries an access predicate. Every RPC below is SECURITY
  // INVOKER, so the first operator reaches the RLS on the tables it reads — and
  // is still inert against it, because the refusal is a `= auth.uid()` (or a
  // `shadow_hidden = false`) written into the body. Measured, not assumed: all
  // seven survived the first operator on a database where their fixtures exist,
  // which is how they were found.
  //
  // One thing a kill over these proves less than it does elsewhere. Where the
  // assertion carries a subject selector of its own — a search string, an
  // exercise name — the row revealed is the subject. Where the caller's own
  // identity IS the only selector ("a stranger sees NONE of the lifter's
  // sets"), a permissive replacement also reveals the seed's rows, so the kill
  // says a subject exists in this transaction rather than that the test built
  // one. Recorded in followups.md rather than papered over.
  [
    'search_clubs',
    {
      why: "drops `is_public = true`, `shadow_hidden = false` and `kind = 'club'` (a posted run's host club stays out of search); keeps the name / location / radius match, which is the search the caller asked for",
      sql: `create or replace function public.search_clubs(
   p_query text default null::text,
   p_center_lng double precision default null::double precision,
   p_center_lat double precision default null::double precision,
   p_radius_m double precision default 80000, p_limit integer default 60)
 returns setof clubs
 language sql stable set search_path to 'public', 'extensions'
as $neutralised$
  with center as (
    select case
      when p_center_lng is not null and p_center_lat is not null
      then ST_SetSRID(ST_MakePoint(p_center_lng, p_center_lat), 4326)::geography
    end as pt
  )
  select c.id, c.owner_id, c.name, c.slug, c.description, c.avatar_url,
         c.location_label, c.is_public, c.created_at, c.updated_at, c.join_policy,
         null::text, c.location_point, c.member_count, c.is_verified,
         c.requires_activity_waiver, c.website_url, c.instagram_url, c.strava_url,
         c.facebook_url, c.shadow_hidden, c.strava_club_id, c.kind
  from clubs c, center
  where (
      p_query is null
      or c.name ilike '%' || private.like_escape(p_query) || '%'
      or c.location_label ilike '%' || private.like_escape(p_query) || '%'
      or (
        center.pt is not null
        and c.location_point is not null
        and ST_DWithin(c.location_point, center.pt, p_radius_m)
      )
    )
    and ${mine('c')}
  limit p_limit;
$neutralised$;`,
      subject: 'clubs c',
      witness: {
        setup: `update clubs set shadow_hidden = true
                 where id = (select id from clubs where is_public order by id limit 1);`,
        probe: `select count(*) from search_clubs(
                  (select name from clubs where is_public order by id limit 1))
                 where id = (select id from clubs where is_public order by id limit 1);`,
      },
    },
  ],
  [
    'get_run_park_course_attempts',
    {
      why: 'drops `a.user_id = auth.uid()`; keeps the run the caller asked about and the joins to its course and park',
      sql: `create or replace function public.get_run_park_course_attempts(p_run_id uuid)
 returns table(park_course_id uuid, course_name text, park_name text, region_code text,
               park_slug text, course_slug text, outcome text, progress_m integer,
               course_m integer, missed_checkpoint smallint, checkpoint_count smallint)
 language sql stable set search_path to 'public'
as $neutralised$
  select a.park_course_id, gs.name, pk.name, pk.region_code, pk.slug, pc.slug,
         a.outcome, a.progress_m, a.course_m, a.missed_checkpoint, a.checkpoint_count
    from park_course_attempts a
    join park_courses pc on pc.id = a.park_course_id
    join parks pk on pk.id = pc.park_id
    join global_segments gs on gs.id = pc.global_segment_id
   where a.run_id = p_run_id
     and ${mine('a')};
$neutralised$;`,
      subject: 'park_course_attempts a',
      witness: {
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
   values ('00000000-0000-0000-0000-00000000a7d1', 'guard witness course',
           '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);
 insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
   values ('00000000-0000-0000-0000-00000000a7e1', 'guard-witness-park', 'guard witness park',
           'state', 'US-VA', 'US', 'America/New_York', true);
 insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source, checkpoints)
   values ('00000000-0000-0000-0000-00000000a7f1', '00000000-0000-0000-0000-00000000a7e1',
           '00000000-0000-0000-0000-00000000a7d1', 'guard-witness', 'loop', 'osm', '[]');
 insert into park_course_attempts (run_id, user_id, park_course_id, outcome, progress_m, course_m,
                                   missed_checkpoint, checkpoint_count, matcher_version)
   select r.id, r.user_id, '00000000-0000-0000-0000-00000000a7f1', 'stopped_short', 100, 450, null, 0, 4
     from runs r order by r.id limit 1;`,
        probe: `select count(*) from get_run_park_course_attempts((select id from runs order by id limit 1));`,
      },
    },
  ],
  [
    'gym_exercise_names',
    {
      why: 'drops `gw.user_id = auth.uid()`; keeps the blank-name filter and the canonical-key grouping',
      sql: `create or replace function public.gym_exercise_names()
 returns table(exercise_name text, uses integer)
 language sql stable set search_path to 'public'
as $neutralised$
  with norm as (
    select public.normalise_exercise_name(s.exercise_name) as key,
           s.exercise_name as display,
           gw.started_at
    from gym_sets s
    join gym_workouts gw on gw.id = s.workout_id
    where coalesce(public.normalise_exercise_name(s.exercise_name), '') <> ''
      and ${mine('s')}
  ),
  spellings as (
    select key, display, count(*)::int as spelling_uses, max(started_at) as last_used
    from norm group by key, display
  ),
  picked as (
    select key,
           (array_agg(display order by spelling_uses desc, last_used desc, display))[1] as display,
           sum(spelling_uses)::int as uses
    from spellings group by key
  )
  select p.display, p.uses from picked p order by p.uses desc, p.display;
$neutralised$;`,
      subject: 'gym_sets s',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_exercise_names()
                 where exercise_name = 'Pgtap Guard Witness';`,
      },
    },
  ],
  [
    'gym_exercise_records',
    {
      why: 'drops `gw.user_id = auth.uid()`. The replacement returns one row per exercise with the declared shape rather than re-deriving every best: the assertion counts rows, and a re-derivation would be one more copy of the real aggregation to keep in step',
      sql: `create or replace function public.gym_exercise_records()
 returns table(exercise_name text, heaviest_weight_kg numeric, heaviest_weight_reps integer,
               best_volume_kg numeric, best_est_1rm_kg numeric,
               last_performed_at timestamptz, session_count integer)
 language sql stable set search_path to 'public'
as $neutralised$
  select
    (array_agg(s.exercise_name order by gw.started_at desc))[1],
    max(s.weight_kg),
    max(s.reps),
    max(s.weight_kg * s.reps),
    max(s.weight_kg),
    max(gw.started_at),
    count(distinct s.workout_id)::int
  from gym_sets s
  join gym_workouts gw on gw.id = s.workout_id
  where btrim(coalesce(s.exercise_name, '')) <> ''
    and ${mine('s')}
  group by regexp_replace(lower(btrim(s.exercise_name)), '\s+', ' ', 'g');
$neutralised$;`,
      subject: 'gym_sets s',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_exercise_records()
                 where exercise_name = 'Pgtap Guard Witness';`,
      },
    },
  ],
  [
    'gym_exercise_set_history',
    {
      why: 'drops `gw.user_id = auth.uid()`; keeps the normalised exercise-name match, which is the subject the caller named',
      sql: `create or replace function public.gym_exercise_set_history(p_name text)
 returns table(workout_id uuid, started_at timestamptz, exercise_name text, reps integer,
               weight_kg numeric, rpe numeric, duration_s integer, set_type text)
 language sql stable set search_path to 'public'
as $neutralised$
  select s.workout_id, gw.started_at, s.exercise_name, s.reps, s.weight_kg,
         s.rpe, s.duration_s, s.set_type
  from gym_sets s
  join gym_workouts gw on gw.id = s.workout_id
  where regexp_replace(lower(btrim(s.exercise_name)), '\s+', ' ', 'g')
      = regexp_replace(lower(btrim(p_name)), '\s+', ' ', 'g')
    and ${mine('s')};
$neutralised$;`,
      subject: 'gym_sets s',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_exercise_set_history('Pgtap Guard Witness');`,
      },
    },
  ],
  [
    'gym_exercise_set_history_batch',
    {
      why: 'drops `gw.user_id = auth.uid()`; keeps the normalised name-array match',
      sql: `create or replace function public.gym_exercise_set_history_batch(p_names text[])
 returns table(normalised_name text, workout_id uuid, started_at timestamptz, exercise_name text,
               reps integer, weight_kg numeric, rpe numeric, duration_s integer, set_type text)
 language sql stable set search_path to 'public'
as $neutralised$
  select regexp_replace(lower(btrim(s.exercise_name)), '\s+', ' ', 'g'),
         s.workout_id, gw.started_at, s.exercise_name, s.reps, s.weight_kg,
         s.rpe, s.duration_s, s.set_type
  from gym_sets s
  join gym_workouts gw on gw.id = s.workout_id
  where regexp_replace(lower(btrim(s.exercise_name)), '\s+', ' ', 'g') in (
      select regexp_replace(lower(btrim(n)), '\s+', ' ', 'g')
      from unnest(coalesce(p_names, '{}'::text[])) as n
      where btrim(coalesce(n, '')) <> ''
    )
    and ${mine('s')};
$neutralised$;`,
      subject: 'gym_sets s',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_exercise_set_history_batch(
                  array['Pgtap Guard Witness']);`,
      },
    },
  ],
  [
    'gym_exercise_sets',
    {
      why: 'drops `gw.user_id = auth.uid()`; keeps the normalised name-array match',
      sql: `create or replace function public.gym_exercise_sets(p_names text[])
 returns table(set_id uuid, normalised_name text, workout_id uuid, started_at timestamptz,
               exercise_name text, reps integer, weight_kg numeric, rpe numeric,
               duration_s integer, set_type text)
 language sql stable set search_path to 'public'
as $neutralised$
  select s.id, s.exercise_key, s.workout_id, gw.started_at, s.exercise_name, s.reps,
         s.weight_kg, s.rpe, s.duration_s, s.set_type
  from gym_sets s
  join gym_workouts gw on gw.id = s.workout_id
  where s.exercise_key <> ''
    and s.exercise_key in (select normalise_exercise_name(n) from unnest(p_names) as n)
    and ${mine('s')};
$neutralised$;`,
      subject: 'gym_sets s',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_exercise_sets(array['Pgtap Guard Witness']);`,
      },
    },
  ],
  [
    'gym_workout_summaries',
    {
      why: 'drops `gw.user_id = auth.uid()` from the `mine` CTE the whole body hangs off; the listing, the per-workout exercise count and the ordering are left as written',
      sql: `create or replace function public.gym_workout_summaries(p_limit integer default 100)
 returns table(workout_id uuid, exercise_count integer, is_pr boolean)
 language sql stable set search_path to 'public'
as $neutralised$
  with mine as (
    select gw.id, gw.started_at from gym_workouts gw where ${mine('gw')}
  ),
  listed as (
    select m.id, m.started_at from mine m
    order by m.started_at desc, m.id desc
    limit greatest(coalesce(p_limit, 100), 0)
  ),
  norm as (
    select s.workout_id, m.started_at,
           regexp_replace(lower(btrim(s.exercise_name)), '\s+', ' ', 'g') as key
    from gym_sets s
    join mine m on m.id = s.workout_id
    where btrim(coalesce(s.exercise_name, '')) <> ''
  ),
  counts as (
    select n.workout_id, count(distinct n.key)::int as exercise_count
    from norm n join listed l on l.id = n.workout_id
    group by n.workout_id
  )
  select l.id, coalesce(c.exercise_count, 0), false
  from listed l
  left join counts c on c.workout_id = l.id
  order by l.started_at desc, l.id desc;
$neutralised$;`,
      subject: 'gym_workouts gw — the `mine` CTE the whole body hangs off',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from gym_workout_summaries()
                 where workout_id = '00000000-0000-0000-0000-00000000c001';`,
      },
    },
  ],
  [
    'get_my_profile',
    {
      why: 'drops `id = auth.uid()`, the self-only filter that is the whole of its access control; the function takes no argument, so there is no subject selector to keep',
      sql: `create or replace function public.get_my_profile()
 returns setof public.user_profiles
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select * from public.user_profiles u where ${mine('u')};
$neutralised$;`,
      subject: 'user_profiles u',
      witness: {
        // The caller is nobody in particular, so the real function's
        // `id = auth.uid()` hides the profile row the witness just touched.
        setup: `update user_profiles set display_name = display_name
                 where id = (select id from user_profiles order by id limit 1);
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-0000000c0ffe"}', true);`,
        probe: `select count(*) from get_my_profile();`,
      },
    },
  ],
  [
    'run_streaks_for_user',
    {
      why: 'drops `r.user_id = auth.uid()`; keeps the timezone bucketing and the optional source filter, both of which are the question the caller asked',
      sql: `create or replace function public.run_streaks_for_user(
   p_tz text default 'UTC'::text, p_source text default null::text)
 returns table(current_streak integer, best_streak integer)
 language sql stable set search_path to 'public'
as $neutralised$
  with days as (
    select distinct (r.started_at at time zone p_tz)::date as d
    from runs r
    where (p_source is null or r.source = p_source)
      and (r.started_at at time zone p_tz)::date <= (now() at time zone p_tz)::date
      and ${mine('r')}
  ),
  islands as (
    select d, d - (row_number() over (order by d))::int as grp from days
  ),
  lens as (
    select count(*)::int as len, max(d) as island_end from islands group by grp
  )
  select
    coalesce((select len from lens
               where island_end >= (now() at time zone p_tz)::date - 1), 0),
    coalesce((select max(len) from lens), 0);
$neutralised$;`,
      subject: 'runs r',
      witness: {
        // A streak RPC always returns exactly one row, so a row count would
        // read 1 whether or not anything was revealed. The probe is the value.
        // The caller is nobody in particular, so the real relation's
        // `user_id = auth.uid()` hides the run the witness just filed.
        setup: `insert into runs (id, user_id, started_at, distance_m, duration_s, source)
                 values ('00000000-0000-0000-0000-00000000c010',
                         (select id from auth.users order by id limit 1),
                         now() - interval '400 days', 1000, 600, 'app');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-0000000c0ffe"}', true);`,
        probe: `select best_streak from run_streaks_for_user('UTC');`,
      },
    },
  ],
  [
    'browse_public_challenges',
    {
      why: "drops `c.is_public = true`; keeps the still-open-to-join window, the already-joined exclusion and the throwaway suppression, none of which are about permission",
      sql: `create or replace function public.browse_public_challenges(
   p_search text default null::text, p_limit integer default 24, p_offset integer default 0)
 returns table(id uuid, creator_id uuid, club_id uuid, title text, description text,
               metric text, scope text, goal_value numeric, activity_type text,
               starts_at timestamptz, ends_at timestamptz, is_public boolean,
               created_at timestamptz, participant_count integer, is_official boolean)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select c.id, c.creator_id, c.club_id, c.title, c.description, c.metric, c.scope,
         c.goal_value, c.activity_type, c.starts_at, c.ends_at, c.is_public,
         c.created_at, c.participant_count,
         private.is_official_publisher(c.club_id, c.creator_id)
  from challenges c
  where c.ends_at > now()
    and not exists (
      select 1 from challenge_participants pj
      where pj.challenge_id = c.id and pj.user_id = auth.uid()
    )
    and (
      c.participant_count > 0
      or c.created_at >= now() - interval '7 days'
      or c.creator_id = auth.uid()
    )
    and (
      p_search is null
      or btrim(p_search) = ''
      or c.title ilike '%' || btrim(p_search) || '%'
      or c.description ilike '%' || btrim(p_search) || '%'
    )
    and ${mine('c')}
  limit greatest(0, least(coalesce(p_limit, 24), 100))
  offset greatest(0, coalesce(p_offset, 0));
$neutralised$;`,
      subject: 'challenges c',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select c.id::text from challenges c
                    where c.is_public = true and c.ends_at > now()
                      and (c.participant_count > 0 or c.created_at >= now() - interval '7 days')
                    order by c.id limit 1), true);
                update challenges set is_public = false
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
        probe: `select count(*) from browse_public_challenges()
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
      },
    },
  ],
  [
    'challenge_invite_preview',
    {
      why: 'drops the challenge_invite_links gate, the club_vs_club exclusion, the shadow-hidden-creator and block-either-way filters and the creator id / name masks, the whole access control here; keeps `t.token = p_token`, the subject selector',
      sql: `create or replace function public.challenge_invite_preview(p_token text)
 returns table(id uuid, title text, description text, metric text, scope text,
               goal_value numeric, activity_type text, starts_at timestamptz,
               ends_at timestamptz, is_public boolean, participant_count integer,
               creator_id uuid, creator_name text, joined boolean)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select c.id, c.title, c.description, c.metric, c.scope, c.goal_value,
         c.activity_type, c.starts_at, c.ends_at, c.is_public, c.participant_count,
         c.creator_id, p.display_name, false
    from private.challenge_invite_tokens t
    join challenges c on c.id = t.challenge_id
    left join user_profiles p on p.id = c.creator_id
   where t.token = p_token
     and ${mine('t')};
$neutralised$;`,
      subject: 'private.challenge_invite_tokens t',
      witness: {
        setup: `insert into user_profiles (id, display_name, shadow_hidden)
                 values ((select id from auth.users order by id limit 1), 'pgtap guard witness', true)
                 on conflict (id) do update set shadow_hidden = true;
                insert into challenges (id, creator_id, title, metric, scope, goal_value,
                                        starts_at, ends_at, is_public)
                 values ('00000000-0000-0000-0000-00000000c1a1',
                         (select id from auth.users order by id limit 1), 'pgtap guard witness',
                         'distance', 'individual', 1000, now(), now() + interval '1 day', false);
                insert into private.challenge_invite_tokens (challenge_id, token)
                 values ('00000000-0000-0000-0000-00000000c1a1', 'pgtap-guard-witness');`,
        probe: `select count(*) from challenge_invite_preview('pgtap-guard-witness');`,
      },
    },
  ],
  [
    'route_attempts',
    {
      why: 'drops `r.user_id = auth.uid()`, the only thing that keeps one runner out of another runner\'s times on a route. Keeps the route named by the argument and the join to the verdict on that same route',
      sql: `create or replace function public.route_attempts(p_route_id uuid)
 returns table(run_id uuid, started_at timestamptz, distance_m numeric, duration_s integer,
               activity_type text, scored boolean, is_attempt boolean, covered_fraction double precision)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $neutralised$
  select r.id, r.started_at, r.distance_m, r.duration_s, r.activity_type,
         c.run_id is not null, coalesce(c.is_attempt, false), c.covered_m / c.route_m
    from public.runs r
    left join public.run_route_coverage c on c.run_id = r.id and c.route_id = r.route_id
   where r.route_id = p_route_id
     and ${mine('r')}
   order by r.duration_s, r.id
   limit 2000;
$neutralised$;`,
      subject: 'runs r — the linked runs listed',
      witness: {
        // A run on a public route, read by a second user who may see the route
        // and still must not see whose runs are on it.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
                  values ('00000000-0000-0000-0000-00000000c3a1', 'authenticated', 'authenticated',
                          'pgtap-guard-attempts-1@local', '', now(), now()),
                         ('00000000-0000-0000-0000-00000000c3a2', 'authenticated', 'authenticated',
                          'pgtap-guard-attempts-2@local', '', now(), now());
                insert into routes (id, user_id, name, waypoints, distance_m, is_public)
                  values ('00000000-0000-0000-0000-00000000c3b1', '00000000-0000-0000-0000-00000000c3a1',
                          'Guard witness', '[{"lat":47.37,"lng":8.54},{"lat":47.38,"lng":8.55}]', 5000, true);
                insert into runs (id, user_id, route_id, started_at, distance_m, duration_s, source,
                                  activity_type, is_public)
                  values ('00000000-0000-0000-0000-00000000c3c1', '00000000-0000-0000-0000-00000000c3a1',
                          '00000000-0000-0000-0000-00000000c3b1', now() - interval '1 day', 5000, 1500,
                          'app', 'run', true);
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c3a2","role":"authenticated"}', true);`,
        probe: `select count(*) from route_attempts('00000000-0000-0000-0000-00000000c3b1');`,
      },
    },
  ],
  [
    'head_to_head',
    {
      why: "drops every predicate that decides whether the caller may compare against someone: both user_follows edges, the user_blocks check either way, the friend's `profile_private` and `shadow_hidden`, `private.is_route_visible_to` on the target, and the `is_public` / `followers_only` filters on each side's runs. Keeps the subject selectors: the kind and target (and an unknown target's empty return), the catalogue segment's `is_active`, the named friend, the caller never being their own friend, and the DNF / route-coverage / activity-type / positive-time filters, which say which attempts count rather than who may see them",
      sql: `create or replace function public.head_to_head(
  p_kind text, p_target_id uuid, p_friend_id uuid default null, p_activity_type text default 'run')
 returns table(friend_id uuid, friend_display_name text, friend_handle text, friend_avatar_url text,
               target_name text, my_run_id uuid, my_seconds integer, my_started_at timestamptz,
               friend_run_id uuid, friend_seconds integer, friend_started_at timestamptz)
 language plpgsql stable security definer set search_path to 'public', 'private'
as $neutralised$
declare
  v_caller uuid := auth.uid();
  v_name text;
begin
  if v_caller is null then
    raise exception 'head_to_head requires an authenticated caller' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('route', 'segment', 'global_segment') then
    raise exception 'head_to_head: invalid p_kind %', p_kind using errcode = '22023';
  end if;
  if p_target_id is null or p_friend_id = v_caller then
    return;
  end if;
  if p_kind = 'route' then
    select r.name into v_name from public.routes r where r.id = p_target_id;
  elsif p_kind = 'segment' then
    select s.name into v_name from public.segments s where s.id = p_target_id;
  else
    select gs.name into v_name from public.global_segments gs
     where gs.id = p_target_id and gs.is_active = true;
  end if;
  if v_name is null then
    return;
  end if;
  return query
  with attempts as (
    select r.user_id, r.id as run_id, r.duration_s::integer as seconds, r.started_at
      from public.runs r
     where p_kind = 'route' and r.route_id = p_target_id
       and r.is_dnf = false and r.activity_type = p_activity_type
       and exists (
         select 1 from public.run_route_coverage c
          where c.run_id = r.id and c.route_id = r.route_id and c.is_attempt
       )
       and ${mine('r')}
    union all
    select se.user_id, se.run_id, se.time_seconds::integer, se.started_at
      from public.segment_efforts se
      join public.runs r on r.id = se.run_id
     where p_kind = 'segment' and se.segment_id = p_target_id
       and r.is_dnf = false and r.activity_type = p_activity_type
       and ${mine('r')}
    union all
    select ge.user_id, ge.run_id, ge.time_seconds::integer, ge.started_at
      from public.global_segment_efforts ge
      join public.runs r on r.id = ge.run_id
     where p_kind = 'global_segment' and ge.global_segment_id = p_target_id
       and r.is_dnf = false and r.activity_type = p_activity_type
       and ${mine('r')}
  ),
  best as (
    select distinct on (a.user_id) a.user_id, a.run_id, a.seconds, a.started_at
      from attempts a
     where a.seconds > 0
     order by a.user_id, a.seconds asc, a.started_at asc
  ),
  mine as (
    select * from best where best.user_id = v_caller
  ),
  friends as (
    select up.id, up.display_name, up.handle, up.avatar_url
      from public.user_profiles up
     where (p_friend_id is null or up.id = p_friend_id)
       and up.id <> v_caller
  )
  select fr.id, fr.display_name, fr.handle, fr.avatar_url, v_name,
         mine.run_id, mine.seconds, mine.started_at,
         fb.run_id, fb.seconds, fb.started_at
    from mine
    cross join friends fr
    join best fb on fb.user_id = fr.id
   order by lower(coalesce(fr.handle, fr.display_name, '')), fr.id
   limit 100;
end;
$neutralised$;`,
      subject: 'runs r — the attempts compared, not the profiles or follow edges that gate them',
      witness: {
        // Two users of its own, each with a public run on a public route, and
        // no follow edge between them: the real read refuses them as strangers.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
                  values ('00000000-0000-0000-0000-00000000c2a1', 'authenticated', 'authenticated',
                          'pgtap-guard-h2h-1@local', '', now(), now()),
                         ('00000000-0000-0000-0000-00000000c2a2', 'authenticated', 'authenticated',
                          'pgtap-guard-h2h-2@local', '', now(), now());
                insert into user_profiles (id, display_name, age_confirmed_at, terms_accepted_at)
                  values ('00000000-0000-0000-0000-00000000c2a1', 'Guard witness 1', now(), now()),
                         ('00000000-0000-0000-0000-00000000c2a2', 'Guard witness 2', now(), now())
                  on conflict (id) do update set age_confirmed_at = excluded.age_confirmed_at,
                                                 terms_accepted_at = excluded.terms_accepted_at;
                insert into routes (id, user_id, name, waypoints, distance_m, is_public)
                  values ('00000000-0000-0000-0000-00000000c2b1', '00000000-0000-0000-0000-00000000c2a1',
                          'Guard witness', '[{"lat":47.37,"lng":8.54},{"lat":47.38,"lng":8.55}]', 5000, true);
                insert into runs (id, user_id, route_id, started_at, distance_m, duration_s, source,
                                  activity_type, is_public)
                  values ('00000000-0000-0000-0000-00000000c2c1', '00000000-0000-0000-0000-00000000c2a1',
                          '00000000-0000-0000-0000-00000000c2b1', now() - interval '2 days', 5000, 1500,
                          'app', 'run', true),
                         ('00000000-0000-0000-0000-00000000c2c2', '00000000-0000-0000-0000-00000000c2a2',
                          '00000000-0000-0000-0000-00000000c2b1', now() - interval '1 day', 5000, 1600,
                          'app', 'run', true);
                insert into run_route_coverage (run_id, route_id, track_version, measure_version,
                                                route_m, covered_m, reversed, is_attempt)
                  values ('00000000-0000-0000-0000-00000000c2c1', '00000000-0000-0000-0000-00000000c2b1',
                          'guard', 1, 5000, 5000, false, true),
                         ('00000000-0000-0000-0000-00000000c2c2', '00000000-0000-0000-0000-00000000c2b1',
                          'guard', 1, 5000, 5000, false, true);
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c2a1","role":"authenticated"}', true);`,
        probe: `select count(*) from head_to_head('route', '00000000-0000-0000-0000-00000000c2b1');`,
      },
    },
  ],
  [
    'my_share_stats',
    {
      why: "drops the caller-is-owner gates — `owner_id = auth.uid()` on the daily buckets and the per-kind ownership check on each link — the not-authenticated guard, and `private.share_attribution_enabled()`, the fail-closed feature gate. Keeps the 90-day window, a subject selector. The plan-start and challenge-join aggregates are NOT reproduced: every assertion this replacement is run for asks whether the caller sees any link at all, and a second copy of that arithmetic would be one more thing to keep in step for no measurement gained",
      sql: `create or replace function public.my_share_stats()
 returns table(kind text, entity_id uuid, title text, visits integer, ref_visits integer,
               bot_visits integer, signups integer, starts integer, ref_starts integer,
               joins integer, ref_joins integer)
 language sql stable security definer set search_path to 'public', 'private'
as $neutralised$
  select d.kind, d.entity_id,
         case d.kind
           when 'plan' then (select p.name from training_plans p where p.id = d.entity_id)
           when 'challenge' then (select c.title from challenges c where c.id = d.entity_id)
           when 'session' then (select s.title from session_plans s where s.id = d.entity_id)
           when 'workout' then (select w.title from gym_workouts w where w.id = d.entity_id)
         end,
         sum(d.visits)::int, sum(d.ref_visits)::int, sum(d.bot_visits)::int,
         sum(d.signups)::int, 0, 0, 0, 0
    from private.share_link_daily d
   where d.day >= (now() at time zone 'utc')::date - 89
     and ${mine('d')}
   group by d.kind, d.entity_id
   order by sum(d.visits) desc, d.kind, d.entity_id;
$neutralised$;`,
      subject: 'share_link_daily d — the per-link buckets, not the entities they count visits to',
      witness: {
        // A bucket owned by a user of its own, read by a caller who is not
        // that owner: the real view shows a caller only their own links.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
                  values ('00000000-0000-0000-0000-00000000c3a1', 'authenticated', 'authenticated',
                          'pgtap-guard-share@local', '', now(), now());
                insert into private.share_link_daily (kind, entity_id, day, owner_id, visits)
                  values ('profile', '00000000-0000-0000-0000-00000000c3a1', (now() at time zone 'utc')::date,
                          '00000000-0000-0000-0000-00000000c3a1', 1);
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c3b1","role":"authenticated"}', true);`,
        probe: `select count(*) from my_share_stats();`,
      },
    },
  ],
  [
    'clubs_in_bbox',
    {
      why: "drops `is_public = true`, `shadow_hidden = false` and `kind = 'club'` (a posted run's host club stays off the map); keeps the box, the located-club requirement and the limit, which are what the caller asked for",
      sql: `create or replace function public.clubs_in_bbox(
  p_min_lng double precision,
  p_min_lat double precision,
  p_max_lng double precision,
  p_max_lat double precision,
  p_limit integer default 100
)
returns table (
  id uuid,
  name text,
  slug text,
  avatar_url text,
  location_label text,
  member_count integer,
  lng double precision,
  lat double precision,
  is_verified boolean
)
language sql
stable
parallel safe
security definer
set search_path = public, extensions
as $neutralised$
  with bbox as (
    select ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326) as g
  )
  select
    c.id,
    c.name,
    c.slug,
    c.avatar_url,
    c.location_label,
    c.member_count,
    ST_X(c.location_point::geometry) as lng,
    ST_Y(c.location_point::geometry) as lat,
    c.is_verified
  from clubs c, bbox
  where ${mine('c')}
    and c.location_point is not null
    and c.location_point::geometry && bbox.g
  order by c.is_verified desc, c.member_count desc, c.created_at desc, c.id
  limit p_limit;
$neutralised$;`,
      subject: 'clubs c',
      witness: {
        setup: `update clubs set shadow_hidden = true where id = (select id from clubs where kind = 'club' and is_public and location_point is not null order by id limit 1);`,
        probe: `select count(*) from clubs_in_bbox(
                  (select ST_X(location_point::geometry) - 0.01 from clubs where shadow_hidden order by id limit 1),
                  (select ST_Y(location_point::geometry) - 0.01 from clubs where shadow_hidden order by id limit 1),
                  (select ST_X(location_point::geometry) + 0.01 from clubs where shadow_hidden order by id limit 1),
                  (select ST_Y(location_point::geometry) + 0.01 from clubs where shadow_hidden order by id limit 1),
                  1000)
                 where id = (select id from clubs where shadow_hidden order by id limit 1);`,
      },
    },
  ],
  [
    'happening_near',
    {
      why: "drops the events arm's visibility: `e.is_public = true`, the club's `is_public` and `shadow_hidden`, the host-club gate (`kind = 'club'` or the posted-runs flag) and the block check on a posted run's host (decisions § 2993); keeps the distance, the next-occurrence window and the caps, which are what the caller asked for. The club, race, course and route arms are unchanged",
      sql: `create or replace function public.happening_near(
  p_lat double precision,
  p_lng double precision,
  p_radius_m double precision default null
)
returns table (
  kind text,
  id uuid,
  name text,
  lat double precision,
  lng double precision,
  distance_m double precision,
  starts_at timestamptz,
  details jsonb,
  search_radius_m double precision,
  widened boolean,
  fallback boolean
)
language sql
stable
security definer
set search_path = public, extensions
as $neutralised$
  with cfg as (
    select
      50000::double precision  as default_radius_m,
      200000::double precision as widened_radius_m,
      5  as cap_per_kind,
      20 as cap_total
  ),
  here as (
    select
      ST_SetSRID(ST_MakePoint(p_lng, p_lat), 4326)::geography as g,
      least(greatest(coalesce(p_radius_m, cfg.default_radius_m), 1000), cfg.widened_radius_m) as asked_m,
      cfg.widened_radius_m,
      cfg.cap_per_kind,
      cfg.cap_total
    from cfg
  ),
  ev as (
    select
      1 as kind_rank,
      'event'::text as kind,
      e.id,
      e.title as name,
      c.location_point as pt,
      ST_Distance(c.location_point, here.g) as distance_m,
      nx.starts_at,
      jsonb_build_object(
        'club_id', c.id,
        'club_name', c.name,
        'club_slug', c.slug,
        'category', e.category,
        'discipline', e.discipline,
        'recurrence_freq', e.recurrence_freq,
        'timezone', e.timezone,
        'duration_min', e.duration_min,
        'host_run', c.kind = 'host'
      ) as details
    from events e
    join clubs c
      on c.id = e.club_id
     and c.location_point is not null
    cross join here
    cross join lateral (
      select case
        when e.recurrence_freq is null then e.starts_at
        else (select min(t) from private.event_occurrences(e.id, now(), now() + interval '35 days') as t)
      end as starts_at
    ) nx
    where ${mine('e')}
      and ST_DWithin(c.location_point, here.g, here.widened_radius_m)
      and nx.starts_at is not null
      and nx.starts_at >= now()
    order by ST_Distance(c.location_point, here.g), nx.starts_at, e.id
    limit (select cap_per_kind from cfg)
  ),
  cl as (
    select
      2 as kind_rank,
      'club'::text as kind,
      c.id,
      c.name,
      c.location_point as pt,
      ST_Distance(c.location_point, here.g) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'slug', c.slug,
        'avatar_url', c.avatar_url,
        'location_label', c.location_label,
        'member_count', c.member_count,
        'is_verified', c.is_verified
      ) as details
    from clubs c
    cross join here
    where c.is_public = true
      and c.shadow_hidden = false
      and c.kind = 'club'
      and c.location_point is not null
      and ST_DWithin(c.location_point, here.g, here.widened_radius_m)
    order by ST_Distance(c.location_point, here.g), c.id
    limit (select cap_per_kind from cfg)
  ),
  ra as (
    select
      3 as kind_rank,
      'race'::text as kind,
      l.id,
      l.name,
      coalesce(cr.start_point, l.location_point) as pt,
      ST_Distance(coalesce(cr.start_point, l.location_point), here.g) as distance_m,
      (l.race_date::timestamp at time zone 'UTC') as starts_at,
      jsonb_build_object(
        'race_date', l.race_date,
        'distance_m', l.distance_m,
        'location_label', l.location_label,
        'has_course', cr.id is not null
      ) as details
    from race_listings l
    left join public_routes pr on pr.id = l.route_id
    left join routes cr on cr.id = pr.id
    cross join here
    where l.is_verified = true
      and l.race_date >= current_date
      and l.race_date <= current_date + 183
      and coalesce(cr.start_point, l.location_point) is not null
      and ST_DWithin(coalesce(cr.start_point, l.location_point), here.g, here.widened_radius_m)
    order by ST_Distance(coalesce(cr.start_point, l.location_point), here.g), l.race_date, l.id
    limit (select cap_per_kind from cfg)
  ),
  pc as (
    select
      4 as kind_rank,
      'park_course'::text as kind,
      k.id,
      gs.name,
      coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography) as pt,
      ST_Distance(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g
      ) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'park_id', p.id,
        'park_name', p.name,
        'park_slug', p.slug,
        'park_region_code', p.region_code,
        'course_slug', k.slug,
        'course_shape', k.course_shape,
        'status', k.status,
        'difficulty', k.difficulty,
        'distance_m', gs.distance_m
      ) as details
    from park_courses k
    join parks p on p.id = k.park_id and p.is_active = true
    join global_segments gs on gs.id = k.global_segment_id
    left join routes r on r.id = k.route_id
    cross join here
    where k.status <> 'closed'
      and ST_DWithin(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g, here.widened_radius_m
      )
    order by ST_Distance(
        coalesce(r.start_point, ST_SetSRID(ST_MakePoint(p.centroid_lng, p.centroid_lat), 4326)::geography),
        here.g
      ), k.id
    limit (select cap_per_kind from cfg)
  ),
  rt as (
    select
      5 as kind_rank,
      'route'::text as kind,
      r.id,
      r.name,
      r.start_point as pt,
      ST_Distance(r.start_point, here.g) as distance_m,
      null::timestamptz as starts_at,
      jsonb_build_object(
        'slug', pr.slug,
        'distance_m', pr.distance_m,
        'elevation_m', pr.elevation_m,
        'surface', pr.surface,
        'run_count', pr.run_count,
        'is_featured', pr.is_featured,
        'is_official', pr.is_official
      ) as details
    from public_routes pr
    join routes r on r.id = pr.id
    cross join here
    where r.start_point is not null
      and r.followers_only = false
      and (pr.is_featured = true or pr.is_official = true or coalesce(pr.run_count, 0) > 0)
      and ST_DWithin(r.start_point, here.g, here.widened_radius_m)
    order by ST_Distance(r.start_point, here.g), r.id
    limit (select cap_per_kind from cfg)
  ),
  cand as (
    select * from ev
    union all select * from cl
    union all select * from ra
    union all select * from pc
    union all select * from rt
  ),
  pick as (
    select
      case when exists (select 1 from cand, here where cand.distance_m <= here.asked_m)
           then here.asked_m else here.widened_radius_m end as radius_m,
      not exists (select 1 from cand, here where cand.distance_m <= here.asked_m) as widened
    from here
  ),
  chosen as (
    select cand.*
    from cand, pick
    where cand.distance_m <= pick.radius_m
    order by cand.kind_rank, cand.distance_m, cand.id
    limit (select cap_total from cfg)
  )
  select x.kind, x.id, x.name, x.lat, x.lng, x.distance_m, x.starts_at, x.details,
         x.search_radius_m, x.widened, x.fallback
  from (
    select
      chosen.kind_rank,
      chosen.kind,
      chosen.id,
      chosen.name,
      ST_Y(chosen.pt::geometry) as lat,
      ST_X(chosen.pt::geometry) as lng,
      chosen.distance_m,
      chosen.starts_at,
      chosen.details,
      pick.radius_m as search_radius_m,
      pick.widened,
      false as fallback
    from chosen, pick
    union all
    select
      99, 'fallback'::text, null, null, null, null, null, null, '{}'::jsonb,
      here.widened_radius_m, here.asked_m < here.widened_radius_m, true
    from here
    where not exists (select 1 from chosen)
  ) x
  order by x.kind_rank, x.distance_m, x.id;
$neutralised$;`,
      subject: 'events e',
      witness: {
        setup: `update events set is_public = false
                 where id = (select h.id from clubs c
                   cross join lateral happening_near(ST_Y(c.location_point::geometry), ST_X(c.location_point::geometry)) h
                   where c.location_point is not null and c.kind = 'club' and h.kind = 'event'
                   order by c.id, h.id limit 1);`,
        probe: `select count(*) from happening_near(
                  (select ST_Y(c.location_point::geometry) from events e join clubs c on c.id = e.club_id where e.id = (select id from events where not is_public order by id limit 1)),
                  (select ST_X(c.location_point::geometry) from events e join clubs c on c.id = e.club_id where e.id = (select id from events where not is_public order by id limit 1)))
                 where id = (select id from events where not is_public order by id limit 1);`,
      },
    },
  ],
  [
    'public_events_in_bbox',
    {
      why: "drops the visibility of the event and its club: `e.is_public = true`, the club's `is_public` and `shadow_hidden`, the host-club gate (`kind = 'club'` or the posted-runs flag) and the block check on a posted run's host (decisions § 2993). Keeps the bbox, the located-club join, the occurrence window and the cap, which are what the caller asked for. The function is SECURITY INVOKER, but the block check is a SECURITY DEFINER helper in its own WHERE, so widening row-level security cannot reach it",
      sql: `create or replace function public.public_events_in_bbox(
  p_min_lng double precision,
  p_min_lat double precision,
  p_max_lng double precision,
  p_max_lat double precision,
  p_limit integer default 200,
  p_days integer default 183
)
returns table (
  id uuid,
  title text,
  category text,
  starts_at timestamptz,
  timezone text,
  duration_min integer,
  recurrence_freq text,
  recurrence_byday text[],
  recurrence_until timestamptz,
  recurrence_count integer,
  cancelled_starts timestamptz[],
  club_id uuid,
  club_name text,
  club_slug text,
  lng double precision,
  lat double precision,
  host_run boolean,
  park_course jsonb
)
language sql
stable
security invoker
set search_path = public, extensions
as $neutralised$
  with candidates as (
    select
      e.id,
      e.title,
      e.category,
      e.starts_at,
      e.timezone,
      e.duration_min,
      e.recurrence_freq,
      e.recurrence_byday,
      e.recurrence_until,
      e.recurrence_count,
      x.cancelled_starts,
      c.id as club_id,
      c.name as club_name,
      c.slug as club_slug,
      ST_X(c.location_point::geometry) as lng,
      ST_Y(c.location_point::geometry) as lat,
      c.kind = 'host' as host_run,
      pk.course as park_course,
      private.public_event_next_occurrence(
        e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
        e.recurrence_count, e.timezone, now(),
        now() + make_interval(days => least(greatest(coalesce(p_days, 183), 1), 366)),
        x.cancelled_starts
      ) as next_at
    from events e
    join clubs c
      on c.id = e.club_id
     and c.location_point is not null
    cross join lateral (
      select coalesce(array_agg(q.instance_start order by q.instance_start), '{}') as cancelled_starts
        from event_exceptions q
       where q.event_id = e.id
         and q.instance_start >= now()
    ) x
    left join lateral (
      select jsonb_build_object(
        'id', k.id,
        'slug', k.slug,
        'status', k.status,
        'season_reopens_on', k.season_reopens_on,
        'global_segments', jsonb_build_object('name', gs.name, 'distance_m', gs.distance_m),
        'parks', jsonb_build_object('name', p.name, 'slug', p.slug, 'region_code', p.region_code)
      ) as course
        from park_courses k
        join parks p on p.id = k.park_id and p.is_active = true
        join global_segments gs on gs.id = k.global_segment_id and gs.is_active = true
       where k.id = e.park_course_id
    ) pk on true
    where ${mine('e')}
      and c.location_point::geometry
          && ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)
      and (e.recurrence_freq is not null or e.starts_at >= now())
      and (e.recurrence_until is null or e.recurrence_until >= now())
  )
  select
    k.id, k.title, k.category, k.starts_at, k.timezone, k.duration_min,
    k.recurrence_freq, k.recurrence_byday, k.recurrence_until, k.recurrence_count,
    k.cancelled_starts, k.club_id, k.club_name, k.club_slug, k.lng, k.lat, k.host_run,
    k.park_course
  from candidates k
  where k.next_at is not null
  order by k.next_at, k.id
  limit least(greatest(coalesce(p_limit, 200), 1), 500);
$neutralised$;`,
      subject: 'events e',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select b.id::text from public_events_in_bbox(-180, -90, 180, 90, 500) b
                    order by b.id limit 1), true);
                update events set is_public = false
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
        probe: `select count(*) from public_events_in_bbox(-180, -90, 180, 90, 500)
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
      },
    },
  ],
  [
    'search_public_events',
    {
      why: "drops `e.is_public = true`, the `clubs.is_public = true` join term and the block check on a posted run's host (decisions § 2993) — the predicates that keep a members-only event, a private club's event and a blocked host's run out of discovery. Every other filter is the search the caller typed and stays, so an assertion about one of THOSE cannot be killed by this replacement",
      sql: `create or replace function public.search_public_events(
  p_query      text default null,
  p_category   text default null,
  p_cadence    text default null,
  p_byday      text default null,
  p_paid       text default null,
  p_time       text default null,
  p_center_lng double precision default null,
  p_center_lat double precision default null,
  p_radius_m   double precision default 50000,
  p_limit      int  default 60
) returns table (
  id              uuid,
  club_id         uuid,
  club_name       text,
  club_slug       text,
  title           text,
  category        text,
  discipline      text,
  starts_at       timestamptz,
  timezone        text,
  duration_min    integer,
  recurrence_freq text,
  recurrence_byday text[],
  capacity        integer,
  price_cents     integer,
  currency        text,
  distance_m      double precision,
  host_run        boolean,
  park_course     jsonb
) language sql stable security invoker set search_path = public, extensions as $neutralised$
  with center as (
    select case
      when p_center_lng is not null and p_center_lat is not null
      then ST_SetSRID(ST_MakePoint(p_center_lng, p_center_lat), 4326)::geography
    end as pt
  )
  select
    e.id,
    e.club_id,
    c.name,
    c.slug,
    e.title,
    e.category,
    e.discipline,
    e.starts_at,
    e.timezone,
    e.duration_min,
    e.recurrence_freq,
    e.recurrence_byday,
    e.capacity,
    pr.price_cents,
    pr.currency,
    case when center.pt is not null and c.location_point is not null
      then ST_Distance(c.location_point, center.pt)
      else null
    end as distance_m,
    c.kind = 'host' as host_run,
    pk.course as park_course
  from events e
  join clubs c
    on c.id = e.club_id
   and (c.kind = 'club' or private.clubless_group_runs_enabled())
  cross join center
  cross join lateral (
    select case extract(
                  isodow from e.starts_at at time zone coalesce(e.timezone, 'UTC')
                )::int
             when 1 then 'MO' when 2 then 'TU' when 3 then 'WE'
             when 4 then 'TH' when 5 then 'FR' when 6 then 'SA'
             when 7 then 'SU' end as code
  ) wd
  left join lateral (
    select min(price_cents) as price_cents,
           (array_agg(currency order by price_cents))[1] as currency
    from event_pricing ep
    where ep.event_id = e.id
  ) pr on true
  left join lateral (
    select jsonb_build_object(
      'id', k.id,
      'slug', k.slug,
      'status', k.status,
      'season_reopens_on', k.season_reopens_on,
      'global_segments', jsonb_build_object('name', gs.name, 'distance_m', gs.distance_m),
      'parks', jsonb_build_object('name', p.name, 'slug', p.slug, 'region_code', p.region_code)
    ) as course
      from park_courses k
      join parks p on p.id = k.park_id and p.is_active = true
      join global_segments gs on gs.id = k.global_segment_id and gs.is_active = true
     where k.id = e.park_course_id
  ) pk on true
  where
    ${mine('e')}
    and (e.recurrence_freq is not null or e.starts_at >= now())
    and (
      p_query is null
      or e.discipline ilike '%' || private.like_escape(p_query) || '%'
      or e.title ilike '%' || private.like_escape(p_query) || '%'
    )
    and (p_category is null or e.category = p_category)
    and (
      p_cadence is null
      or (p_cadence = 'one_off' and e.recurrence_freq is null)
      or (p_cadence <> 'one_off' and e.recurrence_freq = p_cadence)
    )
    and (
      p_byday is null
      or (
        e.recurrence_freq in ('weekly', 'biweekly')
        and coalesce(nullif(e.recurrence_byday, '{}'::text[]), array[wd.code]) @> array[p_byday]
      )
      or (e.recurrence_freq is null and wd.code = p_byday)
    )
    and (
      p_paid is null
      or (p_paid = 'paid' and pr.price_cents is not null)
      or (p_paid = 'free' and pr.price_cents is null)
    )
    and (
      p_time is null
      or case
           when extract(hour from e.starts_at at time zone coalesce(e.timezone, 'UTC'))::int
                between 5 and 11 then 'morning'
           when extract(hour from e.starts_at at time zone coalesce(e.timezone, 'UTC'))::int
                between 12 and 16 then 'afternoon'
           else 'evening'
         end = p_time
    )
    and (
      center.pt is null
      or (
        c.location_point is not null
        and ST_DWithin(c.location_point, center.pt, p_radius_m)
      )
    )
  order by
    case when center.pt is not null and c.location_point is not null
      then ST_Distance(c.location_point, center.pt)
      else null
    end asc nulls last,
    e.starts_at asc nulls last,
    e.created_at desc
  limit greatest(1, least(p_limit, 200));
$neutralised$;`,
      subject: 'events e',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select e.id::text from events e
                     join clubs c on c.id = e.club_id and c.is_public = true
                    where e.is_public = true
                      and (e.recurrence_freq is not null or e.starts_at >= now())
                    order by e.id limit 1), true);
                update events set is_public = false
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
        probe: `select count(*) from search_public_events()
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
      },
    },
  ],
  [
    'park_course_group_runs',
    {
      why: "drops the two predicates that keep a posted run off a park or course page: the host-club gate (`kind = 'club'` or the posted-runs flag) and the block check on a posted run's host (decisions § 3339). Keeps the course ids, the still-ahead window, the next-occurrence order and the cap, which are what the caller asked for. The function is SECURITY INVOKER and the events and clubs policies still decide the rest, but both dropped checks are SECURITY DEFINER helpers in its own join, so widening row-level security cannot reach them",
      sql: `create or replace function public.park_course_group_runs(p_course_ids uuid[])
 returns table(
   id uuid, title text, starts_at timestamptz, timezone text, recurrence_freq text,
   recurrence_byday text[], recurrence_until timestamptz, recurrence_count integer,
   park_course_id uuid, clubs jsonb
 )
 language sql stable security invoker set search_path to 'public', 'extensions'
as $neutralised$
  with candidates as materialized (
    select
      e.id, e.title, e.starts_at, e.timezone, e.recurrence_freq, e.recurrence_byday,
      e.recurrence_until, e.recurrence_count, e.park_course_id,
      jsonb_build_object('name', c.name, 'slug', c.slug, 'kind', c.kind) as clubs,
      private.public_event_next_occurrence(
        e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
        e.recurrence_count, coalesce(e.timezone, 'UTC'), now(),
        now() + interval '87600 hours',
        (select array_agg(x.instance_start)
           from event_exceptions x
          where x.event_id = e.id
            and x.instance_start >= now())
      ) as next_at
    from events e
    join clubs c on c.id = e.club_id
    where ${mine('e')}
      and e.park_course_id = any (p_course_ids[1:100])
      and (
        e.starts_at >= now()
        or (
          e.recurrence_freq is not null
          and (e.recurrence_until is null or e.recurrence_until >= now())
        )
      )
  )
  select
    k.id, k.title, k.starts_at, k.timezone, k.recurrence_freq, k.recurrence_byday,
    k.recurrence_until, k.recurrence_count, k.park_course_id, k.clubs
  from candidates k
  where k.next_at is not null
     or (k.recurrence_freq is not null and k.timezone is null)
  order by k.next_at asc nulls last, k.id asc
  limit 100;
$neutralised$;`,
      subject: 'events e',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select e.id::text from events e
                     join clubs c on c.id = e.club_id and c.is_public = true
                    where e.is_public = true
                      and (e.recurrence_freq is not null or e.starts_at >= now())
                      and (e.recurrence_until is null or e.recurrence_until >= now())
                      and private.public_event_next_occurrence(
                            e.starts_at, e.recurrence_freq, e.recurrence_byday, e.recurrence_until,
                            e.recurrence_count, coalesce(e.timezone, 'UTC'), now(),
                            now() + interval '87600 hours', null) is not null
                    order by e.id limit 1), true);
                update events set park_course_id = (select id from park_courses order by id limit 1)
                 where id = current_setting('pgtap_guard.witness')::uuid;
                update clubs set kind = 'host'
                 where id = (select club_id from events where id = current_setting('pgtap_guard.witness')::uuid);
                insert into private.feature_flags (name, enabled) values ('clubless_group_runs', false)
                on conflict (name) do update set enabled = false;`,
        probe: `select count(*) from park_course_group_runs(
                  array(select park_course_id from events where id = current_setting('pgtap_guard.witness')::uuid))
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
      },
    },
  ],
  [
    'public_run_counts',
    {
      why: "drops `r.is_public = true` and the private-profile clause; keeps the caller's own `user_id = any(p_user_ids)`",
      sql: `create or replace function public.public_run_counts(p_user_ids uuid[])
 returns table(user_id uuid, public_run_count bigint)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $neutralised$
  select r.user_id, count(*)
  from runs r
  where r.user_id = any(p_user_ids)
    and ${mine('r')}
  group by r.user_id;
$neutralised$;`,
      subject: 'runs r',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select r.user_id::text from runs r order by r.id limit 1), true);
                update runs set is_public = false
                 where user_id = current_setting('pgtap_guard.witness')::uuid;`,
        probe: `select count(*) from public_run_counts(
                  array[current_setting('pgtap_guard.witness')::uuid]);`,
      },
    },
  ],
  [
    'get_event_meet_point',
    {
      why: 'drops `is_club_member(e.club_id)`; keeps the event id and the both-coordinates-present condition, which is the row existing rather than the caller being allowed it',
      sql: `create or replace function public.get_event_meet_point(p_event_id uuid)
 returns table(meet_lat double precision, meet_lng double precision)
 language sql security definer set search_path to 'public', 'private'
as $neutralised$
  select e.meet_lat, e.meet_lng
  from events e
  where e.id = p_event_id
    and e.meet_lat is not null
    and e.meet_lng is not null
    and ${mine('e')};
$neutralised$;`,
      subject: 'events e',
      witness: {
        setup: `select set_config('pgtap_guard.witness',
                  (select e.id::text from events e order by e.id limit 1), true);
                update events set meet_lat = 51.5, meet_lng = -0.1
                 where id = current_setting('pgtap_guard.witness')::uuid;`,
        probe: `select count(*) from get_event_meet_point(
                  current_setting('pgtap_guard.witness')::uuid);`,
      },
    },
  ],
  [
    'heatmap_points_in_bbox',
    {
      why: "drops `is_public = true`, `shadow_hidden = false` and the `privacy_in_any_zone` clip that is the whole privacy contract of the heatmap; keeps the bounding box, the densification and the point cap, which are the query the caller asked for",
      sql: `create or replace function public.heatmap_points_in_bbox(
   p_min_lng double precision, p_min_lat double precision,
   p_max_lng double precision, p_max_lat double precision,
   p_max_points integer default 5000)
 returns table(lng double precision, lat double precision)
 language sql stable parallel safe security definer set search_path to 'public', 'extensions'
as $neutralised$
  with bbox as (
    select ST_MakeEnvelope(p_min_lng, p_min_lat, p_max_lng, p_max_lat, 4326)::geography as g
  ),
  hit_routes as (
    select r.geom
    from routes r
    cross join bbox
    where r.geom is not null
      and r.geom && bbox.g
      and ${mine('r')}
    limit 200
  ),
  densified as (
    select (ST_DumpPoints(
        ST_LineInterpolatePoints(
          hr.geom::geometry,
          least(1.0, 50.0 / greatest(ST_Length(hr.geom), 50.0))
        )
      )).geom as pt
    from hit_routes hr
  )
  select ST_X(pt), ST_Y(pt) from densified limit p_max_points;
$neutralised$;`,
      subject: 'routes r — the `hit_routes` CTE every emitted point is densified from',
      witness: {
        // Every route owner gets a globe-sized privacy zone, so the real
        // relation clips every point it would otherwise emit — the witness
        // measures the privacy clip itself rather than the is_public term.
        setup: `select set_config('pgtap_guard.minlng', (ST_XMin(g) - 0.01)::text, true),
                       set_config('pgtap_guard.minlat', (ST_YMin(g) - 0.01)::text, true),
                       set_config('pgtap_guard.maxlng', (ST_XMax(g) + 0.01)::text, true),
                       set_config('pgtap_guard.maxlat', (ST_YMax(g) + 0.01)::text, true)
                  from (select ST_Envelope(r.geom::geometry) as g from routes r
                         where r.geom is not null order by r.id limit 1) e;
                insert into user_settings (user_id, prefs)
                select distinct r.user_id,
                       '{"privacy_zones":[{"lat":0,"lng":0,"radius_m":100000000}]}'::jsonb
                  from routes r
                 on conflict (user_id) do update set prefs = excluded.prefs;
                update routes set updated_at = updated_at where geom is not null;`,
        probe: `select count(*) from heatmap_points_in_bbox(
                  current_setting('pgtap_guard.minlng')::double precision,
                  current_setting('pgtap_guard.minlat')::double precision,
                  current_setting('pgtap_guard.maxlng')::double precision,
                  current_setting('pgtap_guard.maxlat')::double precision, 5000);`,
      },
    },
  ],
  [
    'routes_within_box',
    {
      why: "reads `routes` directly instead of the public_routes view, and matches on the raw `geom` instead of `geom_public` — the clipped geometry the privacy zones produce, which is NULL for a route that lies wholly inside one. Keeps the bounding box, the nearest-centre ordering and the result cap",
      sql: `create or replace function public.routes_within_box(
   min_lat double precision, min_lng double precision,
   max_lat double precision, max_lng double precision,
   max_results integer default 50)
 returns setof public_routes
 language sql stable security definer set search_path to 'public', 'extensions'
as $neutralised$
  with box as (
    select ST_SetSRID(ST_MakeEnvelope(min_lng, min_lat, max_lng, max_lat), 4326)::geography as g
  ),
  centre as (
    select ST_SetSRID(
      ST_MakePoint((min_lng + max_lng) / 2, (min_lat + max_lat) / 2), 4326)::geography as g
  )
  select r.id, r.user_id, r.name, r.distance_m, r.elevation_m, r.surface, r.is_public,
         r.slug, r.created_at, r.updated_at, r.tags, r.is_featured, r.featured_at,
         r.run_count,
         case when is_public_club_by_id(r.club_id) then r.club_id else null::uuid end,
         (r.club_id is not null and private.is_official_publisher(r.club_id, r.user_id)),
         r.official_distance_m
  from routes r, box, centre
  where r.geom is not null
    and ST_Intersects(r.geom, box.g)
    and ${mine('r')}
  order by r.geom <-> centre.g
  limit max_results;
$neutralised$;`,
      subject: 'routes r',
      witness: {
        setup: `select set_config('pgtap_guard.minlng', (ST_XMin(g) - 0.01)::text, true),
                       set_config('pgtap_guard.minlat', (ST_YMin(g) - 0.01)::text, true),
                       set_config('pgtap_guard.maxlng', (ST_XMax(g) + 0.01)::text, true),
                       set_config('pgtap_guard.maxlat', (ST_YMax(g) + 0.01)::text, true)
                  from (select ST_Envelope(r.geom::geometry) as g from routes r
                         where r.geom is not null order by r.id limit 1) e;
                update routes set geom_public = null;`,
        probe: `select count(*) from routes_within_box(
                  current_setting('pgtap_guard.minlat')::double precision,
                  current_setting('pgtap_guard.minlng')::double precision,
                  current_setting('pgtap_guard.maxlat')::double precision,
                  current_setting('pgtap_guard.maxlng')::double precision, 50);`,
      },
    },
  ],
  [
    'coach_roster_summary',
    {
      why: "drops the `mine` gate — `coach_id = auth.uid() and status = 'active'` — which is the entire authorisation of the roster, and the not-authenticated guard above it. The load and plan-completion aggregates are NOT reproduced: every assertion over this RPC is about which athletes appear at all, and a second copy of that arithmetic would be one more thing to keep in step for no measurement gained",
      sql: `create or replace function public.coach_roster_summary()
 returns table(athlete_id uuid, display_name text, avatar_url text, last_run_at timestamptz,
               runs_7d integer, distance_7d_m double precision, load_acute double precision,
               load_chronic double precision, active_plan_id uuid, plan_completion_pct integer,
               athlete_today date, recent_workouts jsonb, easy_hr_drift_pct double precision)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select p.id, p.display_name, p.avatar_url, null::timestamptz,
         0, 0::double precision, 0::double precision, 0::double precision,
         null::uuid, 0, null::date, '[]'::jsonb, null::double precision
  from coach_athletes ca
  join user_profiles p on p.id = ca.athlete_id
  where ${mine('ca')};
$neutralised$;`,
      subject: 'coach_athletes ca — the roster LINK, not the athlete profile it names',
      witness: {
        // The seed already pairs a coach with an athlete and a unique index
        // forbids a second live pair, so the witness demotes the existing link
        // rather than adding one: pending is not active consent, and the real
        // roster is empty for exactly that reason.
        setup: `select set_config('pgtap_guard.witness',
                  (select ca.coach_id::text from coach_athletes ca
                    where ca.athlete_id is not null order by ca.id limit 1), true);
                update coach_athletes set status = 'pending', ended_at = null
                 where athlete_id is not null;
                select set_config('request.jwt.claims',
                  json_build_object('sub', current_setting('pgtap_guard.witness'))::text, true);`,
        probe: `select count(*) from coach_roster_summary();`,
      },
    },
  ],
  [
    'host_earnings_summary',
    {
      why: 'drops `o.host_user_id = auth.uid()`, the payee scope; keeps the money-moving status set, the refund join and the timezone fallback, which say which orders are earnings rather than whose',
      sql: `create or replace function public.host_earnings_summary()
 returns table(event_id uuid, event_title text, club_id uuid, instance_start timestamptz,
               local_month date, timezone text, currency text, registrations integer,
               refunded_orders integer, partially_refunded_orders integer,
               partial_refunds_unrecorded integer, refund_failed_orders integer,
               gross_cents bigint, refunded_cents bigint, platform_fee_cents bigint,
               net_cents bigint, unsettled_cents bigint)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  with mine as (
    select o.id, o.event_id, o.instance_start, o.currency, o.status,
           o.amount_cents, o.platform_fee_cents
      from event_orders o
     where ${mine('o')}
       and o.status in ('paid', 'partially_refunded', 'refunded', 'refund_failed')
  ),
  zones as (
    select e.id as event_id, e.title, e.club_id,
           coalesce((select tz.name from pg_timezone_names tz where tz.name = e.timezone limit 1), 'UTC') as tz
      from events e
     where e.id in (select distinct m.event_id from mine m)
  )
  select z.event_id, z.title, z.club_id, m.instance_start,
         date_trunc('month', m.instance_start at time zone z.tz)::date, z.tz, m.currency,
         count(*)::int, 0, 0, 0, 0,
         sum(m.amount_cents)::bigint, 0::bigint, sum(m.platform_fee_cents)::bigint,
         sum(m.amount_cents - m.platform_fee_cents)::bigint, 0::bigint
    from mine m
    join zones z on z.event_id = m.event_id
   group by z.event_id, z.title, z.club_id, m.instance_start, z.tz, m.currency;
$neutralised$;`,
      subject: 'event_orders o — the orders whose payee scope was dropped',
      witness: {
        setup: `insert into clubs (id, owner_id, name, slug, is_public)
                 values ('00000000-0000-0000-0000-00000000e701',
                         (select id from auth.users order by id limit 1),
                         'guard witness studio', 'pgtap-guard-witness-studio', true);
                insert into events (id, club_id, title, starts_at, author_id, category)
                 values ('00000000-0000-0000-0000-00000000e702',
                         '00000000-0000-0000-0000-00000000e701', 'guard witness class',
                         now(), (select id from auth.users order by id limit 1), 'class');
                insert into event_orders (event_id, instance_start, buyer_user_id, host_user_id,
                                          amount_cents, platform_fee_cents, status, paid_at)
                 values ('00000000-0000-0000-0000-00000000e702', now(),
                         (select id from auth.users order by id limit 1),
                         (select id from auth.users order by id limit 1),
                         1000, 50, 'paid', now());`,
        probe: `select count(*) from host_earnings_summary()
                 where event_id = '00000000-0000-0000-0000-00000000e702';`,
      },
    },
  ],
  [
    'shared_runs',
    {
      why: "drops `private.run_audience_admits(...)` — the followers level, the named-person grant, the block check, the self exclusion and the audience-sharing gate. Keeps `is_public = false`, which says which runs the view is about (the public ones are public_runs')",
      sql: `create or replace view public.shared_runs as
 select r.id, r.user_id, r.started_at, r.duration_s, r.distance_m, r.elevation_gain_m,
        r.source, r.activity_type, r.is_dnf, r.is_public, r.created_at,
        case when is_public_route_by_id(r.route_id) then r.route_id else null::uuid end as route_id,
        case when is_public_event_by_id(r.event_id) then r.event_id else null::uuid end as event_id,
        r.race_listing_id, (r.track_url is not null) as has_track,
        r.fastest_5k_s, r.fastest_10k_s, r.fastest_half_marathon_s, r.fastest_marathon_s,
        coalesce(r.metadata, '{}'::jsonb) as metadata, r.concluded_at
   from runs r
  where r.is_public = false
    and ${mine('r')};`,
      subject: 'runs r — the run whose audience check was dropped',
      witness: {
        setup: `update runs set is_public = false, followers_only = false
                 where id = (select id from runs order by id limit 1);`,
        probe: `select count(*) from shared_runs
                 where id = (select id from runs order by id limit 1);`,
      },
    },
  ],
  [
    'shared_routes',
    {
      why: "drops `shadow_hidden = false` and `private.route_audience_admits(...)` — the followers level, the named-person grant, the block check, the self exclusion and the audience-sharing gate. Keeps `is_public = false` and the club-visibility mask on club_id",
      sql: `create or replace view public.shared_routes as
 select id, user_id, name, distance_m, elevation_m, surface, is_public, slug,
        created_at, updated_at, tags, is_featured, featured_at, run_count,
        case when is_public_club_by_id(club_id) then club_id else null::uuid end as club_id,
        (club_id is not null and private.is_official_publisher(club_id, user_id)) as is_official,
        official_distance_m
   from routes r
  where r.is_public = false
    and ${mine('r')};`,
      subject: 'routes r — the route whose audience check was dropped',
      witness: {
        setup: `update routes set is_public = false, followers_only = false
                 where id = (select id from routes order by id limit 1);`,
        probe: `select count(*) from shared_routes
                 where id = (select id from routes order by id limit 1);`,
      },
    },
  ],
  [
    'coached_runs',
    {
      why: "drops `private.is_active_coach_of(auth.uid(), user_id)`, the coach_run_map gate and the self exclusion — every predicate that decides whether the caller coaches the run's owner. The view has no subject selector of its own; the assertion's `id = …` is",
      sql: `create or replace view public.coached_runs as
 select r.id, r.user_id, r.is_public, coalesce(r.metadata, '{}'::jsonb) as metadata
   from runs r
  where ${mine('r')};`,
      subject: 'runs r — the run whose coaching check was dropped',
      witness: {
        setup: `update runs set is_public = is_public
                 where id = (select id from runs order by id limit 1);`,
        probe: `select count(*) from coached_runs
                 where id = (select id from runs order by id limit 1);`,
      },
    },
  ],
  [
    'plan_workout_link_candidates',
    {
      why: "drops the two `= auth.uid()` gates — that the caller owns the run, and that the plans offered are the caller's — and the not-authenticated guard above them. The plans are still the RUN OWNER'S (`tp.user_id = r.user_id`), because whose plans a run is matched against is the subject, not a permission; the ride, already-linked, open-workout, two-day window, refusal and 75% fit filters are all kept, since each says which workouts the assertion is asking about",
      sql: `create or replace function public.plan_workout_link_candidates(p_run_id uuid)
 returns table(workout_id uuid, plan_id uuid, scheduled_date date, kind workout_kind,
               target_distance_m numeric, target_duration_seconds integer, day_offset integer)
 language sql stable security definer set search_path to 'public', 'pg_catalog'
as $neutralised$
  with run as (
    select r.id, r.user_id, r.distance_m, r.duration_s,
           private.athlete_local_date(us.prefs ->> 'time_zone', r.started_at) as day
      from runs r
      left join user_settings us on us.user_id = r.user_id
     where r.id = p_run_id
       and r.activity_type is distinct from 'cycle'
       and not exists (select 1 from plan_workouts l where l.completed_run_id = p_run_id)
  )
  select pw.id, tp.id, pw.scheduled_date, pw.kind, pw.target_distance_m,
         pw.target_duration_seconds, (pw.scheduled_date - run.day)::integer
    from run
    join training_plans tp on tp.user_id = run.user_id
    join plan_weeks wk on wk.plan_id = tp.id
    join plan_workouts pw on pw.week_id = wk.id
   where tp.status = 'active'
     and not tp.is_template
     and pw.scheduled_date between run.day - 2 and run.day + 2
     and pw.scheduled_date <> run.day
     and pw.kind <> 'rest'
     and pw.skipped_at is null
     and not pw.manually_completed
     and pw.completed_run_id is null
     and not exists (
       select 1 from private.plan_workout_link_refusals f
        where f.workout_id = pw.id and f.run_id = p_run_id
     )
     and private.plan_match_score(pw.target_distance_m, pw.target_duration_seconds,
                                  run.distance_m, run.duration_s) is not null
     and ${mine('pw')};
$neutralised$;`,
      subject: 'plan_workouts pw — the workouts offered, not the run they are offered for',
      witness: {
        // Its own owner, plan and run rather than the seed's: the owner is a
        // user no seed row names, so no committed plan can overlap the window
        // or answer the probe. The run is at 00:00 UTC, so its local day is
        // the 5th or the 4th in any zone, and the workout on the 6th is never
        // on the run's own day, where the matcher would link it on insert.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
                  values ('00000000-0000-0000-0000-00000000c0a1', 'authenticated', 'authenticated',
                          'pgtap-guard-witness@local', '', now(), now());
                insert into user_profiles (id, display_name, age_confirmed_at)
                  values ('00000000-0000-0000-0000-00000000c0a1', 'Guard witness', now())
                  on conflict (id) do update set age_confirmed_at = excluded.age_confirmed_at;
                insert into training_plans (id, user_id, name, goal_event, goal_distance_m, start_date,
                                            end_date, days_per_week, status)
                  values ('00000000-0000-0000-0000-00000000c0a2', '00000000-0000-0000-0000-00000000c0a1',
                          'Guard witness', 'distance_10k', 10000, '2041-03-01', '2041-03-28', 4, 'active');
                insert into plan_weeks (id, plan_id, week_index)
                  values ('00000000-0000-0000-0000-00000000c0a3', '00000000-0000-0000-0000-00000000c0a2', 0);
                insert into plan_workouts (id, week_id, scheduled_date, kind, target_distance_m)
                  values ('00000000-0000-0000-0000-00000000c0a4', '00000000-0000-0000-0000-00000000c0a3',
                          '2041-03-06', 'easy', 10000);
                insert into runs (id, user_id, started_at, duration_s, distance_m, source, activity_type)
                  values ('00000000-0000-0000-0000-00000000c0a5', '00000000-0000-0000-0000-00000000c0a1',
                          '2041-03-05 00:00:00+00', 3000, 10000, 'app', 'run');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c0b1","role":"authenticated"}', true);`,
        probe: `select count(*) from plan_workout_link_candidates('00000000-0000-0000-0000-00000000c0a5');`,
      },
    },
  ],
  [
    'dm_threads',
    {
      why: "drops my_msgs' participant check, its delete-for-me `hidden_before` exclusion and the declined-request filter (20271115002384), the SELECT policy's two rules 20271113000001 wrote into the body when it made the function a definer, and, for a group row, the read rule (private.can_read_message) and the membership-state filter (20271216000007); keeps `not is_group` / `is_group`, the unread count's `recipient_id = auth.uid()` and the caller's own participant row for muted / archived / marked-unread, which say whose inbox the row is in",
      sql: `create or replace function public.dm_threads()
 returns table(conversation_id uuid, partner_id uuid, deleted_partner_key uuid, last_body text,
               last_unsent boolean, last_at timestamptz, last_from_me boolean, unread bigint,
               muted boolean, archived boolean, marked_unread boolean, request boolean,
               last_kind text, last_image boolean,
               kind text, title text, member_count integer, membership_state text)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $neutralised$
  with my_msgs as (
    select
      m.conversation_id,
      case when m.sender_id = (select auth.uid()) then m.recipient_id else m.sender_id end as partner_id,
      m.deleted_partner_key, m.sender_id, m.recipient_id, m.body, m.unsent_at,
      m.created_at, m.read_at, m.id, m.kind, m.image_id
    from direct_messages m
    where not m.is_group and ${mine('m')}
  ),
  latest as (
    select distinct on (conversation_id)
      conversation_id, partner_id, deleted_partner_key,
      body as last_body, (unsent_at is not null) as last_unsent, created_at as last_at,
      (sender_id = (select auth.uid())) as last_from_me,
      kind as last_kind, (image_id is not null) as last_image
    from my_msgs
    order by conversation_id, created_at desc, id desc
  ),
  unread as (
    select conversation_id, count(*) as cnt
    from my_msgs
    where recipient_id = (select auth.uid()) and read_at is null and unsent_at is null
    group by conversation_id
  ),
  direct_rows as (
    select
      l.conversation_id, l.partner_id, l.deleted_partner_key, l.last_body, l.last_unsent,
      l.last_at, l.last_from_me,
      greatest(coalesce(u.cnt, 0), case when p.marked_unread_at is not null then 1 else 0 end) as unread,
      coalesce(p.muted_at is not null, false) as muted,
      coalesce(p.archived_at is not null and p.archived_at >= l.last_at, false) as archived,
      coalesce(p.marked_unread_at is not null, false) as marked_unread,
      coalesce(p.request_state = 'pending', false) as request,
      l.last_kind, l.last_image,
      'direct'::text as kind, null::text as title, null::integer as member_count,
      null::text as membership_state
    from latest l
    left join unread u using (conversation_id)
    left join conversation_participants p
      on p.conversation_id = l.conversation_id
     and p.user_id = (select auth.uid())
  ),
  my_groups as (
    select g.conversation_id, g.membership_state, g.joined_at, g.last_read_at,
           g.muted_at, g.archived_at, g.marked_unread_at, c.title
      from conversation_participants g
      join conversations c on c.id = g.conversation_id and c.kind = 'group'
     where g.user_id = (select auth.uid())
  ),
  group_msgs as (
    select m.conversation_id, m.id, m.sender_id, m.body, m.unsent_at, m.created_at,
           m.kind, m.image_id
      from my_groups g
      join direct_messages m on m.conversation_id = g.conversation_id and m.is_group
     where ${mine('m')}
  ),
  group_latest as (
    select distinct on (conversation_id) *
      from group_msgs
     order by conversation_id, created_at desc, id desc
  ),
  group_unread as (
    select m.conversation_id, count(*) as cnt
      from group_msgs m
      join my_groups g using (conversation_id)
     where m.sender_id <> (select auth.uid())
       and m.unsent_at is null
       and m.created_at > coalesce(g.last_read_at, g.joined_at)
     group by m.conversation_id
  ),
  group_rows as (
    select
      g.conversation_id, null::uuid, null::uuid, gl.body,
      coalesce(gl.unsent_at is not null, false),
      coalesce(gl.created_at, g.joined_at),
      coalesce(gl.sender_id = (select auth.uid()), false),
      greatest(coalesce(u.cnt, 0), case when g.marked_unread_at is not null then 1 else 0 end),
      g.muted_at is not null,
      coalesce(g.archived_at is not null and g.archived_at >= coalesce(gl.created_at, g.joined_at), false),
      g.marked_unread_at is not null,
      false, gl.kind, coalesce(gl.image_id is not null, false),
      'group'::text, g.title,
      (select count(*)::integer from conversation_participants a
        where a.conversation_id = g.conversation_id and a.membership_state = 'active'),
      g.membership_state
    from my_groups g
    left join group_latest gl using (conversation_id)
    left join group_unread u using (conversation_id)
  )
  select * from (
    select * from direct_rows
    union all
    select * from group_rows
  ) t
  order by t.last_at desc;
$neutralised$;`,
      subject: 'direct_messages m — the messages whose participant and hidden_before rules were dropped',
      witness: {
        // A participant's own message, hidden by their delete-for-me: the
        // claim the suite's dm_threads refusal makes. Its own two users, so no
        // seed conversation can answer the probe.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0d1', 'authenticated', 'authenticated',
                   'pgtap-guard-dm-a@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0d2', 'authenticated', 'authenticated',
                   'pgtap-guard-dm-b@local', '', now(), now());
                insert into user_follows (follower_id, followee_id)
                  values ('00000000-0000-0000-0000-00000000c0d2', '00000000-0000-0000-0000-00000000c0d1');
                insert into direct_messages (id, sender_id, recipient_id, body, created_at)
                  values ('00000000-0000-0000-0000-00000000c0d3', '00000000-0000-0000-0000-00000000c0d2',
                          '00000000-0000-0000-0000-00000000c0d1', 'guard witness', now() - interval '1 minute');
                update conversation_participants set hidden_before = now()
                 where user_id = '00000000-0000-0000-0000-00000000c0d1'
                   and conversation_id = (select conversation_id from direct_messages
                                           where id = '00000000-0000-0000-0000-00000000c0d3');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c0d1","role":"authenticated"}', true);`,
        probe: `select count(*) from dm_threads() where partner_id = '00000000-0000-0000-0000-00000000c0d2';`,
      },
    },
  ],
  [
    'search_direct_messages',
    {
      why: "drops the caller-is-a-party rule (`sender_id` or `recipient_id` = auth.uid()) a SECURITY INVOKER body carries beside RLS; keeps the query match, the unsent and empty-body filters, and the caller's own request-state and block exclusions, which say whose search it is",
      sql: `create or replace function public.search_direct_messages(p_query text, p_limit integer default 30)
 returns table(id uuid, conversation_id uuid, sender_id uuid, recipient_id uuid,
               deleted_partner_key uuid, body text, created_at timestamptz, kind text)
 language sql stable security invoker set search_path to 'public', 'pg_temp'
as $neutralised$
  with q as (
    select btrim(coalesce(p_query, '')) as t
  )
  select m.id, m.conversation_id, m.sender_id, m.recipient_id,
         m.deleted_partner_key, m.body, m.created_at, m.kind
    from direct_messages m, q
   where char_length(q.t) between 2 and 100
     and m.unsent_at is null
     and m.body is not null
     and ${mine('m')}
     and m.body ilike '%' || replace(replace(replace(q.t, '\\', '\\\\'), '%', '\\%'), '_', '\\_') || '%'
     and not exists (
       select 1 from conversation_participants p
        where p.conversation_id = m.conversation_id
          and p.user_id = (select auth.uid())
          and p.request_state in ('pending', 'declined')
     )
     and not exists (
       select 1 from user_blocks b
        where b.blocker_id = (select auth.uid())
          and b.blocked_id in (m.sender_id, m.recipient_id)
     )
   order by m.created_at desc, m.id desc
   limit least(greatest(coalesce(p_limit, 30), 1), 50);
$neutralised$;`,
      subject: 'direct_messages m — the messages whose sender-or-recipient rule was dropped',
      witness: {
        // A message between two other runners, which the caller is no party to:
        // the real search never returns it, the replacement does. Its own three
        // users and a word no seed message carries, so nothing committed can
        // answer the probe.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0e1', 'authenticated', 'authenticated',
                   'pgtap-guard-dms-a@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0e2', 'authenticated', 'authenticated',
                   'pgtap-guard-dms-b@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0e3', 'authenticated', 'authenticated',
                   'pgtap-guard-dms-c@local', '', now(), now());
                insert into user_follows (follower_id, followee_id)
                  values ('00000000-0000-0000-0000-00000000c0e3', '00000000-0000-0000-0000-00000000c0e2');
                insert into direct_messages (id, sender_id, recipient_id, body)
                  values ('00000000-0000-0000-0000-00000000c0e4', '00000000-0000-0000-0000-00000000c0e3',
                          '00000000-0000-0000-0000-00000000c0e2', 'pgtapguardwitness');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c0e1","role":"authenticated"}', true);`,
        probe: `select count(*) from search_direct_messages('pgtapguardwitness');`,
      },
    },
  ],
  [
    'group_invites',
    {
      why: "drops the invitee rule (`p.user_id = auth.uid()`, 20271216000007), the only thing that decides whose invites these are; keeps the group kind, the 'invited' state and the 14-day expiry, which say which rows are invites at all",
      sql: `create or replace function public.group_invites()
 returns table(conversation_id uuid, title text, invited_by uuid, invited_at timestamptz, member_count integer)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $neutralised$
  select p.conversation_id, c.title, p.invited_by, p.invited_at,
         (select count(*)::integer from conversation_participants a
           where a.conversation_id = p.conversation_id
             and a.membership_state = 'active')
    from conversation_participants p
    join conversations c on c.id = p.conversation_id and c.kind = 'group'
   where ${mine('p')}
     and p.membership_state = 'invited'
     and p.invited_at > now() - interval '14 days'
   order by p.invited_at desc;
$neutralised$;`,
      subject: 'conversation_participants p — the invite rows whose invitee rule was dropped',
      witness: {
        // Someone else's live invite: the real function never lists it to a
        // third runner, the replacement does. Its own three users and group,
        // so no seed row can answer the probe.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0f1', 'authenticated', 'authenticated',
                   'pgtap-guard-gi-a@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0f2', 'authenticated', 'authenticated',
                   'pgtap-guard-gi-b@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0f3', 'authenticated', 'authenticated',
                   'pgtap-guard-gi-c@local', '', now(), now());
                insert into conversations (id, kind, title, created_by)
                  values ('00000000-0000-0000-0000-00000000c0f4', 'group', 'guard witness',
                          '00000000-0000-0000-0000-00000000c0f1');
                insert into conversation_participants
                    (conversation_id, user_id, membership_state, role, invited_at, invited_by)
                  values ('00000000-0000-0000-0000-00000000c0f4', '00000000-0000-0000-0000-00000000c0f1',
                          'active', 'owner', null, null),
                         ('00000000-0000-0000-0000-00000000c0f4', '00000000-0000-0000-0000-00000000c0f2',
                          'invited', null, now(), '00000000-0000-0000-0000-00000000c0f1');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c0f3","role":"authenticated"}', true);`,
        probe: `select count(*) from group_invites() where conversation_id = '00000000-0000-0000-0000-00000000c0f4';`,
      },
    },
  ],
  [
    'group_blocked_placeholders',
    {
      why: "drops the membership gate (`private.group_my_role`), the caller's own window (`sender_id <> auth.uid()`, `joined_at`, `hidden_before`) and the blocker rule (`b.blocker_id = auth.uid()`, 20271217000006), which together decide whose placeholders these are and that the blocked sender is never told; keeps the conversation, `is_group`, `unsent_at is null`, `p_since` and that the sender is blocked by someone, which say which messages are placeholders at all",
      sql: `create or replace function public.group_blocked_placeholders(p_conversation_id uuid, p_since timestamptz default null)
 returns table(id uuid, created_at timestamptz)
 language sql stable security definer set search_path to 'public', 'pg_temp'
as $neutralised$
  select m.id, m.created_at
    from direct_messages m
   where ${mine('m')}
     and m.conversation_id = p_conversation_id
     and m.is_group
     and m.unsent_at is null
     and (p_since is null or m.created_at >= p_since)
     and exists (select 1 from user_blocks b where b.blocked_id = m.sender_id)
   order by m.created_at desc, m.id desc
   limit 200;
$neutralised$;`,
      subject: 'direct_messages m — the group messages whose blocker rule was dropped',
      witness: {
        // A member who blocked nobody: the real function gives them no
        // placeholder for a message another member blocked, the replacement
        // does. Its own three users and group, so no seed row can answer.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0e1', 'authenticated', 'authenticated',
                   'pgtap-guard-gbp-a@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0e2', 'authenticated', 'authenticated',
                   'pgtap-guard-gbp-b@local', '', now(), now()),
                  ('00000000-0000-0000-0000-00000000c0e3', 'authenticated', 'authenticated',
                   'pgtap-guard-gbp-c@local', '', now(), now());
                insert into conversations (id, kind, title, created_by)
                  values ('00000000-0000-0000-0000-00000000c0e4', 'group', 'guard witness',
                          '00000000-0000-0000-0000-00000000c0e1');
                insert into conversation_participants (conversation_id, user_id, membership_state, role, joined_at)
                  values ('00000000-0000-0000-0000-00000000c0e4', '00000000-0000-0000-0000-00000000c0e1',
                          'active', 'owner', now() - interval '1 hour'),
                         ('00000000-0000-0000-0000-00000000c0e4', '00000000-0000-0000-0000-00000000c0e2',
                          'active', 'member', now() - interval '1 hour'),
                         ('00000000-0000-0000-0000-00000000c0e4', '00000000-0000-0000-0000-00000000c0e3',
                          'active', 'member', now() - interval '1 hour');
                insert into direct_messages (sender_id, conversation_id, body)
                  values ('00000000-0000-0000-0000-00000000c0e2', '00000000-0000-0000-0000-00000000c0e4',
                          'guard witness');
                insert into user_blocks (blocker_id, blocked_id)
                  values ('00000000-0000-0000-0000-00000000c0e1', '00000000-0000-0000-0000-00000000c0e2');
                select set_config('request.jwt.claims',
                  '{"sub":"00000000-0000-0000-0000-00000000c0e3","role":"authenticated"}', true);`,
        probe: `select count(*) from group_blocked_placeholders('00000000-0000-0000-0000-00000000c0e4', null);`,
      },
    },
  ],
  [
    'race_course_suggestions_for_review',
    {
      why: "drops the reviewer gate (signed in; an owner/admin of the listing's verified organiser club, or of any verified club while the race is unclaimed); keeps `listing_id = p_listing_id`, the pending status and the public-route join, which say which suggestions the queue is about",
      sql: `create or replace function public.race_course_suggestions_for_review(p_listing_id uuid)
 returns table(id uuid, route_id uuid, route_name text, route_club_id uuid, note text, created_at timestamptz)
 language plpgsql stable security definer set search_path to 'public'
as $neutralised$
begin
  return query
    select s.id, s.route_id, r.name, r.club_id, s.note, s.created_at
      from race_course_suggestions s
      join routes r on r.id = s.route_id
     where s.listing_id = p_listing_id
       and s.status = 'pending'
       and r.is_public = true
       and r.shadow_hidden = false
       and ${mine('s')}
     order by s.created_at;
end;
$neutralised$;`,
      subject: 'race_course_suggestions s — the queued suggestions whose reviewer gate was dropped',
      witness: {
        // Its own listing, route and suggester, and no claims set: the real
        // function returns nothing to a caller who is not signed in.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0e1', 'authenticated', 'authenticated',
                   'pgtap-guard-rcs@local', '', now(), now());
                insert into routes (id, user_id, name, waypoints, distance_m, is_public)
                  values ('00000000-0000-0000-0000-00000000c0e2', '00000000-0000-0000-0000-00000000c0e1',
                          'guard witness course', '[]'::jsonb, 5000, true);
                insert into race_listings (id, provider, name, race_date)
                  values ('00000000-0000-0000-0000-00000000c0e3', 'manual', 'guard witness race', '2036-01-01');
                insert into race_course_suggestions (listing_id, route_id, user_id)
                  values ('00000000-0000-0000-0000-00000000c0e3', '00000000-0000-0000-0000-00000000c0e2',
                          '00000000-0000-0000-0000-00000000c0e1');
                select set_config('request.jwt.claims', '', true);`,
        probe: `select count(*) from race_course_suggestions_for_review('00000000-0000-0000-0000-00000000c0e3');`,
      },
    },
  ],
  [
    'race_course_review_queue',
    {
      why: "drops the reviewer gate (signed in; an owner/admin of some verified club; a claimed race only for its organiser club's owners/admins); keeps the pending status and the public-route join, which say which suggestions the queue counts",
      sql: `create or replace function public.race_course_review_queue()
 returns table(listing_id uuid, name text, race_date date, organiser_club_id uuid, pending_count integer)
 language plpgsql stable security definer set search_path to 'public'
as $neutralised$
begin
  return query
    select l.id, l.name, l.race_date, l.organiser_club_id, count(*)::integer
      from race_listings l
      join race_course_suggestions s on s.listing_id = l.id and s.status = 'pending'
      join routes r on r.id = s.route_id and r.is_public = true and r.shadow_hidden = false
     where ${mine('l')}
     group by l.id, l.name, l.race_date, l.organiser_club_id
     order by l.race_date, l.name;
end;
$neutralised$;`,
      subject: 'race_listings l — the queued races (each row is a listing, counted over its suggestions) whose reviewer gate was dropped',
      witness: {
        // Its own listing, route and suggester, and no claims set: the real
        // function returns nothing to a caller who is not signed in.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
                  ('00000000-0000-0000-0000-00000000c0f1', 'authenticated', 'authenticated',
                   'pgtap-guard-rcq@local', '', now(), now());
                insert into routes (id, user_id, name, waypoints, distance_m, is_public)
                  values ('00000000-0000-0000-0000-00000000c0f2', '00000000-0000-0000-0000-00000000c0f1',
                          'guard witness queue course', '[]'::jsonb, 5000, true);
                insert into race_listings (id, provider, name, race_date)
                  values ('00000000-0000-0000-0000-00000000c0f3', 'manual', 'guard witness queue race', '2036-01-01');
                insert into race_course_suggestions (listing_id, route_id, user_id)
                  values ('00000000-0000-0000-0000-00000000c0f3', '00000000-0000-0000-0000-00000000c0f2',
                          '00000000-0000-0000-0000-00000000c0f1');
                select set_config('request.jwt.claims', '', true);`,
        probe: `select count(*) from race_course_review_queue() where listing_id = '00000000-0000-0000-0000-00000000c0f3';`,
      },
    },
  ],
  [
    'public_food_log',
    {
      why: "drops the owner's health-data consent term (decisions § 2514) and the private-profile clause (an approved follower or the owner); keeps `is_public = true`, which says the assertion is about a SHARED meal",
      sql: `create or replace view public.public_food_log as
 select f.id, f.user_id, f.started_at, f.item_name, f.meal_slot, f.calories,
        f.protein_g, f.carbs_g, f.fat_g, f.is_public, f.created_at
   from food_log f
  where f.is_public = true and ${mine('f')};`,
      subject: 'food_log f',
      witness: {
        // A shared meal whose owner has no consent on record. The consent is
        // cleared first (its AFTER trigger erases what is already logged),
        // then the meal is filed past the write gate, as a pre-gate row was.
        setup: `update user_profiles set health_data_consent_at = null
                 where id = (select id from user_profiles order by id limit 1);
 alter table food_log disable trigger food_log_health_gate;
 insert into food_log (id, user_id, item_name, is_public)
   values ('00000000-0000-0000-0000-00000000c0f1',
           (select id from user_profiles order by id limit 1), 'guard witness', true);
 alter table food_log enable trigger food_log_health_gate;`,
        probe: `select count(*) from public_food_log
                 where id = '00000000-0000-0000-0000-00000000c0f1';`,
      },
    },
  ],
  [
    'park_course_month_runners',
    {
      why: "drops `private.is_run_visible_to(se.run_id, caller)` and the block graph; keeps the signed-in check, the park's `is_active`, the active segment and the park-local month, which say WHICH efforts the count is about",
      sql: `create or replace function public.park_course_month_runners(p_park_id uuid)
 returns table(course_id uuid, runners integer)
 language plpgsql stable security definer set search_path = public, private
as $neutralised$
declare
  caller uuid := auth.uid();
  v_tz text;
  v_month_start timestamp;
begin
  if caller is null then
    raise exception 'park_course_month_runners requires an authenticated caller'
      using errcode = '42501';
  end if;
  select p.timezone into v_tz from public.parks p
   where p.id = p_park_id and p.is_active;
  if v_tz is null then
    return;
  end if;
  v_month_start := date_trunc('month', now() at time zone v_tz);
  return query
  select pc.id, count(distinct se.user_id)::integer
  from public.park_courses pc
  join public.global_segments gs on gs.id = pc.global_segment_id and gs.is_active
  join public.global_segment_efforts se on se.global_segment_id = pc.global_segment_id
  where pc.park_id = p_park_id
    and se.started_at >= (v_month_start at time zone v_tz)
    and se.started_at < ((v_month_start + interval '1 month') at time zone v_tz)
    and ${mine('se')}
  group by pc.id;
end;
$neutralised$;`,
      subject: 'global_segment_efforts se — the efforts counted; the dropped predicate guards the RUN behind each',
      witness: {
        // Another runner's private run on a course of a park filed here,
        // read by a signed-in caller who may not see it.
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
   values ('00000000-0000-0000-0000-00000000c0e1', 'Guard Witness Loop',
           '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);
 insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
   values ('00000000-0000-0000-0000-00000000c0a1', 'guard-witness-park', 'Guard Witness Park',
           'state', 'US-VA', 'US', 'UTC', true);
 insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
   values ('00000000-0000-0000-0000-00000000c0c1', '00000000-0000-0000-0000-00000000c0a1',
           '00000000-0000-0000-0000-00000000c0e1', 'guard-witness-loop', 'loop', 'osm');
 insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata, is_public)
   values ('00000000-0000-0000-0000-00000000c0b1', (select id from auth.users order by id limit 1),
           now(), 1200, 5000, 'app', '{"activity_type":"run"}', false);
 insert into global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at)
   values ('00000000-0000-0000-0000-00000000c0e1', '00000000-0000-0000-0000-00000000c0b1',
           (select id from auth.users order by id limit 1), 300, now());
 select set_config('request.jwt.claims',
   json_build_object('sub', (select id from auth.users order by id offset 1 limit 1))::text, true);`,
        probe: `select count(*) from park_course_month_runners('00000000-0000-0000-0000-00000000c0a1');`,
      },
    },
  ],
  [
    'park_course_line_spread',
    {
      why: "drops the three gates on whether a caller may read a course's spread: the park's `is_active`, the segment's `is_active` and `private.course_line_survey_enabled()`; keeps the course asked about, its current line version, the newest matcher version and the five-runner floor, which say WHICH stations are read",
      sql: `create or replace function public.park_course_line_spread(p_course_id uuid)
 returns table(station_m integer, iqr_m numeric)
 language sql stable security definer set search_path = public, private
as $neutralised$
  with course as (
    select pc.id, private.course_line_version(gs.waypoints) as line_version
      from public.park_courses pc
      join public.global_segments gs on gs.id = pc.global_segment_id
     where pc.id = p_course_id
  ),
  latest as (
    select max(s.matcher_version) as matcher_version
      from public.park_course_line_surveys s
      join course c on c.id = s.park_course_id and s.line_version = c.line_version
  )
  select s.station_m, s.iqr_m
    from public.park_course_line_surveys s
    join course c on c.id = s.park_course_id and s.line_version = c.line_version
    join latest l on l.matcher_version = s.matcher_version
   where s.runners >= 5
     and ${mine('s')}
   order by s.station_m
   limit 20000;
$neutralised$;`,
      subject: 'park_course_line_surveys s — the stations read; the dropped predicates guard the park, the segment and the feature gate',
      witness: {
        // A surveyed course in a park that is not active.
        setup: `insert into global_segments (id, name, waypoints, distance_m, is_active)
   values ('00000000-0000-0000-0000-00000000c5e1', 'Guard Witness Spread Loop',
           '[{"lat":37.0,"lng":-77.0},{"lat":37.004,"lng":-77.0}]', 450, true);
 insert into parks (id, slug, name, agency, region_code, country_code, timezone, is_active)
   values ('00000000-0000-0000-0000-00000000c5a1', 'guard-witness-spread-park', 'Guard Witness Spread Park',
           'state', 'US-VA', 'US', 'UTC', false);
 insert into park_courses (id, park_id, global_segment_id, slug, course_shape, geometry_source)
   values ('00000000-0000-0000-0000-00000000c5c1', '00000000-0000-0000-0000-00000000c5a1',
           '00000000-0000-0000-0000-00000000c5e1', 'guard-witness-spread-loop', 'loop', 'osm');
 insert into park_course_line_surveys
   (park_course_id, matcher_version, line_version, station_m, runners, median_offset_m, iqr_m)
   select '00000000-0000-0000-0000-00000000c5c1'::uuid, 4,
          private.course_line_version(gs.waypoints), 0, 9, 0, 20
     from global_segments gs where gs.id = '00000000-0000-0000-0000-00000000c5e1';`,
        probe: `select count(*) from park_course_line_spread('00000000-0000-0000-0000-00000000c5c1');`,
      },
    },
  ],
  [
    'app_attest_key',
    {
      why: 'drops `k.user_id = p_user_id`, which binds an App Attest key to the account that attested it; keeps `k.key_id = p_key_id`, the key the caller is asking about',
      sql: `create or replace function public.app_attest_key(p_key_id text, p_user_id uuid)
 returns table(public_key text, sign_count bigint, environment text)
 language sql stable security definer set search_path to 'public', 'private', 'pg_temp'
as $neutralised$
  select k.public_key, k.sign_count, k.environment
    from private.app_attest_keys k
   where k.key_id = p_key_id
     and ${mine('k')};
$neutralised$;`,
      subject: 'private.app_attest_keys k',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000a771', 'authenticated', 'authenticated',
           'pgtap-guard-app-attest@witness.local', '', now(), now());
 insert into private.app_attest_keys (key_id, user_id, public_key, environment)
   values ('CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCA=',
           '00000000-0000-0000-0000-00000000a771', 'pgtap-guard-witness-pk', 'production');`,
        probe: `select count(*) from public.app_attest_key('CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCA=',
                  '00000000-0000-0000-0000-00000000a772');`,
      },
    },
  ],
  [
    'mcp_training_prefs',
    {
      why: 'drops `s.user_id = auth.uid()` and `private.mcp_session_live()`, the token-owner and live-grant checks that are the whole of its access control; the function takes no argument, so there is no subject selector to keep',
      sql: `create or replace function public.mcp_training_prefs()
 returns table(week_start_day text, time_zone text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select s.prefs ->> 'week_start_day', s.prefs ->> 'time_zone'
    from public.user_settings s
   where ${mine('s')};
$neutralised$;`,
      subject: 'user_settings s',
      witness: {
        // No claims are set, so the real function's `auth.uid()` is null and
        // its session check has no session to find.
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0f1', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-prefs@witness.local', '', now(), now());
 insert into public.user_settings (user_id, prefs)
   values ('00000000-0000-0000-0000-00000000c0f1', '{"week_start_day":"monday"}')
   on conflict (user_id) do update set prefs = excluded.prefs;`,
        probe: `select count(*) from public.mcp_training_prefs() where week_start_day = 'monday';`,
      },
    },
  ],
  [
    'mcp_session_plan_usage',
    {
      why: 'drops `g.user_id = auth.uid()` and `private.mcp_session_live()`; keeps `session_plan_id is not null` (the function is about session-linked workouts only), the grouping and the ordering',
      sql: `create or replace function public.mcp_session_plan_usage()
 returns table(plan_id text, last_followed_at timestamptz, times_followed integer)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select g.metadata ->> 'session_plan_id', max(g.started_at), count(*)::integer
    from public.gym_workouts g
   where g.metadata ->> 'session_plan_id' is not null
     and ${mine('g')}
   group by 1
   order by 2 desc;
$neutralised$;`,
      subject: 'gym_workouts g',
      witness: {
        setup: `insert into gym_workouts (id, user_id, title, started_at, metadata)
   values ('00000000-0000-0000-0000-00000000c0f3',
           (select id from auth.users order by id limit 1), 'guard witness', now(),
           '{"session_plan_id":"pgtap-guard-witness-usage"}');`,
        probe: `select count(*) from public.mcp_session_plan_usage()
                 where plan_id = 'pgtap-guard-witness-usage';`,
      },
    },
  ],
  [
    'mcp_session_workouts',
    {
      why: 'drops `g.user_id = auth.uid()` and `private.mcp_session_live()`, and returns the check-in without the `has_health_data_consent()` gate; keeps the heart-rate hold-back on the title, `session_plan_id is not null` (the function is about session-linked workouts only), the workout id, window and plan arguments the caller named, the ordering and the limit',
      sql: `create or replace function public.mcp_session_workouts(
   p_from timestamptz default null,
   p_to timestamptz default null,
   p_plan_id text default null,
   p_workout_id uuid default null,
   p_limit integer default 30)
 returns table(id uuid, started_at timestamptz, title text, title_withheld boolean, duration_s integer,
               plan_id text, adherence jsonb, step_results jsonb, checkin jsonb)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select g.id, g.started_at,
         case when not private.mcp_mentions_heart_rate(g.title) then g.title end,
         private.mcp_mentions_heart_rate(g.title),
         g.duration_s,
         g.metadata ->> 'session_plan_id',
         g.metadata -> 'session_adherence',
         g.metadata -> 'session_step_results',
         g.metadata -> 'session_checkin'
    from public.gym_workouts g
   where g.metadata ->> 'session_plan_id' is not null
     and (p_workout_id is null or g.id = p_workout_id)
     and (p_from is null or g.started_at >= p_from)
     and (p_to is null or g.started_at < p_to)
     and (p_plan_id is null or g.metadata ->> 'session_plan_id' = p_plan_id)
     and ${mine('g')}
   order by g.started_at desc
   limit least(greatest(coalesce(p_limit, 30), 1), 101);
$neutralised$;`,
      subject: 'gym_workouts g',
      witness: {
        setup: `insert into gym_workouts (id, user_id, title, started_at, metadata)
   values ('00000000-0000-0000-0000-00000000c0f2',
           (select id from auth.users order by id limit 1), 'guard witness', now(),
           '{"session_plan_id":"pgtap-guard-witness"}');`,
        probe: `select count(*) from public.mcp_session_workouts(
                  p_workout_id => '00000000-0000-0000-0000-00000000c0f2');`,
      },
    },
  ],
  [
    'mcp_training_plans',
    {
      why: 'drops `p.user_id = auth.uid()` and `private.mcp_session_live()`, the token-owner and live-grant checks; keeps the status and template predicates, which say which plans the function is about, and answers `runner` for every author',
      sql: `create or replace function public.mcp_training_plans()
 returns table(id uuid, name text, status text, goal_event text, goal_distance_m double precision,
               goal_time_seconds integer, start_date date, end_date date, trimmed_at timestamptz,
               paused_at timestamptz, written_by text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select p.id, p.name, p.status::text, p.goal_event::text, p.goal_distance_m::double precision,
         p.goal_time_seconds, p.start_date, p.end_date, p.trimmed_at, p.paused_at, 'runner'::text
    from public.training_plans p
   where p.status in ('active', 'paused')
     and not p.is_template
     and ${mine('p')}
   order by p.start_date, p.id;
$neutralised$;`,
      subject: 'training_plans p',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0f3', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-plans@witness.local', '', now(), now());
 insert into public.training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
   values ('00000000-0000-0000-0000-00000000c0f4', '00000000-0000-0000-0000-00000000c0f3',
           'guard witness', 'distance_10k', 10000, current_date, current_date + 6, 3, 'active');`,
        probe: `select count(*) from public.mcp_training_plans() where id = '00000000-0000-0000-0000-00000000c0f4';`,
      },
    },
  ],
  [
    'mcp_plan_workouts',
    {
      why: 'drops `p.user_id = auth.uid()` and `private.mcp_session_live()`, and returns notes, pace zone, race name and the completing run without the heart-rate and excluded-source screens; keeps the plan ids, the date window and the race filter the caller named, and the status and template predicates',
      sql: `create or replace function public.mcp_plan_workouts(
   p_plan_ids uuid[], p_from date, p_to date, p_race_only boolean default false)
 returns table(id uuid, plan_id uuid, week_index integer, phase text, scheduled_date date, kind text,
               target_distance_m double precision, target_duration_seconds integer,
               target_pace_sec_per_km integer, target_pace_end_sec_per_km integer,
               target_rpe_min integer, target_rpe_max integer, pace_zone text, race_name text,
               race_name_withheld boolean, race_priority text, notes text, notes_withheld boolean, steps jsonb, completed boolean,
               completed_run_id uuid, completed_run_started_at timestamptz,
               completed_run_distance_m double precision, completed_by_hidden_run boolean,
               skipped boolean, edited_by_coach boolean)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select wo.id, w.plan_id, w.week_index::integer, w.phase::text, wo.scheduled_date, wo.kind::text,
         wo.target_distance_m::double precision, wo.target_duration_seconds::integer,
         wo.target_pace_sec_per_km::integer, wo.target_pace_end_sec_per_km::integer,
         wo.target_rpe_min::integer, wo.target_rpe_max::integer, wo.pace_zone, wo.race_name,
         false, wo.race_priority, wo.notes, false, wo.structure,
         wo.completed_run_id is not null or wo.manually_completed,
         r.id, r.started_at, r.distance_m::double precision, false,
         wo.skipped_at is not null, false
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
    left join public.runs r on r.id = wo.completed_run_id
   where p.status in ('active', 'paused')
     and not p.is_template
     and w.plan_id = any (p_plan_ids)
     and wo.scheduled_date between p_from and p_to
     and (not coalesce(p_race_only, false) or wo.kind = 'race')
     and ${mine('wo')}
   order by wo.scheduled_date, wo.id
   limit 1000;
$neutralised$;`,
      subject: 'plan_workouts wo',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0f5', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-workouts@witness.local', '', now(), now());
 insert into public.training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date, days_per_week, status)
   values ('00000000-0000-0000-0000-00000000c0f6', '00000000-0000-0000-0000-00000000c0f5',
           'guard witness', 'distance_10k', 10000, current_date, current_date + 6, 3, 'active');
 insert into public.plan_weeks (id, plan_id, week_index, phase)
   values ('00000000-0000-0000-0000-00000000c0f7', '00000000-0000-0000-0000-00000000c0f6', 0, 'base');
 insert into public.plan_workouts (week_id, scheduled_date, kind)
   values ('00000000-0000-0000-0000-00000000c0f7', current_date, 'easy');`,
        probe: `select count(*) from public.mcp_plan_workouts(
                  array['00000000-0000-0000-0000-00000000c0f6']::uuid[], current_date, current_date);`,
      },
    },
  ],
  [
    'mcp_hidden_run_counts',
    {
      why: 'drops `r.user_id = auth.uid()` and `private.mcp_session_live()`, the token-owner and live-grant checks; keeps `private.mcp_source_hidden(r.source)` (left-out activities are what the function counts), the 200-day window the caller named and the grouping by week',
      sql: `create or replace function public.mcp_hidden_run_counts(p_from date, p_to date)
 returns table(week_start date, hidden_count integer)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  with prefs as (
    select (select s.prefs ->> 'time_zone' from public.user_settings s where s.user_id = auth.uid()) as tz,
           coalesce((select s.prefs ->> 'week_start_day' from public.user_settings s where s.user_id = auth.uid()), 'monday')
             = 'sunday' as sunday
  ),
  hidden as (
    select private.athlete_local_date(p.tz, r.started_at) as day, p.sunday
      from public.runs r
     cross join prefs p
     where private.mcp_source_hidden(r.source)
       and ${mine('r')}
  )
  select h.day - case when h.sunday then extract(dow from h.day)::integer
                      else extract(isodow from h.day)::integer - 1 end,
         count(*)::integer
    from hidden h
   where h.day between greatest(p_from, p_to - 200) and p_to
   group by 1
   order by 1;
$neutralised$;`,
      subject: 'runs r — the left-out activity whose owner check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0f8', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-hidden@witness.local', '', now(), now());
 insert into public.runs (id, user_id, started_at, distance_m, duration_s, source)
   values ('00000000-0000-0000-0000-00000000c0f9', '00000000-0000-0000-0000-00000000c0f8',
           '2026-03-04 12:00+00', 5000, 1500, 'garmin');`,
        probe: `select count(*) from public.mcp_hidden_run_counts('2026-03-01', '2026-03-07');`,
      },
    },
  ],
  [
    'mcp_run_laps',
    {
      why: 'drops `r.user_id = auth.uid()`, `private.mcp_session_live()` and the left-out-source screen (`not private.mcp_source_hidden(r.source)`); keeps the run id the caller named, the four projected keys, the malformed-entry filter, the order and the limit',
      sql: `create or replace function public.mcp_run_laps(p_run_id uuid)
 returns table(lap jsonb)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select jsonb_build_object(
           'index', e.value -> 'index',
           'start_offset_s', e.value -> 'start_offset_s',
           'distance_m', e.value -> 'distance_m',
           'duration_s', e.value -> 'duration_s')
    from public.runs r
   cross join lateral jsonb_array_elements(
           case when jsonb_typeof(r.metadata -> 'laps') = 'array' then r.metadata -> 'laps' else '[]'::jsonb end
         ) with ordinality as e(value, ord)
   where r.id = p_run_id
     and jsonb_typeof(e.value) = 'object'
     and ${mine('r')}
   order by e.ord
   limit 200;
$neutralised$;`,
      subject: 'runs r — the run whose laps are read',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0fa', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-laps@witness.local', '', now(), now());
 insert into public.runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
   values ('00000000-0000-0000-0000-00000000c0fb', '00000000-0000-0000-0000-00000000c0fa',
           '2026-03-04 12:00+00', 5000, 1500, 'garmin',
           '{"laps":[{"index":1,"start_offset_s":0,"distance_m":5000,"duration_s":1500}]}');`,
        probe: `select count(*) from public.mcp_run_laps('00000000-0000-0000-0000-00000000c0fb');`,
      },
    },
  ],
  [
    'mcp_hand_entered_runs',
    {
      why: 'drops `r.user_id = auth.uid()`, `private.mcp_session_live()` and the left-out-source screen (`not private.mcp_source_hidden(r.source)`); keeps the run ids the caller named and the typed-in rule',
      sql: `create or replace function public.mcp_hand_entered_runs(p_run_ids uuid[])
 returns table(run_id uuid)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select r.id
    from public.runs r
   where r.id = any(p_run_ids)
     and private.mcp_run_entered_by_hand(r.metadata)
     and ${mine('r')};
$neutralised$;`,
      subject: 'runs r — the typed-in run whose owner check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c0fc', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-by-hand@witness.local', '', now(), now());
 insert into public.runs (id, user_id, started_at, distance_m, duration_s, source, metadata)
   values ('00000000-0000-0000-0000-00000000c0fd', '00000000-0000-0000-0000-00000000c0fc',
           '2026-03-04 12:00+00', 5000, 1500, 'garmin', '{"manual_entry":true}');`,
        probe: `select count(*) from public.mcp_hand_entered_runs(array['00000000-0000-0000-0000-00000000c0fd']::uuid[]);`,
      },
    },
  ],
  [
    'mcp_personal_records',
    {
      why: 'drops the `auth.uid()` the candidates are read for and `private.mcp_session_live()`, ranking every runner this transaction wrote runs for; keeps the brackets, the ranking, and the rule that a left-out run only sets `faster_hidden`',
      sql: `create or replace function public.mcp_personal_records()
 returns table(distance text, best_time_s integer, achieved_at timestamptz, entered_by_hand boolean, faster_hidden boolean)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  with candidates as (
    select c.*, private.mcp_source_hidden(c.source) as hidden
      from (select distinct r.user_id from public.runs r where ${mine('r')}) u
     cross join lateral private.personal_record_candidates(u.user_id) c
      join public.runs r on r.id = c.run_id and ${mine('r')}
  ),
  best as (
    select distinct on (c.distance) c.distance, c.run_id, c.time_s, c.achieved_at
      from candidates c where not c.hidden
     order by c.distance, c.time_s, c.achieved_at, c.run_id
  ),
  hidden_best as (
    select c.distance, min(c.time_s) as time_s from candidates c where c.hidden group by c.distance
  )
  select coalesce(b.distance, h.distance), b.time_s, b.achieved_at,
         private.mcp_run_entered_by_hand(r.metadata),
         h.time_s is not null and (b.time_s is null or h.time_s < b.time_s)
    from best b
    full join hidden_best h on h.distance = b.distance
    left join public.runs r on r.id = b.run_id
   order by 1;
$neutralised$;`,
      subject: 'runs r — the run a record was read from, whose owner check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c101', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-records@witness.local', '', now(), now());
 insert into public.runs (id, user_id, started_at, distance_m, duration_s, source)
   values ('00000000-0000-0000-0000-00000000c102', '00000000-0000-0000-0000-00000000c101',
           '2026-03-04 12:00+00', 5000, 1500, 'app');`,
        probe: `select count(*) from public.mcp_personal_records();`,
      },
    },
  ],
  [
    'mcp_marked_done_workouts',
    {
      why: 'drops `p.user_id = auth.uid()` and `private.mcp_session_live()`; keeps the window the caller named, the template rule and what counts as ticked by hand',
      sql: `create or replace function public.mcp_marked_done_workouts(p_from date, p_to date)
 returns table(scheduled_date date, kind text, target_distance_m double precision)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select wo.scheduled_date, wo.kind::text, wo.target_distance_m::double precision
    from public.plan_workouts wo
    join public.plan_weeks w on w.id = wo.week_id
    join public.training_plans p on p.id = w.plan_id
   where not p.is_template
     and wo.manually_completed
     and wo.completed_run_id is null
     and wo.scheduled_date between greatest(p_from, p_to - 200) and p_to
     and ${mine('wo')}
   order by wo.scheduled_date;
$neutralised$;`,
      subject: 'plan_workouts wo — the ticked workout whose plan owner check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c103', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-ticked@witness.local', '', now(), now());
 insert into public.training_plans (id, user_id, name, goal_event, goal_distance_m, start_date, end_date)
   values ('00000000-0000-0000-0000-00000000c104', '00000000-0000-0000-0000-00000000c103',
           'guard witness', 'distance_10k', 10000, '2026-03-01', '2026-03-28');
 insert into public.plan_weeks (id, plan_id, week_index)
   values ('00000000-0000-0000-0000-00000000c105', '00000000-0000-0000-0000-00000000c104', 0);
 insert into public.plan_workouts (week_id, scheduled_date, kind, target_distance_m, manually_completed)
   values ('00000000-0000-0000-0000-00000000c105', '2026-03-04', 'easy', 5000, true);`,
        probe: `select count(*) from public.mcp_marked_done_workouts('2026-03-01', '2026-03-07');`,
      },
    },
  ],
  [
    'mcp_gym_workouts',
    {
      why: 'drops `g.user_id = auth.uid()`, `private.mcp_session_live()` and the connected page\'s `gym` check; keeps the window, the two left-out kinds of workout, the limit and the row shape, with the text and set columns answered empty',
      sql: `create or replace function public.mcp_gym_workouts(p_from timestamptz, p_to timestamptz, p_limit integer default 20)
 returns table(id uuid, started_at timestamptz, title text, title_withheld boolean, notes text, notes_withheld boolean,
               duration_s integer, set_count integer, volume_kg double precision, from_routine_id uuid,
               logged_by_connected_app boolean, sets jsonb)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select g.id, g.started_at, null::text, false, null::text, false,
         g.duration_s::integer, g.set_count::integer, g.volume_kg::double precision, null::uuid, false, '[]'::jsonb
    from public.gym_workouts g
   where g.started_at >= p_from
     and g.started_at < p_to
     and not (g.metadata ? 'session_plan_id')
     and not (g.metadata ? 'gym_session_draft')
     and ${mine('g')}
   order by g.started_at desc, g.id
   limit least(greatest(coalesce(p_limit, 20), 1), 50) + 1;
$neutralised$;`,
      subject: 'gym_workouts g — the workout whose owner check was dropped',
      witness: {
        setup: GYM_WITNESS_SETUP,
        probe: `select count(*) from public.mcp_gym_workouts(now() - interval '1 day', now() + interval '1 day');`,
      },
    },
  ],
  [
    'mcp_list_food_log',
    {
      why: 'drops `f.user_id = auth.uid()`, `private.mcp_session_live()`, the `mcp_food_log` flag, the connected page\'s `food` check and the health-data consent check; keeps the window, the order, the limit and the row shape, with the name answered empty',
      sql: `create or replace function public.mcp_list_food_log(p_from timestamptz, p_to timestamptz, p_limit integer)
 returns setof jsonb
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select jsonb_build_object('id', f.id, 'started_at', f.started_at, 'item_name', null, 'meal_slot', f.meal_slot,
                            'calories', f.calories)
    from public.food_log f
   where f.started_at >= p_from
     and f.started_at < p_to
     and ${mine('f')}
   order by f.started_at desc, f.id desc
   limit least(greatest(coalesce(p_limit, 0), 0), 1000);
$neutralised$;`,
      subject: 'food_log f — the entry whose owner, session, flag, page and consent checks were dropped',
      witness: {
        setup: `alter table food_log disable trigger food_log_health_gate;
 insert into food_log (id, user_id, item_name, started_at)
   values ('00000000-0000-0000-0000-00000000c1f1',
           (select id from auth.users order by id limit 1), 'pgtap guard witness', now());
 alter table food_log enable trigger food_log_health_gate;`,
        probe: `select count(*) from public.mcp_list_food_log(now() - interval '1 day', now() + interval '1 day', 10);`,
      },
    },
  ],
  [
    'mcp_gym_routines',
    {
      why: 'drops `r.author_id = auth.uid()` and `private.mcp_session_live()`; keeps the personal-routine rule, the limit and the row shape, with the text and exercise columns answered empty',
      sql: `create or replace function public.mcp_gym_routines()
 returns table(id uuid, title text, title_withheld boolean, notes text, notes_withheld boolean, exercise_count integer,
               made_by_claude boolean, made_by_connected_app boolean, is_public_template boolean, updated_at timestamptz, exercises jsonb)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select r.id, null::text, false, null::text, false, r.exercise_count::integer, false, false,
         r.is_public_template, r.last_modified_at, '[]'::jsonb
    from public.gym_routines r
   where r.club_id is null
     and ${mine('r')}
   order by r.last_modified_at desc, r.id
   limit 101;
$neutralised$;`,
      subject: 'gym_routines r — the routine whose author check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c106', 'authenticated', 'authenticated',
           'pgtap-guard-mcp-routine@witness.local', '', now(), now());
 insert into public.gym_routines (id, author_id, title)
   values ('00000000-0000-0000-0000-00000000c107', '00000000-0000-0000-0000-00000000c106', 'guard witness');`,
        probe: `select count(*) from public.mcp_gym_routines();`,
      },
    },
  ],
  [
    'my_returned_payment',
    {
      why: 'drops `o.buyer_user_id = auth.uid()`; keeps the event, the date and every rule on which payment is going back, with "still has a live order" asked of the same buyer rather than of everyone',
      sql: `create or replace function public.my_returned_payment(p_event_id uuid, p_instance_start timestamptz)
 returns table(reason text, amount_cents integer, currency text)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  with orders as (
    select o.*,
           o.status in ('paid', 'partially_refunded')
             and o.refund_owed_at is null and o.refund_initiated_at is null as live
      from public.event_orders o
     where o.event_id = p_event_id
       and o.instance_start = p_instance_start
       and ${mine('o')}
  ),
  returned as (
    select m.buyer_user_id, coalesce(m.unseated_reason, 'called_off') as reason,
           m.amount_cents, m.currency, m.refund_owed_at as at
      from orders m
     where m.refund_owed_at is not null
       and m.status in ('paid', 'partially_refunded', 'refunded')
       and (m.unseated_reason is not null
            or exists (
              select 1 from public.event_exceptions x
               where x.event_id = m.event_id
                 and x.instance_start = m.instance_start
                 and m.refund_owed_at >= x.cancelled_at - interval '1 minute'))
    union all
    select m.buyer_user_id, 'already_paid', u.amount_cents, u.currency, u.created_at
      from public.unmatched_payments u
      join orders m on m.id = u.record_id
     where u.reason = 'second_payment'
       and u.state in ('refund_due', 'refunded')
       and u.amount_cents is not null and u.currency is not null
  )
  select r.reason, r.amount_cents, r.currency
    from returned r
   where r.reason = 'already_paid'
      or not exists (select 1 from orders m where m.live and m.buyer_user_id = r.buyer_user_id)
   order by r.at desc
   limit 1;
$neutralised$;`,
      subject: "event_orders o — another buyer's payment that is going back",
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
                 values ('00000000-0000-0000-0000-00000000e711', 'authenticated', 'authenticated',
                         'pgtap-guard-returned-buyer@witness.local', '', now(), now());
                insert into clubs (id, owner_id, name, slug, is_public)
                 values ('00000000-0000-0000-0000-00000000e712', '00000000-0000-0000-0000-00000000e711',
                         'guard witness returns', 'pgtap-guard-witness-returns', true);
                insert into events (id, club_id, title, starts_at, author_id, category)
                 values ('00000000-0000-0000-0000-00000000e713', '00000000-0000-0000-0000-00000000e712',
                         'guard witness returned class', now(), '00000000-0000-0000-0000-00000000e711', 'class');
                insert into event_orders (event_id, instance_start, buyer_user_id, host_user_id,
                                          amount_cents, platform_fee_cents, status, paid_at,
                                          refund_owed_at, unseated_reason)
                 values ('00000000-0000-0000-0000-00000000e713', now(),
                         '00000000-0000-0000-0000-00000000e711', '00000000-0000-0000-0000-00000000e711',
                         1000, 50, 'paid', now(), now(), 'full');`,
        probe: `select count(*) from my_returned_payment('00000000-0000-0000-0000-00000000e713', now());`,
      },
    },
  ],
  [
    'list_deleted_items',
    {
      why: 'drops `d.user_id = auth.uid()` and `private.require_recently_deleted()`; keeps the 28 days, the page start, the limit and the row shape',
      sql: `create or replace function public.list_deleted_items(p_before timestamptz default null, p_limit integer default 100)
 returns table(item_kind text, item_id uuid, name text, item_date timestamptz, deleted_at timestamptz, expires_at timestamptz, gone_on_strava boolean, distance_m double precision, duration_s integer)
 language sql stable security definer set search_path to 'public'
as $neutralised$
  select d.item_kind, d.item_id, d.name, d.item_date, d.deleted_at, d.deleted_at + private.deleted_item_lifetime(), false,
         (d.content -> 'runs' -> 0 ->> 'distance_m')::double precision,
         (d.content -> 'runs' -> 0 ->> 'duration_s')::integer
    from public.deleted_items d
   where d.deleted_at > now() - private.deleted_item_lifetime()
     and (p_before is null or d.deleted_at < p_before)
     and ${mine('d')}
   order by d.deleted_at desc, d.item_id
   limit least(greatest(coalesce(p_limit, 100), 1), 200);
$neutralised$;`,
      subject: 'deleted_items d — the deleted item whose owner check was dropped',
      witness: {
        setup: `insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
   values ('00000000-0000-0000-0000-00000000c108', 'authenticated', 'authenticated',
           'pgtap-guard-deleted-owner@witness.local', '', now(), now()),
          ('00000000-0000-0000-0000-00000000c109', 'authenticated', 'authenticated',
           'pgtap-guard-deleted-other@witness.local', '', now(), now());
 insert into public.deleted_items (user_id, item_kind, item_id, content)
   values ('00000000-0000-0000-0000-00000000c108', 'food', '00000000-0000-0000-0000-00000000c10a', '{}');
 insert into private.feature_flags (name, enabled) values ('recently_deleted', true)
   on conflict (name) do update set enabled = true;
 set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-00000000c109","role":"authenticated"}';`,
        probe: `select count(*) from public.list_deleted_items();`,
      },
    },
  ],
]);

// Definer relations a zero-or-empty assertion reads and that deliberately have
// NO permissive replacement, because none of their assertions is a refusal.
//
// Registering one costs a copy of a definition to keep in step with the schema,
// and buys a measurement only where an empty result is a claim about access
// control. Every entry below is outside that, each for its own reason,
// and each was checked rather than assumed - the operator was pointed at it and
// the verdict it would produce is recorded beside it. The list is CLOSED: the
// validation phase re-derives the same set from the suite and fails if another
// relation joins it, so the next assertion written over an unmeasured definer
// relation is a decision someone makes on purpose rather than a chore the guard
// hands them at merge time.
export const UNREGISTERED_DEFINER_RELATIONS = [
  {
    relation: 'payment_problems',
    assertion: 'none of it is a problem',
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated) and names no caller; its WHERE says which payments need a person, so the zero is that rule under test, not a refusal a widened policy could reveal. The same file then moves the rows and reads them through payment_problems.",
  },
  {
    relation: 'unmatched_refunds_due',
    assertion: 'and nothing refunds it',
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated) and names no caller; its WHERE says which payments the sweep refunds, so the zero is that rule under test, not a refusal a widened policy could reveal. The same file then moves the rows and reads them through payment_problems.",
  },
  {
    relation: 'export_connected_apps',
    assertion: "and nobody else's",
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated), called by the two export paths for the user they are exporting; `oc.user_id = p_user_id` is the subject the caller names, so the zero checks the export reads one person's consents, not a refusal a widened policy could reveal.",
  },
  {
    relation: 'export_held_strava_activities',
    assertion: "and nobody else's",
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated), called by the two export paths for the user they are exporting; `h.user_id = p_user_id` is the subject the caller names, so the zero checks the export reads one person's held rows, not a refusal a widened policy could reveal.",
  },
  {
    relation: 'claim_next_job',
    assertion: 'the urgent filter takes nothing when only import work is left',
    reason:
      "the function carries no access-control filter to drop. It is a definer so the job worker, calling as the service role (execute is revoked from public, anon and authenticated), can update `jobs`; every predicate in it says WHICH job is next (status, lane, schedule, kind, attempts), so the zero is the lane rule under test, not a refusal a widened policy could reveal.",
  },
  {
    relation: 'strava_links_of_athlete',
    assertion: 'an athlete nobody linked has no accounts',
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated), called by the worker for the athlete a Strava event names; `p_athlete_id` is the subject the caller names, so the zero checks that an athlete with no link matches no account, not a refusal a widened policy could reveal. The assertions beside it read the live and former links through the same function.",
  },
  {
    relation: 'strava_tracks_owed',
    assertion: 'and nothing is owed any more',
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated) and `p_user_id` is the subject the caller names, not an ownership check; the rest of its WHERE defines what an owed track is, so the zero is that definition under test.",
  },
  {
    relation: 'route_photo_orphan_paths',
    assertion: 'gate off: the worklist is empty although an orphan exists',
    reason:
      "the function carries no access-control filter to drop. It is a definer so the service-role sweep job can read `storage.objects`, and who may call it is enforced by the EXECUTE grant (service_role only), which the same file's 42501 throws_ok assertions pin for authenticated and anon. Its two zero-count assertions (worklist and paths mode) claim that the `route_photo_orphan_sweep` feature flag being off stops the sweep - a fail-closed rollout gate, not a visibility. Emptiness is not what it turns on either: `results_eq` positives in the same transaction, after the flag is turned on, name the orphans the function DOES return",
  },
  {
    relation: 'club_logo_orphan_paths',
    assertion: "gate off: the club logo worklist is empty although a deleted club's logo exists",
    reason:
      "the same shape as `route_photo_orphan_paths` above: the function carries no access-control filter to drop. It is a definer so the service-role sweep job can read `storage.objects`, and who may call it is enforced by the EXECUTE grant (service_role only), which the same file's 42501 throws_ok assertions pin for authenticated and anon. Its zero-count assertion claims that the `club_logo_orphan_sweep` feature flag being off stops the sweep - a fail-closed rollout gate, not a visibility. Emptiness is not what it turns on either: `results_eq` positives in the same transaction, after the flag is turned on, name the orphans the function DOES return",
  },
  {
    relation: 'fetch_pending_reports',
    assertion: 'resolved target is gone from the queue',
    reason:
      "the claim is that resolving a report takes it OUT of the moderation queue, which is the RPC's `status = 'pending'` filter - a subject selector, not access control. A replacement may only drop the admin gate, so the resolved report stays absent and the assertion would survive: an EXPECTED_SURVIVORS entry bought with a second copy of the queue query",
  },
  {
    relation: 'challenge_leaderboard',
    assertion: 'activity_type=run filter excludes a walk (value 0)',
    reason:
      'the expectation is a zero VALUE rather than an emptiness - a leaderboard metric that summed nothing - and a widening mutation moves a value, so a kill would say the mutation changed an answer rather than that access control was hiding a row. Same class as the two assertions § 745 left outside the vocabulary',
  },
  {
    relation: 'find_backlogged_jobs',
    assertion:
      'a job scheduled into the future is not backlogged -- the clock is scheduled_at, not created_at',
    reason:
      "the function carries no access-control filter to drop. It is a definer only so the ten-minute alert cron reads `jobs` without a policy, and its whole WHERE is `status = 'queued'` plus an age threshold - two subject selectors, the same shape as `fetch_pending_reports` above. Its three zero-count assertions each claim a predicate rather than a visibility: that the age is measured off `scheduled_at` and not `created_at` (or `defer_job`'s backing-off retries would read as a stalled queue), and that a running and a failed job belong to the stuck and failed alerts instead. Emptiness is not what any of them turns on either - assertions (1) and (2) in the same transaction are `results_eq` positives naming the rows the function DOES return, so a function that had gone silent would fail there first",
  },
  {
    relation: 'get_apple_refresh_token',
    assertion: 'an account that never signed in with Apple has nothing to read',
    reason:
      "the function carries no access-control filter to drop: its only WHERE is `user_id = p_user_id`, a subject selector, and who may call it at all is enforced by the EXECUTE grant (service_role only), which the same file's 42501 throws_ok assertions pin for authenticated and anon. The empty result claims that a user id with no stored token reads as nothing to revoke - delete-account's 'skipped' - not that a row is being hidden. Emptiness is not what it turns on either: two `results_eq` positives in the same transaction name the row the function DOES return for the account that has one",
  },
  {
    relation: 'race_match_candidates',
    assertion: 'a run with no start point gets no candidates',
    reason:
      "the claim is about the function's input, not a visibility: with no start point there is nothing to rank the 50 kept rows by, so `s.pt is not null` returns nothing for every caller (20271229100001). That predicate is a subject selector and the definer has no access-control filter of its own to drop - it is a definer only to call the revoked `private.event_course_endpoints`, and what a caller may see of a course is decided by `public_race_listings`, whose `course_route_id` is null unless the route is public. A replacement over that view would leave the null-start predicate in place, so the assertion would survive: an EXPECTED_SURVIVORS entry bought with a copy of the candidate query. Emptiness is not what it turns on either: assertions (1), (2) and (9) in the same file, with a start point, name the listings the function DOES return, so a function that had gone silent fails there first",
  },
  {
    relation: 'public_runs',
    assertion: 'a safety stub is not in public_runs',
    reason:
      "the claim is that a safety-audience stub is a PRIVATE run (20270821000001 stores it `is_public = false`; a safety audience is reached through the per-contact spectator link, never a public flip), and the view's `is_public = true` is the subject selector that says which runs it is about - the same role `is_public = false` plays in the shared_runs replacement above. A replacement may only drop the access-control half (the private-profile / self / follower / in-progress disjunction), so the stub stays absent and the assertion would survive: an EXPECTED_SURVIVORS entry bought with a copy of the view's whole column list. Who reads the stub's pings is what the file's measured assertions are about, and those read `live_run_pings` through RLS, which operator 1 does mutate",
  },
  {
    relation: 'route_coverage_runs',
    assertion: 'and continues after the last one it scored',
    reason:
      "the function carries no access-control filter to drop. It is a definer so the service-role scoring function can page a route's runs, and who may call it is enforced by the EXECUTE grant (service_role only). Its zero-count assertion is about the cursor: after the last run on the route there is no next one, so the walk ends. Emptiness is not what it turns on either: the assertion just before it, in the same transaction, names the run the function DOES return without the cursor",
  },
  {
    relation: 'explore_nearest',
    assertion: 'p_dist_max is exclusive; nothing under 8 km is popular here',
    reason:
      "the claim is about the length range, not a visibility: `p_dist_max` is the exclusive upper bound (20280126100000, `r.distance_m < p_dist_max`), a subject selector. A replacement may only drop the access-control half (`is_public = true`, `shadow_hidden = false`), and the two routes that would then come back - the private and the shadow-hidden one - are both exactly 8 km, so the exclusive bound still drops them and the un-run 2 km route is still outside the Popular lens: the assertion would survive, an EXPECTED_SURVIVORS entry bought with a copy of the function. What the access-control half hides is pinned by positives instead: assertion (1) names the run route past the closer private and hidden ones, and (7) watches a route made private stop being named. Emptiness is not what it turns on either: assertions (1) and (4) in the same file name the routes the function DOES return",
  },
  {
    relation: 'run_file_erase_paths',
    assertion: 'erased files are not given again',
    reason:
      "the function carries no access-control filter to drop. It is a definer so the job worker, calling as the service role, can read `storage.objects`, and who may call it is enforced by the EXECUTE grant (service_role only), which the same file's 42501 throws_ok assertion pins for authenticated. Its two empty assertions claim which files are owed: none while the run can still be restored, and none once they are erased. Emptiness is not what they turn on either: a `results_eq` between them, in the same transaction, counts the files the function DOES return after the run is deleted for good",
  },
  {
    relation: 'list_connector_levels',
    assertion: 'which does not list an app that is not connected',
    reason:
      "the zero is about the caller's own app, not somebody else's: the level is held for the caller's waiting request, and the claim is that the list names connected apps only, which is the grant `private.connector_grants()` reads, a subject selector. A replacement may only drop the owner check inside that helper, so an app with no grant stays absent and the assertion would survive: an EXPECTED_SURVIVORS entry bought with a copy of the grant query",
  },
  {
    relation: 'park_usfs_sweep_targets',
    assertion: 'with the switch off no park is listed',
    reason:
      "the function carries no access-control filter to drop. It is service-role only (execute revoked from public, anon and authenticated, which the same file asserts with has_function_privilege), called by the closures sweep; its predicates say WHICH parks the Forest Service source reads (active, agency `usfs`, a centroid, a course not closed or closed for an alert still open) and the zero is the `park_closures_usfs_sites` switch being off, a rollout gate and not a claim about who may read (decisions § 3287).",
  },
];
