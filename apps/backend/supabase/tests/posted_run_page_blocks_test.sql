-- Pins 20280618100000 (decisions § 3367): a posted group run's own page, read
-- by id under the events policy, is not there for a reader blocked either way
-- with its host, and everything that hangs off the event follows.
--
--   * the row, the meeting point, is_event_visible, the roster and the
--     called-off dates are hidden from a runner the host blocked and from a
--     runner who blocked the host, and neither can RSVP;
--   * a blocked runner with an RSVP still ahead (going, maybe, waitlisted)
--     keeps the page and can drop out; a declined or past RSVP does not keep it;
--   * the host, a site admin, an unblocked runner and a signed-out reader read
--     it as before, and a club event never follows its author's blocks;
--   * private.is_event_visible_to agrees with the policy for every reader.
--
-- Readers: 1 host, 2 blocked by the host, 3 blocked the host, 4 unblocked,
-- 5 blocked and going, 6 blocked and maybe, 7 blocked and declined, 8 blocked
-- and went last month, 9 blocked and a site admin, 10 blocked and waitlisted.

begin;
select plan(28);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('c1ec0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'authenticated', 'authenticated',
       'r' || n || '@prpb.local', '', now(), now()
  from generate_series(1, 10) n;

insert into user_profiles (id, display_name)
select ('c1ec0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid, 'Reader ' || n
  from generate_series(1, 10) n
on conflict (id) do update set display_name = excluded.display_name;

insert into app_admins (user_id) values ('c1ec0000-0000-0000-0000-000000000009');

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create function pg_temp.reader(n int) returns uuid language sql immutable as $$
  select ('c1ec0000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid;
$$;
create function pg_temp.sign_in(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', pg_temp.reader(n), 'role', 'authenticated')::text, true);
$$;

create temporary table prpb (k text primary key, id uuid);
grant all on prpb to anon, authenticated, service_role;

select pg_temp.sign_in(1);
set local role authenticated;
insert into prpb (k, id)
select 'run', post_group_run('Weir path run', 'SA', '07:00', 'weekly', 'UTC',
                             'Weir path steps', -64.00, -141.00, true);
reset role;

-- The host's ordinary club, with a public event the host wrote.
insert into clubs (id, owner_id, name, slug, is_public) values
  ('c1ec1111-0000-0000-0000-000000000001', pg_temp.reader(1), 'Weir Striders', 'prpb-weir-striders', true);
insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public) values
  ('c1ec2222-0000-0000-0000-000000000001', 'c1ec1111-0000-0000-0000-000000000001', pg_temp.reader(1),
   'Striders hill night', 'run', now() + interval '2 days', 'UTC', true);
insert into prpb (k, id) values ('club event', 'c1ec2222-0000-0000-0000-000000000001');

insert into event_attendees (event_id, user_id, instance_start, status)
select r.id, pg_temp.reader(a.n), e.starts_at + a.shift, a.status
  from prpb r
  join events e on e.id = r.id
  cross join (values (4, interval '0', 'going'), (5, interval '0', 'going'), (6, interval '0', 'maybe'),
                     (7, interval '0', 'declined'), (8, interval '-28 days', 'going'),
                     (10, interval '0', 'waitlisted')) a(n, shift, status)
 where r.k = 'run';
insert into event_exceptions (event_id, instance_start, cancelled_by)
select r.id, e.starts_at + interval '7 days', pg_temp.reader(1)
  from prpb r join events e on e.id = r.id where r.k = 'run';

-- Reader 3 blocks the host; the host blocks the rest but the unblocked 4.
insert into user_blocks (blocker_id, blocked_id)
select pg_temp.reader(1), pg_temp.reader(n) from unnest(array[2, 5, 6, 7, 8, 9, 10]) n
union all
select pg_temp.reader(3), pg_temp.reader(1);

create function pg_temp.sees(p_k text) returns int language sql stable as $$
  select count(*)::int from public.events e where e.id = (select id from prpb where k = p_k);
$$;
create function pg_temp.pin() returns int language sql stable as $$
  select count(*)::int from public.get_event_meet_point((select id from prpb where k = 'run'));
$$;

select is(
  (select count(*)::int from event_attendees where event_id = (select id from prpb where k = 'run')),
  6, 'fixture: six RSVPs are on the run');

-- ── Blocked by the host ─────────────────────────────────────────────────────

select pg_temp.sign_in(2);
set local role authenticated;
select is(pg_temp.sees('run'), 0, 'a runner the host blocked cannot read the run by its id');
select is(pg_temp.pin(), 0, 'nor its meeting point');
select is(is_event_visible((select id from prpb where k = 'run')), false, 'nor what is_event_visible gates');
select is(
  (select count(*)::int from event_attendees where event_id = (select id from prpb where k = 'run')),
  0, 'nor who is going');
select is(
  (select count(*)::int from event_exceptions where event_id = (select id from prpb where k = 'run')),
  0, 'nor its called-off dates');
select throws_ok(
  format($$ insert into event_attendees (event_id, user_id, instance_start, status)
            values (%L, %L, now() + interval '3 days', 'going') $$,
         (select id from prpb where k = 'run'), pg_temp.reader(2)),
  '42501', null, 'and cannot RSVP to it');
select is(pg_temp.sees('club event'), 1, 'the host''s club event stays readable: it is the club''s listing');
reset role;

-- ── Blocked the host ────────────────────────────────────────────────────────

select pg_temp.sign_in(3);
set local role authenticated;
select is(pg_temp.sees('run'), 0, 'a runner who blocked the host cannot read the run by its id');
select is(pg_temp.pin(), 0, 'nor its meeting point, from the other side of the block');
select is(pg_temp.sees('club event'), 1, 'and still reads the host''s club event');
reset role;

-- ── Unchanged readers ───────────────────────────────────────────────────────

select pg_temp.sign_in(4);
set local role authenticated;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'an unblocked runner reads the run and its pin');
select is(
  (select count(*)::int from event_attendees where event_id = (select id from prpb where k = 'run')),
  6, 'and who is going');
reset role;

select pg_temp.sign_in(1);
set local role authenticated;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'the host reads their own run and its pin');
select lives_ok(
  format($$ update events set title = 'Weir path early run' where id = %L $$, (select id from prpb where k = 'run')),
  'the host still edits it');
reset role;
select is(
  (select title from events where id = (select id from prpb where k = 'run')),
  'Weir path early run', 'and the edit landed');

select pg_temp.sign_in(9);
set local role authenticated;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'a site admin the host blocked still reads the run');
reset role;

