-- A club event can be reported on its own (issue #1596 follow-up, decisions
-- § 2976).
--
-- Near you and Explore's Events layer show public club events to runners who
-- belong to no club, and the only report path was the whole club. reports
-- takes a new target kind, 'event' (target_id is an events id), filed through
-- submit_report with the general reasons.
--
-- 1. reports_target_kind_check gains 'event'. No companion constraint moves:
--    reports_organiser_dispute_check, reports_park_course_check and
--    reports_segment_effort_check each tie their own kinds to their own
--    reasons and already leave any other kind the general reasons;
--    reports_group_invite_snapshot_check and reports_snapshot_image_check
--    name their own kind, so an event report stores no snapshot.
--
-- 2. submit_report accepts 'event'. The target must be an event the caller
--    can read, by the rule of the events select policy (the club is public
--    and not shadow-hidden, or the caller owns it or is an active member;
--    and the event is public or the caller is an active member). Anything
--    else answers "not found" (02000), exactly as an unknown id does, so the
--    call is not an oracle for a members-only event. The host (author_id)
--    cannot report their own event. The report row carries the kind, the id,
--    the reason and the reporter's own note: no column of the event is
--    copied, so the meeting point (meet_lat / meet_lng / meet_label) never
--    reaches the report or the reporter through it.
--
-- 3. private.report_target_page_id learns 'event' (the event id), so the
--    admin queue links the row to /events/<id>, which forwards to the event
--    page under its club.
--
-- An event has no shadow_hidden column, so auto_hide_target keeps returning
-- early for the kind and private.report_target_shadow_hidden answers false:
-- a reported event stays up until a moderator acts on it or on its club.
--
-- -- Online safety (docs/backend/migration_locks.md) --
-- The constraint is added NOT VALID (an instant catalog change under ACCESS
-- EXCLUSIVE on reports); 20280204100001 validates it in its own transaction.
-- Everything else is function DDL.

alter table reports drop constraint reports_target_kind_check;
alter table reports
  add constraint reports_target_kind_check
  check (target_kind in (
    'user', 'club', 'route', 'comment', 'club_post', 'run', 'route_review', 'direct_message',
    'training_plan', 'gym_routine', 'challenge', 'race_listing',
    'park_course', 'group_invite', 'segment_effort', 'event'
  ))
  not valid;

