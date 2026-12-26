-- Runs the Strava link imported before 20280628140300 started recording them
-- (decisions § 3412). Their fields stay empty: a deletion on Strava reaches
-- them, an edit there does not. After the trigger, so no import falls between
-- the two, and in its own file so this read of `runs` holds no lock the trigger
-- took. ACCESS SHARE on runs, one pass (docs/backend/migration_locks.md).
insert into private.followed_strava_activities (user_id, activity_id, imported_at)
select r.user_id, substring(r.external_id from '^strava:([0-9]{1,18})$')::bigint, r.metadata ->> 'imported_at'
  from public.runs r
 where r.source = 'strava'
   and r.external_id ~ '^strava:[0-9]{1,18}$'
   and r.metadata ->> 'import_provenance_by' = 'server'
on conflict (user_id, activity_id) do nothing;

-- The same for a run waiting in Recently deleted, which would otherwise come
-- back followed by nothing.
insert into private.followed_strava_activities (user_id, activity_id, imported_at)
select d.user_id, substring(d.content #>> '{runs,0,external_id}' from '^strava:([0-9]{1,18})$')::bigint,
       d.content #>> '{runs,0,metadata,imported_at}'
  from public.deleted_items d
 where d.item_kind = 'run'
   and d.content #>> '{runs,0,source}' = 'strava'
   and d.content #>> '{runs,0,external_id}' ~ '^strava:[0-9]{1,18}$'
   and d.content #>> '{runs,0,metadata,import_provenance_by}' = 'server'
on conflict (user_id, activity_id) do nothing;
