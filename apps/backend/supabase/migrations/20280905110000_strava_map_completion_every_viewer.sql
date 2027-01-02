-- Decisions § 3764. 20280905100000 answered 'allowed' for a private run shared
-- with a named person, whose `shared_runs` then serves the longer map. 'shared'
-- is now every way `clip-public-track` serves a stored track to somebody else:
-- `public_runs`, `shared_runs` and `coached_runs`. The feature flags over the
-- last two are not read: a flag turned on later would show what was completed
-- while it was off.

create or replace function public.strava_map_completion(p_run_id uuid)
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
      or exists (select 1 from run_shares s where s.run_id = r.id)
      or exists (
        select 1 from coach_athletes ca
         where ca.athlete_id = r.user_id and ca.status = 'active'
      ) then 'shared'
    else 'allowed'
  end
  from runs r
  where r.id = p_run_id and r.user_id = (select auth.uid());
$$;
