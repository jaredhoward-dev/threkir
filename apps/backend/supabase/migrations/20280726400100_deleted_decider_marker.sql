-- An admin who deletes their account leaves the decisions they made about other
-- runners' times, and not their id (decisions § 3538).
--
-- private.segment_effort_state_log.decided_by has no foreign key, so the id
-- stayed for good. Null cannot stand in for it: null means the system decided.
-- So a deleted decider becomes the nil uuid, which no account has. A reader
-- that knows nothing of it still sees that a person decided.
--
-- A run in Recently deleted holds its log rows inside deleted_items.internal
-- and puts them back on a restore, so the id is replaced there too.
--
-- The trigger is 20280726400300 and the rows already left behind are
-- 20280726400400.
--
-- Lock (docs/backend/migration_locks.md): CREATE INDEX takes SHARE on the log
-- for one pass over a small table. Decisions wait for it; reads do not.

set local lock_timeout = '5s';

create index segment_effort_state_log_decided_by
  on private.segment_effort_state_log (decided_by)
  where decided_by is not null;

create function private.forget_effort_decider(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_deleted constant uuid := '00000000-0000-0000-0000-000000000000';
begin
  update private.segment_effort_state_log l
     set decided_by = c_deleted
   where l.decided_by = p_user_id;

  update public.deleted_items d
     set internal = d.internal || jsonb_build_object(
           'private.segment_effort_state_log', (
             select jsonb_agg(
                      case when e.value ->> 'decided_by' = p_user_id::text
                        then e.value || jsonb_build_object('decided_by', c_deleted)
                        else e.value end
                      order by e.ordinality)
               from jsonb_array_elements(d.internal -> 'private.segment_effort_state_log')
                    with ordinality e))
   where d.item_kind = 'run'
     and d.internal ? 'private.segment_effort_state_log'
     and d.internal -> 'private.segment_effort_state_log'
         @> jsonb_build_array(jsonb_build_object('decided_by', p_user_id));
end;
$$;

revoke execute on function private.forget_effort_decider(uuid)
  from public, anon, authenticated, service_role;

comment on function private.forget_effort_decider(uuid) is
  'Replaces an account''s id with the nil uuid (a deleted decider) in the effort '
  'state log and in the log rows a run in Recently deleted holds (decisions '
  '§ 3538).';

create function private.forget_erased_effort_decider()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.forget_effort_decider(old.id);
  return null;
end;
$$;

revoke execute on function private.forget_erased_effort_decider()
  from public, anon, authenticated, service_role;

comment on function private.forget_erased_effort_decider() is
  'AFTER DELETE trigger on auth.users: private.forget_effort_decider for the '
  'erased account (decisions § 3538).';

comment on column private.segment_effort_state_log.decided_by is
  'auth.uid() of the writer. Null: the service role or the system decided. The '
  'nil uuid: a person whose account has since been deleted (decisions § 3538).';
