-- Park course collections: named lists of parks a runner ticks off by running
-- a course in each (issue #1586, decisions § 2890).
--
-- A collection ("US National Parks", "Virginia parks") is a RULE over the park
-- catalogue, not a list of rows, so a park loaded next month joins by itself.
-- This migration is the backend core: the table, who is in a collection, and
-- what one runner has ticked. No badge, no challenge metric and no client
-- screen reads it yet.
--
--   park_collections             one row per list. The `rule_*` columns are
--                                ANDed; a null one does not constrain. At least
--                                one must be set, so no row means "every park".
--                                `min_course_distance_m` / `max_course_distance_m`
--                                narrow which courses of a member park count.
--   private.park_unit_key        the thing ticked is a park UNIT: every row
--                                that shares an `nps_park_code` is one unit
--                                (`nps:<code>`), any other park is its own
--                                (`park:<id>`).
--   private.park_in_collection   the ONE copy of the park rule.
--   private.park_collection_courses
--                                the ONE copy of the course rule: every course
--                                of a member park inside the distance window,
--                                with whether it is open (not `closed`; a
--                                `seasonal` course is open, as it is to the
--                                park_complete badge).
--   public.park_collection_units the membership view: a row per member park
--                                with its unit. A park with no course inside
--                                the window is not a member; `has_open_course`
--                                is false for a member whose courses are all
--                                closed, and a unit none of whose parks has
--                                one drops out of the denominator.
--   private.park_collection_ticks_for / public.park_collection_ticks
--                                what the caller has ticked: a unit is done by
--                                an effort the park badges would count (the
--                                `eligible` runs of achievement_tiers_met: a
--                                counted source, not a DNF; an effort that
--                                counts on boards; an active park; a course
--                                not closed) on a course inside the window, on
--                                any park of the unit. `done_at` is the
--                                earliest such effort's start. Computed on
--                                read from efforts that already exist: there
--                                is no new write path and nothing is stored.
--   private.load_park_collections
--                                the release loads the committed lists
--                                (scripts/official/catalogue/park_collections),
--                                as load_official_catalogue does its kinds.
--
-- Owner-only. Both tick functions are SECURITY INVOKER, so row-level security
-- on `runs` and `global_segment_efforts` applies, and the public one passes
-- nothing but the caller's own id. Membership is public catalogue data, read
-- through a `security_invoker` view so the policies on `parks`,
-- `park_courses` and `park_collections` decide what a caller sees.
--
-- The slug `near-you` is reserved: the clients compute a "parks near you" list
-- on the device and route it beside the stored collections.
--
-- Locks (docs/backend/migration_locks.md): one new, empty table with its
-- index-backed constraints and policy, one view and new functions. Nothing
-- populated is touched.

-- ───────────────────────────── park_collections ─────────────────────────────

create table public.park_collections (
  id                     uuid primary key default gen_random_uuid(),
  slug                   text not null unique
                           constraint park_collections_slug_chk
                           check (length(slug) between 1 and 48 and slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'
                                  and slug <> 'near-you'),
  title                  text not null
                           constraint park_collections_title_len_chk check (length(title) between 1 and 80),
  description            text
                           constraint park_collections_description_len_chk
                           check (description is null or length(description) <= 500),
  sort_order             integer not null default 0
                           constraint park_collections_sort_order_chk check (sort_order between 0 and 100000),
  is_active              boolean not null default true,
  -- The rule. Each list is ORed within itself and ANDed with the others; null
  -- does not constrain. Values are the vocabularies of the `parks` columns
  -- they are compared with, checked by scripts/official/lib/official_catalogue.mjs.
  rule_agencies          text[]
                           constraint park_collections_rule_agencies_chk
                           check (rule_agencies is null or cardinality(rule_agencies) between 1 and 20),
  rule_kinds             text[]
                           constraint park_collections_rule_kinds_chk
                           check (rule_kinds is null or cardinality(rule_kinds) between 1 and 20),
  rule_region_codes      text[]
                           constraint park_collections_rule_region_codes_chk
                           check (rule_region_codes is null or cardinality(rule_region_codes) between 1 and 100),
  rule_designations      text[]
                           constraint park_collections_rule_designations_chk
                           check (rule_designations is null or cardinality(rule_designations) between 1 and 20),
  rule_park_slugs        text[]
                           constraint park_collections_rule_park_slugs_chk
                           check (rule_park_slugs is null or cardinality(rule_park_slugs) between 1 and 500),
  min_course_distance_m  integer
                           constraint park_collections_min_course_distance_chk
                           check (min_course_distance_m is null or min_course_distance_m > 0),
  max_course_distance_m  integer
                           constraint park_collections_max_course_distance_chk
                           check (max_course_distance_m is null or max_course_distance_m > 0),
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  constraint park_collections_rule_chk
    check (num_nonnulls(rule_agencies, rule_kinds, rule_region_codes, rule_designations, rule_park_slugs) >= 1),
  constraint park_collections_course_distance_order
    check (min_course_distance_m is null or max_course_distance_m is null
           or min_course_distance_m <= max_course_distance_m)
);

comment on table public.park_collections is
  'A named list of parks a runner ticks off by running a course in each, defined by a rule over the park '
  'catalogue (the rule_* columns ANDed, null not constraining) and a course distance window. Loaded from '
  'scripts/official/catalogue/park_collections by private.load_park_collections; no client writes it. Members: '
  'public.park_collection_units. Decisions § 2890.';

alter table public.park_collections enable row level security;

create policy "active park collections are world-readable"
  on public.park_collections for select
  using (is_active = true);

-- Read-only to every client: the default privileges of a new table are not
-- the same in every environment, so they are taken away before the grant.
revoke all on public.park_collections from public, anon, authenticated;
grant select on public.park_collections to anon, authenticated;
grant select, insert, update, delete on public.park_collections to service_role;

-- ─────────────────────────────── the rule ───────────────────────────────

create function private.park_unit_key(p_nps_park_code text, p_park_id uuid)
returns text
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select case when p_nps_park_code is not null then 'nps:' || p_nps_park_code
              else 'park:' || p_park_id::text end;
$$;

comment on function private.park_unit_key(text, uuid) is
  'The park unit a parks row belongs to: nps:<nps_park_code> for every row of one NPS unit (Yellowstone is '
  'several rows), else park:<id>. What a park collection ticks off (decisions § 2890).';

revoke execute on function private.park_unit_key(text, uuid) from public;
grant execute on function private.park_unit_key(text, uuid) to anon, authenticated, service_role;

create function private.park_in_collection(p_collection public.park_collections, p_park public.parks)
returns boolean
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(
    p_collection.is_active
    and p_park.is_active
    and (p_collection.rule_agencies is null or p_park.agency = any (p_collection.rule_agencies))
    and (p_collection.rule_kinds is null or p_park.kind = any (p_collection.rule_kinds))
    and (p_collection.rule_region_codes is null or p_park.region_code = any (p_collection.rule_region_codes))
    and (p_collection.rule_designations is null or p_park.designation = any (p_collection.rule_designations))
    and (p_collection.rule_park_slugs is null or p_park.slug = any (p_collection.rule_park_slugs)),
    false
  );
$$;

comment on function private.park_in_collection(public.park_collections, public.parks) is
  'True when an active park satisfies every rule column an active collection sets. The one copy of the park '
  'rule; a park is a MEMBER only if it also has a course inside the collection''s distance window '
  '(private.park_collection_courses). Mirrored for the committed catalogue by parkInCollection in '
  'scripts/official/lib/official_catalogue.mjs (decisions § 2890).';

revoke execute on function private.park_in_collection(public.park_collections, public.parks) from public;
grant execute on function private.park_in_collection(public.park_collections, public.parks)
  to anon, authenticated, service_role;

create function private.park_collection_courses()
returns table (
  collection_id uuid,
  collection_slug text,
  unit_key text,
  park_id uuid,
  park_course_id uuid,
  global_segment_id uuid,
  is_open boolean
)
language sql
stable
security invoker
set search_path = public
as $$
  select c.id, c.slug, private.park_unit_key(p.nps_park_code, p.id), p.id, pc.id, pc.global_segment_id,
         pc.status <> 'closed'
    from park_collections c
    join parks p on private.park_in_collection(c, p)
    join park_courses pc on pc.park_id = p.id
    join global_segments gs on gs.id = pc.global_segment_id
   where (c.min_course_distance_m is null or gs.distance_m >= c.min_course_distance_m)
     and (c.max_course_distance_m is null or gs.distance_m <= c.max_course_distance_m);
$$;

comment on function private.park_collection_courses() is
  'Every course that counts toward a collection: a course of a park the collection''s rule names '
  '(private.park_in_collection) whose length is inside the collection''s distance window, with its park''s unit '
  'and whether it is open (status not closed). The one copy of the course rule, read by the membership view and '
  'the ticks. Runs as the caller, so the catalogue policies apply (decisions § 2890).';

revoke execute on function private.park_collection_courses() from public;
grant execute on function private.park_collection_courses() to anon, authenticated, service_role;

-- ───────────────────────────── membership ─────────────────────────────

create view public.park_collection_units
with (security_invoker = true) as
  select cc.collection_id,
         cc.collection_slug,
         cc.unit_key,
         cc.park_id,
         bool_or(cc.is_open) as has_open_course
    from private.park_collection_courses() cc
   group by cc.collection_id, cc.collection_slug, cc.unit_key, cc.park_id;

comment on view public.park_collection_units is
  'The members of each park collection: a row per park that satisfies the collection''s rule and has a course '
  'inside its distance window, with the unit it belongs to (several rows of one NPS unit share a unit_key). '
  'has_open_course is false when every such course of the park is closed; a unit is in a checklist''s total only '
  'while one of its parks has an open course. Runs as the caller (decisions § 2890).';

revoke all on public.park_collection_units from public, anon, authenticated;
grant select on public.park_collection_units to anon, authenticated, service_role;

-- ─────────────────────────────── ticks ───────────────────────────────

create function private.park_collection_ticks_for(p_user uuid)
returns table (
  collection_id uuid,
  unit_key text,
  done_at timestamptz,
  park_id uuid
)
language sql
stable
security invoker
set search_path = public
as $$
  -- The runs are the `eligible` runs of achievement_tiers_met, and the effort,
  -- park and course tests are its park badges': a tick and a park badge never
  -- disagree about whether a run counted.
  select distinct on (cc.collection_id, cc.unit_key)
         cc.collection_id, cc.unit_key, e.started_at, cc.park_id
    from global_segment_efforts e
    join runs r
      on r.id = e.run_id
     and r.user_id = p_user
     and r.source in ('app', 'watch', 'strava', 'garmin', 'healthkit', 'healthconnect', 'parkrun', 'race')
     and r.is_dnf = false
    join private.park_collection_courses() cc
      on cc.global_segment_id = e.global_segment_id
     and cc.is_open
   where e.user_id = p_user
     and private.effort_counts_on_boards(e.run_id, e.state)
   order by cc.collection_id, cc.unit_key, e.started_at, cc.park_id;
$$;

comment on function private.park_collection_ticks_for(uuid) is
  'The park units one runner has ticked in each collection: a unit is done by an effort that counts on boards '
  '(private.effort_counts_on_boards), on a run of a counted source that is not a DNF, on an open course inside '
  'the collection''s distance window, in any park of the unit. done_at is the earliest such effort''s start and '
  'park_id the park it was run in. Computed on read; runs as the caller, so row-level security on runs and '
  'efforts applies (decisions § 2890).';

revoke execute on function private.park_collection_ticks_for(uuid) from public, anon;
grant execute on function private.park_collection_ticks_for(uuid) to authenticated, service_role;

create function public.park_collection_ticks()
returns table (
  collection_id uuid,
  unit_key text,
  done_at timestamptz,
  park_id uuid
)
language sql
stable
security invoker
set search_path = public
as $$
  select t.collection_id, t.unit_key, t.done_at, t.park_id
    from private.park_collection_ticks_for((select auth.uid())) t;
$$;

comment on function public.park_collection_ticks() is
  'The caller''s own ticks in every park collection: one row per unit done, with when and in which park. Takes '
  'no user argument; another runner''s ticks are never returned (decisions § 2890).';

revoke execute on function public.park_collection_ticks() from public, anon;
grant execute on function public.park_collection_ticks() to authenticated, service_role;

-- ─────────────────────────────── the loader ───────────────────────────────

create function private.park_collection_rule_list(p_list jsonb)
returns text[]
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select case when jsonb_typeof(p_list) = 'array'
              then (select array_agg(distinct v order by v) from jsonb_array_elements_text(p_list) v)
         end;
$$;

comment on function private.park_collection_rule_list(jsonb) is
  'A rule list of a park collection item as the column stores it: sorted and distinct, so a reordered item '
  'compares equal; null for a JSON null or a missing key. Read by private.load_park_collections.';

revoke execute on function private.park_collection_rule_list(jsonb) from public, anon, authenticated;
grant execute on function private.park_collection_rule_list(jsonb) to service_role;

create function private.load_park_collections(p_items jsonb)
returns table (slug text, collection_id uuid, action text)
language plpgsql
security invoker
set search_path = public, private, pg_temp
as $$
#variable_conflict use_column
declare
  c_rule_keys constant text[] :=
    array['rule_agencies', 'rule_kinds', 'rule_region_codes', 'rule_designations', 'rule_park_slugs'];
  v_item jsonb;
  v_slug text;
  v_key text;
  v_id uuid;
  v_rows int;
  v_retired record;
begin
  if jsonb_typeof(p_items) is distinct from 'array' then
    raise exception 'load_park_collections: the collections must be an array' using errcode = '22023';
  end if;
  if (select count(distinct i ->> 'slug') from jsonb_array_elements(p_items) i) <> jsonb_array_length(p_items) then
    raise exception 'load_park_collections: collection slugs must be present and unique' using errcode = '22023';
  end if;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_slug := v_item ->> 'slug';
    if v_slug = 'near-you' then
      raise exception 'load_park_collections: the slug near-you is reserved for the list a device computes'
        using errcode = '22023';
    end if;
    foreach v_key in array c_rule_keys loop
      if jsonb_typeof(coalesce(v_item -> v_key, 'null'::jsonb)) not in ('array', 'null')
         or (jsonb_typeof(v_item -> v_key) = 'array'
             and (jsonb_array_length(v_item -> v_key) = 0
                  or exists (select 1 from jsonb_array_elements(v_item -> v_key) x
                              where jsonb_typeof(x) <> 'string'))) then
        raise exception 'load_park_collections: collection % has a % that is not a non-empty list of text',
          v_slug, v_key
          using errcode = '22023';
      end if;
    end loop;

    select pc.id into v_id from park_collections pc where pc.slug = v_slug for update;

    if not found then
      insert into park_collections (slug, title, description, sort_order,
                                    rule_agencies, rule_kinds, rule_region_codes, rule_designations,
                                    rule_park_slugs, min_course_distance_m, max_course_distance_m)
      values (
        v_slug, v_item ->> 'title', nullif(btrim(v_item ->> 'description'), ''),
        coalesce((v_item ->> 'sort_order')::integer, 0),
        private.park_collection_rule_list(v_item -> 'rule_agencies'),
        private.park_collection_rule_list(v_item -> 'rule_kinds'),
        private.park_collection_rule_list(v_item -> 'rule_region_codes'),
        private.park_collection_rule_list(v_item -> 'rule_designations'),
        private.park_collection_rule_list(v_item -> 'rule_park_slugs'),
        (v_item ->> 'min_course_distance_m')::integer, (v_item ->> 'max_course_distance_m')::integer
      )
      returning id into v_id;
      slug := v_slug; collection_id := v_id; action := 'created';
      return next;
      continue;
    end if;

    update park_collections pc set
      title = v_item ->> 'title',
      description = nullif(btrim(v_item ->> 'description'), ''),
      sort_order = coalesce((v_item ->> 'sort_order')::integer, 0),
      is_active = true,
      rule_agencies = private.park_collection_rule_list(v_item -> 'rule_agencies'),
      rule_kinds = private.park_collection_rule_list(v_item -> 'rule_kinds'),
      rule_region_codes = private.park_collection_rule_list(v_item -> 'rule_region_codes'),
      rule_designations = private.park_collection_rule_list(v_item -> 'rule_designations'),
      rule_park_slugs = private.park_collection_rule_list(v_item -> 'rule_park_slugs'),
      min_course_distance_m = (v_item ->> 'min_course_distance_m')::integer,
      max_course_distance_m = (v_item ->> 'max_course_distance_m')::integer,
      updated_at = now()
     where pc.id = v_id
       and (pc.title, pc.description, pc.sort_order, pc.is_active,
            pc.rule_agencies, pc.rule_kinds, pc.rule_region_codes, pc.rule_designations, pc.rule_park_slugs,
            pc.min_course_distance_m, pc.max_course_distance_m)
           is distinct from
           (v_item ->> 'title', nullif(btrim(v_item ->> 'description'), ''),
            coalesce((v_item ->> 'sort_order')::integer, 0), true,
            private.park_collection_rule_list(v_item -> 'rule_agencies'),
            private.park_collection_rule_list(v_item -> 'rule_kinds'),
            private.park_collection_rule_list(v_item -> 'rule_region_codes'),
            private.park_collection_rule_list(v_item -> 'rule_designations'),
            private.park_collection_rule_list(v_item -> 'rule_park_slugs'),
            (v_item ->> 'min_course_distance_m')::integer, (v_item ->> 'max_course_distance_m')::integer);
    get diagnostics v_rows = row_count;
    slug := v_slug; collection_id := v_id;
    action := case when v_rows = 0 then 'unchanged' else 'updated' end;
    return next;
  end loop;

  for v_retired in
    update park_collections pc set is_active = false, updated_at = now()
     where pc.is_active
       and not exists (select 1 from jsonb_array_elements(p_items) i where i ->> 'slug' = pc.slug)
    returning pc.slug, pc.id
  loop
    slug := v_retired.slug; collection_id := v_retired.id; action := 'retired';
    return next;
  end loop;
end;
$$;

comment on function private.load_park_collections(jsonb) is
  'Upserts the park collections scripts/official/sync.mjs reads from scripts/official/catalogue/park_collections, '
  'by slug. Idempotent: a collection that already matches reports unchanged and writes nothing. A collection the '
  'list no longer names is retired (is_active false), never deleted, and reported once; naming it again brings it '
  'back. Refuses the reserved slug near-you. Returns slug, collection_id and action (created, updated, unchanged, '
  'retired). Service role only (decisions § 2890).';

revoke execute on function private.load_park_collections(jsonb) from public, anon, authenticated;
grant execute on function private.load_park_collections(jsonb) to service_role;
