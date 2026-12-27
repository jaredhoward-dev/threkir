-- disconnect_deauthorized_athlete: a Strava deauthorization cuts the link it
-- was about and never one the runner has made since (decisions § 3183).

begin;

select plan(32);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-00000000de0' || n)::uuid, 'authenticated', 'authenticated',
       'deauth' || n || '@test.local', '', now(), now()
  from generate_series(1, 6) n;

-- One live link per user, to athlete 99000n, with its tokens in Vault.
create function pg_temp.connect(p_n int, p_stored_after interval) returns void
language plpgsql as $$
declare
  v_user uuid := ('00000000-0000-0000-0000-00000000de0' || p_n)::uuid;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  perform set_integration_tokens(v_user, 'strava', 'acc-' || p_n, 'ref-' || p_n, now() + interval '6 hours');
  update integrations
     set external_id = '99000' || p_n,
         disconnected_at = null,
         disconnected_reason = null,
         sync_cursor = 'page-2',
         updated_at = to_timestamp(1790000000) + p_stored_after
   where user_id = v_user and provider = 'strava';
end;
$$;

create function pg_temp.state(p_n int) returns text
language sql as $$
  select concat_ws(' ',
           case when i.disconnected_at is null then 'live' else i.disconnected_reason end,
           (select count(*) from vault.secrets s
             where s.name in (format('integration_access_%s_strava', i.user_id),
                              format('integration_refresh_%s_strava', i.user_id))),
           coalesce(i.sync_cursor, '-'))
    from integrations i
   where i.user_id = ('00000000-0000-0000-0000-00000000de0' || p_n)::uuid and i.provider = 'strava'
$$;

create function pg_temp.outcomes(p_n int, p_refused_at timestamptz default null) returns text
language sql as $$
  select string_agg(outcome, ',')
    from disconnect_deauthorized_athlete('strava', '99000' || p_n, 1790000000,
           case when p_refused_at is not null then ('00000000-0000-0000-0000-00000000de0' || p_n)::uuid end,
           p_refused_at)
$$;

select pg_temp.connect(1, interval '-1 hour');
select pg_temp.connect(2, interval '1 hour');
select pg_temp.connect(3, interval '30 seconds');
select pg_temp.connect(4, interval '-1 hour');
select pg_temp.connect(5, interval '2 minutes');
select pg_temp.connect(6, interval '-2 minutes');

-- Tokens older than the event.
select is(pg_temp.outcomes(1), 'disconnected', 'tokens stored before the event are cut');
select is(pg_temp.state(1), 'athlete_deauthorized 0 -', 'the Vault rows are gone, the row is stamped and the cursor cleared');
select is(
  (select row(access_token_secret_id, refresh_token_secret_id, token_expiry)::text from integrations
    where user_id = '00000000-0000-0000-0000-00000000de01' and provider = 'strava'),
  '(,,)', 'the row holds no token reference');
select is(
  (select updated_at from integrations
    where user_id = '00000000-0000-0000-0000-00000000de01' and provider = 'strava'),
  to_timestamp(1790000000) - interval '1 hour', 'updated_at still says when tokens were last stored');
select is(pg_temp.state(4), 'live 2 page-2', 'another athlete''s link is untouched');
select is(pg_temp.outcomes(1), null, 'a redelivered event finds no live link');

-- The runner connects again, and the same event arrives once more.
select pg_temp.connect(1, interval '3 minutes');
select is(pg_temp.outcomes(1), 'kept', 'a redelivered event keeps the new link');
select is(pg_temp.state(1), 'live 2 page-2', 'and its tokens');

-- Tokens newer than the event.
select is(pg_temp.outcomes(2), 'kept', 'tokens stored after the event are kept');
select is(pg_temp.state(2), 'live 2 page-2', 'and nothing is written');
select is(pg_temp.outcomes(2, to_timestamp(1790000000) + interval '1 hour'), 'kept',
  'a refusal does not cut a link newer than the event');

-- Too close to call.
select is(pg_temp.outcomes(3), 'undecided', 'tokens stored about when the event happened are undecided');
select is(pg_temp.state(3), 'live 2 page-2', 'an undecided link is untouched');
select is(
  (select xmax::text from integrations
    where user_id = '00000000-0000-0000-0000-00000000de03' and provider = 'strava'),
  (pg_current_xact_id()::text::bigint % 4294967296)::text,
  'the link was locked before it was judged');
