-- A policy change notice leaves out the accounts that already agreed to the new
-- wording (issue #1684 P0.2, decisions § 3757).
--
-- A connector switch can be on for accounts created from a UTC day
-- (feature_flags.new_accounts_from, decisions § 3755). The notice's email says
-- nothing starts sooner than 30 days after it, which is untrue for them, and
-- they agreed to the wording at sign-up. The notice went to every account
-- created up to the moment it started.
--
-- private.policy_notices gains `new_accounts_from`, read by the same rule as
-- the switch's: an account created at or after 00:00 UTC that day gets neither
-- the inbox row nor the email. `new_accounts_included` records the other
-- choice, that nobody is left out.
--
--   * private.start_policy_notice takes one of the two and refuses to start
--     with neither or both; a CHECK holds the same for any other writer. The
--     day must be the earliest one a connector switch (mcp_*) is on from: an
--     earlier day would leave out people who were never told, for good. The old
--     two-argument call still resolves, and is refused.
--   * A trigger keeps the choice, and the start time, as they were once started.
--   * private.policy_notice_accounts_left applies the day, so the batches, the
--     progress and the completion all follow it. The counts gain `left_out`.
--   * A test still reaches the account it is sent to, whenever that was made.
--
-- NOTHING IS SENT OR STARTED BY THIS FILE.
--
-- Locks: ADD COLUMN with a constant default is catalogue-only; the CHECKs scan
-- a table of one row per notice.

alter table private.policy_notices
  add column new_accounts_from date,
  add column new_accounts_included boolean not null default false;

-- A notice started before this file left nobody out.
update private.policy_notices set new_accounts_included = true where started_at is not null;

alter table private.policy_notices
  add constraint policy_notices_one_audience
    check (new_accounts_from is null or not new_accounts_included),
  add constraint policy_notices_started_with_audience
    check (started_at is null or new_accounts_from is not null or new_accounts_included);

comment on column private.policy_notices.new_accounts_from is
  'Accounts created at or after 00:00 UTC on this day are left out of the notice: they agreed to the new wording at sign-up. Set by private.start_policy_notice and fixed from then on (decisions § 3757).';
comment on column private.policy_notices.new_accounts_included is
  'True when the operator chose to leave no account out, so new_accounts_from is null (decisions § 3757).';

create function private.keep_policy_notice_audience()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'policy notice: % has started, so who it goes to cannot change', old.key using errcode = '55000';
end;
$$;

create trigger policy_notices_keep_audience
  before update on private.policy_notices
  for each row
  when (
    old.started_at is not null
    and (new.started_at, new.new_accounts_from, new.new_accounts_included)
        is distinct from (old.started_at, old.new_accounts_from, old.new_accounts_included)
  )
  execute function private.keep_policy_notice_audience();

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
     and (n.new_accounts_from is null or u.created_at is null
          or u.created_at < n.new_accounts_from::timestamp at time zone 'UTC')
   where n.key = p_key
     and n.started_at is not null
     and not exists (
       select 1 from private.policy_notice_deliveries d
        where d.notice_key = n.key and d.user_id = u.id
     );
$$;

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
    'gave_up', count(*) filter (where d.email_status = 'gave_up'),
    'left_out', (
      select count(*)
        from private.policy_notices n
        join auth.users u
          on u.deleted_at is null
         and u.created_at <= n.started_at
         and u.created_at >= n.new_accounts_from::timestamp at time zone 'UTC'
       where n.key = p_key
         and not exists (
           select 1 from private.policy_notice_deliveries x
            where x.notice_key = n.key and x.user_id = u.id
         ))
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
    'new_accounts_from', v_notice.new_accounts_from,
    'new_accounts_included', v_notice.new_accounts_included,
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

drop function private.start_policy_notice(text, text);

create function private.start_policy_notice(
  p_key text,
  p_signoff text,
  p_new_accounts_from date default null,
  p_include_new_accounts boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_notice private.policy_notices;
  v_first_day date;
begin
  select * into v_notice from private.policy_notices n where n.key = p_key for update;
  if not found then
    raise exception 'policy notice: no notice is called %', p_key using errcode = '22023';
  end if;
  if v_notice.started_at is null then
    if p_signoff is null or p_signoff !~ '^https://github\.com/[^[:space:]]+$' or length(p_signoff) > 320 then
      raise exception 'policy notice: % needs the link to its sign-off', p_key using errcode = '22023';
    end if;
    if p_include_new_accounts is null
       or (p_new_accounts_from is not null) = p_include_new_accounts then
      raise exception 'policy notice: % needs the day from which new accounts are left out, or p_include_new_accounts => true to leave nobody out, and not both', p_key
        using errcode = '22023';
    end if;
    if not isfinite(coalesce(p_new_accounts_from, current_date)) then
      raise exception 'policy notice: % needs a real day, not %', p_key, p_new_accounts_from using errcode = '22023';
    end if;
    select min(f.new_accounts_from) into v_first_day from private.feature_flags f where f.name like 'mcp\_%';
    if p_new_accounts_from is distinct from v_first_day and p_new_accounts_from is not null then
      raise exception 'policy notice: % cannot leave out accounts from %: the first connector switch on for new accounts is on from %',
        p_key, p_new_accounts_from, coalesce(v_first_day::text, 'no day') using errcode = '22023';
    end if;
    if not exists (
      select 1 from private.policy_notice_deliveries d
       where d.notice_key = p_key and d.is_test and d.email_status = 'sent'
    ) then
      raise exception 'policy notice: % has no test email that was sent', p_key using errcode = '55000';
    end if;
    update private.policy_notices n
       set started_at = clock_timestamp(), signoff = p_signoff,
           new_accounts_from = p_new_accounts_from, new_accounts_included = p_include_new_accounts
     where n.key = p_key;
  end if;
  return private.policy_notice_status(p_key);
end;
$$;

comment on function private.start_policy_notice(text, text, date, boolean) is
  'Starts a tested policy change notice. Takes the day from which new accounts are left out, or p_include_new_accounts => true for none; refused without one of them. A started notice only reports its status (decisions § 3204, § 3757).';

revoke execute on function private.keep_policy_notice_audience() from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_accounts_left(text) from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_counts(text) from public, anon, authenticated, service_role;
revoke execute on function private.policy_notice_status(text) from public, anon, authenticated, service_role;
revoke execute on function private.start_policy_notice(text, text, date, boolean) from public, anon, authenticated, service_role;