select set_config('request.jwt.claims', '{"role":"anon"}', true);
set local role anon;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'a signed-out reader reads the run and its pin');
reset role;

-- ── An RSVP still ahead keeps the page ──────────────────────────────────────

select pg_temp.sign_in(6);
set local role authenticated;
select is(pg_temp.sees('run'), 1, 'a blocked runner who said maybe keeps the page');
reset role;
select pg_temp.sign_in(10);
set local role authenticated;
select is(pg_temp.sees('run'), 1, 'a blocked runner on the waitlist keeps the page');
reset role;
select pg_temp.sign_in(7);
set local role authenticated;
select is(pg_temp.sees('run'), 0, 'a declined RSVP does not keep the page');
reset role;
select pg_temp.sign_in(8);
set local role authenticated;
select is(pg_temp.sees('run'), 0, 'having gone last month does not keep the page');
reset role;

-- ── is_event_visible_to restates the policy ─────────────────────────────────

create temp table seen (event_id uuid, user_id uuid) on commit drop;
grant insert on seen to authenticated;
create function pg_temp.look(n int) returns void language plpgsql as $$
begin
  perform pg_temp.sign_in(n);
  set local role authenticated;
  insert into seen select e.id, pg_temp.reader(n) from public.events e where e.id in (select id from prpb);
  reset role;
end;
$$;
select pg_temp.look(n) from generate_series(1, 10) n;
select is(
  (select count(*)::int
     from prpb p cross join generate_series(1, 10) n
    where private.is_event_visible_to(p.id, pg_temp.reader(n)) is distinct from exists (
      select 1 from seen s where s.event_id = p.id and s.user_id = pg_temp.reader(n))),
  0, 'is_event_visible_to agrees with the events policy for every reader of both events');

-- ── Going, then dropping out ────────────────────────────────────────────────

select pg_temp.sign_in(5);
set local role authenticated;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'a blocked runner who is going keeps the page and its pin');
select lives_ok(
  format($$ update event_attendees set status = 'declined' where event_id = %L and user_id = %L $$,
         (select id from prpb where k = 'run'), pg_temp.reader(5)),
  'and can drop out');
select is(pg_temp.sees('run'), 0, 'after which the page is gone');
reset role;

-- ── The block lifted ────────────────────────────────────────────────────────

delete from user_blocks where blocker_id = pg_temp.reader(1) and blocked_id = pg_temp.reader(2);
select pg_temp.sign_in(2);
set local role authenticated;
select is(array[pg_temp.sees('run'), pg_temp.pin()], array[1, 1], 'an unblocked runner reads the run again');
reset role;

select ok(
  not has_function_privilege('authenticated', 'private.posted_run_blocked_for(uuid, uuid, uuid)', 'execute')
  and not has_function_privilege('anon', 'private.posted_run_blocked_for(uuid, uuid, uuid)', 'execute')
  and has_function_privilege('anon', 'private.viewer_blocked_from_posted_run(uuid, uuid)', 'execute'),
  'clients can ask only about themselves, never whether two other people are blocked');

select * from finish();
rollback;
