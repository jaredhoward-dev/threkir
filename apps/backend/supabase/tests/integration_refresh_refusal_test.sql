-- record_integration_refresh_refusal: a refused token refresh ends or backs off
-- the link only while it still holds the refused token, and storing tokens
-- clears the back-off (decisions § 3366).

begin;

select plan(31);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-00000000fe0' || n)::uuid, 'authenticated', 'authenticated',
       'refusal' || n || '@test.local', '', now(), now()
  from generate_series(1, 3) n;

select set_config('request.jwt.claims', '{"role":"service_role"}', true);

create function pg_temp.connect(p_n int, p_token text) returns void
language sql as $$
  select set_integration_tokens(('00000000-0000-0000-0000-00000000fe0' || p_n)::uuid, 'strava',
    'acc', p_token, now() + interval '30 minutes');
  update integrations
     set disconnected_at = null, disconnected_reason = null, updated_at = to_timestamp(1790000000)
   where user_id = ('00000000-0000-0000-0000-00000000fe0' || p_n)::uuid and provider = 'strava';
$$;

create function pg_temp.refuse(p_token text, p_ends boolean) returns boolean
language sql as $$
  select record_integration_refresh_refusal('00000000-0000-0000-0000-00000000fe01', 'strava', p_token, p_ends)
$$;

create function pg_temp.state(p_n int) returns text
language sql as $$
  select concat_ws(' ',
           case when disconnected_at is null then 'live' else disconnected_reason end,
           case when refresh_refused_at is null then 'due' else 'backed off' end)
    from integrations
   where user_id = ('00000000-0000-0000-0000-00000000fe0' || p_n)::uuid and provider = 'strava'
$$;

select pg_temp.connect(1, 'ref-1');
select pg_temp.connect(2, 'ref-1');

-- A refusal of a token replaced since.
select is(pg_temp.refuse('ref-0', true), false, 'a refusal of a replaced token is not recorded');
select is(pg_temp.state(1), 'live due', 'and the link stays live');
select is(pg_temp.refuse('ref-0', false), false, 'nor does it back the link off');
select is(pg_temp.state(1), 'live due', 'the link is still due');
select is(
  (select xmax::text from integrations
    where user_id = '00000000-0000-0000-0000-00000000fe01' and provider = 'strava'),
  (pg_current_xact_id()::text::bigint % 4294967296)::text,
  'the link was locked before it was judged');

-- A kept refusal.
select is(pg_temp.refuse('ref-1', false), true, 'a refusal of the stored token is recorded');
select is(pg_temp.state(1), 'live backed off', 'the link is kept and backed off');
select is(
  (select updated_at from integrations
    where user_id = '00000000-0000-0000-0000-00000000fe01' and provider = 'strava'),
  to_timestamp(1790000000), 'updated_at still says when tokens were last stored');
select is(pg_temp.state(2), 'live due', 'another runner''s link is untouched');

-- Storing tokens clears it.
select is(
  set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe01', 'strava', 'ref-0', 'acc-x', 'ref-x', now()),
  false, 'a refresh that lost its race stores nothing');
select is(pg_temp.state(1), 'live backed off', 'and clears nothing');
select is(
  set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe01', 'strava', 'ref-1', 'acc-2', 'ref-2',
    now() + interval '6 hours'),
  true, 'a refresh that worked stores its tokens');
select is(pg_temp.state(1), 'live due', 'and clears the back-off');

-- A dead grant, then a new connect.
select pg_temp.refuse('ref-2', false);
select is(pg_temp.refuse('ref-2', true), true, 'a refusal of the grant is recorded');
select is(pg_temp.state(1), 'invalid_grant backed off', 'and ends the link');
select is(pg_temp.refuse('ref-2', true), false, 'a link already ended is not ended again');
select pg_temp.connect(1, 'ref-3');
select is(pg_temp.state(1), 'live due', 'a new connect clears the back-off');

-- The refusal arrives before the refresh that won stores its pair.
select is(pg_temp.refuse('ref-3', true), true, 'a refusal ahead of the winning store ends the link');
select is(
  set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe01', 'strava', 'ref-0', 'acc-x', 'ref-x', now()),
  false, 'a refresh of some other token stores nothing');
select is(pg_temp.state(1), 'invalid_grant due', 'and the link stays ended');
select is(
  set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe01', 'strava', 'ref-3', 'acc-4', 'ref-4',
    now() + interval '6 hours'),
  true, 'the winning refresh stores its pair');
select is(pg_temp.state(1), 'live due', 'and the link is live again');
select is(
  (select refresh_token from get_integration_tokens('00000000-0000-0000-0000-00000000fe01', 'strava')),
  'ref-4', 'with the new pair');

-- An end for any other reason stands.
create function pg_temp.store_on_ended(p_reason text) returns text
language plpgsql as $$
begin
  perform pg_temp.connect(1, 'ref-5');
  update integrations set disconnected_at = now(), disconnected_reason = p_reason
   where user_id = '00000000-0000-0000-0000-00000000fe01' and provider = 'strava';
  perform set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe01', 'strava', 'ref-5', 'acc-6', 'ref-6',
    now() + interval '6 hours');
  return (select coalesce(disconnected_reason, 'none') || case when disconnected_at is null then ' live' else ' ended' end
            from integrations
           where user_id = '00000000-0000-0000-0000-00000000fe01' and provider = 'strava');
end;
$$;

select is(pg_temp.store_on_ended(reason), coalesce(reason, 'none') || ' ended',
          'a stored pair does not undo an end for ' || coalesce(reason, 'no stated reason'))
  from unnest(array['user_initiated', 'athlete_deauthorized', null]) reason;

-- Another account connected the athlete while this link was ended.
create unique index if not exists integrations_live_external_id_uniq
  on integrations (provider, external_id)
  where disconnected_at is null and external_id is not null;
select pg_temp.connect(3, 'ref-7');
update integrations set external_id = '990077'
 where user_id = '00000000-0000-0000-0000-00000000fe03' and provider = 'strava';
select record_integration_refresh_refusal('00000000-0000-0000-0000-00000000fe03', 'strava', 'ref-7', true);
update integrations set external_id = '990077'
 where user_id = '00000000-0000-0000-0000-00000000fe02' and provider = 'strava';
select is(
  set_integration_tokens_cas('00000000-0000-0000-0000-00000000fe03', 'strava', 'ref-7', 'acc-8', 'ref-8',
    now() + interval '6 hours'),
  true, 'the pair is stored although another account holds the athlete');
select is(pg_temp.state(3), 'invalid_grant due', 'the older link stays ended');
select is(
  (select refresh_token from get_integration_tokens('00000000-0000-0000-0000-00000000fe03', 'strava')),
  'ref-8', 'and its tokens are the new pair, so nothing asks Strava with the old one');

select throws_ok(
  $$ select pg_temp.refuse(null, true) $$, '22023', null, 'a call without the refused token is an error');

select is(
  (select array_agg(r order by r) from unnest(array['anon', 'authenticated', 'service_role']) r
    where has_function_privilege(r,
      'public.record_integration_refresh_refusal(uuid,text,text,boolean)', 'execute')),
  array['service_role'], 'only the service role may call it');

select * from finish();
rollback;
