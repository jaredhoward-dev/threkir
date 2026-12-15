-- The admin reports queue reads a posted group run's hidden state (issue
-- #1623, decisions § 2982, docs/features/clubless_group_runs.md).
--
-- admin_hide_target('event', id) hides a posted run by shadow-hiding its host
-- club (20280214100004), but private.report_target_shadow_hidden had no
-- 'event' arm and answered false, so after a reload the queue showed a hidden
-- run as live: Unhide went away and Hide came back. The function gains that
-- arm: an event is hidden when its club is a host club that is shadow-hidden.
-- A club event keeps today's answer, false: it is moderated through its club,
-- whose own report row carries the club's state.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Function DDL only.

-- Body from 20271202000003 plus the event arm.
create or replace function private.report_target_shadow_hidden(p_kind text, p_id uuid)
returns boolean
language sql
stable
set search_path = public, private, pg_temp
as $$
  select coalesce(
    case p_kind
      when 'user'  then (select up.shadow_hidden from user_profiles up where up.id = p_id)
      when 'club'  then (select c.shadow_hidden  from clubs c          where c.id = p_id)
      when 'route' then (select rt.shadow_hidden from routes rt        where rt.id = p_id)
      when 'training_plan' then private.organiser_dispute_hidden(p_kind, p_id)
      when 'gym_routine'   then private.organiser_dispute_hidden(p_kind, p_id)
      when 'challenge'     then private.organiser_dispute_hidden(p_kind, p_id)
      when 'event' then (
        select private.is_host_club(c.id) and c.shadow_hidden
          from events ev
          join clubs c on c.id = ev.club_id
         where ev.id = p_id
      )
      else false
    end,
    false
  );
$$;

revoke execute on function private.report_target_shadow_hidden(text, uuid) from public, anon, authenticated;
