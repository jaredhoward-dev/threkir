-- An imported or old run takes no default shoe, and an import never tells a
-- safety contact that someone finished (issue #1638, decisions § 3018).
--
-- auto_tag_default_gear stamped the current default on every inserted run, so
-- an imported history put ten years of distance on the pair bought last month.
-- It now tags only a run from this app or its watches that started in the last
-- seven days: today's default says nothing about an older run or one another
-- service recorded. Seven days leaves room for a phone that was offline.
-- Nothing already tagged is changed: an automatic tag and one the runner chose
-- are the same row, so no query can tell them apart.
--
-- enqueue_safety_finish_emails guarded on the run starting in the last 24
-- hours, which an imported run from this morning passes. The contacts were
-- never told that run had begun.
--
-- Locks: function DDL only.

create or replace function public.auto_tag_default_gear()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  activity_kind text;
begin
  if private.run_is_import(new.source, new.metadata)
     or new.started_at < now() - interval '7 days' then
    return new;
  end if;

  -- Default to 'shoe' when the activity maps to no bike — most runs are
  -- runs, and a bike default tag-stamping a foot-powered run is more
  -- surprising than the reverse.
  activity_kind := case new.activity_type
    when 'cycle' then 'bike'
    else 'shoe'
  end;

  insert into run_gear (run_id, gear_id)
  select new.id, g.id
  from gear g
  where g.owner_id = new.user_id
    and g.kind = activity_kind
    and g.is_default = true
    and g.retired_at is null
  on conflict (run_id, gear_id) do nothing;

  return new;
end;
$$;

revoke execute on function public.auto_tag_default_gear() from public, anon, authenticated;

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
