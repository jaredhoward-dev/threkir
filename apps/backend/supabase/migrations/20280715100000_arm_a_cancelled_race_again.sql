-- A race cancelled before it ever started can be armed again (decisions § 3482).
--
-- race_sessions_enforce_transition let nothing leave `cancelled`, so a director
-- who cancelled by mistake had no race on that date again: the row is keyed on
-- the occurrence and there is no second one to make. Both apps offered Arm there
-- and the server always refused it.
--
--   1. race_sessions_enforce_transition: cancelled -> armed when the race never
--      started (started_at is null), by whoever the update policy lets arm one.
--      Nothing leaves `finished`, and nothing else leaves `cancelled`.
--   2. race_sessions_apply_start_mode: arming again sets what arming a new race
--      sets, from the event as it is now. A cancelled race that has not started
--      also moves its instants with its date, as an armed one does.
--   3. private.rederive_race_sessions: a cancelled race that has not started
--      follows an edit of the event's race settings, so a page that decides
--      whether to offer Arm reads what the server will judge by.
--
-- Unchanged, and right for a race that comes back: the lines are frozen again
-- (race_sessions_refreeze_courses_trg), the job and my_race_sessions go by the
-- status, ensure_race_session leaves a cancelled row alone, and the starting-soon
-- warning stays once per runner and occurrence.
--
-- Each body is 20271121100005's, with only the above changed.
--
-- ── Locks (docs/backend/migration_locks.md) ──
-- Functions only. No table is touched. CREATE OR REPLACE keeps the grants.

set local lock_timeout = '5s';

create or replace function public.race_sessions_apply_start_mode()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_client boolean := current_user in ('anon', 'authenticated');
  v_settings record;
  v_delta interval;
  v_start timestamptz;
begin
  if tg_op = 'INSERT' then
    select * into v_settings
    from private.race_session_settings(new.event_id, new.instance_start);
    if not found then
      return new;
    end if;
    new.start_mode := v_settings.start_mode;
    new.scheduled_start_at := v_settings.scheduled_start_at;
    new.window_opens_at := v_settings.window_opens_at;
    new.window_closes_at := v_settings.window_closes_at;
    if new.start_mode <> 'host_go' then
      new.is_auto_approve := v_settings.auto_approve;
      if v_client and new.status <> 'armed' then
        raise exception 'race_start_mode_server_fires: a % race is started by the server', new.start_mode
          using errcode = 'check_violation';
      end if;
    end if;
    return new;
  end if;

  if old.status = 'cancelled' and new.status = 'armed' then
    select * into v_settings
    from private.race_session_settings(new.event_id, new.instance_start);
    if found then
      new.start_mode := v_settings.start_mode;
      new.scheduled_start_at := v_settings.scheduled_start_at;
      new.window_opens_at := v_settings.window_opens_at;
      new.window_closes_at := v_settings.window_closes_at;
      if new.start_mode <> 'host_go' then
        new.is_auto_approve := v_settings.auto_approve;
      end if;
    end if;
    new.started_at := null;
    new.started_by := null;
    new.finished_at := null;
    return new;
  end if;

  if new.instance_start is distinct from old.instance_start then
    if old.status = 'armed' or (old.status = 'cancelled' and old.started_at is null) then
      v_delta := new.instance_start - old.instance_start;
      new.scheduled_start_at := old.scheduled_start_at + v_delta;
      new.window_opens_at := old.window_opens_at + v_delta;
      new.window_closes_at := old.window_closes_at + v_delta;
    end if;
    return new;
  end if;

  if not v_client then
    return new;
  end if;

  new.start_mode := old.start_mode;

  if old.start_mode = 'host_go' then
    new.scheduled_start_at := null;
    new.window_opens_at := null;
    new.window_closes_at := null;
    return new;
  end if;

  if old.status in ('finished', 'cancelled') then
    if new.scheduled_start_at is distinct from old.scheduled_start_at
       or new.window_opens_at is distinct from old.window_opens_at
       or new.window_closes_at is distinct from old.window_closes_at then
      raise exception 'race_window_closed: the race is %', old.status
        using errcode = 'check_violation';
    end if;
    return new;
  end if;

  if old.start_mode = 'scheduled' then
    new.window_opens_at := null;
    if new.scheduled_start_at is distinct from old.scheduled_start_at then
      if old.status <> 'armed' or old.scheduled_start_at <= now()
         or new.scheduled_start_at is null or new.scheduled_start_at <= now() then
        raise exception 'race_start_passed: a scheduled start can only move while it is still ahead'
          using errcode = 'check_violation';
      end if;
      new.window_closes_at := old.window_closes_at
        + (new.scheduled_start_at - old.scheduled_start_at);
    end if;
  else
    new.scheduled_start_at := null;
    if new.window_opens_at is distinct from old.window_opens_at then
      if old.status <> 'armed' or old.window_opens_at <= now()
         or new.window_opens_at is null or new.window_opens_at <= now() then
        raise exception 'race_start_passed: a window can only move while it has not opened'
          using errcode = 'check_violation';
      end if;
      new.window_closes_at := old.window_closes_at
        + (new.window_opens_at - old.window_opens_at);
    end if;
  end if;

  v_start := coalesce(new.scheduled_start_at, new.window_opens_at);

  if new.window_closes_at is distinct from old.window_closes_at
     and new.scheduled_start_at is not distinct from old.scheduled_start_at
     and new.window_opens_at is not distinct from old.window_opens_at then
    if old.window_closes_at <= now()
       or new.window_closes_at is null
       or new.window_closes_at <= now()
       or new.window_closes_at <= v_start
       or new.window_closes_at > v_start + interval '7 days' then
      raise exception 'race_window_invalid: a window closes ahead of now, after it opens and within 7 days'
        using errcode = 'check_violation';
    end if;
  end if;

  if new.status = 'finished' and old.status <> 'finished' then
    new.window_closes_at := greatest(least(old.window_closes_at, now()), v_start + interval '1 second');
  end if;

  return new;
