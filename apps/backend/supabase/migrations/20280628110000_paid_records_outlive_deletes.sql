-- Records of money people gave outlive a delete of what they were given for
-- (decisions § 3407).
--
-- fundraisers.run_id, fundraisers.event_id, donations.fundraiser_id and
-- payment_refunds.donation_id all cascade, so deleting a run, or the fundraiser
-- itself, removed its donations and their refunds. Events and clubs have had a
-- guard since 20270731000001; runs and fundraisers had none.
--
--   1. private.fundraiser_took_money says which donations count.
--   2. A BEFORE DELETE trigger on runs and one on fundraisers refuse with
--      55006, the code move_to_trash already raises for such a run.
--   3. guard_paid_event_delete locks the event's fundraiser before it looks.
--   4. private.put_run_in_trash asks the same question as the guard.
--   5. lock_donation_status lets erasure take a donor's id off a donation. It
--      refused every session but the service role and postgres, and GoTrue's is
--      neither, so nobody who had given while signed in could be erased.
--
-- Whoever deletes is refused, the service role and direct SQL included, except
-- when the account itself is going: by the time that cascade reaches a run or a
-- fundraiser its owner's auth.users row is gone. The foreign keys keep their
-- cascade, so erasure takes what it took before.
--
-- Lock profile: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on runs and on
-- fundraisers for the catalog write. No scan, no rewrite (migration_locks.md).

-- Every state but a checkout that never charged, as guard_paid_event_delete
-- reads orders: an open one may be paid any minute, a refund is part of the
-- record, and a disputed charge is still `paid` here. `failed` and `canceled`
-- are final: Stripe has said the session can no longer be paid, and nothing
-- moves a donation out of them. An attempt that never got a Stripe session stays
-- `pending` for good, since no webhook will come for it, so it stops counting
-- after 30 days. The owner reads no donation and fundraiser_totals counts only
-- money still held, so no client can answer this.
create or replace function private.fundraiser_took_money(p_fundraiser_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.donations d
     where d.fundraiser_id = p_fundraiser_id
       and d.status not in ('failed', 'canceled')
       and (d.status <> 'pending'
            or d.stripe_checkout_session_id is not null
            or d.created_at > now() - interval '30 days')
  );
$$;

revoke execute on function private.fundraiser_took_money(uuid) from public, anon, authenticated, service_role;

create or replace function private.guard_paid_run_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- A donation holds its fundraiser's row until it commits, so one being
  -- written is waited for and then seen.
  perform 1 from public.fundraisers f where f.run_id = old.id for update;
  if not found then
    return old;
  end if;
  if exists (select 1 from auth.users u where u.id = old.user_id)
     and exists (select 1 from public.fundraisers f where f.run_id = old.id and private.fundraiser_took_money(f.id)) then
    raise exception 'this run''s fundraiser has donations' using errcode = 'object_in_use';
  end if;
  return old;
end;
$$;

revoke execute on function private.guard_paid_run_delete() from public, anon, authenticated, service_role;

create trigger runs_keep_paid_fundraiser
  before delete on public.runs
  for each row execute function private.guard_paid_run_delete();

-- A fundraiser going with its run or event was judged by that one's guard, and
-- may belong to an organiser who stays while the club's owner is erased.
create or replace function private.guard_paid_fundraiser_delete()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.fundraiser_took_money(old.id)
     and exists (select 1 from auth.users u where u.id = old.owner_user_id)
     and (exists (select 1 from public.runs r where r.id = old.run_id)
          or exists (select 1 from public.events e where e.id = old.event_id)) then
    raise exception 'this fundraiser has donations' using errcode = 'object_in_use';
  end if;
  return old;
end;
$$;

revoke execute on function private.guard_paid_fundraiser_delete() from public, anon, authenticated, service_role;

create trigger fundraisers_keep_paid
  before delete on public.fundraisers
  for each row execute function private.guard_paid_fundraiser_delete();

-- From 20270731000001_paid_event_delete_guard.sql, locking the fundraiser first
-- and reading its donations as the guards above do. An order needs no lock of
-- its own: writing one waits for the event's row, which this delete holds.
create or replace function public.guard_paid_event_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'),
    ''
  );
