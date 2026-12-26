-- integrations.revoke_unconfirmed_at (decisions § 3380): the runner reads and
-- clears the notice on their own disconnected link, and nobody else can.

begin;

select plan(6);

insert into auth.users (id, aud, role, email, encrypted_password, created_at, updated_at)
select ('00000000-0000-0000-0000-00000000fd0' || n)::uuid, 'authenticated', 'authenticated',
       'revoke' || n || '@test.local', '', now(), now()
  from generate_series(1, 2) n;

insert into integrations (user_id, provider, external_id, disconnected_at, disconnected_reason, revoke_unconfirmed_at)
values ('00000000-0000-0000-0000-00000000fd01', 'strava', '990101', now(), 'user_initiated', now());

create function pg_temp.told() returns boolean
language sql as $$
  select revoke_unconfirmed_at is null from integrations
   where user_id = '00000000-0000-0000-0000-00000000fd01' and provider = 'strava'
$$;

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-00000000fd02","role":"authenticated"}';
select is_empty(
  $$ select 1 from integrations where revoke_unconfirmed_at is not null $$,
  'another runner does not see the notice');
update integrations set revoke_unconfirmed_at = null
 where user_id = '00000000-0000-0000-0000-00000000fd01';
reset role;
select is(pg_temp.told(), false, 'and cannot clear it');

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-00000000fd01","role":"authenticated"}';
select is(pg_temp.told(), false, 'the runner reads their own');
select lives_ok(
  $$ update integrations set revoke_unconfirmed_at = null
      where user_id = '00000000-0000-0000-0000-00000000fd01' and provider = 'strava' $$,
  'and may clear it');
reset role;
select is(pg_temp.told(), true, 'once cleared it is gone');
select is(
  (select disconnected_reason from integrations
    where user_id = '00000000-0000-0000-0000-00000000fd01' and provider = 'strava'),
  'user_initiated', 'and the link stays disconnected');

select * from finish();
rollback;
