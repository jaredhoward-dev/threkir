-- The message list reads a large group's newest message and no others,
-- whatever the planner's statistics say (decisions § NUM-SRV3, finishing
-- § 2461's bound).
--
-- 20271223011359 took each group's newest readable message with ORDER BY ...
-- LIMIT 1 in a lateral join. That is bounded only while the planner walks
-- direct_messages_conversation. Where it expects a conversation to hold about
-- one message it reads the whole group, runs the read rule on every row and
-- sorts: 327 calls instead of 19 for one group of 300 messages, measured on
-- analysed tables of direct messages and short groups, which is what a real
-- database holds.
--
-- private.newest_group_message walks the index newest first and asks the read
-- rule itself, so the rule is never run past the answer in any plan. With
-- sorting, sequential and bitmap scans off for that one function the index
-- walk is also the only plan left, so the rows are bounded too. The settings are on the
-- helper and not on dm_threads(), whose direct conversations need their sort.
--
-- The unread count still runs the rule once per unread message, as before.
--
-- Locks (docs/backend/migration_locks.md): function DDL only.
set search_path = public, extensions;

create or replace function private.newest_group_message(p_conversation_id uuid, p_active_since timestamptz)
returns setof public.direct_messages
language plpgsql
stable
set search_path = public, pg_temp
set enable_sort = off
set enable_seqscan = off
set enable_bitmapscan = off
as $$
declare
  v_me uuid := (select auth.uid());
  v_row public.direct_messages;
  v_best public.direct_messages;
begin
  for v_row in
    select m.*
      from public.direct_messages m
     where m.conversation_id = p_conversation_id
       and m.is_group
       and (m.sender_id = v_me or m.created_at >= p_active_since)
     order by m.created_at desc
  loop
    -- Two at one instant: the larger id, so the walk ends one instant later.
    exit when v_best.id is not null and v_row.created_at < v_best.created_at;
    if (v_best.id is null or v_row.id > v_best.id)
       and private.can_read_message(v_row.conversation_id, v_row.sender_id, v_row.recipient_id,
                                    v_row.is_group, v_row.created_at) then
      v_best := v_row;
    end if;
  end loop;
  if v_best.id is not null then
    return next v_best;
  end if;
end;
$$;

comment on function private.newest_group_message(uuid, timestamptz) is
  'The newest message of a group the caller may read: their own, or any since p_active_since (null for someone who '
  'has left). Called by dm_threads() only. 20280817100200.';

revoke execute on function private.newest_group_message(uuid, timestamptz) from public, anon, authenticated;

