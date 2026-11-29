-- One live account per external athlete (decisions § 2622).
--
-- `integrations` was unique on (user_id, provider) only, so two accounts could
-- each connect the same Strava athlete. `strava-webhook` then looked the owner
-- up with `.single()` on (provider, external_id), which errors on two rows, and
-- every activity event for that athlete was dropped for both accounts.
--
-- 1. `integrations_live_external_id_uniq`: a partial unique index on
--    (provider, external_id) over LIVE rows (`disconnected_at is null`, the
--    column's documented meaning since 20261004_001) that carry an external
--    id. A disconnected row keeps its history and may share the athlete with
--    the account that holds it now; that is the reconnect-elsewhere path.
--    `strava-import` refuses the second link with `strava_already_linked`
--    before it writes, and maps this index's 23505 to the same code for two
--    connects that race.
--
-- 2. Rows already duplicated in production are not touched here. A unique
--    index build fails on a duplicate, which would fail the release, and which
--    account keeps an athlete is a decision about two people's data, not
--    something `db push` should make on apply (apps/backend/CLAUDE.md, "ships
--    the function, never the call"). So the build runs only when no live
--    duplicate exists, and otherwise this file warns and builds nothing: the
--    app-side refusal still holds the line for new links, and the webhook
--    already tolerates several live holders (it picks the most recently
--    updated one and logs `strava_duplicate_athlete_link`).
--
-- 3. `private.resolve_duplicate_athlete_links(p_apply)` is the operator's
--    tool for (2). Dry run by default: it lists every live row in a duplicated
--    group with `keep` (the most recently updated row, the one the webhook
--    already routes to) or `disconnect`. With `p_apply => true` it stamps each
--    `disconnect` row `disconnected_at = now()`, reason `duplicate_athlete`,
--    drops its Vault tokens through `delete_user_provider_secrets`, then builds
--    the index. Nothing is deleted: the row stays, so the runner sees "Strava
--    disconnected" and the export still lists it. No Strava deauthorization is
--    made: a deauthorize revokes the athlete's grant to this app as a whole,
--    which would cut the kept account off too. Revoked from every API role;
--    nothing in the database calls it.
--
-- Lock profile: `integrations` is small (one row per user per provider) and
-- not on the high-volume list. The build takes SHARE (writers wait for the
-- scan, readers do not) and nothing stronger is taken on the table in this
-- file (docs/backend/migration_locks.md § Index builds). The explicit SHARE
-- lock before the duplicate check makes the check and the build see the same
-- rows; it is the same lock the build takes.

create or replace function private.resolve_duplicate_athlete_links(p_apply boolean default false)
returns table (
  integration_id uuid,
  user_id        uuid,
  provider       text,
  external_id    text,
  action         text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_apply then
    lock table public.integrations in share row exclusive mode;
  end if;

  return query
  with live as (
    select i.id, i.user_id, i.provider, i.external_id,
           row_number() over (
             partition by i.provider, i.external_id
             order by i.updated_at desc nulls last, i.created_at desc nulls last, i.id
           ) as rn,
           count(*) over (partition by i.provider, i.external_id) as holders
      from public.integrations i
     where i.disconnected_at is null
       and i.external_id is not null
  )
  select l.id, l.user_id, l.provider, l.external_id,
         case when l.rn = 1 then 'keep' else 'disconnect' end
    from live l
   where l.holders > 1
   order by l.provider, l.external_id, l.rn;

  if not p_apply then
    return;
  end if;

  perform public.delete_user_provider_secrets(d.user_id, d.provider)
     from (
       select i.user_id, i.provider,
              row_number() over (
                partition by i.provider, i.external_id
                order by i.updated_at desc nulls last, i.created_at desc nulls last, i.id
              ) as rn
         from public.integrations i
        where i.disconnected_at is null
          and i.external_id is not null
     ) d
    where d.rn > 1;

  update public.integrations i
     set disconnected_at = now(),
         disconnected_reason = 'duplicate_athlete',
         sync_cursor = null
    from (
      select x.id,
             row_number() over (
               partition by x.provider, x.external_id
               order by x.updated_at desc nulls last, x.created_at desc nulls last, x.id
             ) as rn
        from public.integrations x
       where x.disconnected_at is null
         and x.external_id is not null
    ) d
   where i.id = d.id
     and d.rn > 1;

  execute 'create unique index if not exists integrations_live_external_id_uniq '
       || 'on public.integrations (provider, external_id) '
       || 'where disconnected_at is null and external_id is not null';
end;
$$;

comment on function private.resolve_duplicate_athlete_links(boolean) is
  'Lists live integrations rows that share (provider, external_id), the most '
  'recently updated marked keep and the rest disconnect. p_apply => true stamps '
  'the disconnect rows disconnected (reason duplicate_athlete), drops their Vault '
  'tokens and builds integrations_live_external_id_uniq. Operator-only; decisions § 2622.';

revoke execute on function private.resolve_duplicate_athlete_links(boolean)
  from public, anon, authenticated, service_role;

do $$
begin
  lock table public.integrations in share mode;
  if exists (
    select 1
      from public.integrations
     where disconnected_at is null
       and external_id is not null
     group by provider, external_id
    having count(*) > 1
  ) then
    raise warning 'integrations_live_external_id_uniq not built: live rows share an external athlete. '
      'Review select * from private.resolve_duplicate_athlete_links(); then apply it (decisions § 2622).';
  else
    execute 'create unique index if not exists integrations_live_external_id_uniq '
         || 'on public.integrations (provider, external_id) '
         || 'where disconnected_at is null and external_id is not null';
  end if;
end;
$$;
