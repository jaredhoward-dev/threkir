-- An official challenge may be scoped to a park collection (issue #1586, S6;
-- decisions § 2911). The catalogue item carries `park_collection_slug`, which
-- private.official_catalogue_challenge resolves against park_collections (the
-- stage loads collections first) and writes as challenges.park_collection_id,
-- the column S3 added (migration 20280130110000). Allowed, like
-- park_region_code, only on a park_courses or parks challenge; a park_courses
-- challenge needs one of the two, a parks challenge neither. Recreated whole;
-- grants restated.

create or replace function private.official_catalogue_challenge(
  p_item jsonb,
  p_club_id uuid,
  p_author_id uuid,
  p_now timestamptz
)
returns table (slug text, target_id uuid, action text)
language plpgsql
set search_path = public, private, pg_temp
as $$
#variable_conflict use_column
declare
  c_lookahead constant interval := interval '45 days';
  v_base text := p_item ->> 'slug';
  v_unit text;
  v_step interval;
  v_start timestamptz;
  v_end timestamptz;
  v_slug text;
  v_title text;
  v_description text := nullif(btrim(p_item ->> 'description'), '');
  v_metric text := coalesce(p_item ->> 'metric', '');
  v_region text := p_item ->> 'park_region_code';
  v_collection_slug text := nullif(btrim(p_item ->> 'park_collection_slug'), '');
  v_collection uuid;
  v_row challenges%rowtype;
  v_found boolean;
  v_rows int;
begin
  case p_item ->> 'recurrence'
    when 'monthly' then v_unit := 'month'; v_step := interval '1 month';
    when 'yearly' then v_unit := 'year'; v_step := interval '1 year';
    else
      raise exception 'load_official_catalogue: challenge % has no recurrence (monthly or yearly)', v_base
        using errcode = '22023';
  end case;

  if v_metric not in ('park_courses', 'parks') and (v_region is not null or v_collection_slug is not null) then
    raise exception 'load_official_catalogue: challenge % takes a park_region_code or a park_collection_slug only when its metric is park_courses or parks',
      v_base
      using errcode = '22023';
  end if;

  if v_metric = 'park_courses' and v_region is null and v_collection_slug is null then
    raise exception 'load_official_catalogue: challenge % must carry a park_region_code or a park_collection_slug when its metric is park_courses',
      v_base
      using errcode = '22023';
  end if;

  if v_collection_slug is not null then
    select pc.id into v_collection from park_collections pc where pc.slug = v_collection_slug and pc.is_active;
    if not found then
      raise exception 'load_official_catalogue: challenge % names a park collection % the catalogue does not load',
        v_base, v_collection_slug
        using errcode = '22023';
    end if;
  end if;

  for v_start in
    select g from generate_series(date_trunc(v_unit, p_now), date_trunc(v_unit, p_now + c_lookahead), v_step) g
  loop
    v_end := v_start + v_step;
    v_slug := v_base || '@' || case v_unit when 'month' then to_char(v_start, 'YYYY-MM') else to_char(v_start, 'YYYY') end;
    v_title := replace(p_item ->> 'title', '{period}',
                       case v_unit when 'month' then to_char(v_start, 'FMMonth YYYY') else to_char(v_start, 'YYYY') end);

    select c.* into v_row
      from private.official_catalogue_items i
      join challenges c on c.id = i.target_id
     where i.kind = 'challenge' and i.slug = v_slug
       for update of c;
    v_found := found;

    if v_found and private.organiser_dispute_hidden('challenge', v_row.id) then
      return query select v_slug, v_row.id, 'held'::text;
      continue;
    end if;

    if not v_found and p_now > v_start + (v_end - v_start) / 2 then
      continue;
    end if;

    if not v_found then
      insert into challenges (creator_id, club_id, title, description, metric, scope, goal_value, activity_type,
                              park_region_code, park_collection_id, starts_at, ends_at, is_public)
      values (p_author_id, p_club_id, v_title, v_description, p_item ->> 'metric', 'individual',
              (p_item ->> 'goal_value')::numeric, p_item ->> 'activity_type', v_region, v_collection, v_start, v_end, true)
      returning * into v_row;
      perform private.official_catalogue_point('challenge', v_slug, v_row.id);
      return query select v_slug, v_row.id, 'created'::text;
      continue;
    end if;

    if v_row.starts_at <= p_now then
      update challenges c set creator_id = p_author_id, club_id = p_club_id, is_public = true
       where c.id = v_row.id
         and (c.creator_id, c.club_id, c.is_public) is distinct from (p_author_id, p_club_id, true);
    else
      update challenges c set
        creator_id = p_author_id,
        club_id = p_club_id,
        title = v_title,
        description = v_description,
        metric = p_item ->> 'metric',
        scope = 'individual',
        goal_value = (p_item ->> 'goal_value')::numeric,
        activity_type = p_item ->> 'activity_type',
        park_region_code = v_region,
        park_collection_id = v_collection,
        starts_at = v_start,
        ends_at = v_end,
        is_public = true
       where c.id = v_row.id
         and (c.creator_id, c.club_id, c.title, c.description, c.metric, c.scope, c.goal_value, c.activity_type,
              c.park_region_code, c.park_collection_id, c.starts_at, c.ends_at, c.is_public)
             is distinct from
             (p_author_id, p_club_id, v_title, v_description, p_item ->> 'metric', 'individual',
              (p_item ->> 'goal_value')::numeric, p_item ->> 'activity_type', v_region, v_collection, v_start, v_end, true);
    end if;
    get diagnostics v_rows = row_count;
    return query select v_slug, v_row.id, case when v_rows = 0 then 'unchanged' else 'updated' end;
  end loop;
end;
$$;

revoke execute on function private.official_catalogue_challenge(jsonb, uuid, uuid, timestamptz)
  from public, anon, authenticated;
