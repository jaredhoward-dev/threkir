-- The Strava activity of each imported run now in Recently deleted
-- (20280726100300, decisions § 3532), so that a deletion on Strava is still
-- heard once the run is erased here.
--
-- Locks (docs/backend/migration_locks.md): row locks on what it inserts. It
-- reads deleted_items, which holds 28 days.
insert into private.deleted_strava_runs (user_id, run_id, activity_id, deleted_on_strava_at)
select g.user_id, g.run_id, i.activity_id, s.deleted_on_strava_at
  from public.deleted_items d
  join public.run_deletions g on g.user_id = d.user_id and g.run_id = d.item_id
 cross join lateral (
       select substring(d.content #>> '{runs,0,external_id}' from '^strava:([0-9]{1,18})$')::bigint as activity_id) i
  left join private.followed_strava_activities s on s.user_id = d.user_id and s.activity_id = i.activity_id
 where d.item_kind = 'run'
   and not g.gone_on_strava
   and i.activity_id is not null
   and d.content #>> '{runs,0,source}' = 'strava'
   and d.content #>> '{runs,0,metadata,import_provenance_by}' = 'server'
on conflict (user_id, run_id) do nothing;
