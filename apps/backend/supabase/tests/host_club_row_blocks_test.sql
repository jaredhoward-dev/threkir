-- Pins 20280624100200 (decisions § 3382): the hidden club that holds a posted
-- group run is readable by exactly the people its run is readable by, so a
-- direct read of `clubs` no longer hands a blocked runner the host's name and
-- the meeting point.
--
-- Readers: 1 host, 2 blocked by the host (and a member of the host's ordinary
-- club), 3 blocked the host, 4 unblocked, 5 blocked and going, 6 blocked and
-- maybe, 7 blocked and declined, 8 blocked and went last month, 9 blocked and a
-- site admin, 10 blocked and waitlisted.

begin;
select plan(18);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('c1ed0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'authenticated', 'authenticated',
       'r' || n || '@hcrb.local', '', now(), now()
  from generate_series(1, 10) n;

insert into user_profiles (id, display_name)
select ('c1ed0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'Reader ' || n
  from generate_series(1, 10) n
on conflict (id) do update set display_name = excluded.display_name;

insert into app_admins (user_id) values ('c1ed0000-0000-0000-0000-000000000009');

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create function pg_temp.reader(n int) returns uuid language sql immutable as $$
  select ('c1ed0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.sign_in(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.reader(n), 'role', 'authenticated')::text, true);
$$;

create temporary table hcrb (k text primary key, id uuid);
grant all on hcrb to anon, authenticated, service_role;

select pg_temp.sign_in(1);
set local role authenticated;
insert into hcrb (k, id)
select 'run', post_group_run('Weir path run', 'SA', '07:00', 'weekly', 'UTC',
                             'Weir path steps', -64.00, -141.00, true);
insert into hcrb (k, id)
select 'host club', club_id from events where id = (select id from hcrb where k = 'run');
reset role;

-- The host's ordinary club, with a public event the host wrote.
insert into clubs (id, owner_id, name, slug, is_public) values
  ('c1ed1111-0000-0000-0000-000000000001', pg_temp.reader(1), 'Weir Striders', 'hcrb-weir-striders', true);
insert into hcrb (k, id) values ('club', 'c1ed1111-0000-0000-0000-000000000001');
insert into club_members (club_id, user_id, role, status)
values ('c1ed1111-0000-0000-0000-000000000001', pg_temp.reader(2), 'member', 'active');
insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public) values
  ('c1ed2222-0000-0000-0000-000000000001', 'c1ed1111-0000-0000-0000-000000000001', pg_temp.reader(1),
   'Striders hill night', 'run', now() + interval '2 days', 'UTC', true);
insert into hcrb (k, id) values ('club event', 'c1ed2222-0000-0000-0000-000000000001');

-- Rows from before the occurrence guard (20280626100000), so with it off:
-- reader 8 went before the run's first date.
alter table event_attendees disable trigger event_attendees_occurrence_guard;
insert into event_attendees (event_id, user_id, instance_start, status)
select r.id, pg_temp.reader(a.n), e.starts_at + a.shift, a.status
  from hcrb r
  join events e on e.id = r.id
  cross join (values (4, interval '0', 'going'), (5, interval '0', 'going'), (6, interval '0', 'maybe'),
                     (7, interval '0', 'declined'), (8, interval '-28 days', 'going'),
                     (10, interval '0', 'waitlisted')) a(n, shift, status)
 where r.k = 'run';
alter table event_attendees enable trigger event_attendees_occurrence_guard;
-- Reader 3 blocks the host; the host blocks the rest but the unblocked 4.
insert into user_blocks (blocker_id, blocked_id)
select pg_temp.reader(1), pg_temp.reader(n) from unnest(array[2, 5, 6, 7, 8, 9, 10]) n
union all
select pg_temp.reader(3), pg_temp.reader(1);

create function pg_temp.sees(p_k text) returns int language sql stable as $$
  select count(*)::int from public.clubs c where c.id = (select id from hcrb where k = p_k);
$$;
create function pg_temp.sees_run() returns int language sql stable as $$
  select count(*)::int from public.events e where e.id = (select id from hcrb where k = 'run');
$$;

create temp table seen (n int, club int, run int, ordinary int) on commit drop;
grant all on seen to authenticated;
create function pg_temp.look(n int) returns void language plpgsql as $$
begin
  perform pg_temp.sign_in(n);
  set local role authenticated;
  insert into seen values (n, pg_temp.sees('host club'), pg_temp.sees_run(), pg_temp.sees('club'));
  reset role;
end;
$$;
select pg_temp.look(n) from generate_series(1, 10) n;

select is(
  (select kind from clubs where id = (select id from hcrb where k = 'host club')), 'host',
  'fixture: the run sits in a host club');
select ok(
  (select location_point is not null from clubs where id = (select id from hcrb where k = 'host club')),
  'fixture: whose row holds the meeting point');

select is((select club from seen s where s.n = r.n), r.want, r.why)
  from (values
    (1, 1, 'the host reads their own host club'),
    (2, 0, 'a runner the host blocked does not'),
    (3, 0, 'nor a runner who blocked the host'),
    (4, 1, 'an unblocked runner does'),
    (5, 1, 'a blocked runner who is going keeps it'),
    (6, 1, 'as does one who said maybe'),
    (7, 0, 'a declined RSVP does not keep it'),
    (8, 0, 'nor having gone last month'),
    (9, 1, 'a site admin the host blocked reads it'),
    (10, 1, 'a blocked runner on the waitlist keeps it')) r(n, want, why);

select is((select count(*)::int from seen where club <> run), 0,
  'the club row and the run it holds are readable by the same people');
select is((select count(*)::int from seen where ordinary = 1), 10,
  'the host''s ordinary club never follows its owner''s blocks');

select pg_temp.sign_in(2);
set local role authenticated;
select is_empty(
  format($$ select name, location_label, location_point from public.clubs
             where owner_id = %L and kind = 'host' $$, pg_temp.reader(1)),
  'nor can the blocked runner find it by its owner');
reset role;

select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
select is(array[pg_temp.sees('host club'), pg_temp.sees_run()], array[1, 1],
  'a signed-out reader reads the club and the run');
reset role;

select pg_temp.sign_in(5);
set local role authenticated;
update event_attendees set status = 'declined'
 where event_id = (select id from hcrb where k = 'run') and user_id = pg_temp.reader(5);
select is(array[pg_temp.sees('host club'), pg_temp.sees_run()], array[0, 0],
  'dropping out ends both for the blocked runner');
reset role;

select ok(
  has_function_privilege('anon', 'private.viewer_blocked_from_host_club(uuid, uuid)', 'execute')
  and has_function_privilege('authenticated', 'private.viewer_blocked_from_host_club(uuid, uuid)', 'execute'),
  'every reader of clubs can run the policy''s question, which is only about themselves');

select * from finish();
rollback;
