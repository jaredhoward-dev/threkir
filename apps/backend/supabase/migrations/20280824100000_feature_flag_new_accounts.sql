-- A switch that is on for testers can also be on for accounts created from a
-- given day (issue #1684, decisions § 3755).
--
-- The Privacy Policy promises the people it already covers 30 days' notice of
-- a material change. Somebody who signs up after the changed wording is live
-- agreed to that wording, so a connector switch can be on for them while
-- everyone else waits for the notice.
--
-- private.feature_flags gains `new_accounts_from`, a UTC day:
--
--   testers true, new_accounts_from null   testers only, as before
--   testers true, new_accounts_from a day  testers, and every account created
--                                          at or after 00:00 UTC that day
--
-- The day only widens a testers row: `enabled` stays false, so everything that
-- reads `enabled` alone still sees the switch as off. The CHECK refuses a day
-- on a row that is off or on for everyone.
--
-- The two-argument private.apply_feature_flag_state (an older release's sync,
-- the emergency SQL) clears the day, so going back narrows the switch.
--
-- No row changes here, so every switch stays as it was.
--
-- Lock: ADD COLUMN without a default is catalogue-only, and its CHECK scans a
-- table of a few dozen rows, as in 20280328100000.

alter table private.feature_flags
  add column new_accounts_from date
  constraint feature_flags_new_accounts_widen_testers check (new_accounts_from is null or testers);

comment on column private.feature_flags.new_accounts_from is
  'While the switch is on for testers, it is also on for accounts created at or after 00:00 UTC on this day. '
  'Null for testers only (decisions § 3755).';

create or replace function private.feature_flag_on_for(p_name text, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_user_id is not null and coalesce(
    (select case
              when f.enabled and not f.testers then true
              when f.testers and not f.enabled then
                private.is_feature_tester(p_user_id)
                or (f.new_accounts_from is not null and exists (
                  select 1 from auth.users u
                   where u.id = p_user_id
                     and u.created_at >= f.new_accounts_from::timestamp at time zone 'UTC'
                ))
              else false
            end
       from private.feature_flags f
      where f.name = p_name),
    false
  );
$$;

comment on function private.feature_flag_on_for(text, uuid) is
  'Whether a switch is on for one account: on for everyone, or on for testers and the account is one or was '
  'created on or after the switch''s new_accounts_from day. False for an unknown switch or a null account. '
  'Executable by no role; a gate calls it with auth.uid() (decisions § 3158, § 3755).';

revoke execute on function private.feature_flag_on_for(text, uuid) from public, anon, authenticated, service_role;

create or replace function private.apply_feature_flag_state(p_name text, p_state text, p_new_accounts_from date)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_enabled boolean;
  v_testers boolean;
  v_current private.feature_flags;
begin
  if p_name is null or p_name !~ '^[a-z][a-z0-9_]*$' then
    raise exception 'apply_feature_flag: % is not a flag name', p_name using errcode = '22023';
  end if;
  if p_state is null or p_state not in ('off', 'testers', 'everyone') then
    raise exception 'apply_feature_flag: % needs a state of off, testers or everyone, not %', p_name, p_state
      using errcode = '22023';
  end if;
  if p_new_accounts_from is not null and p_state <> 'testers' then
    raise exception 'apply_feature_flag: % takes a new accounts day only while it is on for testers, not %', p_name, p_state
      using errcode = '22023';
  end if;
  v_enabled := p_state = 'everyone';
  v_testers := p_state = 'testers';

  select * into v_current from private.feature_flags f where f.name = p_name for update;
  if not found then
    insert into private.feature_flags (name, enabled, testers, new_accounts_from, updated_at)
      values (p_name, v_enabled, v_testers, p_new_accounts_from, now());
    return 'created';
  end if;
  if v_current.enabled = v_enabled and v_current.testers = v_testers
     and v_current.new_accounts_from is not distinct from p_new_accounts_from then
    return 'unchanged';
  end if;
  update private.feature_flags
     set enabled = v_enabled, testers = v_testers, new_accounts_from = p_new_accounts_from, updated_at = now()
   where name = p_name;
  return 'updated';
end;
$$;

comment on function private.apply_feature_flag_state(text, text, date) is
  'Sets one private.feature_flags row to off, testers or everyone, with the day from which new accounts have a '
  'testers switch too, and reports created / updated / unchanged; an unchanged flag writes nothing. Service role '
  'only; the release''s prod config sync calls it (decisions § 2430, § 3158, § 3755).';

revoke execute on function private.apply_feature_flag_state(text, text, date) from public, anon, authenticated;
grant execute on function private.apply_feature_flag_state(text, text, date) to service_role;

create or replace function private.apply_feature_flag_state(p_name text, p_state text)
returns text
language sql
volatile
security definer
set search_path = ''
as $$
  select private.apply_feature_flag_state(p_name, p_state, null::date);
$$;

comment on function private.apply_feature_flag_state(text, text) is
  'private.apply_feature_flag_state() with no new accounts day, so it also clears one. Service role only; for an '
  'older release''s sync and the emergency SQL (decisions § 3158, § 3755).';
