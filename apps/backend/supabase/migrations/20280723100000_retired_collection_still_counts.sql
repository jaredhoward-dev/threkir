-- A park challenge goes on counting its collection's courses after the
-- collection is retired (decisions § 3510).
--
-- private.park_collection_courses() returns active collections only, and a
-- challenge's value is worked out on read, so retiring a collection took every
-- runner on a running challenge to zero, on their own figure, the board and the
-- completion check.
--
--   private.park_in_collection           the park rule alone. Whether the
--                                        collection is active moves to
--                                        park_collection_courses().
--   private.park_collection_courses_in   the course rule for the collections it
--                                        is given, retired or not.
--   private.park_collection_courses      the same courses for active
--                                        collections, as before: the checklists,
--                                        the ticks and the badge read it.
--   private.park_challenge_items         asks for its own challenge's collection.
--
-- The first three run as the caller, so the select policy on park_collections
-- (active rows only) still keeps a retired collection from a client.
-- park_challenge_items is SECURITY DEFINER and is not granted to one.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL only. Signatures of the replaced functions are unchanged, so
-- `create or replace` keeps their grants. No table is touched.

set local lock_timeout = '5s';

create function private.park_collection_courses_in(p_collection_ids uuid[])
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
   where c.id = any (p_collection_ids)
     and (c.min_course_distance_m is null or gs.distance_m >= c.min_course_distance_m)
     and (c.max_course_distance_m is null or gs.distance_m <= c.max_course_distance_m);
$$;

comment on function private.park_collection_courses_in(uuid[]) is
  'Every course that counts toward the given collections, retired ones included: a course of a park the '
  'collection''s rule names (private.park_in_collection) whose length is inside the collection''s distance '
  'window, with its park''s unit and whether it is open (status not closed). The one copy of the course rule. '
  'Runs as the caller, so a client is given nothing for a retired collection (decisions § 2890, § 3510).';

revoke execute on function private.park_collection_courses_in(uuid[]) from public;
grant execute on function private.park_collection_courses_in(uuid[]) to anon, authenticated, service_role;

create or replace function private.park_collection_courses()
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
  select cc.collection_id, cc.collection_slug, cc.unit_key, cc.park_id, cc.park_course_id, cc.global_segment_id,
         cc.is_open
    from private.park_collection_courses_in(array(select c.id from park_collections c where c.is_active)) cc;
$$;

comment on function private.park_collection_courses() is
  'Every course that counts toward an active collection (private.park_collection_courses_in). Read by the '
  'membership view and the ticks, so a retired collection has no members and no ticks. Runs as the caller, so '
  'the catalogue policies apply (decisions § 2890, § 3510).';

create or replace function private.park_in_collection(p_collection public.park_collections, p_park public.parks)
returns boolean
language sql
immutable
set search_path = pg_catalog, pg_temp
as $$
  select coalesce(
    p_park.is_active
    and (p_collection.rule_agencies is null or p_park.agency = any (p_collection.rule_agencies))
    and (p_collection.rule_kinds is null or p_park.kind = any (p_collection.rule_kinds))
    and (p_collection.rule_region_codes is null or p_park.region_code = any (p_collection.rule_region_codes))
    and (p_collection.rule_designations is null or p_park.designation = any (p_collection.rule_designations))
    and (p_collection.rule_park_slugs is null or p_park.slug = any (p_collection.rule_park_slugs)),
    false
  );
$$;

comment on function private.park_in_collection(public.park_collections, public.parks) is
  'True when an active park satisfies every rule column a collection sets, whether or not the collection is '
  'active. The one copy of the park rule; a park is a MEMBER only if it also has a course inside the '
  'collection''s distance window (private.park_collection_courses_in) and the collection is active '
  '(private.park_collection_courses). Mirrored for the committed catalogue by parkInCollection in '
  'scripts/official/lib/official_catalogue.mjs (decisions § 2890, § 3510).';

-- Complete live body (20280130110000) with the collection's courses read for
-- this challenge's collection alone, retired or not.
create or replace function private.park_challenge_items(p_challenge_id uuid, p_user_id uuid)
returns table (item_key text)
language sql
stable
security definer
set search_path = public
as $$
  select distinct case c.metric when 'parks' then pe.unit_key else pe.park_course_id::text end
    from challenges c
    join private.park_efforts_for(p_user_id) pe
      on pe.run_started_at >= c.starts_at
     and pe.run_started_at < c.ends_at
     and (c.activity_type is null or pe.activity_type = c.activity_type)
     and (c.park_region_code is null or pe.region_code = c.park_region_code)
    left join private.park_collection_courses_in(
           array(select s.park_collection_id from challenges s
                  where s.id = p_challenge_id and s.park_collection_id is not null)) cc
      on cc.park_course_id = pe.park_course_id
   where c.id = p_challenge_id
     and c.metric in ('park_courses', 'parks')
     and case when c.park_collection_id is null then pe.course_status <> 'closed' else cc.is_open end;
$$;

comment on function private.park_challenge_items(uuid, uuid) is
  'What one runner has counted toward a park challenge: a course id per distinct course for park_courses, a '
  'unit key per distinct park unit for parks, from the efforts private.park_efforts_for counts, inside the '
  'window, of the activity type and region when set, on an open course; scoped to the collection''s courses '
  'when park_collection_id is set, which go on counting after the collection is retired. The team board counts '
  'these across its members (decisions § 2903, § 3510).';
