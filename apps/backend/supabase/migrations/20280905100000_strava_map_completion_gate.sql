-- When an archive import may replace a short map with the whole one
-- (decisions § 3764; docs/features/integrations.md).
--
-- An archive import leaves `import_provenance` off, and the clients read its
-- absence as "the server never touched this run". It does touch one: a linked
-- sync gives an archive run that has no map the track Strava holds now
-- (`strava_tracks_owed`), which may be cropped, while the run keeps the
-- archive's figures. So:
--
--   * settle_strava_track leaves `strava_track = 'stored'` on a run no server
--     import brought, instead of removing the key;
--   * a client write cannot drop that mark;
--   * strava_map_completion answers whether a run's readable map may be
--     completed. Runs filled before this migration carry no mark, so it wants
--     evidence of the opposite: the stored file is the runner's own upload and
--     was last written when the run was added. A file from the sync has no
--     owner; one written again later, by a restore or an edit, is not clear
--     and is refused. A run others can see is answered 'shared'.
--
-- Nothing is backfilled: an unmarked run is refused on the file alone.
--
-- Locks (docs/backend/migration_locks.md): function DDL only.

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
         metadata = case
           when metadata ->> 'import_provenance_by' = 'server' then metadata - 'strava_track'
           else coalesce(metadata, '{}'::jsonb) || '{"strava_track":"stored"}'::jsonb
         end,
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

create or replace function public.runs_keep_import_provenance()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_client boolean := (select auth.uid()) is not null
                      or current_user in ('anon', 'authenticated');
  v_new jsonb;
  v_old jsonb;
  v_old_server boolean;
begin
  if current_setting('threkir.restoring_run', true) = 'on' then
    return new;
  end if;
  if new.metadata is not null and jsonb_typeof(new.metadata) <> 'object' then
    raise exception 'runs.metadata must be a JSON object'
      using errcode = '22023';
  end if;

  v_new := coalesce(new.metadata, '{}'::jsonb);
  v_old := case when tg_op = 'UPDATE' and jsonb_typeof(old.metadata) = 'object'
                then old.metadata else '{}'::jsonb end;
  v_old_server := v_old ->> 'import_provenance_by' = 'server';

  if v_client then
    if v_old_server then
      v_new := v_new || jsonb_build_object(
        'import_provenance', v_old -> 'import_provenance',
        'import_provenance_by', 'server');
    else
      v_new := v_new - 'import_provenance_by';
    end if;
  elsif not (v_new ? 'import_provenance') or jsonb_typeof(v_new -> 'import_provenance') = 'null' then
    v_new := v_new - 'import_provenance_by';
  elsif tg_op = 'INSERT'
        or (v_new -> 'import_provenance') is distinct from (v_old -> 'import_provenance')
        or v_old_server then
    v_new := v_new || jsonb_build_object('import_provenance_by', 'server');
  else
    v_new := v_new - 'import_provenance_by';
  end if;

  if v_client then
    v_new := v_new - 'strava_audience';
    if v_old ? 'strava_audience' then
      v_new := v_new || jsonb_build_object('strava_audience', v_old -> 'strava_audience');
    end if;
    if v_old ->> 'strava_track' = 'stored' then
      v_new := v_new || '{"strava_track":"stored"}'::jsonb;
    end if;
  end if;

  if v_new is distinct from coalesce(new.metadata, '{}'::jsonb) then
    new.metadata := v_new;
  end if;
  return new;
end;
$$;

revoke execute on function public.runs_keep_import_provenance() from public, anon, authenticated;

create function public.strava_map_completion(p_run_id uuid)
returns text
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select case
    when r.source <> 'strava'
      or r.metadata ->> 'import_provenance' is not null
      or r.metadata ->> 'strava_track' is not null
      or not exists (
        select 1 from storage.objects o
         where o.bucket_id = 'runs'
           and o.name = r.track_url
           and coalesce(o.owner_id, o.owner::text) = r.user_id::text
           and o.updated_at between r.created_at - interval '15 minutes'
                                and r.created_at + interval '15 minutes'
      ) then 'unclear'
    when r.is_public or r.followers_only
      or private.coach_run_map_enabled() and exists (
        select 1 from coach_athletes ca
         where ca.athlete_id = r.user_id and ca.status = 'active'
      ) then 'shared'
    else 'allowed'
  end
  from runs r
  where r.id = p_run_id and r.user_id = (select auth.uid());
$$;

revoke execute on function public.strava_map_completion(uuid) from public, anon;
grant execute on function public.strava_map_completion(uuid) to authenticated, service_role;

comment on function public.strava_map_completion(uuid) is
  'Whether an archive import may replace the readable map of the caller''s run '
  'with the whole one: allowed, shared (others can see it) or unclear (the map '
  'may be Strava''s own, cropped). Null for a run that is not the caller''s '
  '(decisions § 3764).';