-- Body from 20271224000800 plus the event arm.
create or replace function public.submit_report(
  p_target_kind text,
  p_target_id uuid,
  p_reason text,
  p_notes text default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $function$
declare
  v_reporter uuid := auth.uid();
  v_target_exists boolean;
  v_report_id uuid;
  v_dm direct_messages;
  v_invite_title text;
  v_invite_by uuid;
  v_invite_at timestamptz;
  v_event_author uuid;
begin
  if v_reporter is null then
    raise exception 'submit_report: not authorized' using errcode = '42501';
  end if;

  if p_target_kind not in ('user', 'club', 'route', 'comment', 'club_post', 'run', 'route_review', 'direct_message',
                           'group_invite', 'event') then
    raise exception 'submit_report: invalid target_kind %', p_target_kind
      using errcode = '22023';
  end if;

  if p_reason not in ('spam', 'harassment', 'inappropriate', 'impersonation', 'other') then
    raise exception 'submit_report: invalid reason %', p_reason
      using errcode = '22023';
  end if;

  -- Don't let a user report themselves — most likely a misclick, and
  -- the queue noise isn't worth carrying.
  if p_target_kind = 'user' and p_target_id = v_reporter then
    raise exception 'submit_report: cannot report yourself'
      using errcode = '22023';
  end if;

  -- Validate the target exists. The FROM clauses run as the function owner
  -- (postgres) so RLS doesn't block visibility.
  if p_target_kind = 'user' then
    select exists (select 1 from user_profiles where id = p_target_id) into v_target_exists;
  elsif p_target_kind = 'club' then
    select exists (select 1 from clubs where id = p_target_id) into v_target_exists;
  elsif p_target_kind = 'route' then
    select exists (select 1 from routes where id = p_target_id) into v_target_exists;
  elsif p_target_kind = 'comment' then
    select exists (select 1 from run_comments where id = p_target_id) into v_target_exists;
    -- Reporting your own comment is a misclick; reject like self-user.
    if v_target_exists and exists (
      select 1 from run_comments where id = p_target_id and author_id = v_reporter
    ) then
      raise exception 'submit_report: cannot report your own comment'
        using errcode = '22023';
    end if;
  elsif p_target_kind = 'club_post' then
    select exists (select 1 from club_posts where id = p_target_id) into v_target_exists;
    -- Reporting your own post is a misclick; reject like self-comment.
    if v_target_exists and exists (
      select 1 from club_posts where id = p_target_id and author_id = v_reporter
    ) then
      raise exception 'submit_report: cannot report your own post'
        using errcode = '22023';
    end if;
  elsif p_target_kind = 'run' then
    select exists (select 1 from runs where id = p_target_id) into v_target_exists;
    -- Reporting your own run is a misclick; reject like self-comment.
    if v_target_exists and exists (
      select 1 from runs where id = p_target_id and user_id = v_reporter
    ) then
      raise exception 'submit_report: cannot report your own run'
        using errcode = '22023';
    end if;
  elsif p_target_kind = 'route_review' then
    select exists (select 1 from route_reviews where id = p_target_id) into v_target_exists;
    -- Reporting your own review is a misclick; reject like self-comment.
    -- route_reviews' author column is `user_id` (no `author_id`).
    if v_target_exists and exists (
      select 1 from route_reviews where id = p_target_id and user_id = v_reporter
    ) then
      raise exception 'submit_report: cannot report your own review'
        using errcode = '22023';
    end if;
  elsif p_target_kind = 'direct_message' then
    -- The read rule is the gate (private.can_read_message, decisions § 2461):
    -- the reporter reads their own report back, snapshot included, so a
    -- message the caller cannot read (not theirs, before they joined a group,
    -- after they left it) answers "not found", like one that does not exist.
    select * into v_dm
      from direct_messages
     where id = p_target_id
       and private.can_read_message(conversation_id, sender_id, recipient_id, is_group, created_at);
    v_target_exists := v_dm.id is not null;
    if v_target_exists and v_dm.sender_id = v_reporter then
      raise exception 'submit_report: cannot report your own message'
        using errcode = '22023';
    end if;
    if v_target_exists and v_dm.unsent_at is not null then
      raise exception 'submit_report: message was unsent'
        using errcode = '22023';
    end if;
  elsif p_target_kind = 'group_invite' then
    -- The target is the group conversation, and only someone it invited
    -- reports the invite: the title and the inviter are what they were shown
    -- before joining, so both are snapshotted for the moderator. Anyone else
    -- answers "not found", like a group that does not exist.
    select c.title, p.invited_by, p.invited_at
      into v_invite_title, v_invite_by, v_invite_at
      from conversation_participants p
      join conversations c on c.id = p.conversation_id and c.kind = 'group'
     where p.conversation_id = p_target_id
       and p.user_id = v_reporter
       and p.membership_state = 'invited';
    v_target_exists := found;
  elsif p_target_kind = 'event' then
    -- The same rule as the "events readable with their club" policy
    -- (20270328_001): the club is visible to the caller, and the event is
    -- public or the caller is an active member. An event the caller cannot
    -- read answers "not found", like one that does not exist. Nothing of the
    -- event is copied into the report.
    select e.author_id
      into v_event_author
      from events e
      join clubs c on c.id = e.club_id
     where e.id = p_target_id
       and (
         (c.is_public = true and c.shadow_hidden = false)
         or c.owner_id = v_reporter
         or private.is_club_member(c.id)
       )
       and (e.is_public = true or private.is_club_member(c.id));
    v_target_exists := found;
    -- Reporting your own event is a misclick; reject like self-run.
    if v_target_exists and v_event_author = v_reporter then
      raise exception 'submit_report: cannot report your own event'
        using errcode = '22023';
    end if;
  end if;

  if not v_target_exists then
    raise exception 'submit_report: target % % not found', p_target_kind, p_target_id
      using errcode = '02000';
  end if;

  -- Rate-limit: 10 reports per hour per reporter.
  perform enforce_create_rate_limit('create_report', v_reporter, 10, 3600);

  begin
    insert into reports (
      reporter_id, target_kind, target_id, reason, notes,
      snapshot_body, snapshot_author_id, snapshot_sent_at, snapshot_original_body
    )
    values (
      v_reporter, p_target_kind, p_target_id, p_reason, p_notes,
      -- v_dm is only ever filled by the direct_message arm and the v_invite_*
      -- by the group_invite arm, so every other kind stores null snapshots.
      coalesce(v_dm.body, v_invite_title), coalesce(v_dm.sender_id, v_invite_by),
      coalesce(v_dm.created_at, v_invite_at), v_dm.original_body
    )
    returning id into v_report_id;
  exception when unique_violation then
    raise exception 'submit_report: already reported'
      using errcode = '23505',
            hint = 'You already have a pending report against this target.';
  end;

  return v_report_id;
end;
$function$;

revoke execute on function public.submit_report(text, uuid, text, text) from public, anon;
grant execute on function public.submit_report(text, uuid, text, text) to authenticated, service_role;

-- Body from 20280109230000 plus event.
create or replace function private.report_target_page_id(p_kind text, p_id uuid)
returns uuid
language sql
stable
set search_path = public, pg_temp
as $$
  select case p_kind
    when 'user'           then (select up.id       from user_profiles up          where up.id = p_id)
    when 'club'           then (select c.id        from clubs c                   where c.id = p_id)
    when 'route'          then (select rt.id       from routes rt                 where rt.id = p_id)
    when 'run'            then (select ru.id       from runs ru                   where ru.id = p_id)
    when 'comment'        then (select rc.run_id   from run_comments rc           where rc.id = p_id)
    when 'club_post'      then (select cp.club_id  from club_posts cp             where cp.id = p_id)
    when 'route_review'   then (select rr.route_id from route_reviews rr          where rr.id = p_id)
    when 'training_plan'  then (select tp.id       from training_plans tp         where tp.id = p_id)
    when 'gym_routine'    then (select g.id        from gym_routines g            where g.id = p_id)
    when 'challenge'      then (select ch.id       from challenges ch             where ch.id = p_id)
    when 'race_listing'   then (select l.id        from race_listings l           where l.id = p_id)
    when 'park_course'    then (select pc.id       from park_courses pc           where pc.id = p_id)
    when 'segment_effort' then (select e.id        from global_segment_efforts e  where e.id = p_id)
    when 'event'          then (select ev.id       from events ev                 where ev.id = p_id)
    else null
  end;
$$;
revoke execute on function private.report_target_page_id(text, uuid) from public, anon, authenticated;
