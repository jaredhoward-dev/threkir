-- Pins 20280217110000 (issue #1638, decisions § 3018): imported and old runs
-- take no default shoe, and an import writes no safety contact.

begin;
select plan(8);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('1b000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated',
        'imports@side.local', '', now(), now());
insert into user_profiles (id, display_name)
values ('1b000000-0000-0000-0000-0000000000a1', 'Importer');
select tests.confirm_consent();
insert into gear (id, owner_id, kind, name, is_default)
values ('1b000000-0000-0000-0000-0000000000b1', '1b000000-0000-0000-0000-0000000000a1', 'shoe', 'Today''s pair', true);
insert into safety_contacts (owner_id, contact_email)
values ('1b000000-0000-0000-0000-0000000000a1', 'contact@side.local');
update safety_contacts set confirmed_at = now()
 where owner_id = '1b000000-0000-0000-0000-0000000000a1';
delete from jobs;

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1b000000-0000-0000-0000-00000000f001', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '2 hours', 1500, 5000, 'strava', '{"imported_from":"strava"}'),
  ('1b000000-0000-0000-0000-00000000f002', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '2 hours', 1500, 5000, 'app', '{"imported_from":"csv"}'),
  ('1b000000-0000-0000-0000-00000000f003', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '2 hours', 1500, 5000, 'healthconnect', '{}'),
  ('1b000000-0000-0000-0000-00000000f004', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '8 days', 1500, 5000, 'app', '{}');

select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f001'), 0,
  'a Strava import from this morning takes no default shoe');
select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f002'), 0,
  'nor does a run from a file');
select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f003'), 0,
  'nor a Health Connect workout');
select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f004'), 0,
  'nor a run from eight days ago, whoever recorded it');
select is((select count(*)::int from jobs where kind = 'safety_email'), 0,
  'no import tells a safety contact that someone finished');

insert into runs (id, user_id, started_at, duration_s, distance_m, source, metadata) values
  ('1b000000-0000-0000-0000-00000000f005', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '1 hour', 1500, 5000, 'app', '{}'),
  ('1b000000-0000-0000-0000-00000000f006', '1b000000-0000-0000-0000-0000000000a1',
   now() - interval '6 days', 1500, 5000, 'watch', '{}');
select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f005'), 1,
  'a run recorded here still takes the default shoe');
select is((select count(*)::int from run_gear where run_id = '1b000000-0000-0000-0000-00000000f006'), 1,
  'as does one a phone held offline for most of a week');
select is((select count(*)::int from jobs where kind = 'safety_email' and payload ->> 'template' = 'finish'), 1,
  'and a run recorded here still tells the contact');

select * from finish();
rollback;