begin
  if v_role = 'service_role'
     or (v_role = '' and session_user in ('postgres', 'supabase_admin', 'supabase_auth_admin')) then
    return old;
  end if;

  perform 1 from fundraisers f where f.event_id = old.id for update;
  if exists (
    select 1 from event_orders o
    where o.event_id = old.id
      and o.status not in ('failed', 'canceled')
  ) or exists (
    select 1 from fundraisers f
    where f.event_id = old.id
      and private.fundraiser_took_money(f.id)
  ) then
    raise exception 'paid_event_has_orders'
      using errcode = 'P0001',
            hint = 'An event that has taken payments keeps its records. Cancel it '
                   'through the events-cancel function instead, which refunds '
                   'its registrants.';
  end if;
  return old;
end;
$$;

revoke execute on function public.guard_paid_event_delete() from public, anon, authenticated;

-- From 20280501100000_deleted_runs.sql, asking the guard's own question: a
-- donation that never charged no longer keeps the run out of the trash.
create or replace function private.put_run_in_trash(p_user_id uuid, p_id uuid)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_run public.runs;
  v_ref record;
  v_where text;
  v_mine jsonb;
  v_rest jsonb;
  v_content jsonb;
  v_internal jsonb := '{}'::jsonb;
  v_people text[] := '{}';
  v_more text[];
begin
  -- Every write to runs takes this before its row, so taking it after would
  -- deadlock with one.
  perform pg_advisory_xact_lock(hashtext('achievements:' || p_user_id::text));
  -- Also stops a new kudos, comment or photo until this commits.
  select r.* into v_run from public.runs r where r.id = p_id and r.user_id = p_user_id for update;
  if not found then
    return false;
  end if;
  if v_run.metadata ->> 'in_progress' = 'true' and v_run.concluded_at is null then
    raise exception 'move_to_trash: this run is still being recorded' using errcode = 'object_in_use';
  end if;

  v_content := jsonb_build_object('runs', jsonb_build_array(to_jsonb(v_run)));
  for v_ref in select * from private.run_references() r where r.treatment = 'keep' order by r.ord loop
    v_where := case
      when v_ref.parent is null then format('t.%I = %L', v_ref.col, p_id)
      else format('t.%I in (select p.id from %s p where p.run_id = %L)', v_ref.col, private.run_reference_table(v_ref.parent), p_id)
    end;
    if v_ref.rel = 'notifications' then
      v_where := v_where || format(' and t.user_id = %L', p_user_id);
    end if;
    execute format('select 1 from %s t where %s for update', private.run_reference_table(v_ref.rel), v_where);
    execute format(
      'select coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text) filter (where %2$s), ''[]''),
              coalesce(jsonb_agg(to_jsonb(t) order by to_jsonb(t)::text) filter (where not (%2$s)), ''[]''),
              coalesce(array_agg(distinct %4$s) filter (where %5$s), ''{}'')
         from %1$s t where %3$s',
      private.run_reference_table(v_ref.rel),
      case when not v_ref.exported then 'false'
           when v_ref.person is null then 'true'
           else format('t.%I = %L', v_ref.person, p_user_id) end,
      v_where,
      case when v_ref.person is null then 'null::text' else format('t.%I::text', v_ref.person) end,
      case when v_ref.person is null then 'false' else format('t.%I <> %L', v_ref.person, p_user_id) end
    ) into v_mine, v_rest, v_more;
    if v_mine <> '[]'::jsonb then
      v_content := v_content || jsonb_build_object(v_ref.rel, v_mine);
    end if;
    if v_rest <> '[]'::jsonb then
      v_internal := v_internal || jsonb_build_object(v_ref.rel, v_rest);
    end if;
    v_people := v_people || v_more;
  end loop;

  -- After the locks above, so none can arrive unseen.
  if exists (select 1 from public.fundraisers f where f.run_id = p_id and private.fundraiser_took_money(f.id)) then
    raise exception 'move_to_trash: this run''s fundraiser has donations' using errcode = 'object_in_use';
  end if;

  v_internal := v_internal || jsonb_build_object(
    'people', to_jsonb(array(select distinct u from unnest(v_people) u)),
    -- Read again by the restore: the file can be rewritten meanwhile, by a
    -- consent withdrawal taking the heart rate out of it.
    'track_version', public.runs_track_object_version(v_run.track_url),
    'photo_paths', coalesce((
      select jsonb_agg(x.path)
        from public.run_photos p
        cross join lateral (values (p.storage_path), (p.thumb_512_path)) x(path)
       where p.run_id = p_id and x.path <> ''), '[]'::jsonb),
    -- Work queued for the run finds no run and ends, so the restore queues it
    -- again.
    'jobs', coalesce((
      select jsonb_agg(jsonb_build_object('kind', j.kind, 'payload', j.payload))
        from public.jobs j
       where j.status in ('queued', 'running')
         and (j.kind in ('map_match', 'segment_match', 'run_climb', 'run_motion', 'distance_recompute', 'duration_repair')
                and j.payload ->> 'run_id' = p_id::text
              or j.kind = 'photo_process'
                and j.payload ->> 'photo_id' in (select p.id::text from public.run_photos p where p.run_id = p_id))), '[]'::jsonb),
    'plan_workouts', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', w.id, 'completed_at', w.completed_at,
               'auto', exists (select 1 from private.plan_workout_auto_links a where a.workout_id = w.id)))
        from public.plan_workouts w where w.completed_run_id = p_id), '[]'::jsonb),
    -- Times still waiting to be looked at for an impossible speed. The sweep
    -- forgets one whose row has gone.
    'outlier_checks', coalesce((
      select jsonb_agg(q.effort_id)
        from private.segment_effort_outlier_queue q
        join public.global_segment_efforts e on e.id = q.effort_id
       where e.run_id = p_id), '[]'::jsonb),
    'event_results', coalesce((
      select jsonb_agg(e.id) from public.event_results e where e.run_id = p_id), '[]'::jsonb));

  delete from public.runs r where r.id = p_id;
  -- A workout this run had ticked can already hold another run of that day.
  -- Only the matcher can have put it there, and its mark is lost to the
  -- foreign key's own update of the row; without it the tick would read as the
  -- runner's and the restore would leave it.
  insert into private.plan_workout_auto_links (workout_id)
  select w.id
    from jsonb_to_recordset(v_internal -> 'plan_workouts') as t(id uuid)
    join public.plan_workouts w on w.id = t.id
   where w.completed_run_id is not null
  on conflict (workout_id) do nothing;

  -- An id already in the trash is an item a phone saved again after it was
  -- deleted. The copy deleted last is the one to keep.
  insert into public.deleted_items (user_id, item_kind, item_id, name, item_date, content, internal, links)
  values (p_user_id, 'run', p_id, left(nullif(btrim(v_run.metadata ->> 'title'), ''), 200), v_run.started_at, v_content, v_internal,
          jsonb_strip_nulls(jsonb_build_object('external_id', coalesce(
            v_run.external_id,
            case when v_run.source = 'strava' then 'strava:' || (v_run.metadata ->> 'strava_id') end))))
  on conflict (user_id, item_kind, item_id) do update
    set name = excluded.name, item_date = excluded.item_date, content = excluded.content,
        internal = excluded.internal, links = excluded.links, deleted_at = excluded.deleted_at;
  return true;
