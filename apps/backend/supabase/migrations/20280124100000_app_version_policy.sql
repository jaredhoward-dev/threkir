-- The app version policy (issue #1556, decisions § 2874): per platform, the
-- oldest store build that may still be used and the build the app recommends.
-- The mobile app reads it on launch and on a resume after a long background:
-- below the minimum it shows a blocking "update required" page (never while a
-- run is recording), below the recommended version a dismissible prompt.
--
--   * private.app_version_policy          - one row per platform. Both versions
--     are nullable: no row, or a null, means no floor / no prompt.
--   * private.apply_app_version_policy    - the release's prod config sync
--     writes the committed values from apps/backend/ops/prod_config.json
--     (section `app_versions`) through it, reporting created / updated /
--     unchanged. Service role only.
--   * public.app_version_policy(platform) - the read. Signed-out callers need
--     it (an old build must be told before anyone signs in), so anon may
--     execute it. It returns the two versions and nothing else.
--
-- The read is fail-open on the client: an error, an empty answer or a value
-- it cannot parse never blocks. Only a successful read naming a minimum above
-- the installed version does.
--
-- Locks (docs/backend/migration_locks.md): one new table and new functions.
-- Nothing existing is altered.

create table private.app_version_policy (
  platform text primary key check (platform in ('android', 'ios')),
  minimum_version text check (minimum_version ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,2}$'),
  recommended_version text check (recommended_version ~ '^[0-9]{1,6}(\.[0-9]{1,6}){0,2}$'),
  updated_at timestamptz not null default now()
);

comment on table private.app_version_policy is
  'Per platform, the oldest store build that may still be used (minimum_version) and the build the app '
  'recommends (recommended_version); null means no floor / no prompt. Written only by '
  'private.apply_app_version_policy from apps/backend/ops/prod_config.json, read through '
  'public.app_version_policy (decisions § 2874).';

alter table private.app_version_policy enable row level security;
revoke all on table private.app_version_policy from public, anon, authenticated, service_role;

create function private.app_version_parts(p_version text)
returns integer[]
language sql
immutable
parallel safe
set search_path = ''
as $$
  select array[
    split_part(p_version, '.', 1),
    coalesce(nullif(split_part(p_version, '.', 2), ''), '0'),
    coalesce(nullif(split_part(p_version, '.', 3), ''), '0')
  ]::integer[];
$$;

comment on function private.app_version_parts(text) is
  'Splits a major[.minor[.patch]] version into three integers, a missing part reading 0, so two versions '
  'compare as arrays (decisions § 2874).';

revoke execute on function private.app_version_parts(text) from public, anon, authenticated;
grant execute on function private.app_version_parts(text) to service_role;

create function private.apply_app_version_policy(p_platform text, p_minimum text, p_recommended text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_current private.app_version_policy%rowtype;
  c_version constant text := '^[0-9]{1,6}(\.[0-9]{1,6}){0,2}$';
begin
  if p_platform is null or p_platform not in ('android', 'ios') then
    raise exception 'apply_app_version_policy: % is not a platform (android, ios)', p_platform using errcode = '22023';
  end if;
  if p_minimum is not null and p_minimum !~ c_version then
    raise exception 'apply_app_version_policy: minimum % for % is not a version like 1.37.0', p_minimum, p_platform
      using errcode = '22023';
  end if;
  if p_recommended is not null and p_recommended !~ c_version then
    raise exception 'apply_app_version_policy: recommended % for % is not a version like 1.37.0', p_recommended, p_platform
      using errcode = '22023';
  end if;
  if p_minimum is not null and p_recommended is not null
     and private.app_version_parts(p_recommended) < private.app_version_parts(p_minimum) then
    raise exception 'apply_app_version_policy: recommended % is below minimum % for %', p_recommended, p_minimum, p_platform
      using errcode = '22023';
  end if;

  select * into v_current from private.app_version_policy p where p.platform = p_platform for update;
  if not found then
    insert into private.app_version_policy (platform, minimum_version, recommended_version)
    values (p_platform, p_minimum, p_recommended);
    return 'created';
  end if;
  if v_current.minimum_version is not distinct from p_minimum
     and v_current.recommended_version is not distinct from p_recommended then
    return 'unchanged';
  end if;
  update private.app_version_policy
     set minimum_version = p_minimum, recommended_version = p_recommended, updated_at = now()
   where platform = p_platform;
  return 'updated';
end;
$$;

comment on function private.apply_app_version_policy(text, text, text) is
  'Sets one platform''s minimum and recommended app versions to the committed values and reports created / '
  'updated / unchanged; refuses a malformed version or a recommended version below the minimum. Service role '
  'only; the release''s prod config sync calls it (decisions § 2874).';

revoke execute on function private.apply_app_version_policy(text, text, text) from public, anon, authenticated;
grant execute on function private.apply_app_version_policy(text, text, text) to service_role;

create function public.app_version_policy(p_platform text)
returns table (minimum_version text, recommended_version text)
language sql
stable
security definer
set search_path = ''
as $$
  select p.minimum_version, p.recommended_version
    from private.app_version_policy p
   where p.platform = p_platform;
$$;

comment on function public.app_version_policy(text) is
  'The minimum and recommended app versions for one platform (android, ios); no row when none is set. '
  'Readable signed out so an old build can be told to update before anyone signs in (decisions § 2874).';

revoke execute on function public.app_version_policy(text) from public, anon;
grant execute on function public.app_version_policy(text) to anon, authenticated, service_role;
