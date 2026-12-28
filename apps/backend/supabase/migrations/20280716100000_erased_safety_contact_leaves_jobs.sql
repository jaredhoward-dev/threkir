-- A safety contact who erases their account leaves the finished alerts sent to
-- them (decisions § 3487).
--
-- safety_contacts goes by cascade, but the jobs it raised are copies: a
-- safety_email carries contact_user_id and contact_email, a safety_sms
-- contact_user_id and contact_phone. delete-account's drain matches neither,
-- so a finished row kept the id and the address for up to 30 days.
--
-- An alert still queued or running is never dropped. It is about somebody
-- else, a runner who may be overdue, and its contact agreed to it before they
-- left. It keeps the address it is sent to until it finishes, and only then
-- loses it.
--
-- Two triggers, because the row and the account can go in either order:
--   * on auth.users (the next migration), for every job already there. It
--     takes the id off at once and marks the row `contact_erased`;
--   * on jobs (here), when a row finishes, by any path. It clears a marked
--     row, and one whose contact_user_id is no longer an account, which is a
--     job a scan queued while the deletion was committing.
--
-- last_error can quote the address: a mail server's refusal often does.
--
-- Lock (docs/backend/migration_locks.md): CREATE TRIGGER takes SHARE ROW
-- EXCLUSIVE on jobs for the catalog write only. No row is read or rewritten,
-- and auth.users is another file, so the two locks are never held together.

set local lock_timeout = '5s';

create function private.scrub_erased_safety_contact()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_contact text := new.payload ->> 'contact_user_id';
begin
  if new.payload -> 'contact_erased' is distinct from 'true'::jsonb then
    if v_contact is null
       or v_contact !~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
      return new;
    end if;
    if exists (select 1 from auth.users u where u.id = v_contact::uuid) then
      return new;
    end if;
  end if;

  if strpos(lower(new.last_error), lower(nullif(new.payload ->> 'contact_email', ''))) > 0
     or strpos(new.last_error, nullif(new.payload ->> 'contact_phone', '')) > 0 then
    new.last_error := 'error text removed: it named a contact whose account was deleted';
  end if;
  new.payload := (new.payload - array['contact_user_id', 'contact_email', 'contact_phone'])
                 || '{"contact_erased": true}'::jsonb;
  return new;
end;
$$;

revoke execute on function private.scrub_erased_safety_contact() from public, anon, authenticated;

comment on function private.scrub_erased_safety_contact() is
  'BEFORE UPDATE trigger on jobs: a finished safety_email or safety_sms loses '
  'the id, email and phone of a contact whose account is gone. One still to be '
  'sent keeps the address until it finishes (decisions § 3487).';

create trigger jobs_scrub_erased_contact
  before update on public.jobs
  for each row
  when (
    new.kind in ('safety_email', 'safety_sms')
    and new.status in ('done', 'failed', 'cancelled')
    and new.payload ?| array['contact_user_id', 'contact_email', 'contact_phone']
  )
  execute function private.scrub_erased_safety_contact();

-- The address alone names the person on a `confirm` email, which is sent before
-- anybody has linked an account. A row that names another account is that
-- account's, whatever its address says.
create function private.forget_erased_safety_contact()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.jobs j
     set payload = (j.payload - 'contact_user_id') || '{"contact_erased": true}'::jsonb
   where j.kind in ('safety_email', 'safety_sms')
     and (
       j.payload ->> 'contact_user_id' = old.id::text
       or (
         j.payload ->> 'contact_user_id' is null
         and lower(j.payload ->> 'contact_email') = lower(old.email)
       )
     );
  return old;
end;
$$;

revoke execute on function private.forget_erased_safety_contact() from public, anon, authenticated;

comment on function private.forget_erased_safety_contact() is
  'AFTER DELETE trigger on auth.users: takes the erased account''s id off every '
  'safety_email and safety_sms job sent to it and marks the job contact_erased, '
  'so jobs_scrub_erased_contact clears the address now if the job has finished, '
  'or when it does (decisions § 3487).';