select is(pg_temp.outcomes(5), 'undecided', 'exactly two minutes after is undecided');
select is(pg_temp.outcomes(6), 'undecided', 'exactly two minutes before is undecided');

select is(pg_temp.outcomes(3, to_timestamp(1790000000) + interval '29 seconds'), 'undecided',
  'a refusal of tokens replaced since does not cut the link');
select is(
  (select string_agg(outcome, ',') from disconnect_deauthorized_athlete('strava', '990003', 1790000000,
     '00000000-0000-0000-0000-00000000de04', to_timestamp(1790000000) + interval '30 seconds')),
  'undecided', 'nor does a refusal of another runner''s tokens');
select is(pg_temp.state(3), 'live 2 page-2', 'the link is still whole');
select is(pg_temp.outcomes(3, to_timestamp(1790000000) + interval '30 seconds'), 'disconnected',
  'a refusal of the tokens it still holds cuts it');
select is(pg_temp.state(3), 'athlete_deauthorized 0 -', 'tokens and stamp together');

-- A link an older receiver left without tokens and without a stamp.
select delete_user_provider_secrets('00000000-0000-0000-0000-00000000de04', 'strava');
select is(pg_temp.outcomes(4), 'disconnected', 'a teardown left half done is finished');

-- A Disconnect whose revoke went unconfirmed (decisions § 3380): the event says
-- the runner has since removed the app, unless the grant is newer than it.
create function pg_temp.unconfirmed(p_n int, p_stored_after interval) returns void
language sql as $$
  select pg_temp.connect(p_n, p_stored_after);
  update integrations
     set disconnected_at = now(), disconnected_reason = 'user_initiated', revoke_unconfirmed_at = now()
   where user_id = ('00000000-0000-0000-0000-00000000de0' || p_n)::uuid and provider = 'strava';
$$;
create function pg_temp.notice(p_n int) returns text
language sql as $$
  select disconnected_reason || case when revoke_unconfirmed_at is null then ' settled' else ' unconfirmed' end
    from integrations
   where user_id = ('00000000-0000-0000-0000-00000000de0' || p_n)::uuid and provider = 'strava'
$$;
select pg_temp.unconfirmed(4, interval '-30 seconds');
select pg_temp.unconfirmed(5, interval '-1 hour');
select pg_temp.unconfirmed(6, interval '1 second');
select is(pg_temp.outcomes(4), null, 'a disconnected link is not returned');
select is(pg_temp.notice(4), 'user_initiated settled', 'its unconfirmed revoke is settled and its reason kept');
select is(pg_temp.notice(5), 'user_initiated unconfirmed', 'another athlete''s is not');
select is(pg_temp.outcomes(6), null, 'nor is a link to a newer grant returned');
select is(pg_temp.notice(6), 'user_initiated unconfirmed', 'whose revoke the event says nothing about');
select is(
  (select updated_at from integrations
    where user_id = '00000000-0000-0000-0000-00000000de04' and provider = 'strava'),
  to_timestamp(1790000000) - interval '30 seconds', 'settling a revoke leaves when tokens were last stored');

select throws_ok(
  $$ select * from disconnect_deauthorized_athlete('strava', '990002', null) $$,
  '22023', null, 'an event without a time is refused');

-- The connect and the older teardown take the same lock first.
select ok(
  strpos(p.prosrc, 'for update') between 1 and strpos(p.prosrc, 'vault.'),
  p.proname || ' locks the row before it touches Vault')
  from pg_proc p
 where p.oid in ('public.set_integration_tokens(uuid,text,text,text,timestamptz)'::regprocedure,
                 'public.delete_user_provider_secrets(uuid,text)'::regprocedure)
 order by p.proname;

select is(
  (select array_agg(r order by r) from unnest(array['anon', 'authenticated', 'service_role']) r
    where has_function_privilege(r,
      'public.disconnect_deauthorized_athlete(text,text,bigint,uuid,timestamptz)', 'execute')),
  array['service_role'], 'only the service role may call it');

select * from finish();
rollback;
