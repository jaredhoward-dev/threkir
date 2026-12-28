-- An erased runner's finished safety alerts lose the contact's address too
-- (decisions § 3516).
--
-- 20280722100000 took the runner out of them and left who they went to, for up
-- to 30 days. The runner's list that held that address is gone with the
-- account, so nothing needs it: an alert that failed cannot be sent again
-- without its run. One still to be sent keeps the address until it finishes.
--
-- No backfill: 20280722100000 ships in the same release, so no job has been
-- cleared by the older body.
--
-- Lock: a function only.

set local lock_timeout = '5s';

create or replace function private.scrub_erased_safety_owner()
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
  elsif strpos(lower(new.last_error), lower(nullif(new.payload ->> 'contact_email', ''))) > 0
     or strpos(new.last_error, nullif(new.payload ->> 'contact_phone', '')) > 0 then
    new.last_error := 'error text removed: it named the contact of a runner whose account was deleted';
  end if;
  new.payload := (new.payload - array[
                    'owner_user_id', 'owner_name', 'run_id', 'confirm_token', 'view_token',
                    'distance_m', 'duration_s', 'started_at', 'last_seen_at',
                    'contact_user_id', 'contact_email', 'contact_phone'
                  ]) || '{"owner_erased": true}'::jsonb;
  return new;
end;
$$;

comment on function private.scrub_erased_safety_owner() is
  'BEFORE UPDATE trigger on jobs: a finished safety_email or safety_sms loses '
  'the name, run and times of a runner whose account is gone, and the contact '
  'it went to. One still to be sent keeps them until it finishes (decisions '
  '§ 3508, § 3516).';