end;
$$;

create or replace function public.race_sessions_enforce_transition()
returns trigger
language plpgsql
set search_path = public
as $$
declare
  v_client boolean := current_user in ('anon', 'authenticated');
  v_start timestamptz;
begin
  if tg_op = 'INSERT' then
    return new;
  end if;

  if old.status = new.status then
    return new;
  end if;

  if old.status = 'cancelled' and new.status = 'armed' and old.started_at is null then
    if not public.event_is_athletic(new.event_id) then
      raise exception 'race sessions are only allowed on run/cycle events (event % is not athletic)', new.event_id
        using errcode = 'check_violation';
    end if;
    -- new.* is the event's own setting by now: race_sessions_apply_start_mode_trg
    -- sorts before this trigger. A scheduled GO already past would give everyone
    -- a gun time from while the race was off, and a closed window would end the
    -- race and mark them DNF, both within the minute.
    if new.scheduled_start_at <= now() or new.window_closes_at <= now() then
      raise exception 'race_start_passed: a cancelled race can only be armed again while its start is still ahead'
        using errcode = 'check_violation';
    end if;
    return new;
  end if;

  if old.status in ('finished', 'cancelled') then
    raise exception
      'race_sessions: cannot transition from terminal status %', old.status
      using errcode = 'check_violation';
  end if;

  v_start := coalesce(old.scheduled_start_at, old.window_opens_at);

  if old.start_mode in ('scheduled', 'self_timed') and old.status = 'armed' then
    if new.status = 'running' then
      if v_client then
        raise exception 'race_start_mode_server_fires: a % race is started by the server', old.start_mode
          using errcode = 'check_violation';
      end if;
      return new;
    elsif new.status = 'cancelled' then
      if v_start <= now() then
        raise exception 'race_start_passed: a race whose start has passed is ended, not cancelled'
          using errcode = 'check_violation';
      end if;
      return new;
    elsif new.status = 'finished' then
      if v_start > now() then
        raise exception 'race_sessions: invalid transition armed → finished before the start'
          using errcode = 'check_violation';
      end if;
      return new;
    end if;
  end if;

  case
    when old.status = 'armed' and new.status in ('running', 'cancelled') then
      return new;
    when old.status = 'running' and new.status = 'finished' then
      return new;
    else
      raise exception
        'race_sessions: invalid transition % → %', old.status, new.status
        using errcode = 'check_violation';
  end case;
end;
$$;

create or replace function private.rederive_race_sessions()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  s record;
  v_settings record;
begin
  for s in
    select rs.event_id, rs.instance_start, rs.status
      from public.race_sessions rs
     where rs.event_id = new.id
       and ((rs.status = 'cancelled' and rs.started_at is null)
            or (rs.status = 'armed'
                and private.race_session_effective_status(
                      rs.status, rs.start_mode, rs.scheduled_start_at, rs.window_opens_at, rs.window_closes_at)
                    = 'armed'))
  loop
    select * into v_settings from private.race_session_settings(s.event_id, s.instance_start);
    if s.status = 'armed' and v_settings.start_mode <> 'host_go'
       and coalesce(v_settings.scheduled_start_at, v_settings.window_opens_at) <= now() then
      -- The new settings would put the start in the past: the race would fire
      -- at once. Leave the session alone; the organiser can delay or cancel it.
      continue;
    end if;
    update public.race_sessions rs
       set start_mode = v_settings.start_mode,
           scheduled_start_at = v_settings.scheduled_start_at,
           window_opens_at = v_settings.window_opens_at,
           window_closes_at = v_settings.window_closes_at,
           is_auto_approve = coalesce(v_settings.auto_approve, rs.is_auto_approve)
     where rs.event_id = s.event_id and rs.instance_start = s.instance_start;
  end loop;
  return null;
end;
$$;
