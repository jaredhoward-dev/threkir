-- Pins the claim of 20280629130000 (decisions § 3423): with more runners
-- importing than one turn lists, every one of them still gets turns.
--
-- The rows are plain jobs moved into the bulk lane with an owner each: the
-- column has no foreign key, and the claim reads nothing else of a runner.
-- The owners are md5 values, so they are spread over the id space the way
-- account ids are, and the turn starts are fixed by the sequence, so the
-- number of claims it takes is the same on every run (500).

begin;
select plan(5);

delete from jobs;

create temp table owned (id bigint primary key, owner uuid);
create temp table claimed (n int, id bigint);

insert into jobs (kind, payload, scheduled_at)
select 'photo_process', '{}'::jsonb, now() - interval '1 hour'
  from generate_series(1, 70 * 30);
update jobs j
   set lane = 2, owner = md5('importer ' || (1 + o.rn % 70))::uuid
  from (select id, row_number() over (order by id) as rn from jobs) o
 where o.id = j.id;
insert into owned select id, owner from jobs;

select is((select count(distinct owner)::int from owned), 70,
  'seventy runners have imports queued, thirty jobs each');

select setval('private.job_bulk_turn', 1);
do $$
begin
  for i in 1..600 loop
    insert into claimed select i, c.id from claim_next_job('w') c;
  end loop;
end;
$$;

select is((select count(distinct id)::int from claimed), 600,
  'every claim returns a job, and no job twice');
select is(
  (select count(distinct o.owner)::int from claimed c join owned o on o.id = c.id),
  70, 'all seventy were served before any one of them ran out');
select is(
  (select count(*)::int from jobs j where j.status = 'running' and j.owner is not null),
  0, 'and no claimed job carries its runner');

-- Six runners leave, so one turn lists everyone left and the rotation is
-- strict again.
delete from jobs
 where status = 'queued'
   and owner in (select distinct owner from owned order by owner limit 6);
truncate claimed;
do $$
begin
  for i in 1..64 loop
    insert into claimed select i, c.id from claim_next_job('w') c;
  end loop;
end;
$$;
select is(
  (select count(distinct o.owner)::int from claimed c join owned o on o.id = c.id),
  64, 'with sixty-four runners, sixty-four turns serve each of them once');

select * from finish();
rollback;
