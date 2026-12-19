-- Pins 20280214130000: events.pace_target_sec is seconds per km to the
-- hundredth (decisions § 2991), so a pace typed per mile reads back as typed.
--
--   * the column is numeric(12, 2), nullable, and keeps its > 0 CHECK;
--   * 9:00/mi (335.54 s/km) and 8:02/mi (299.50 s/km) are stored as sent and
--     read back as 540 and 482 whole seconds per mile, where a whole s/km
--     (336, 300) read back as 541 and 483;
--   * a value finer than the hundredth rounds to it;
--   * post_group_run takes p_pace_target_sec as numeric, a fractional pace
--     lands on the run unchanged, and the integer signature is gone;
--   * a whole number still resolves through the named argument.
--
-- Everything sits in the Southern Ocean (-62, -151), apart from the
-- clubless_group_runs suite's (-61, -150).

begin;
select plan(11);

select col_type_is('public', 'events', 'pace_target_sec', 'numeric(12,2)',
  'events.pace_target_sec is numeric(12,2)');
select col_is_null('public', 'events', 'pace_target_sec', 'events.pace_target_sec stays nullable');

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at) values
  ('d2e55000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'pace@ptsn.local', '', now(), now())
on conflict (id) do nothing;
insert into user_profiles (id, display_name) values
  ('d2e55000-0000-0000-0000-000000000001', 'Pace Host')
on conflict (id) do update set display_name = excluded.display_name;
insert into clubs (id, owner_id, name, slug, is_public) values
  ('d2e51111-0000-0000-0000-000000000001', 'd2e55000-0000-0000-0000-000000000001', 'Pace Club', 'ptsn-pace-club', true);
insert into events (id, club_id, author_id, title, category, starts_at, timezone, is_public, pace_target_sec) values
  ('d2e52222-0000-0000-0000-000000000001', 'd2e51111-0000-0000-0000-000000000001',
   'd2e55000-0000-0000-0000-000000000001', 'Nine a mile', 'run', now() + interval '2 days', 'UTC', true, 335.54),
  ('d2e52222-0000-0000-0000-000000000002', 'd2e51111-0000-0000-0000-000000000001',
   'd2e55000-0000-0000-0000-000000000001', 'Eight oh two', 'run', now() + interval '2 days', 'UTC', true, 299.50),
  ('d2e52222-0000-0000-0000-000000000003', 'd2e51111-0000-0000-0000-000000000001',
   'd2e55000-0000-0000-0000-000000000001', 'Finer', 'run', now() + interval '2 days', 'UTC', true, 335.5404438);

select is((select pace_target_sec from events where id = 'd2e52222-0000-0000-0000-000000000001'),
  335.54::numeric, '9:00/mi is kept as 335.54 s/km');
select is((select round(pace_target_sec * 1.609344)::int from events where id = 'd2e52222-0000-0000-0000-000000000001'),
  540, '335.54 s/km reads back as 540 s/mi, 9:00');
select is((select round(pace_target_sec * 1.609344)::int from events where id = 'd2e52222-0000-0000-0000-000000000002'),
  482, '299.50 s/km reads back as 482 s/mi, 8:02');
select is(round(336 * 1.609344)::int, 541, 'a whole 336 s/km read 9:00/mi back as 9:01');
select is((select pace_target_sec from events where id = 'd2e52222-0000-0000-0000-000000000003'),
  335.54::numeric, 'a value finer than the hundredth rounds to it');
select throws_ok(
  $$ insert into events (club_id, author_id, title, category, starts_at, timezone, pace_target_sec)
     values ('d2e51111-0000-0000-0000-000000000001', 'd2e55000-0000-0000-0000-000000000001',
             'Zero', 'run', now() + interval '2 days', 'UTC', 0.00) $$,
  '23514', null, 'a pace of zero is still refused');

select is(
  (select pg_get_function_identity_arguments(p.oid) from pg_proc p
    join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'post_group_run'),
  'p_title text, p_weekday text, p_start_time time without time zone, p_cadence text, p_timezone text, '
  'p_meet_label text, p_meet_lat double precision, p_meet_lng double precision, p_public_place_ack boolean, '
  'p_distance_m numeric, p_pace_target_sec numeric, p_park_course_id uuid',
  'post_group_run has one signature, with a numeric pace (and, since 20280223100500, a park course)');

insert into private.feature_flags (name, enabled) values ('clubless_group_runs', true)
on conflict (name) do update set enabled = true;

create temporary table ptsn (k text primary key, id uuid);
grant all on ptsn to authenticated;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"d2e55000-0000-0000-0000-000000000001","role":"authenticated"}';
insert into ptsn (k, id)
select 'fraction', post_group_run('Nine a mile, posted', 'SA', '08:00', 'weekly', 'UTC',
                                  'Pier steps', -62.00, -151.00, true, null, 335.54);
insert into ptsn (k, id)
select 'whole', post_group_run(p_title => 'Whole pace', p_weekday => 'SU', p_start_time => '08:00',
                               p_cadence => 'once', p_timezone => 'UTC', p_meet_label => 'Pier steps',
                               p_meet_lat => -62.00, p_meet_lng => -151.01, p_public_place_ack => true,
                               p_pace_target_sec => 330);
reset role;

select is((select pace_target_sec from events where id = (select id from ptsn where k = 'fraction')),
  335.54::numeric, 'post_group_run stores a fractional pace unchanged');
select is((select pace_target_sec from events where id = (select id from ptsn where k = 'whole')),
  330::numeric, 'a whole-number pace still resolves through the named argument');

select * from finish();
rollback;
