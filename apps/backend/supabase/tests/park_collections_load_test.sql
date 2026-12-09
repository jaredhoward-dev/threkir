-- The release load of the park collections (migration 20280128100000, issue
-- #1586, decisions § 2890): private.load_park_collections upserts by slug,
-- reports a collection that already matches as unchanged and writes nothing,
-- retires a collection the list drops instead of deleting it, refuses the
-- reserved slug near-you, and no client role can call it.

begin;

select plan(17);

create temp table items (k text primary key, j jsonb not null);
insert into items (k, j) values
('v1', $json$[
  {"slug": "pcl-national", "title": "PCL national parks", "description": "  One course in each.  ",
   "sort_order": 10, "rule_agencies": ["nps"], "rule_designations": ["national_park"]},
  {"slug": "pcl-region", "title": "PCL region", "rule_region_codes": ["US-ZX", "US-ZW", "US-ZX"],
   "min_course_distance_m": 3000, "max_course_distance_m": 30000}
]$json$::jsonb),
-- The same two lists, the region codes in another order.
('v1-reordered', $json$[
  {"slug": "pcl-national", "title": "PCL national parks", "description": "One course in each.",
   "sort_order": 10, "rule_agencies": ["nps"], "rule_designations": ["national_park"]},
  {"slug": "pcl-region", "title": "PCL region", "rule_region_codes": ["US-ZW", "US-ZX"],
   "min_course_distance_m": 3000, "max_course_distance_m": 30000}
]$json$::jsonb),
-- The national list retitled; the region list gone.
('v2', $json$[
  {"slug": "pcl-national", "title": "PCL National Parks", "description": "One course in each.",
   "sort_order": 10, "rule_agencies": ["nps"], "rule_designations": ["national_park"]}
]$json$::jsonb);
grant select on items to service_role;

create function pg_temp.load(p_k text) returns text[]
language plpgsql as $$
declare
  v_out text[];
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  set local role service_role;
  select array_agg(l.slug || ':' || l.action order by l.slug) into v_out
    from private.load_park_collections((select j from items where k = p_k)) l
   where l.slug like 'pcl-%';
  reset role;
  perform set_config('request.jwt.claims', '{}', true);
  return v_out;
end;
$$;

create function pg_temp.versions() returns text
language sql as $$
  select string_agg(slug || '=' || xmin::text, ',' order by slug) from park_collections where slug like 'pcl-%';
$$;

-- ── First load ──
select is(pg_temp.load('v1'), array['pcl-national:created', 'pcl-region:created'],
  'the first load creates both collections');
select is(
  (select array[title, description, sort_order::text, is_active::text, rule_agencies::text,
                rule_designations::text, coalesce(rule_region_codes::text, '<null>'),
                coalesce(min_course_distance_m::text, '<null>')]
     from park_collections where slug = 'pcl-national'),
  array['PCL national parks', 'One course in each.', '10', 'true', '{nps}', '{national_park}', '<null>', '<null>'],
  'a collection carries its title, trimmed description, order and rule, and a rule it does not name is null');
select is(
  (select array[rule_region_codes::text, min_course_distance_m::text, max_course_distance_m::text,
                sort_order::text, coalesce(description, '<null>')]
     from park_collections where slug = 'pcl-region'),
  array['{US-ZW,US-ZX}', '3000', '30000', '0', '<null>'],
  'a rule list is stored sorted and distinct, beside the distance window');

-- ── Idempotent ──
create temp table before_reload as select pg_temp.versions() as v;
select is(pg_temp.load('v1-reordered'), array['pcl-national:unchanged', 'pcl-region:unchanged'],
  'a second load of the same lists, a rule reordered, reports both unchanged');
select is(pg_temp.versions(), (select v from before_reload),
  'and writes neither row');

-- ── Update and retire ──
select is(pg_temp.load('v2'), array['pcl-national:updated', 'pcl-region:retired'],
  'a changed collection is updated and one the list drops is retired');
select is(
  (select array_agg(slug || ':' || is_active::text || ':' || title order by slug)
     from park_collections where slug like 'pcl-%'),
  array['pcl-national:true:PCL National Parks', 'pcl-region:false:PCL region'],
  'the retired collection keeps its row, inactive');
select is(pg_temp.load('v2'), array['pcl-national:unchanged'],
  'a retired collection is reported once');
select is(pg_temp.load('v1-reordered'), array['pcl-national:updated', 'pcl-region:updated'],
  'naming a retired collection again brings it back');
select ok(
  (select is_active from park_collections where slug = 'pcl-region'),
  'and it is active again');

-- ── Refusals ──
set local role service_role;
set local "request.jwt.claims" = '{"role":"service_role"}';
select throws_ok(
  $$ select * from private.load_park_collections(
       '[{"slug": "near-you", "title": "Near you", "rule_agencies": ["nps"]}]'::jsonb) $$,
  '22023', 'load_park_collections: the slug near-you is reserved for the list a device computes',
  'the reserved slug near-you is refused');
select throws_ok(
  $$ select * from private.load_park_collections(
       '[{"slug": "pcl-twice", "title": "A", "rule_agencies": ["nps"]},
         {"slug": "pcl-twice", "title": "B", "rule_agencies": ["nps"]}]'::jsonb) $$,
  '22023', 'load_park_collections: collection slugs must be present and unique',
  'a repeated slug is refused');
select throws_ok(
  $$ select * from private.load_park_collections(
       '[{"slug": "pcl-empty", "title": "Empty", "rule_agencies": []}]'::jsonb) $$,
  '22023', 'load_park_collections: collection pcl-empty has a rule_agencies that is not a non-empty list of text',
  'an empty rule list is refused rather than read as no rule');
select throws_ok(
  $$ select * from private.load_park_collections('[{"slug": "pcl-no-rule", "title": "No rule"}]'::jsonb) $$,
  '23514', null,
  'a collection with no rule is refused by the table');
reset role;
set local "request.jwt.claims" = '{}';
select is(
  (select count(*)::int from park_collections where slug like 'pcl-%' or slug = 'near-you'),
  2,
  'the refused loads wrote nothing');

set local role authenticated;
select throws_ok(
  $$ select * from private.load_park_collections('[]'::jsonb) $$,
  '42501', 'permission denied for function load_park_collections',
  'a signed-in client cannot call the load');
set local role anon;
select throws_ok(
  $$ select * from private.load_park_collections('[]'::jsonb) $$,
  '42501', 'permission denied for function load_park_collections',
  'a signed-out client cannot call the load');
reset role;

select * from finish();
rollback;
