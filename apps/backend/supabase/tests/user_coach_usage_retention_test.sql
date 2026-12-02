-- Pins F9: user_coach_usage has a retention purge
-- (cleanup_stale_user_coach_usage, 20261215_001).
--
-- Seed a stale bucket (older than the 7-day cutoff) and a fresh one, run
-- the cleanup, and assert only the stale bucket is dropped — and that the
-- rolling-24h cap RPC still reads the fresh bucket. Runs as superuser.

begin;

select plan(3);

-- An account of the suite's own: the seed runner is shared, so other data may
-- already hold buckets for it.
insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
values ('00000000-0000-0000-0000-0000c0a5e001', 'authenticated', 'authenticated',
        'coach-usage-retention@coach.local', '', now(), now());

insert into user_coach_usage (user_id, usage_date, message_count)
values
  ('00000000-0000-0000-0000-0000c0a5e001', (now() - interval '10 days')::date, 5),
  ('00000000-0000-0000-0000-0000c0a5e001', current_date, 1);

-- The purge sweeps every account's buckets, so its return counts any other
-- data's stale buckets too: hold it to the rows it removed, and read this
-- account's buckets.
create temp table usage_purge as
select count(*)::int as before_all, null::integer as returned from user_coach_usage;
update usage_purge set returned = cleanup_stale_user_coach_usage();

select is(
  (select returned from usage_purge),
  (select before_all - (select count(*)::int from user_coach_usage) from usage_purge),
  'cleanup_stale_user_coach_usage returns the number of buckets it purged'
);
select is(
  (select count(*)::int from user_coach_usage
     where user_id = '00000000-0000-0000-0000-0000c0a5e001'),
  1,
  'the fresh bucket survives the sweep'
);
-- The rolling-24h cap still sees today's bucket after the purge. The cap
-- RPC is SECURITY DEFINER with a service_role / self guard, so set the
-- service_role claim before calling it.
set local "request.jwt.claims" = '{"role":"service_role"}';
select is(
  (select get_coach_usage('00000000-0000-0000-0000-0000c0a5e001')),
  1,
  'the cap RPC still reads today''s bucket after a purge'
);

select * from finish();
rollback;
