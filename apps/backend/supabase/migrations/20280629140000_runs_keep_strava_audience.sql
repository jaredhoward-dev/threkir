-- runs.metadata.strava_audience is the server's own: a phone or web write
-- keeps the value stored on the run, whatever its copy of the bag carries, and
-- cannot give a run one (decisions § 3425; docs/backend/metadata.md).
--
-- The key says who could see the activity on Strava when it was last read, and
-- an update from Strava narrows the run only when the new audience is narrower
-- than it. A client that saves an older bag could put back `only_me` after
-- Strava had said `everyone`, and the next move there to Followers then read
-- as a widening and left the run public here. A dropped key capped a run its
-- owner had published here on purpose.
--
-- Same trigger as import_provenance, so a restore from Recently deleted is
-- untouched and a server write still sets or removes the key. From
-- 20280501100000_deleted_runs.sql, with the one block added.
--
-- Locks (docs/backend/migration_locks.md): function DDL only.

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
  end if;

  if v_new is distinct from coalesce(new.metadata, '{}'::jsonb) then
    new.metadata := v_new;
  end if;
  return new;
end;
$$;

revoke execute on function public.runs_keep_import_provenance() from public, anon, authenticated;
