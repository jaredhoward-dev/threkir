-- Pins the index behind the results walk (migration 20280724100000,
-- decisions § 3511): `where event_id = $1 and instance_start = $2 order by id`,
-- a page at a time. Asserted by key columns in order, with no expression and no
-- predicate, so a rename survives but a reordered, partial or missing index
-- fails. Also pins the two unique constraints the upserts name.

begin;

select plan(3);

create or replace function pg_temp.has_key_index(tbl text, cols text[], uniq boolean)
returns boolean language sql stable as $fn$
  select exists (
    select 1
    from pg_index ix
    join pg_class t on t.oid = ix.indrelid
    join pg_class i on i.oid = ix.indexrelid
    join pg_am am on am.oid = i.relam
    where t.relnamespace = 'public'::regnamespace
      and t.relname = tbl
      and am.amname = 'btree'
      and ix.indisvalid
      and ix.indisunique = uniq
      and ix.indpred is null
      and ix.indexprs is null
      and ix.indnkeyatts = cardinality(cols)
      and (
        select array_agg(a.attname::text order by k.ord)
        from unnest(ix.indkey::int2[]) with ordinality as k(attnum, ord)
        join pg_attribute a on a.attrelid = t.oid and a.attnum = k.attnum
        where k.ord <= ix.indnkeyatts
      ) = cols
      and not exists (
        select 1 from unnest(ix.indoption::int2[]) as o(opt) where o.opt <> 0
      )
  );
$fn$;

select ok(
  pg_temp.has_key_index('event_results', array['event_id', 'instance_start', 'id'], false),
  'event_results has a plain btree on (event_id, instance_start, id), all asc nulls last'
);

select ok(
  pg_temp.has_key_index('event_results', array['event_id', 'instance_start', 'user_id'], true),
  'one result per account and occurrence is still a unique index'
);

select ok(
  pg_temp.has_key_index('event_results', array['event_id', 'instance_start', 'bib'], true),
  'one result per bib and occurrence is still a unique index'
);

select * from finish();

rollback;