create or replace function public.dm_threads()
returns table(
  conversation_id uuid, partner_id uuid, deleted_partner_key uuid, last_body text,
  last_unsent boolean, last_at timestamptz, last_from_me boolean, unread bigint,
  muted boolean, archived boolean, marked_unread boolean, request boolean,
  last_kind text, last_image boolean,
  kind text, title text, member_count integer, membership_state text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with my_msgs as (
    select
      m.conversation_id,
      case when m.sender_id = (select auth.uid()) then m.recipient_id else m.sender_id end as partner_id,
      m.deleted_partner_key,
      m.sender_id,
      m.recipient_id,
      m.body,
      m.unsent_at,
      m.created_at,
      m.read_at,
      m.id,
      m.kind,
      m.image_id
    from direct_messages m
    where not m.is_group
      and (m.sender_id = (select auth.uid()) or m.recipient_id = (select auth.uid()))
      and not exists (
        select 1 from conversation_participants hp
         where hp.conversation_id = m.conversation_id
           and hp.user_id = (select auth.uid())
           and hp.hidden_before is not null
           and m.created_at <= hp.hidden_before
      )
  ),
  latest as (
    select distinct on (conversation_id)
      conversation_id,
      partner_id,
      deleted_partner_key,
      body as last_body,
      (unsent_at is not null) as last_unsent,
      created_at as last_at,
      (sender_id = (select auth.uid())) as last_from_me,
      kind as last_kind,
      (image_id is not null) as last_image
    from my_msgs
    order by conversation_id, created_at desc, id desc
  ),
  unread as (
    select conversation_id, count(*) as cnt
    from my_msgs
    where recipient_id = (select auth.uid()) and read_at is null and unsent_at is null
    group by conversation_id
  ),
  direct_rows as (
    select
      l.conversation_id,
      l.partner_id,
      l.deleted_partner_key,
      l.last_body,
      l.last_unsent,
      l.last_at,
      l.last_from_me,
      greatest(coalesce(u.cnt, 0), case when p.marked_unread_at is not null then 1 else 0 end) as unread,
      coalesce(p.muted_at is not null, false) as muted,
      coalesce(p.archived_at is not null and p.archived_at >= l.last_at, false) as archived,
      coalesce(p.marked_unread_at is not null, false) as marked_unread,
      coalesce(p.request_state = 'pending', false) as request,
      l.last_kind,
      l.last_image,
      'direct'::text as kind,
      null::text as title,
      null::integer as member_count,
      null::text as membership_state
    from latest l
    left join unread u using (conversation_id)
    left join conversation_participants p
      on p.conversation_id = l.conversation_id
     and p.user_id = (select auth.uid())
    where p.request_state is distinct from 'declined'
  ),
  my_groups as (
    select g.conversation_id, g.membership_state, g.joined_at, g.last_read_at,
           g.muted_at, g.archived_at, g.marked_unread_at, c.title
      from conversation_participants g
      join conversations c on c.id = g.conversation_id and c.kind = 'group'
     where g.user_id = (select auth.uid())
       and g.membership_state in ('active', 'left')
       and private.group_messages_enabled()
  ),
  group_latest as materialized (
    select g.conversation_id, l.id, l.sender_id, l.body, l.unsent_at, l.created_at, l.kind, l.image_id
      from my_groups g
      cross join lateral private.newest_group_message(
        g.conversation_id,
        case when g.membership_state = 'active' then g.joined_at end
      ) l
  ),
  group_unread as materialized (
    select g.conversation_id, u.cnt
      from my_groups g
      cross join lateral (
        select count(*) as cnt
          from direct_messages m
         where m.conversation_id = g.conversation_id
           and m.is_group
           and m.created_at > coalesce(g.last_read_at, g.joined_at)
           and m.sender_id <> (select auth.uid())
           and m.unsent_at is null
           and private.can_read_message(m.conversation_id, m.sender_id, m.recipient_id, m.is_group, m.created_at)
      ) u
     where g.membership_state = 'active'
  ),
  group_rows as (
    select
      g.conversation_id,
      null::uuid,
      null::uuid,
      gl.body,
      coalesce(gl.unsent_at is not null, false),
      coalesce(gl.created_at, g.joined_at),
      coalesce(gl.sender_id = (select auth.uid()), false),
      greatest(coalesce(u.cnt, 0), case when g.marked_unread_at is not null then 1 else 0 end),
      g.muted_at is not null,
      coalesce(g.archived_at is not null and g.archived_at >= coalesce(gl.created_at, g.joined_at), false),
      g.marked_unread_at is not null,
      false,
      gl.kind,
      coalesce(gl.image_id is not null, false),
      'group'::text,
      g.title,
      case when g.membership_state = 'active' then (
        select count(*)::integer from conversation_participants a
         where a.conversation_id = g.conversation_id
           and a.membership_state = 'active'
      ) end,
      g.membership_state
    from my_groups g
    left join group_latest gl using (conversation_id)
    left join group_unread u using (conversation_id)
    where g.membership_state = 'active' or gl.conversation_id is not null
  )
  select * from (
    select * from direct_rows
    union all
    select * from group_rows
  ) t
  order by t.last_at desc;
$$;
revoke execute on function public.dm_threads() from public, anon;
grant execute on function public.dm_threads() to authenticated, service_role;
