-- Sending a policy change notice to every account once, and recording when it
-- went out (issue #1684 P0.2, decisions § 3204).
--
-- The Privacy Policy promises material changes "via in-app notice and email at
-- least 30 days before they take effect". One notice is registered here,
-- `connector_changes`. NOTHING IS SENT BY THIS FILE, by its merge or by a
-- release: an operator sends a test (private.send_policy_notice_test), reads
-- it, and then starts it (private.start_policy_notice), each in a reviewed ops
-- task. start refuses until a test email has gone out.
--
--   * private.policy_notices            - one row per notice: the sign-off, when
--     it started, the last in-app row and the last email, and, once nobody is
--     left, sent_at (the later of the two) and the counts.
--   * private.policy_notice_deliveries  - one row per notice and account. Its
--     primary key is what makes the notice once-only: the inbox row and the
--     email job are written in the transaction that inserts it.
--   * private.advance_policy_notices    - the pg_cron tick. Adds the next batch,
--     queues again an email whose job ended without an answer, and closes the
--     notice. It keeps no cursor: the accounts left are the ones with no
--     delivery row, so it resumes wherever it stopped. It does nothing while
--     no notice is started and no test is waiting.
--   * public.claim_policy_notice_email / finish_policy_notice_email - the Go
--     worker's two calls (service_role only). The claim is taken BEFORE the
--     send. A worker that dies between them leaves a row that is never mailed
--     again and is counted `unconfirmed`: a second copy is worse than a doubt
--     we can count, and the inbox row is there either way.
--
-- Who gets it: every account that existed when the send started. A later
-- account is shown the new text at sign-up. The email ignores
-- email_notifications and a marketing unsubscribe, as a receipt does, but is
-- not sent to an address nobody confirmed (it may be a stranger's), nor to one
-- that bounced, complained or was blocked by hand.
--
-- The email travels as a `lifecycle_email` job. A worker that predates the
-- template finishes the job without sending and the tick queues it again, so
-- a late worker release delays the email and loses none.
--
-- Locks (docs/backend/migration_locks.md): two new tables; the foreign key to
-- auth.users takes a brief SHARE ROW EXCLUSIVE on it and scans nothing.

create table private.policy_notices (
  key text primary key check (key ~ '^[a-z][a-z0-9_]{0,59}$'),
  signoff text check (signoff ~ '^https://github\.com/[^[:space:]]+$' and length(signoff) <= 320),
  started_at timestamptz,
  paused boolean not null default false,
  last_in_app_at timestamptz,
  last_email_at timestamptz,
  completed_at timestamptz,
  sent_at timestamptz,
  counts jsonb,
  constraint policy_notices_started_with_signoff check (started_at is null or signoff is not null),
  constraint policy_notices_sent_when_complete check ((sent_at is null) = (completed_at is null))
);

comment on table private.policy_notices is
  'Policy change notices. sent_at is the date the notice period counts from: the later of the last inbox row and the last email, set once every account has been dealt with (decisions § 3204).';

create table private.policy_notice_deliveries (
  notice_key text not null references private.policy_notices (key),
  user_id uuid not null references auth.users (id) on delete cascade,
  is_test boolean not null default false,
  in_app_at timestamptz not null default clock_timestamp(),
  email_status text not null default 'queued' check (
    email_status in (
      'queued', 'sending', 'sent', 'unconfirmed',
      'no_address', 'unverified', 'suppressed', 'failed', 'gave_up'
    )
  ),
  email_attempts smallint not null default 0,
  email_job_id bigint,
  email_updated_at timestamptz not null default clock_timestamp(),
  email_sent_at timestamptz,
  email_error text check (email_error ~ '^[a-z0-9_]{1,40}$'),
  primary key (notice_key, user_id)
);

create index policy_notice_deliveries_user_id
  on private.policy_notice_deliveries (user_id);
create index policy_notice_deliveries_open
  on private.policy_notice_deliveries (notice_key, email_updated_at)
  where email_status in ('queued', 'sending', 'failed');

comment on table private.policy_notice_deliveries is
  'Who a policy change notice went to and what became of the email. The primary key keeps it to one per account. Cascades with the account; removed 365 days after the notice completed (private.purge_policy_notice_deliveries).';

alter table private.policy_notices enable row level security;
alter table private.policy_notice_deliveries enable row level security;
revoke all on private.policy_notices from public, anon, authenticated, service_role;
revoke all on private.policy_notice_deliveries from public, anon, authenticated, service_role;

insert into private.policy_notices (key) values ('connector_changes');

-- ── writing one batch ───────────────────────────────────────────────────────

create or replace function private.queue_policy_notice_emails(p_key text, p_user_ids uuid[])
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  with queued as (
    insert into public.jobs (kind, payload)
    select 'lifecycle_email',
           jsonb_build_object('user_id', u.id::text, 'template', 'policy_notice', 'notice_key', p_key)
      from unnest(p_user_ids) as u (id)
    returning id, payload
  )
  update private.policy_notice_deliveries d
     set email_job_id = q.id, email_updated_at = clock_timestamp()
    from queued q
   where d.notice_key = p_key
     and d.user_id = (q.payload ->> 'user_id')::uuid;
end;
$$;

create or replace function private.deliver_policy_notice(p_key text, p_user_ids uuid[], p_is_test boolean)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_added uuid[];
begin
  with added as (
    insert into private.policy_notice_deliveries (notice_key, user_id, is_test)
    select p_key, u.id, p_is_test from unnest(p_user_ids) as u (id)
    on conflict (notice_key, user_id) do nothing
    returning user_id
  )
  select coalesce(array_agg(a.user_id), '{}') into v_added from added a;

  if cardinality(v_added) = 0 then
    return 0;
  end if;

  insert into public.notifications (user_id, kind)
  select u.id, 'policy_notice' from unnest(v_added) as u (id);

  perform private.queue_policy_notice_emails(p_key, v_added);

  update private.policy_notices n
     set last_in_app_at = greatest(n.last_in_app_at, clock_timestamp())
   where n.key = p_key;

  return cardinality(v_added);
end;
$$;

create or replace function private.policy_notice_accounts_left(p_key text)
returns setof uuid
language sql
stable
security definer
set search_path = ''
as $$
  select u.id
    from private.policy_notices n
    join auth.users u
      on u.deleted_at is null
     and (u.created_at is null or u.created_at <= n.started_at)
   where n.key = p_key
     and n.started_at is not null
     and not exists (
       select 1 from private.policy_notice_deliveries d
        where d.notice_key = n.key and d.user_id = u.id
     );
$$;

-- ── progress ────────────────────────────────────────────────────────────────

create or replace function private.policy_notice_counts(p_key text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'in_app', count(*),
    'emailed', count(*) filter (where d.email_status = 'sent'),
    'email_unconfirmed', count(*) filter (where d.email_status = 'unconfirmed'),
    'email_waiting', count(*) filter (where d.email_status in ('queued', 'sending')),
    'email_failed', count(*) filter (where d.email_status = 'failed'),
    'email_not_reached', count(*) filter (
      where d.email_status in ('no_address', 'unverified', 'suppressed', 'gave_up')),
    'no_address', count(*) filter (where d.email_status = 'no_address'),
    'unverified', count(*) filter (where d.email_status = 'unverified'),
    'suppressed', count(*) filter (where d.email_status = 'suppressed'),
    'gave_up', count(*) filter (where d.email_status = 'gave_up')
  )
  from private.policy_notice_deliveries d
  where d.notice_key = p_key;
$$;

create or replace function private.policy_notice_status(p_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_notice private.policy_notices;
  v_counts jsonb;
begin
  select * into v_notice from private.policy_notices n where n.key = p_key;
  if not found then
    raise exception 'policy notice: no notice is called %', p_key using errcode = '22023';
  end if;
  v_counts := coalesce(v_notice.counts, private.policy_notice_counts(p_key));

  return jsonb_build_object(
    'notice', v_notice.key,
    'state', case
      when v_notice.completed_at is not null then 'sent'
      when v_notice.paused then 'paused'
      when v_notice.started_at is null then 'not_started'
      when (v_counts ->> 'email_failed')::int > 0 then 'needs_attention'
      else 'sending'
    end,
    'signoff', v_notice.signoff,
    'started_at', v_notice.started_at,
    'last_in_app_at', v_notice.last_in_app_at,
    'last_email_at', v_notice.last_email_at,
    'sent_at', v_notice.sent_at,
    'sent_on', to_char(v_notice.sent_at at time zone 'UTC', 'YYYY-MM-DD'),
    'accounts_left', case when v_notice.completed_at is null
      then (select count(*) from private.policy_notice_accounts_left(p_key)) else 0 end,
    'test_emails_sent', (
      select count(*) from private.policy_notice_deliveries d
       where d.notice_key = p_key and d.is_test and d.email_status = 'sent'),
    'bounced_since', (
      select count(*)
        from private.policy_notice_deliveries d
        join auth.users u on u.id = d.user_id
        join public.email_suppressions s on s.email in (u.email, lower(u.email))
       where d.notice_key = p_key
         and d.email_status in ('sent', 'unconfirmed')
         and s.reason = 'bounce'
         and s.created_at >= d.email_sent_at)
  ) || jsonb_build_object('counts', v_counts);
end;
$$;

comment on function private.policy_notice_status(text) is
  'Progress of a policy change notice, for an operator. sent_on (UTC) is the day the notice period counts from; null until every account has been dealt with (decisions § 3204).';

-- ── what an operator calls ──────────────────────────────────────────────────

create or replace function private.send_policy_notice_test(p_key text, p_user_id uuid default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_notice private.policy_notices;
  v_users uuid[];
begin
  select * into v_notice from private.policy_notices n where n.key = p_key for update;
  if not found then
    raise exception 'policy notice: no notice is called %', p_key using errcode = '22023';
  end if;
  if v_notice.started_at is not null then
    raise exception 'policy notice: % has started, a test comes before that', p_key using errcode = '55000';
  end if;

  if p_user_id is not null then
    v_users := array[p_user_id];
  else
    -- The repo is public, so a committed task cannot name an account.
    select array_agg(a.user_id) into v_users from public.app_admins a;
    if coalesce(cardinality(v_users), 0) <> 1 then
      raise exception 'policy notice: a test without an account goes to the only app admin, and there are %',
        coalesce(cardinality(v_users), 0) using errcode = '22023';
    end if;
  end if;

  -- A repeat is a test of the text as it is now, so it replaces the finished
  -- one and starting waits for its email. One still on its way is left alone.
  delete from private.policy_notice_deliveries d
   where d.notice_key = p_key and d.is_test and d.email_status not in ('queued', 'sending');
  perform private.deliver_policy_notice(p_key, v_users, true);
  return private.policy_notice_status(p_key);
end;
$$;

create or replace function private.start_policy_notice(p_key text, p_signoff text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_notice private.policy_notices;
begin
  select * into v_notice from private.policy_notices n where n.key = p_key for update;
  if not found then
    raise exception 'policy notice: no notice is called %', p_key using errcode = '22023';
  end if;
  if v_notice.started_at is null then
    if p_signoff is null or p_signoff !~ '^https://github\.com/[^[:space:]]+$' or length(p_signoff) > 320 then
      raise exception 'policy notice: % needs the link to its sign-off', p_key using errcode = '22023';
    end if;
    if not exists (
      select 1 from private.policy_notice_deliveries d
       where d.notice_key = p_key and d.is_test and d.email_status = 'sent'
    ) then
      raise exception 'policy notice: % has no test email that was sent', p_key using errcode = '55000';
    end if;
    update private.policy_notices n
       set started_at = clock_timestamp(), signoff = p_signoff
     where n.key = p_key;
  end if;
  return private.policy_notice_status(p_key);
end;
$$;

create or replace function private.set_policy_notice_paused(p_key text, p_paused boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update private.policy_notices n set paused = p_paused where n.key = p_key;
  return private.policy_notice_status(p_key);
end;
$$;

create or replace function private.retry_policy_notice_failures(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update private.policy_notice_deliveries d
     set email_status = 'queued', email_attempts = 0, email_job_id = null
   where d.notice_key = p_key and d.email_status = 'failed';
  return private.policy_notice_status(p_key);
end;
$$;

-- Accepts that the failed addresses cannot be reached, so the notice can
-- complete. They stay counted.
create or replace function private.give_up_policy_notice_failures(p_key text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  update private.policy_notice_deliveries d
     set email_status = 'gave_up', email_updated_at = clock_timestamp()
   where d.notice_key = p_key and d.email_status = 'failed';
  return private.policy_notice_status(p_key);
end;
$$;

-- ── the tick ────────────────────────────────────────────────────────────────

create or replace function private.advance_policy_notices(p_batch integer default 200)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_notice private.policy_notices;
  v_users uuid[];
  v_room integer;
begin
  for v_notice in
    select * from private.policy_notices n
     where n.completed_at is null
       and not n.paused
       and (n.started_at is not null or exists (
         select 1 from private.policy_notice_deliveries d
          where d.notice_key = n.key and d.email_status in ('queued', 'sending')
       ))
     order by n.key
       for update skip locked
  loop
    -- A worker that took the claim and never answered: the email may have
    -- gone, so it is not sent again. Dated by its claim.
    with lost as (
      update private.policy_notice_deliveries d
         set email_status = 'unconfirmed', email_sent_at = d.email_updated_at
       where d.notice_key = v_notice.key
         and d.email_status = 'sending'
         and d.email_updated_at < now() - interval '1 hour'
      returning d.email_sent_at
    )
    update private.policy_notices n
       set last_email_at = greatest(n.last_email_at, (select max(l.email_sent_at) from lost l))
     where n.key = v_notice.key and exists (select 1 from lost);

    -- Still waiting with no live job: a refused send, a paused one, a worker
    -- with no mail set up or one older than the template.
    select array_agg(w.user_id) into v_users
      from (
        select d.user_id
          from private.policy_notice_deliveries d
         where d.notice_key = v_notice.key
           and d.email_status = 'queued'
           and d.email_updated_at < now() - interval '15 minutes'
           and not exists (
             select 1 from public.jobs j
              where j.id = d.email_job_id and j.status in ('queued', 'running')
           )
         order by d.email_updated_at
         limit p_batch
      ) w;
    if v_users is not null then
      perform private.queue_policy_notice_emails(v_notice.key, v_users);
    end if;

    if v_notice.started_at is null then
      continue;
    end if;

    -- No new accounts while a full batch waits, so a stopped worker leaves
    -- one batch behind it rather than the whole user base in the queue.
    select p_batch - count(*) into v_room
      from private.policy_notice_deliveries d
     where d.notice_key = v_notice.key and d.email_status = 'queued';
    if v_room > 0 then
      select array_agg(l.id) into v_users
        from (select a.id from private.policy_notice_accounts_left(v_notice.key) as a (id) limit v_room) l;
      if v_users is not null then
        perform private.deliver_policy_notice(v_notice.key, v_users, false);
      end if;
    end if;

    if not exists (select 1 from private.policy_notice_accounts_left(v_notice.key))
       and not exists (
         select 1 from private.policy_notice_deliveries d
          where d.notice_key = v_notice.key
            and d.email_status in ('queued', 'sending', 'failed')
       ) then
      update private.policy_notices n
         set completed_at = clock_timestamp(),
             sent_at = greatest(n.last_in_app_at, n.last_email_at, n.started_at),
             counts = private.policy_notice_counts(n.key)
       where n.key = v_notice.key;
    end if;
  end loop;
end;
$$;

-- ── what the worker calls ───────────────────────────────────────────────────

create or replace function public.claim_policy_notice_email(p_notice_key text, p_user_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
  v_email text;
  v_confirmed timestamptz;
  v_outcome text;
begin
  select d.email_status into v_status
    from private.policy_notice_deliveries d
    join private.policy_notices n on n.key = d.notice_key
   where d.notice_key = p_notice_key and d.user_id = p_user_id and not n.paused
     for update of d;
  if v_status is distinct from 'queued' then
    return jsonb_build_object('send', false);
  end if;

  select nullif(btrim(u.email), ''), u.email_confirmed_at into v_email, v_confirmed
    from auth.users u where u.id = p_user_id;

  v_outcome := case
    when v_email is null then 'no_address'
    when v_confirmed is null then 'unverified'
    when exists (
      select 1 from public.email_suppressions s
       where s.email in (v_email, lower(v_email)) and s.reason <> 'unsubscribe'
    ) then 'suppressed'
    else 'sending'
  end;

  update private.policy_notice_deliveries d
     set email_status = v_outcome,
         email_attempts = d.email_attempts + case when v_outcome = 'sending' then 1 else 0 end,
         email_updated_at = clock_timestamp()
   where d.notice_key = p_notice_key and d.user_id = p_user_id;

  if v_outcome <> 'sending' then
    return jsonb_build_object('send', false);
  end if;
  return jsonb_build_object(
    'send', true,
    'email', v_email,
    'locale', (select s.prefs ->> 'locale' from public.user_settings s where s.user_id = p_user_id)
  );
end;
$$;

create or replace function public.finish_policy_notice_email(
  p_notice_key text,
  p_user_id uuid,
  p_outcome text,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sent_at timestamptz;
begin
  if p_outcome is null or p_outcome not in ('sent', 'unconfirmed', 'refused') then
    raise exception 'policy notice: an email is sent, unconfirmed or refused' using errcode = '22023';
  end if;

  -- The notice before the delivery, the order the tick locks them in.
  perform 1 from private.policy_notices n where n.key = p_notice_key for update;

  update private.policy_notice_deliveries d
     set email_status = case
           when p_outcome <> 'refused' then p_outcome
           when d.email_attempts >= 5 then 'failed'
           else 'queued'
         end,
         email_sent_at = case when p_outcome <> 'refused' then clock_timestamp() end,
         email_error = p_error,
         email_updated_at = clock_timestamp()
   where d.notice_key = p_notice_key
     and d.user_id = p_user_id
     and d.email_status = 'sending'
  returning d.email_sent_at into v_sent_at;

  if v_sent_at is not null then
    update private.policy_notices n
       set last_email_at = greatest(n.last_email_at, v_sent_at)
     where n.key = p_notice_key;
  end if;
end;
$$;

-- ── retention ───────────────────────────────────────────────────────────────

create or replace function private.purge_policy_notice_deliveries()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  delete from private.policy_notice_deliveries d
   using private.policy_notices n
   where n.key = d.notice_key and n.completed_at < now() - interval '365 days';
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke execute on function private.queue_policy_notice_emails(text, uuid[]) from public, anon, authenticated, service_role;
revoke execute on function private.deliver_policy_notice(text, uuid[], boolean) from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_accounts_left(text) from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_counts(text) from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_status(text) from public, anon, authenticated, service_role;
revoke execute on function private.send_policy_notice_test(text, uuid) from public, anon, authenticated, service_role;
revoke execute on function private.start_policy_notice(text, text) from public, anon, authenticated, service_role;
revoke execute on function private.set_policy_notice_paused(text, boolean) from public, anon, authenticated, service_role;
revoke execute on function private.retry_policy_notice_failures(text) from public, anon, authenticated, service_role;
revoke execute on function private.give_up_policy_notice_failures(text) from public, anon, authenticated, service_role;
revoke execute on function private.advance_policy_notices(integer) from public, anon, authenticated, service_role;
revoke execute on function private.purge_policy_notice_deliveries() from public, anon, authenticated, service_role;
revoke execute on function public.claim_policy_notice_email(text, uuid) from public, anon, authenticated;
revoke execute on function public.finish_policy_notice_email(text, uuid, text, text) from public, anon, authenticated;
grant execute on function public.claim_policy_notice_email(text, uuid) to service_role;
grant execute on function public.finish_policy_notice_email(text, uuid, text, text) to service_role;

select cron.schedule(
  'advance-policy-notices',
  '* * * * *',
  $$select private.advance_policy_notices()$$
);

select cron.schedule(
  'purge-policy-notice-deliveries',
  '53 4 * * *',
  $$select private.purge_policy_notice_deliveries()$$
);
