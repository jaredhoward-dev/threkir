-- People discovery hides a blocked pair from each other in both directions
-- (decisions § 3643, finishing § 3620).
--
-- Until now each client read its own `user_blocks` rows and dropped the
-- people it had blocked, because the owner-read policy shows a client no
-- other rows. A runner who had been blocked therefore still found the person
-- who blocked them by name and avatar in People search, in "Suggested for
-- you" and in the @mention picker.
--
--   * `search_user_profiles` leaves out every profile that has a block with
--     the caller, in either direction. The condition sits beside the opt-out
--     and shadow-hidden ones, before the limit, so a hidden runner takes no
--     place in the page and reads exactly like a name that matches no one.
--   * `visible_people(ids)` returns, of the ids the caller supplies, the ones
--     they may be shown. It is the read the suggestion, pasted-id and mention
--     link paths use in place of the `user_blocks` select, since none of them
--     goes through the search function.
--
-- What `visible_people` tells a caller: an id that is missing, shadow-hidden
-- or on either side of a block with them is left out, and the answer does not
-- say which. The caller's own id is always returned, or a shadow-hidden runner
-- could learn that they are. It answers for `auth.uid()` only and takes at
-- most 500 ids a call.
--
-- What it does not do is keep a block secret from someone who sets out to find
-- it. A signed-in runner can read `user_profiles` directly, so an id with a
-- profile there and no place in this answer has a block with them; and
-- `is_blocked_either_way(self, x)` still answers one pair at a time.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only: no table lock, no rows written.

set local lock_timeout = '5s';

create or replace function public.search_user_profiles(
  p_query text,
  p_limit int default 60
)
returns table (
  id uuid,
  display_name text,
  avatar_url text
)
language sql
security definer
set search_path = public
stable
as $$
  with capped as (
    select least(greatest(coalesce(p_limit, 60), 1), 200) as v
  )
  select
    u.id,
    u.display_name,
    u.avatar_url
  from user_profiles u
  left join user_settings s on s.user_id = u.id
  where (
      u.display_name ilike '%' || private.like_escape(p_query) || '%'
      or (
        u.handle is not null
        and ltrim(p_query, '@') <> ''
        and starts_with(u.handle, lower(ltrim(p_query, '@')))
      )
    )
    and u.shadow_hidden = false
    and coalesce(s.prefs->>'discoverable_in_search', 'true') <> 'false'
    and not (
      (u.date_of_birth is not null
        and u.date_of_birth > (current_date - interval '18 years'))
      or coalesce(
        s.prefs ? 'date_of_birth'
        and (s.prefs->>'date_of_birth') ~ '^\d{4}-\d{2}-\d{2}$'
        and (s.prefs->>'date_of_birth')::date > (current_date - interval '18 years'),
        false
      )
    )
    and not exists (
      select 1
        from user_blocks b
       where (b.blocker_id = (select auth.uid()) and b.blocked_id = u.id)
          or (b.blocker_id = u.id and b.blocked_id = (select auth.uid()))
    )
  order by
    (u.handle is not null and u.handle = lower(ltrim(p_query, '@'))) desc,
    u.display_name
  limit (select v from capped);
$$;

revoke all on function public.search_user_profiles(text, int) from public;
revoke execute on function public.search_user_profiles(text, int) from anon;
grant execute on function public.search_user_profiles(text, int) to authenticated;

create or replace function public.visible_people(p_user_ids uuid[])
returns table (user_id uuid)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_me uuid := (select auth.uid());
begin
  if v_me is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_user_ids), 0) > 500 then
    raise exception 'at most 500 ids a call' using errcode = '22023';
  end if;
  return query
    select u.id
      from public.user_profiles u
     where u.id = any (p_user_ids)
       and (
         u.id = v_me
         or (
           u.shadow_hidden = false
           and not exists (
             select 1
               from public.user_blocks b
              where (b.blocker_id = v_me and b.blocked_id = u.id)
                 or (b.blocker_id = u.id and b.blocked_id = v_me)
           )
         )
       );
end;
$$;

-- Named, because the hosted image's default privileges hand anon an EXECUTE
-- entry by name that a revoke from PUBLIC leaves in place. `mcp_connector`
-- gets none: no connector tool lists people (decisions § 3036).
revoke execute on function public.visible_people(uuid[]) from public, anon;
grant execute on function public.visible_people(uuid[]) to authenticated, service_role;
