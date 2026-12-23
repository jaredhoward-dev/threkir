-- Mark the Strava runs saved before the indoor rule as indoor (issue #1638,
-- decisions § 3197).
--
-- Since decisions § 3149 every Strava path marks a run `metadata.indoor` when
-- Strava names it a virtual run, when the linked account's `trainer` flag is
-- set, or when the archive's own file says treadmill. Runs stored before that
-- kept a belt or virtual-course distance that still feeds the fitness
-- estimate. This marks the ones whose row still carries the evidence:
--   * `metadata.strava_activity_type` is a virtual run, in any of Strava's
--     languages (the archive's csv cell, or the linked account's type);
--   * `metadata.import_provenance` is `trainer`, which the linked-account
--     importers wrote from Strava's `trainer` flag.
--
-- Left alone, and counted:
--   * a row whose `indoor` key is already there with another answer;
--   * a row with neither a Strava type nor a provenance recorded.
-- Not findable at all: an archive run whose file said treadmill under a plain
-- "Run" type (the file is not kept), and a trainer run Strava also flagged or
-- that was typed in, whose provenance says `flagged` or `manual` instead.
--
-- Nothing here runs by itself. The function counts by default and writes only
-- with p_apply => true, at most p_limit rows a call; `remaining` says whether
-- to call it again. A marked row is what an import today would have stored,
-- so a second call finds nothing left to mark.
--
-- No cache is keyed on `indoor`: bests, totals and badges read the same rows
-- before and after. Only the key is added; the rest of the bag is kept.
--
-- Locks (docs/backend/migration_locks.md): new functions only. A live call
-- row-locks at most p_limit runs until its transaction ends and skips rows
-- another writer holds.

create or replace function private.strava_virtual_run(p_raw text)
returns boolean
language sql
immutable
set search_path = pg_catalog
as $$
  select regexp_replace(lower(coalesce(p_raw, '')), '[[:space:]\-_./()''’・\u00a0\u200b]', '', 'g') in (
    'carreravirtual', 'corridavirtual', 'corsavirtuale', 'courseàpiedvirtuelle', 'larivirtual',
    'virtualrun', 'virtuelehardloopsessie', 'virtuellerlauf', 'виртуальныйзабег', 'バーチャルラン',
    '模拟跑步', '虛擬跑步活動'
  );
$$;
revoke execute on function private.strava_virtual_run(text) from public, anon, authenticated;

create or replace function private.mark_stored_strava_runs_indoor(
  p_apply boolean default false,
  p_limit integer default 500
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_result jsonb;
  v_marked integer;
begin
  select jsonb_build_object(
    'dry_run', not p_apply,
    'runs', count(*) filter (where e.evidence is not null and not e.answered),
    'runners', count(distinct r.user_id) filter (where e.evidence is not null and not e.answered),
    'by_evidence', jsonb_build_object(
      'virtual_run', count(*) filter (where e.evidence = 'virtual_run' and not e.answered),
      'trainer', count(*) filter (where e.evidence = 'trainer' and not e.answered)
    ),
    'left_with_another_answer', count(*) filter (
      where e.evidence is not null and e.answered and e.meta -> 'indoor' is distinct from 'true'::jsonb
    ),
    'left_with_nothing_recorded', count(*) filter (
      where not e.answered
        and not e.meta ? 'strava_activity_type'
        and not e.meta ? 'import_provenance'
    )
  ) into v_result
  from runs r
  cross join lateral (
    select m.meta,
           m.meta ? 'indoor' as answered,
           case
             when private.strava_virtual_run(m.meta ->> 'strava_activity_type') then 'virtual_run'
             when m.meta ->> 'import_provenance' = 'trainer' then 'trainer'
           end as evidence
      from (select coalesce(r.metadata, '{}'::jsonb) as meta) m
  ) e
  where r.source = 'strava';

  if not p_apply then
    return v_result;
  end if;

  with picked as (
    select r.id
      from runs r
     where r.source = 'strava'
       and not r.metadata ? 'indoor'
       and (
         private.strava_virtual_run(r.metadata ->> 'strava_activity_type')
         or r.metadata ->> 'import_provenance' = 'trainer'
       )
     order by r.id
     limit greatest(coalesce(p_limit, 0), 0)
       for update of r skip locked
  ), marked as (
    update runs r
       set metadata = r.metadata || '{"indoor": true}'::jsonb
      from picked p
     where r.id = p.id
    returning 1
  )
  select count(*) into v_marked from marked;

  return v_result || jsonb_build_object(
    'marked', v_marked,
    'remaining', (v_result ->> 'runs')::integer - v_marked
  );
end;
$$;
revoke execute on function private.mark_stored_strava_runs_indoor(boolean, integer) from public, anon, authenticated;
