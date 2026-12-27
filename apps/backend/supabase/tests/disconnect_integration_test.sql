-- disconnect_integration: the runner's Disconnect ends the link it was asked
-- for and never one connected since. drop_parked_integration_tokens: a refused
-- connect never takes a live link's tokens (decisions § 3397).

begin;

select plan(29);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-00000000d10' || n)::uuid, 'authenticated', 'authenticated',
       'disconnect' || n || '@test.local', '', now(), now()
  from generate_series(1, 3) n;

create function pg_temp.runner(p_n int) returns uuid
language sql immutable as $$ select ('00000000-0000-0000-0000-00000000d10' || p_n)::uuid $$;

create function pg_temp.connect(p_n int, p_stored_at timestamptz) returns void
language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_integration_tokens(pg_temp.runner(p_n), 'strava', 'acc-' || p_n, 'ref-' || p_n, now() + interval '6 hours');
  update integrations
     set external_id = '88000' || p_n,
         disconnected_at = null,
         disconnected_reason = null,
         revoke_unconfirmed_at = null,
         sync_cursor = 'page-2',
         updated_at = p_stored_at
   where user_id = pg_temp.runner(p_n) and provider = 'strava';
end;
$$;

create function pg_temp.state(p_n int) returns text
language sql as $$
  select concat_ws(' ',
           case when i.disconnected_at is null then 'live' else i.disconnected_reason end,
           (select count(*) from vault.secrets s
             where s.name in (format('integration_access_%s_strava', i.user_id),
                              format('integration_refresh_%s_strava', i.user_id))),
           coalesce(i.sync_cursor, '-'),
           case when i.revoke_unconfirmed_at is null then '-' else 'unconfirmed' end)
    from integrations i
   where i.user_id = pg_temp.runner(p_n) and i.provider = 'strava'
$$;

create function pg_temp.disconnect(p_n int, p_seen timestamptz, p_revoke text default 'ok') returns text
language sql as $$ select disconnect_integration(pg_temp.runner(p_n), 'strava', p_seen, p_revoke) $$;

select pg_temp.connect(1, '2026-12-01 10:00:00.123456+00');
select pg_temp.connect(2, '2026-12-01 10:00:00+00');

-- The link the runner saw.
select is(pg_temp.disconnect(1, '2026-12-01 10:00:00.123456+00'), 'disconnected', 'the link that was read is ended');
select is(pg_temp.state(1), 'user_initiated 0 - -', 'its tokens are gone, the row is stamped and the cursor cleared');
select is(
  (select row(access_token_secret_id, refresh_token_secret_id, token_expiry)::text from integrations
    where user_id = pg_temp.runner(1) and provider = 'strava'),
  '(,,)', 'the row holds no token reference');
select is(
  (select updated_at from integrations where user_id = pg_temp.runner(1) and provider = 'strava'),
  '2026-12-01 10:00:00.123456+00'::timestamptz, 'updated_at still says when tokens were last stored');
select is(
  (select external_id from integrations where user_id = pg_temp.runner(1) and provider = 'strava'),
  '880001', 'the athlete stays on the kept row');
select is(pg_temp.state(2), 'live 2 page-2 -', 'another runner''s link is untouched');

-- The unconfirmed revoke (decisions § 3380).
select pg_temp.connect(1, '2026-12-01 11:00:00+00');
select is(pg_temp.disconnect(1, '2026-12-01 11:00:00+00', 'failed'), 'disconnected', 'an unconfirmed revoke still ends the link');
select is(pg_temp.state(1), 'user_initiated 0 - unconfirmed', 'and is kept on it');
select is(pg_temp.disconnect(1, '2026-12-01 11:00:00+00', 'skipped'), 'disconnected', 'a second Disconnect is harmless');
select is(pg_temp.state(1), 'user_initiated 0 - unconfirmed', 'and leaves the earlier answer alone');
select is(pg_temp.disconnect(1, '2026-12-01 11:00:00+00', 'ok'), 'disconnected', 'a confirmed one');
select is(pg_temp.state(1), 'user_initiated 0 - -', 'clears it');

-- A connect since the read.
select pg_temp.connect(1, '2026-12-01 12:00:00+00');
select is(pg_temp.disconnect(1, '2026-12-01 11:00:00+00', 'failed'), 'newer', 'a link connected since is not the one asked about');
select is(pg_temp.state(1), 'live 2 page-2 -', 'and nothing is written to it');
select is(pg_temp.disconnect(1, null), 'newer', 'nor when no link was there to read');
select is(pg_temp.state(1), 'live 2 page-2 -', 'and nothing is written then either');

-- The deauthorization event our own revoke causes can land first.
select is(
  (select string_agg(outcome, ',') from disconnect_deauthorized_athlete('strava', '880002',
     extract(epoch from '2026-12-01 11:00:00+00'::timestamptz)::bigint)),
  'disconnected', 'fixture: the event ends the link');
select is(pg_temp.disconnect(2, '2026-12-01 10:00:00+00'), 'disconnected', 'the Disconnect that caused it still lands');
select is(pg_temp.state(2), 'user_initiated 0 - -', 'and the end is the runner''s');

select is(pg_temp.disconnect(3, null), 'none', 'a runner with no link has nothing to end');
select throws_ok(
  $$ select pg_temp.disconnect(1, '2026-12-01 12:00:00+00', 'maybe') $$, '22023', null, 'an unknown revoke outcome is refused');

-- A refused connect's clean-up.
select is(drop_parked_integration_tokens(pg_temp.runner(1), 'strava'), false, 'a live link keeps its tokens');
select is(pg_temp.state(1), 'live 2 page-2 -', 'and is untouched');
update integrations set disconnected_at = now() where user_id = pg_temp.runner(1) and provider = 'strava';
select is(drop_parked_integration_tokens(pg_temp.runner(1), 'strava'), true, 'one that is not live loses them');
select is(
  (select count(*)::int from vault.secrets where name like format('integration_%%_%s_strava', pg_temp.runner(1))),
  0, 'from Vault too');

-- Nobody but the service role, and the runner's own notice.
select ok(
  not has_function_privilege('authenticated', 'public.disconnect_integration(uuid, text, timestamptz, text)', 'execute')
  and not has_function_privilege('anon', 'public.disconnect_integration(uuid, text, timestamptz, text)', 'execute')
  and not has_function_privilege('authenticated', 'public.drop_parked_integration_tokens(uuid, text)', 'execute')
  and not has_function_privilege('anon', 'public.drop_parked_integration_tokens(uuid, text)', 'execute'),
  'no client role may call either');

select set_config('request.jwt.claims', format('{"sub":"%s","role":"authenticated"}', pg_temp.runner(1)), true);
set local role authenticated;
update integrations set end_dismissed_for = disconnected_at where provider = 'strava';
reset role;
select is(
  (select end_dismissed_for = disconnected_at from integrations where user_id = pg_temp.runner(1) and provider = 'strava'),
  true, 'the runner may close the notice of their own end');
select is(
  (select end_dismissed_for from integrations where user_id = pg_temp.runner(2) and provider = 'strava'),
  null, 'and not another runner''s');
update integrations set disconnected_at = now() + interval '1 day' where user_id = pg_temp.runner(1) and provider = 'strava';
select is(
  (select end_dismissed_for = disconnected_at from integrations where user_id = pg_temp.runner(1) and provider = 'strava'),
  false, 'a later end is told again');

select * from finish();
rollback;
