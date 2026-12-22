-- A switch can be off, on for testers, or on for everyone (issue #1684 P0.3,
-- decisions § 3158).
--
-- private.feature_flags gains `testers`. The three states:
--
--   enabled false, testers false   off (an absent row too)
--   enabled false, testers true    on for testers only
--   enabled true,  testers false   on for everyone
--
-- "On for testers" keeps `enabled` false on purpose. Everything that knows
-- only `enabled` (every other gate in the schema, an older mcp function, an
-- older release's sync) reads such a row as off, never as on for everyone.
-- The CHECK refuses both at once, so a raw `update ... set enabled = true` on
-- a testers row fails and changes nothing.
--
--   * private.is_feature_tester    - who a tester is, in one place: today an
--     account in public.app_admins. Changing who counts means replacing this
--     one function.
--   * private.feature_flag_on_for  - the shared check: is this switch on for
--     this account. False for an unknown switch, a missing row, a row that
--     somehow holds both, and a null account.
--   * private.apply_feature_flag_state - what the release's sync writes
--     through; private.apply_feature_flag(text, boolean) stays for the
--     emergency SQL and an older sync, and `false` turns a testers row off.
--
-- The first two take an account id, so a caller could ask about somebody
-- else. No role may execute them; only definer functions that pass auth.uid()
-- do.
--
-- The six connector gates and public.mcp_tool_flags() are their latest
-- definitions with only the read of private.feature_flags replaced by the
-- shared check. `create or replace` keeps each one's owner and grants.
--
-- No row changes here, so every switch stays as it was.
--
-- Lock: ADD COLUMN with a constant default is catalogue-only, and its CHECK
-- scans a table of a few dozen rows. private.feature_flags is read by row
-- policies, so its brief ACCESS EXCLUSIVE is the only table lock taken.

alter table private.feature_flags
  add column testers boolean not null default false
  constraint feature_flags_one_state check (not (enabled and testers));

comment on column private.feature_flags.testers is
  'On for the accounts private.is_feature_tester() names, while enabled is false. Only a gate that asks '
  'private.feature_flag_on_for() honours it; any other gate reads the row as off (decisions § 3158).';

create or replace function private.is_feature_tester(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.app_admins a where a.user_id = p_user_id);
$$;

comment on function private.is_feature_tester(uuid) is
  'Whether an account may use a switch that is on for testers. The one definition of a tester: an account in '
  'public.app_admins. Executable by no role, so nobody can ask about another account (decisions § 3158).';

revoke execute on function private.is_feature_tester(uuid) from public, anon, authenticated, service_role;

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
              when f.testers and not f.enabled then private.is_feature_tester(p_user_id)
              else false
            end
       from private.feature_flags f
      where f.name = p_name),
    false
  );
$$;

comment on function private.feature_flag_on_for(text, uuid) is
  'Whether a switch is on for one account: on for everyone, or on for testers and the account is one. False '
  'for an unknown switch or a null account. Executable by no role; a gate calls it with auth.uid() '
  '(decisions § 3158).';

revoke execute on function private.feature_flag_on_for(text, uuid) from public, anon, authenticated, service_role;

create or replace function private.apply_feature_flag_state(p_name text, p_state text)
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
  v_enabled := p_state = 'everyone';
  v_testers := p_state = 'testers';

  select * into v_current from private.feature_flags f where f.name = p_name for update;
  if not found then
    insert into private.feature_flags (name, enabled, testers, updated_at)
      values (p_name, v_enabled, v_testers, now());
    return 'created';
  end if;
  if v_current.enabled = v_enabled and v_current.testers = v_testers then
    return 'unchanged';
  end if;
  update private.feature_flags
     set enabled = v_enabled, testers = v_testers, updated_at = now()
   where name = p_name;
  return 'updated';
end;
$$;

comment on function private.apply_feature_flag_state(text, text) is
  'Sets one private.feature_flags row to off, testers or everyone and reports created / updated / unchanged; '
  'an unchanged flag writes nothing. Service role only; the release''s prod config sync calls it '
  '(decisions § 2430, § 3158).';

revoke execute on function private.apply_feature_flag_state(text, text) from public, anon, authenticated;
grant execute on function private.apply_feature_flag_state(text, text) to service_role;

create or replace function private.apply_feature_flag(p_name text, p_enabled boolean)
returns text
language sql
volatile
security definer
set search_path = ''
as $$
  select private.apply_feature_flag_state(
    p_name,
    case when p_enabled then 'everyone' when not p_enabled then 'off' end
  );
$$;

comment on function private.apply_feature_flag(text, boolean) is
  'private.apply_feature_flag_state() with true for everyone and false for off, so false also turns off a '
  'flag that was on for testers. Service role only; for the emergency SQL (decisions § 2430, § 3158).';

revoke execute on function private.apply_feature_flag(text, boolean) from public, anon, authenticated;
grant execute on function private.apply_feature_flag(text, boolean) to service_role;

-- ─────────────────────────── The connector's gates ───────────────────────────

-- From 20280219100000_mcp_connector_role.sql.
create or replace function private.mcp_food_log_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_food_log', auth.uid());
$$;

-- From 20280220110000_mcp_session_plan_writes.sql.
create or replace function private.mcp_plan_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_plan_write', auth.uid());
$$;

-- From 20280221100000_mcp_food_log_write.sql.
create or replace function private.mcp_food_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_food_write', auth.uid());
$$;

-- From 20280221110000_mcp_training_writes.sql.
create or replace function private.mcp_training_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_training_write', auth.uid());
$$;

-- From 20280315100000_mcp_gym.sql.
create or replace function private.mcp_gym_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_gym_write', auth.uid());
$$;

-- From 20280316100000_mcp_goals.sql.
create or replace function private.mcp_goal_write_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('mcp_goal_write', auth.uid());
$$;

-- From 20280316100000_mcp_goals.sql.
create or replace function public.mcp_tool_flags()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_object_agg(n.key, private.feature_flag_on_for(n.flag, auth.uid()))
    from (values
      ('food_log', 'mcp_food_log'),
      ('food_write', 'mcp_food_write'),
      ('goal_write', 'mcp_goal_write'),
      ('gym_write', 'mcp_gym_write'),
      ('plan_write', 'mcp_plan_write'),
      ('training_write', 'mcp_training_write')
    ) as n(key, flag);
$$;
