-- Track-rewrite review: who counts as the owner, one writer of a decision,
-- revocation that does not depend on order, and a whitespace-proof reason
-- (issue #1455, decisions § 2630 and § 2631, amending 20280108170100 and
-- 20280108180000).
--
-- 1. private.runs_track_object_review decided "owner write" from a non-null
--    auth.uid(). storage-api's signed upload (createSignedUploadUrl, then
--    uploadToSignedUrl: PUT /object/upload/sign/{bucket}/{path}) writes as
--    its super user, so auth.uid() is null there, and an owner could put a
--    forged track at a scored run's path with no review. What storage-api
--    does (supabase/storage v1.44.11, the image the CI's Supabase CLI 2.84.2
--    runs):
--      - the signed-upload route verifies the token, then uploads with
--        request.storage.asSuperUser() and owner = the token's owner (the
--        JWT `sub` of whoever signed the URL), so owner_id is the runner,
--        the super user's claims (role service_role, no sub) are in
--        request.jwt.claims, and storage.operation is
--        'storage.object.upload_signed';
--      - a service-role upload (the job worker's POST with x-upsert: true,
--        the Strava sync's supabase-js upload with upsert) runs under the
--        service key: no sub, so owner is undefined. On a fresh insert
--        owner_id is null, but on an upsert of an existing object knex drops
--        undefined columns from ON CONFLICT DO UPDATE, so owner_id KEEPS the
--        runner's value. owner_id alone therefore cannot tell the worker's
--        HR erase from the owner's signed upload; storage.operation can
--        ('storage.object.upload' for POST, 'storage.object.upload_update'
--        for PUT).
--    A write is exempt from review only when it carries no end-user JWT and
--    is a server write: no storage-api operation at all (SQL run by a
--    privileged role), a plain upload by the service role, or any other
--    storage-api write whose owner_id is null (no token owner). Everything
--    else that changes the bytes of a scored track is reviewed: any write
--    with a non-null auth.uid(), a signed upload (simple or resumable), and
--    a super-user write that names an owner.
--
-- 2. The review no longer sets state itself. It calls
--    private.set_segment_effort_state(id, 'under_review', reason) per
--    affected effort with threkir.effort_state_system on, so the log records
--    a null decider and the hold revokes what the effort alone earned and
--    sends the runner's notice, as an admin hold does.
--
-- 3. private.set_segment_effort_state:
--    - the reason is trimmed of all leading and trailing whitespace
--      (newlines and tabs included) before the 1-500 character check;
--    - revocation runs on every move INTO a non-ok state from a different
--      state, not only on leaving ok. When the effort is already non-ok it
--      is counted as ok for the "before" reading (a probe: the row is set to
--      ok and back with threkir.effort_state_probe on, which the log and
--      restore-award triggers skip), and only awards still present are
--      deleted. So a hold that did not revoke, followed by an exclude,
--      still revokes; after a hold that did, the exclude finds nothing;
--    - the runner's 'effort_off_board' notice is still sent only on leaving
--      ok, and at most once per run per transaction (a track rewrite holds
--      every board effort of the run in one upload).
--
-- ── Online safety (docs/backend/migration_locks.md) ──
-- Function DDL only; every signature is unchanged, so `create or replace`
-- keeps the grants and the triggers attached by 20280108154723,
-- 20280108163636 and 20280108180001.

-- ─── the state log skips a probe ──────────────────────────────────────────
-- Body as 20280108180000 apart from the probe guard.

create or replace function private.log_segment_effort_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_setting('threkir.effort_state_probe', true) = 'on' then
    return null;
  end if;
  insert into private.segment_effort_state_log (effort_id, old_state, new_state, reason, decided_by)
  values (
    new.id,
    case when tg_op = 'UPDATE' then old.state end,
    new.state,
    new.state_reason,
    case when current_setting('threkir.effort_state_system', true) = 'on' then null
         else (select auth.uid()) end
  );
  return null;
end;
$$;

-- ─── the restore award skips a probe ──────────────────────────────────────
-- Body as 20280108163636 apart from the probe guard.

create or replace function private.trigger_award_park_course_effort_restored()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if current_setting('threkir.effort_state_probe', true) = 'on' then
    return null;
  end if;
  if exists (select 1 from park_courses pc where pc.global_segment_id = new.global_segment_id) then
    perform private.award_park_course_achievements(new.user_id);
  end if;
  return null;
end;
$$;

-- ─── the one writer of a decision ────────────────────────────────────────

create or replace function private.set_segment_effort_state(
  p_effort_id uuid,
  p_state     text,
  p_reason    text
)
returns text
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_reason      text := regexp_replace(coalesce(p_reason, ''), '^\s+|\s+$', '', 'g');
  v_effort      global_segment_efforts%rowtype;
  v_run_start   timestamptz;
  v_leaves_ok   boolean;
  v_returns_ok  boolean;
  v_revokes     boolean;
  v_tiers_before text[] := '{}';
  v_challenges  jsonb := '[]'::jsonb;
  v_ch          jsonb;
  v_challenge   uuid;
begin
  if p_state is null or p_state not in ('ok', 'excluded', 'under_review') then
    raise exception 'set_segment_effort_state: invalid state %', p_state
      using errcode = '22023';
  end if;
  if char_length(v_reason) not between 1 and 500 then
    raise exception 'set_segment_effort_state: a reason of 1 to 500 characters is required'
      using errcode = '22023';
  end if;

  select * into v_effort
    from global_segment_efforts
   where id = p_effort_id
   for update;
  if not found then
    raise exception 'set_segment_effort_state: no effort %', p_effort_id
      using errcode = 'P0002';
  end if;

  if v_effort.state = p_state
     and (p_state = 'ok' or v_effort.state_reason is not distinct from v_reason) then
    return 'unchanged';
  end if;

  v_leaves_ok := v_effort.state = 'ok' and p_state <> 'ok';
  v_returns_ok := v_effort.state <> 'ok' and p_state = 'ok';
  v_revokes := p_state <> 'ok' and v_effort.state is distinct from p_state;
  select r.started_at into v_run_start from runs r where r.id = v_effort.run_id;

  if v_revokes then
    perform pg_advisory_xact_lock(hashtext('achievements:' || v_effort.user_id::text));

    -- An effort already off ok is counted as ok for the "before" reading.
    if v_effort.state <> 'ok' then
      perform set_config('threkir.effort_state_probe', 'on', true);
      update global_segment_efforts set state = 'ok' where id = p_effort_id;
    end if;

    select coalesce(array_agg(m.badge_key || ':' || m.tier), '{}')
      into v_tiers_before
      from achievement_tiers_met(v_effort.user_id) m
     where m.badge_key in ('park_courses', 'park_complete', 'park_passport', 'park_months');

    select coalesce(jsonb_agg(jsonb_build_object(
             'id', c.id,
             'goal', c.goal_value,
             'value', private.park_courses_challenge_value(c.id, v_effort.user_id))), '[]'::jsonb)
      into v_challenges
      from challenges c
      join challenge_badges b on b.challenge_id = c.id and b.user_id = v_effort.user_id
     where c.metric = 'park_courses'
       and c.goal_value is not null
       and v_run_start >= c.starts_at
       and v_run_start < c.ends_at;

    if v_effort.state <> 'ok' then
      update global_segment_efforts
         set state = v_effort.state, state_reason = v_effort.state_reason
       where id = p_effort_id;
      perform set_config('threkir.effort_state_probe', '', true);
    end if;
  end if;

  update global_segment_efforts
     set state = p_state,
         state_reason = case when p_state = 'ok' then null else v_reason end
   where id = p_effort_id;

  if p_state = 'ok' then
    update private.segment_effort_state_log
       set reason = v_reason
     where id = (select max(l.id) from private.segment_effort_state_log l where l.effort_id = p_effort_id);
  end if;

  if v_revokes then
    delete from achievements a
     where a.user_id = v_effort.user_id
       and (a.badge_key || ':' || a.tier) = any (v_tiers_before)
       and not exists (
         select 1 from achievement_tiers_met(v_effort.user_id) m
          where m.badge_key = a.badge_key and m.tier = a.tier
       );

    for v_ch in select * from jsonb_array_elements(v_challenges)
    loop
      v_challenge := (v_ch ->> 'id')::uuid;
      if (v_ch ->> 'value')::numeric >= (v_ch ->> 'goal')::numeric
         and private.park_courses_challenge_value(v_challenge, v_effort.user_id) < (v_ch ->> 'goal')::numeric then
        delete from challenge_badges
         where challenge_id = v_challenge and user_id = v_effort.user_id;
        update challenge_participants
           set completed_at = null
         where challenge_id = v_challenge and user_id = v_effort.user_id;
      end if;
    end loop;
  end if;

  if v_returns_ok then
    for v_challenge in
      select c.id
        from challenges c
        join challenge_participants pp on pp.challenge_id = c.id and pp.user_id = v_effort.user_id
       where c.metric = 'park_courses'
         and c.goal_value is not null
         and v_run_start >= c.starts_at
         and v_run_start < c.ends_at
    loop
      perform recompute_challenge_completion(v_challenge, v_effort.user_id);
    end loop;
  end if;

  if v_revokes or v_returns_ok then
    perform private.refresh_park_month_notices_for_effort(p_effort_id);
  end if;

  if v_leaves_ok or v_returns_ok then
    insert into notifications (user_id, kind, run_id)
    select v_effort.user_id,
           case when v_leaves_ok then 'effort_off_board' else 'effort_back_on_board' end,
           v_effort.run_id
     where not exists (
       select 1 from notifications n
        where n.user_id = v_effort.user_id
          and n.run_id = v_effort.run_id
          and n.kind = case when v_leaves_ok then 'effort_off_board' else 'effort_back_on_board' end
          and n.created_at = now()
     );
  end if;

  return p_state;
end;
$$;

-- ─── an owner rewrite of a scored track ──────────────────────────────────

create or replace function private.runs_track_object_review()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := (select auth.uid());
  v_op text := coalesce(current_setting('storage.operation', true), '');
  v_run_id uuid;
  v_extent_version text;
  v_hash_version text;
  v_scored_etag text;
  v_new_etag text := new.metadata ->> 'eTag';
  v_effort_id uuid;
begin
  -- A server write: no end-user JWT, and either not through storage-api at
  -- all, a plain upload by the service role (whose upsert keeps the old
  -- owner_id), or a write that names no owner. A signed upload names the
  -- token's owner and is reviewed.
  if v_uid is null
     and (v_op = ''
          or (v_op in ('storage.object.upload', 'storage.object.upload_update')
              and (select auth.role()) = 'service_role')
          or new.owner_id is null) then
    return null;
  end if;
  if tg_op = 'UPDATE'
     and new.name is not distinct from old.name
     and coalesce(new.version, new.id::text) is not distinct from coalesce(old.version, old.id::text) then
    return null;
  end if;

  v_run_id := substring(new.name from
    '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.json\.gz$')::uuid;
  if v_run_id is null then
    return null;
  end if;

  select x.track_version, h.scored_version, h.scored_etag
    into v_extent_version, v_hash_version, v_scored_etag
    from public.runs r
    join public.run_track_extents x on x.run_id = r.id
    left join private.run_track_scored_hash h on h.run_id = r.id
   where r.id = v_run_id
     and r.track_url = new.name;
  if not found then
    return null;
  end if;

  if v_hash_version is null
     and tg_op = 'UPDATE'
     and coalesce(old.version, old.id::text) = v_extent_version then
    v_scored_etag := old.metadata ->> 'eTag';
  end if;

  if v_new_etag is not null and v_new_etag = v_scored_etag then
    return null;
  end if;

  insert into private.run_track_scored_hash as h (run_id, scored_version, scored_etag, rewritten_after_scoring_at)
  values (v_run_id, v_extent_version, v_scored_etag, now())
  on conflict (run_id) do update
     set rewritten_after_scoring_at = coalesce(h.rewritten_after_scoring_at, now());

  perform set_config('threkir.effort_state_system', 'on', true);
  for v_effort_id in
    select e.id
      from public.global_segment_efforts e
     where e.run_id = v_run_id
       and private.effort_counts_on_boards(e.run_id, e.state)
     order by e.id
  loop
    perform private.set_segment_effort_state(
      v_effort_id,
      'under_review',
      'This time is off the board while it is checked, because the run''s track was changed after the time was scored.');
  end loop;
  perform set_config('threkir.effort_state_system', '', true);

  return null;
end;
$$;
