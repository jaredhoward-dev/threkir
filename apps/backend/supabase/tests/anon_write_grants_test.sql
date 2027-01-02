-- A visitor may write no table (20280903100000, decisions § 3760).
--
-- With the grant in place and no policy for `anon`, an UPDATE or DELETE sent
-- after a sign-in has ended matches no row and answers success, so an app says
-- it saved. Without the grant the server refuses it with 42501.
--
-- A table a visitor really must write goes in `allowed` with the reason. An RPC
-- or an Edge Function is nearly always the better door.

begin;

select plan(13);

create temp table allowed (rel text not null, priv text not null, reason text not null) on commit drop;

create temp view held as
  select c.relname::text as rel, x.privilege_type as priv
    from pg_class c, aclexplode(c.relacl) x
   where c.relnamespace = to_regnamespace('public')
     and c.relkind in ('r', 'p', 'v', 'm', 'f')
     and (x.grantee = 0 or pg_get_userbyid(x.grantee) = 'anon')
     and x.privilege_type in ('INSERT', 'UPDATE', 'DELETE', 'TRUNCATE')
  union
  select c.relname::text, x.privilege_type
    from pg_class c
    join pg_attribute a on a.attrelid = c.oid and a.attnum > 0 and not a.attisdropped,
         aclexplode(a.attacl) x
   where c.relnamespace = to_regnamespace('public')
     and (x.grantee = 0 or pg_get_userbyid(x.grantee) = 'anon')
     and x.privilege_type in ('INSERT', 'UPDATE');

select is(
  (select coalesce(string_agg(h.rel || ' ' || h.priv, ', ' order by h.rel, h.priv), '')
     from held h
    where not exists (select 1 from allowed a where a.rel = h.rel and a.priv = h.priv)),
  '',
  'anon holds no write privilege on a public table, view or column outside the allow-list'
);

select is(
  (select coalesce(string_agg(a.rel || ' ' || a.priv, ', ' order by a.rel, a.priv), '')
     from allowed a
    where not exists (select 1 from held h where h.rel = a.rel and h.priv = a.priv)),
  '',
  'every allow-list entry is a privilege anon still holds'
);

create table public.anon_write_probe (id int primary key);
create view public.anon_write_probe_view as select id from public.anon_write_probe;

select ok(
  not has_table_privilege('anon', 'public.anon_write_probe', 'INSERT, UPDATE, DELETE, TRUNCATE'),
  'a new table gives anon no write privilege'
);
select ok(
  not has_table_privilege('anon', 'public.anon_write_probe_view', 'INSERT, UPDATE, DELETE, TRUNCATE'),
  'nor does a new view'
);

select ok(
  has_table_privilege('authenticated', 'public.runs', 'INSERT')
  and has_table_privilege('authenticated', 'public.runs', 'UPDATE')
  and has_table_privilege('authenticated', 'public.runs', 'DELETE'),
  'a signed-in runner still writes runs'
);

insert into auth.users (id, email)
values ('00000000-0000-0000-0000-00000003760a', 'anon-write-grants@test.local');
insert into user_profiles (id, display_name)
values ('00000000-0000-0000-0000-00000003760a', 'Before')
on conflict (id) do update set display_name = excluded.display_name;

set local role anon;
set local "request.jwt.claims" = '{"role":"anon"}';

-- The message tells the grant's refusal from a policy's, which is 42501 too.
select throws_ok(
  $$ update runs set distance_m = 1 $$,
  '42501', 'permission denied for table runs',
  'a visitor''s UPDATE is refused, not answered with no rows'
);
select throws_ok(
  $$ delete from runs $$,
  '42501', 'permission denied for table runs',
  'a visitor''s DELETE is refused'
);
select throws_ok(
  $$ insert into runs (user_id, started_at, duration_s, distance_m, source)
     values ('00000000-0000-0000-0000-00000003760a', now(), 1, 1, 'app') $$,
  '42501', 'permission denied for table runs',
  'a visitor''s INSERT is refused at the grant'
);
select throws_ok(
  $$ truncate live_run_pings $$,
  '42501', 'permission denied for table live_run_pings',
  'a visitor''s TRUNCATE, which no policy covers, is refused'
);
select throws_ok(
  $$ update user_profiles set display_name = 'After' where id = '00000000-0000-0000-0000-00000003760a' $$,
  '42501', 'permission denied for table user_profiles',
  'a write to a table with column grants is refused too'
);
select lives_ok(
  $$ select id from public_runs limit 1 $$,
  'a visitor still reads the public runs view'
);
select lives_ok(
  $$ select id, name from clubs limit 1 $$,
  'and a table read through column grants'
);

set local role authenticated;
set local "request.jwt.claims" = '{"sub":"00000000-0000-0000-0000-00000003760a","role":"authenticated"}';
update user_profiles set display_name = 'After' where id = '00000000-0000-0000-0000-00000003760a';
reset role;

select is(
  (select display_name from user_profiles where id = '00000000-0000-0000-0000-00000003760a'),
  'After',
  'the same change signed in is saved'
);

select * from finish();
rollback;
