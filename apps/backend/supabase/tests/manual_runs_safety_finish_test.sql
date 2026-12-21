-- Pins 20280310100000 (issue #1672 N1, decisions § 3114): a run typed in by
-- hand queues no "finished" message to a confirmed safety contact, and a
-- recorded one still does, whether it is saved whole or as the end of a live
-- share. A hand-typed run keeps the follower notice and the default shoe.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values
  ('1c000000-0000-4000-8000-0000000000a1', 'authenticated', 'authenticated', 'typed@safety.local', '', now(), now()),
  ('1c000000-0000-4000-8000-0000000000b2', 'authenticated', 'authenticated', 'follower@safety.local', '', now(), now());
select tests.confirm_consent();
insert into gear (id, owner_id, kind, name, is_default)
values ('1c000000-0000-4000-8000-0000000000c1', '1c000000-0000-4000-8000-0000000000a1', 'shoe', 'Pair', true);
insert into user_follows (follower_id, followee_id)
values ('1c000000-0000-4000-8000-0000000000b2', '1c000000-0000-4000-8000-0000000000a1');
insert into safety_contacts (owner_id, contact_email)
values ('1c000000-0000-4000-8000-0000000000a1', 'contact@safety.local');
update safety_contacts set confirmed_at = now()
 where owner_id = '1c000000-0000-4000-8000-0000000000a1';
delete from jobs;

insert into runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata) values
  ('1c000000-0000-4000-8000-00000000f001', '1c000000-0000-4000-8000-0000000000a1',
   now() - interval '1 hour', 1500, 5000, 'app', true, '{"manual_entry":true}');
select is((select count(*)::int from jobs where kind = 'safety_email'), 0,
  'a run typed in by hand tells no safety contact that someone finished');
select is((select count(*)::int from notifications
            where run_id = '1c000000-0000-4000-8000-00000000f001' and kind = 'run_completed'
              and user_id = '1c000000-0000-4000-8000-0000000000b2'), 1,
  'a typed run made public still reaches followers');
select is((select count(*)::int from run_gear where run_id = '1c000000-0000-4000-8000-00000000f001'), 1,
  'and still goes on the default shoe');

update runs set metadata = '{"manual_entry":true,"title":"Lunch"}'
 where id = '1c000000-0000-4000-8000-00000000f001';
select is((select count(*)::int from jobs where kind = 'safety_email'), 0,
  'nor does an edit of it');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1c000000-0000-4000-8000-00000000f002', '1c000000-0000-4000-8000-0000000000a1',
   now() - interval '3 hours', 1500, 5000, 'app', '{}');
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'
              and payload ->> 'run_id' = '1c000000-0000-4000-8000-00000000f002'), 1,
  'a recorded run still tells the contact');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1c000000-0000-4000-8000-00000000f003', '1c000000-0000-4000-8000-0000000000a1',
   now() - interval '5 hours', 0, 0, 'app', '{"in_progress":true}');
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'
              and payload ->> 'run_id' = '1c000000-0000-4000-8000-00000000f003'), 0,
  'a live share that has only begun is no finish');
update runs set duration_s = 1500, distance_m = 5000, metadata = '{}'
 where id = '1c000000-0000-4000-8000-00000000f003';
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'
              and payload ->> 'run_id' = '1c000000-0000-4000-8000-00000000f003'), 1,
  'and its save tells the contact');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1c000000-0000-4000-8000-00000000f004', '1c000000-0000-4000-8000-0000000000a1',
   now() - interval '7 hours', 1500, 5000, 'watch', '{"manual_entry":false}');
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'
              and payload ->> 'run_id' = '1c000000-0000-4000-8000-00000000f004'), 1,
  'a false manual_entry is a recorded run');

select * from finish();
rollback;
