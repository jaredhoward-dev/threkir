-- A signed-in runner may ask is_blocked_either_way only about a pair they are
-- part of (decisions § 3651). It was SECURITY DEFINER with EXECUTE for
-- `authenticated`, so POST /rpc/is_blocked_either_way answered whether any two
-- accounts had a block between them.
--
-- EXECUTE cannot be revoked: the insert policies of user_follows,
-- follow_requests and direct_messages are checked as the inserting role, and
-- the coach assistant calls it. All of them pass the caller's own id. The
-- lookup moves to the private schema, which the API does not expose, and the
-- public name becomes SECURITY INVOKER so that current_user is whoever called
-- it: `authenticated` for a request or a policy, the owner inside the
-- definer functions that compare other pairs.
--
-- A pair the caller is not in raises instead of returning false, which would
-- read as "no block".
--
-- Lock (migration_locks.md): functions only, no table is locked.

create or replace function private.blocked_either_way(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.user_blocks
     where (blocker_id = a and blocked_id = b)
        or (blocker_id = b and blocked_id = a)
  );
$$;

revoke execute on function private.blocked_either_way(uuid, uuid) from public, anon;
grant execute on function private.blocked_either_way(uuid, uuid) to authenticated, service_role;

create or replace function public.is_blocked_either_way(a uuid, b uuid)
returns boolean
language plpgsql
stable
security invoker
set search_path = ''
as $$
declare
  v_me uuid;
begin
  if current_user = 'authenticated' then
    v_me := auth.uid();
    if v_me is null or (v_me is distinct from a and v_me is distinct from b) then
      raise exception 'only a pair you are part of can be checked' using errcode = '42501';
    end if;
  end if;
  return private.blocked_either_way(a, b);
end;
$$;
