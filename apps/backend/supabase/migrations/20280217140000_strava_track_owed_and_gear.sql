-- What the connected Strava import needs from the database: a run whose track
-- Strava has not given us yet is marked and can be found again, and a Strava
-- shoe becomes a shoe here (issue #1638, decisions § 3018).
--
-- The importer inserts the run, then asks Strava for its track. When Strava
-- throttled that second request the run stayed without a track for good: the
-- next sync skipped it as already imported. The importer now inserts it with
-- metadata.strava_track = 'owed'; settle_strava_track removes the key once the
-- track is stored, or sets 'none' when Strava has no track to give.
-- strava_tracks_owed lists what to ask for: the marked runs first, then older
-- Strava runs without a track that nobody ever marked, which is how a run
-- imported before this migration gets its track.
--
-- gear.strava_gear_id is Strava's own id ('g…' for a shoe). One local pair per
-- Strava pair; a pair the runner already entered under the same name is taken
-- over rather than added twice.
--
-- Service role only. Locks: gear is a small table; ADD COLUMN without a
-- default is catalogue-only and the unique index covers no existing row.

create or replace function public.settle_strava_track(
  p_run_id uuid,
  p_track_url text,
  p_bests jsonb default '{}'::jsonb
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  if p_track_url is null then
    update runs
       set metadata = coalesce(metadata, '{}'::jsonb) || '{"strava_track":"none"}'::jsonb
     where id = p_run_id and source = 'strava' and track_url is null;
    return found;
  end if;

  update runs
     set track_url = p_track_url,
         metadata = coalesce(metadata, '{}'::jsonb) - 'strava_track',
         fastest_5k_s = coalesce((p_bests ->> 'fastest_5k_s')::integer, fastest_5k_s),
         fastest_10k_s = coalesce((p_bests ->> 'fastest_10k_s')::integer, fastest_10k_s),
         fastest_half_marathon_s = coalesce((p_bests ->> 'fastest_half_marathon_s')::integer, fastest_half_marathon_s),
         fastest_marathon_s = coalesce((p_bests ->> 'fastest_marathon_s')::integer, fastest_marathon_s)
   where id = p_run_id and source = 'strava';
  return found;
end;
$$;

revoke execute on function public.settle_strava_track(uuid, text, jsonb) from public, anon, authenticated;
grant execute on function public.settle_strava_track(uuid, text, jsonb) to service_role;

create or replace function public.strava_tracks_owed(p_user_id uuid, p_limit integer default 200)
returns table (
  run_id uuid,
  strava_id text,
  activity_type text,
  started_at timestamptz,
  marked boolean
)
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select r.id, substr(r.external_id, 8), r.activity_type, r.started_at,
         coalesce(r.metadata ->> 'strava_track' = 'owed', false) as marked
    from runs r
   where r.user_id = p_user_id
     and r.source = 'strava'
     and r.track_url is null
     and r.external_id ~ '^strava:[0-9]+$'
     and r.distance_m >= 200
     and coalesce(r.metadata ->> 'strava_track', '') <> 'none'
     and coalesce(r.metadata ->> 'import_provenance', '') <> 'manual'
   order by marked desc, r.started_at desc, r.id
   limit least(greatest(p_limit, 1), 1000);
$$;

revoke execute on function public.strava_tracks_owed(uuid, integer) from public, anon, authenticated;
grant execute on function public.strava_tracks_owed(uuid, integer) to service_role;

alter table public.gear add column strava_gear_id text;

comment on column public.gear.strava_gear_id is
  'Strava''s id for this pair when the connected import made or matched it; null otherwise (decisions § 3018).';

create unique index gear_owner_strava_gear_id
  on public.gear (owner_id, strava_gear_id)
  where strava_gear_id is not null;

-- Link a Strava run to its shoe. Answers false only when the shoe is unknown
-- here and no name came with the call: the importer then asks Strava for the
-- shoe once and calls again. A run that already has gear keeps it.
create or replace function public.link_strava_gear(
  p_run_id uuid,
  p_strava_gear_id text,
  p_name text default null,
  p_brand text default null,
  p_model text default null,
  p_retired boolean default false
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_owner uuid;
  v_gear uuid;
  v_name text := left(btrim(coalesce(p_name, '')), 80);
begin
  if p_strava_gear_id !~ '^g[0-9]+$' then
    return true;
  end if;
  select r.user_id into v_owner
    from runs r
   where r.id = p_run_id and r.source = 'strava' and r.activity_type <> 'cycle'
     and not exists (select 1 from run_gear rg where rg.run_id = r.id);
  if v_owner is null then
    return true;
  end if;

  select g.id into v_gear from gear g
   where g.owner_id = v_owner and g.strava_gear_id = p_strava_gear_id;

  if v_gear is null then
    if v_name = '' then
      return false;
    end if;
    update gear g
       set strava_gear_id = p_strava_gear_id
     where g.id = (
       select g2.id from gear g2
        where g2.owner_id = v_owner and g2.kind = 'shoe' and g2.strava_gear_id is null
          and lower(btrim(g2.name)) = lower(v_name)
        order by g2.created_at, g2.id
        limit 1
     )
    returning g.id into v_gear;
  end if;

  if v_gear is null then
    insert into gear (owner_id, kind, name, brand, model, retired_at, strava_gear_id)
    values (v_owner, 'shoe', v_name,
            nullif(left(btrim(coalesce(p_brand, '')), 60), ''),
            nullif(left(btrim(coalesce(p_model, '')), 60), ''),
            case when p_retired then current_date end,
            p_strava_gear_id)
    on conflict (owner_id, strava_gear_id) where strava_gear_id is not null do nothing
    returning id into v_gear;
    if v_gear is null then
      select g.id into v_gear from gear g
       where g.owner_id = v_owner and g.strava_gear_id = p_strava_gear_id;
    end if;
  end if;

  insert into run_gear (run_id, gear_id) values (p_run_id, v_gear)
  on conflict (run_id, gear_id) do nothing;
  return true;
end;
$$;

revoke execute on function public.link_strava_gear(uuid, text, text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.link_strava_gear(uuid, text, text, text, text, boolean) to service_role;
