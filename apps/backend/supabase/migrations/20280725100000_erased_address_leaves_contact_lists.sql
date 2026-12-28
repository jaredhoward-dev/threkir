-- An erased account's own address leaves other runners' safety contact lists
-- (decisions § 3516).
--
-- safety_contacts.contact_user_id is set only by confirming in the app. A
-- contact who used the emailed link, or has not answered yet, is a row holding
-- an address and no account, so no cascade removed it: the address stayed on
-- the runner's list, every later alert went to it, and the runner was not told.
--
-- Matched on the address the account had confirmed as its own. One it typed and
-- never confirmed may be somebody else's, and must not take a contact off
-- anybody's list. The jobs half (§ 3487) now asks the same. A row linked to
-- another account is that account's, whatever its address says.
--
-- An alert already raised still goes out, as in § 3487. A request still queued
-- does not: its row is gone, so its link could only fail.
--
-- An alert the contact had already received can hold a live link
-- (private.run_safety_links). The link goes with the row, so it stops working
-- when the account is erased, even while the run is still going.
--
-- The runner is told only of a contact who had confirmed. As in § 3508, a
-- request nobody had answered is nobody to lose.
--
-- No backfill: nothing records which address an erased account had, so a row
-- left by an earlier erasure looks like a contact who never had an account.
--
-- Lock: functions only. No table lock beyond the catalog rows.

set local lock_timeout = '5s';

create function private.tell_safety_contact_gone(p_owner uuid)
returns void
language plpgsql
security definer
set search_path = ''
set lock_timeout = '1s'
as $$
begin
  if exists (select 1 from auth.users u where u.id = p_owner) then
    insert into public.notifications (user_id, kind)
    values (p_owner, 'safety_contact_gone');
  end if;
exception when others then
  raise warning 'safety_contact_gone notice not written (%)', sqlstate;
end;
$$;

revoke execute on function private.tell_safety_contact_gone(uuid) from public, anon, authenticated;

comment on function private.tell_safety_contact_gone(uuid) is
  'Writes a runner one safety_contact_gone notification, unless their own '
  'account is gone. Never fails or holds up the deletion that calls it '
  '(decisions § 3508, § 3516).';

create or replace function private.notify_safety_contact_gone()
returns trigger
language plpgsql
security definer
set search_path = ''
set lock_timeout = '1s'
as $$
begin
  if not exists (select 1 from auth.users u where u.id = old.contact_user_id) then
    perform private.tell_safety_contact_gone(old.owner_id);
  end if;
  return null;
end;
$$;

create or replace function private.forget_erased_safety_contact()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_email constant text := case when old.email_confirmed_at is not null then lower(old.email) end;
  v_owners uuid[];
  v_requests text[];
  v_owner uuid;
begin
  update public.jobs j
     set payload = (j.payload - 'contact_user_id') || '{"contact_erased": true}'::jsonb
   where j.kind in ('safety_email', 'safety_sms')
     and (
       j.payload ->> 'contact_user_id' = old.id::text
       or (
         j.payload ->> 'contact_user_id' is null
         and lower(j.payload ->> 'contact_email') = v_email
       )
     );

  with gone as (
    delete from public.safety_contacts sc
     where sc.contact_user_id is null
       and sc.owner_id <> old.id
       and lower(sc.contact_email) = v_email
    returning sc.owner_id, sc.confirmed_at, sc.confirm_token
  )
  select array_agg(g.owner_id) filter (where g.confirmed_at is not null),
         array_agg(g.confirm_token::text) filter (where g.confirmed_at is null)
    into v_owners, v_requests
    from gone g;

  update public.jobs j
     set status = 'cancelled', finished_at = now()
   where j.kind = 'safety_email'
     and j.status = 'queued'
     and j.payload ->> 'template' = 'confirm'
     and j.payload ->> 'confirm_token' = any (v_requests);

  foreach v_owner in array coalesce(v_owners, '{}'::uuid[]) loop
    perform private.tell_safety_contact_gone(v_owner);
  end loop;
  return old;
end;
$$;

comment on function private.forget_erased_safety_contact() is
  'AFTER DELETE trigger on auth.users. Takes the erased account''s id off every '
  'safety_email and safety_sms job sent to it and marks the job contact_erased, '
  'so jobs_scrub_erased_contact clears the address now if the job has finished, '
  'or when it does (decisions § 3487). Takes the account''s confirmed address '
  'off other runners'' safety contacts and pending requests, cancels a request '
  'not yet mailed, and tells each runner who had a confirmed one (§ 3516).';
