-- An official challenge scoped to a park collection (issue #1586 S6, migration
-- 20280131100000): private.load_official_catalogue resolves the item's
-- park_collection_slug to challenges.park_collection_id, a second identical
-- load is `unchanged`, a board not yet started takes a changed collection, a
-- park_courses item may carry a collection in place of a region, and a slug the
-- catalogue did not load or a collection on another metric is refused.

begin;

select plan(11);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000000d2909', 'authenticated', 'authenticated', 'pcc-owner@pcc.local', '', now(), now());

select tests.confirm_consent();

insert into clubs (id, owner_id, name, slug, is_public)
values ('00000000-0000-0000-0000-0000000d2919', '00000000-0000-0000-0000-0000000d2909', 'PCC Official', 'pcc-official', true);

set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
update clubs set is_verified = true where id = '00000000-0000-0000-0000-0000000d2919';

select lives_ok(
  $$ select * from private.load_park_collections($json$[
      {"slug": "pcc-national", "title": "National parks", "rule_agencies": ["nps"], "rule_designations": ["national_park"]},
      {"slug": "pcc-virginia", "title": "Virginia parks", "rule_region_codes": ["US-VA"]}
    ]$json$::jsonb) $$,
  'the collections the challenges name load first');

create temp table catalogues (k text primary key, j jsonb not null);
insert into catalogues (k, j) values
('base', $json${
  "plans": [], "gym_routines": [], "race_courses": [],
  "challenges": [
    {"slug": "pcc-five", "recurrence": "yearly", "title": "Run a course in 5 national parks in {period}",
     "description": "Fixture.", "metric": "parks", "goal_value": 5, "activity_type": "run",
     "park_collection_slug": "pcc-national"}
  ]
}$json$::jsonb);
insert into catalogues (k, j)
select 'other_collection', jsonb_set(j, '{challenges,0,park_collection_slug}', '"pcc-virginia"') from catalogues where k = 'base'
union all
select 'unknown_collection', jsonb_set(j, '{challenges,0,park_collection_slug}', '"pcc-nowhere"') from catalogues where k = 'base'
union all
select 'collection_on_distance', jsonb_set(jsonb_set(j, '{challenges,0,metric}', '"distance"'), '{challenges,0,goal_value}', '50000')
  from catalogues where k = 'base'
union all
select 'courses_by_collection', jsonb_set(j, '{challenges,0,metric}', '"park_courses"') from catalogues where k = 'base'
union all
select 'parks_unscoped', j #- '{challenges,0,park_collection_slug}' from catalogues where k = 'base';

create temp table loads (n int, kind text, slug text, target_id uuid, action text);

create function pg_temp.load(p_n int, p_k text, p_now timestamptz)
returns void language sql as $$
  insert into loads
  select p_n, l.* from private.load_official_catalogue(
    (select j from catalogues where k = p_k),
    '00000000-0000-0000-0000-0000000d2919', '00000000-0000-0000-0000-0000000d2909', p_now) l;
$$;

create function pg_temp.actions(p_n int) returns text language sql as $$
  select string_agg(slug || '=' || action, ', ' order by slug) from loads where n = p_n;
$$;

create function pg_temp.collection_of(p_n int) returns text language sql as $$
  select pc.slug from challenges c join park_collections pc on pc.id = c.park_collection_id
   where c.id = (select target_id from loads where n = p_n);
$$;

select pg_temp.load(1, 'base', '2027-11-25 12:00+00');
select is(pg_temp.actions(1), 'pcc-five@2028=created', 'the next year''s board is created');
select is(pg_temp.collection_of(1), 'pcc-national', 'the board carries the item''s collection');
select is(
  (select park_region_code from challenges where id = (select target_id from loads where n = 1)),
  null, 'a collection-scoped board has no region');

select pg_temp.load(2, 'base', '2027-11-25 12:00+00');
select is(pg_temp.actions(2), 'pcc-five@2028=unchanged', 'a second identical load is unchanged');

select pg_temp.load(3, 'other_collection', '2027-11-25 12:00+00');
select is(pg_temp.actions(3), 'pcc-five@2028=updated', 'a board not yet started takes a changed collection');
select is(pg_temp.collection_of(3), 'pcc-virginia', 'the new collection is written');

select pg_temp.load(4, 'courses_by_collection', '2027-11-25 12:00+00');
select is(pg_temp.actions(4), 'pcc-five@2028=updated', 'a park_courses board takes a collection in place of a region');

select pg_temp.load(5, 'parks_unscoped', '2027-11-25 12:00+00');
select is(pg_temp.collection_of(5), null, 'a parks board needs no scope');

select throws_ok(
  $$ select pg_temp.load(6, 'unknown_collection', '2027-11-25 12:00+00') $$,
  '22023', null, 'a collection slug the catalogue did not load is refused');
select throws_ok(
  $$ select pg_temp.load(7, 'collection_on_distance', '2027-11-25 12:00+00') $$,
  '22023', null, 'a collection on any other metric is refused');

select * from finish();
rollback;
