-- A runner who erases their account leaves the finished safety alerts they
-- raised (decisions § 3508).
--
-- 20280716100000 did this for the contact an alert was sent to. The runner it
-- was about stayed: a safety_email or safety_sms carries owner_name, run_id and
-- the run's times, and no user id, so nothing could match it at erasure and a
-- finished one kept them for up to 30 days.
--
-- So a job now says whose it is, `owner_user_id`. A BEFORE INSERT trigger
-- stamps it from the run, or from the contact row a `confirm` request is for,
-- so the four functions that raise these jobs are not re-emitted and a later
-- one is covered. The key is not `user_id` or `owner_id`: delete-account's
-- drain deletes jobs by those, and an alert still to be sent must go out.
--
-- As for the contact, an unsent alert is sent first. It keeps the name until it
-- finishes, and only then loses it. Two triggers, for either order:
--   * on auth.users (the next migration), for every job already there. It takes
--     the id off at once and marks the row `owner_erased`;
--   * on jobs (here), when a row finishes, by any path. It clears a marked row,
--     and one whose owner_user_id is no longer an account, which is a job
--     raised while the deletion was committing.
--
-- Lock (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on jobs for the catalog write only. No row is read or rewritten.

set local lock_timeout = '5s';

create function private.stamp_safety_job_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  c_uuid constant text := '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$';
  v_run text := new.payload ->> 'run_id';
  v_token text := new.payload ->> 'confirm_token';
  v_owner uuid;
begin
  if v_run ~* c_uuid then
    select r.user_id into v_owner from public.runs r where r.id = v_run::uuid;
  elsif v_token ~* c_uuid then
    select sc.owner_id into v_owner
      from public.safety_contacts sc where sc.confirm_token = v_token::uuid;
  end if;
  if v_owner is not null then
    new.payload := new.payload || jsonb_build_object('owner_user_id', v_owner);
  end if;
  return new;
end;
$$;

revoke execute on function private.stamp_safety_job_owner() from public, anon, authenticated;

comment on function private.stamp_safety_job_owner() is
  'BEFORE INSERT trigger on jobs: names the runner a safety_email or safety_sms '
  'is about as payload.owner_user_id, read from its run or its contact request, '
  'so their erasure can find it (decisions § 3508).';

create trigger jobs_stamp_safety_owner
  before insert on public.jobs
  for each row
  when (
    new.kind in ('safety_email', 'safety_sms')
    and not new.payload ?| array['owner_user_id', 'owner_erased']
  )
  execute function private.stamp_safety_job_owner();

create function private.scrub_erased_safety_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner text := new.payload ->> 'owner_user_id';
begin
  if new.payload -> 'owner_erased' is distinct from 'true'::jsonb then
    if v_owner is null
       or v_owner !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
      return new;
    end if;
    if exists (select 1 from auth.users u where u.id = v_owner::uuid) then
      return new;
    end if;
  end if;

  if strpos(new.last_error, nullif(new.payload ->> 'owner_name', '')) > 0 then
    new.last_error := 'error text removed: it named a runner whose account was deleted';
  end if;
  new.payload := (new.payload - array[
                    'owner_user_id', 'owner_name', 'run_id', 'confirm_token', 'view_token',
                    'distance_m', 'duration_s', 'started_at', 'last_seen_at'
                  ]) || '{"owner_erased": true}'::jsonb;
  return new;
end;
$$;

revoke execute on function private.scrub_erased_safety_owner() from public, anon, authenticated;

comment on function private.scrub_erased_safety_owner() is
  'BEFORE UPDATE trigger on jobs: a finished safety_email or safety_sms loses '
  'the name, run and times of a runner whose account is gone. One still to be '
  'sent keeps them until it finishes (decisions § 3508).';

create trigger jobs_scrub_erased_owner
  before update on public.jobs
  for each row
  when (
    new.kind in ('safety_email', 'safety_sms')
    and new.status in ('done', 'failed', 'cancelled')
    and new.payload ?| array['owner_user_id', 'owner_name', 'run_id']
  )
  execute function private.scrub_erased_safety_owner();

create function private.forget_erased_safety_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.jobs j
     set payload = (j.payload - 'owner_user_id') || '{"owner_erased": true}'::jsonb
   where j.kind in ('safety_email', 'safety_sms')
     and j.payload ->> 'owner_user_id' = old.id::text;
  return old;
end;
$$;

revoke execute on function private.forget_erased_safety_owner() from public, anon, authenticated;

comment on function private.forget_erased_safety_owner() is
  'AFTER DELETE trigger on auth.users: takes the erased runner''s id off every '
  'safety_email and safety_sms job about them and marks the job owner_erased, '
  'so jobs_scrub_erased_owner clears the rest now if the job has finished, or '
  'when it does (decisions § 3508).';
