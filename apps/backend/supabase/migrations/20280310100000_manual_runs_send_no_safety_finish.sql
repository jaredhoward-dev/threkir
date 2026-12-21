-- A run typed in by hand never tells a safety contact that someone finished
-- (issue #1672 N1, decisions § 3114).
--
-- enqueue_safety_finish_emails skips imports and live stubs, but a hand-logged
-- run (metadata.manual_entry, from the app's Add run form or the Claude
-- connector's log_manual_run) that started in the last 24 hours passed both
-- tests. The contacts were never told that run had begun, and a typed run says
-- nothing about where the runner is now. The live body (20280217110000) with
-- the one guard added; a recorded run's finish is unchanged.
--
-- What else a new run sets off, and what a hand-logged one keeps:
--   * notify_run_completed (followers): keeps. It is the social "has a new
--     run" notice, only for a run the runner made public.
--   * auto_tag_default_gear: keeps. The shoes wore the distance however it
--     was recorded.
--   * the overdue and off-route escalations: never reached. Both read only a
--     live stub (metadata.in_progress), which no manual path writes.
--
-- Locks: function DDL only.

create or replace function public.enqueue_safety_finish_emails()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if private.run_is_import(new.source, new.metadata) then
    return new;
  end if;
  if coalesce(new.metadata->>'manual_entry', '') = 'true' then
    return new;
  end if;
  -- A live-broadcast stub is not a finish. The finish for a broadcast run
  -- arrives as the saveRun upsert-UPDATE that clears metadata.in_progress.
  if coalesce(new.metadata->>'in_progress', '') = 'true' then
    return new;
  end if;
  if tg_op = 'UPDATE'
     and coalesce(old.metadata->>'in_progress', '') <> 'true' then
    -- Ordinary edits (title, privacy, gear) must not re-alert.
    return new;
  end if;

  if new.started_at < now() - interval '24 hours' then
    return new;
  end if;

  insert into public.jobs (kind, payload)
  select
    'safety_email',
    jsonb_build_object(
      'template', 'finish',
      'contact_user_id', sc.contact_user_id,
      'contact_email', sc.contact_email,
      'owner_name', coalesce(p.display_name, ''),
      'run_id', new.id::text,
      'distance_m', new.distance_m,
      'duration_s', new.duration_s
    )
  from safety_contacts sc
  left join user_profiles p on p.id = new.user_id
  where sc.owner_id = new.user_id
    and sc.confirmed_at is not null;

  return new;
end;
$$;

revoke execute on function public.enqueue_safety_finish_emails() from public, anon, authenticated;