end;
$$;

revoke execute on function private.put_run_in_trash(uuid, uuid) from public, anon, authenticated, service_role;

-- From 20270702000001_payment_ledger_write_allowlist.sql, letting the erasure of
-- a donor through.
create or replace function public.lock_donation_status()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role text := coalesce(
    nullif(current_setting('request.jwt.claim.role', true), ''),
    (nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'role'),
    ''
  );
begin
  if v_role = 'service_role'
     or (v_role = '' and session_user in ('postgres', 'supabase_admin')) then
    return new;
  end if;

  -- The account of whoever gave is going: its foreign key takes the name off
  -- the donation, in GoTrue's own session.
  if tg_op = 'UPDATE' and old.donor_user_id is not null and new.donor_user_id is null
     and to_jsonb(new) - 'donor_user_id' = to_jsonb(old) - 'donor_user_id'
     and not exists (select 1 from auth.users u where u.id = old.donor_user_id) then
    return new;
  end if;

  if tg_op = 'INSERT' then
    raise exception 'donations is service-role-only (the donation webhook is the sole writer)'
      using errcode = '42501';
  end if;

  if old.status is distinct from new.status then
    raise exception 'donations.status is read-only for non-service-role callers'
      using errcode = '42501';
  end if;

  if old.refunded_cents is distinct from new.refunded_cents then
    raise exception 'donations.refunded_cents is read-only for non-service-role callers'
      using errcode = '42501';
  end if;

  -- The allowlist is empty: no client write path to this ledger exists.
  if to_jsonb(new) is distinct from to_jsonb(old) then
    raise exception 'donations is service-role-only (the donation webhook is the sole writer)'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

revoke execute on function public.lock_donation_status() from public, anon, authenticated;
