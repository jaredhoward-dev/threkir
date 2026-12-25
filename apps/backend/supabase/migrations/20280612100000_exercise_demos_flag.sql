-- Exercise demonstrations: the switch (issue #1692, decisions § 3292,
-- docs/features/exercise_demos.md).
--
-- The figures and how-to text ship inside the web and phone apps. They stay
-- hidden behind the `exercise_demos` row of private.feature_flags, which no
-- migration writes, so production is off until prod_config.json turns it on:
-- for testers first, then for everyone once a qualified person has checked
-- the form of each movement. public.exercise_demos_enabled() is the clients'
-- reader; it asks private.feature_flag_on_for, so the testers state works.
-- Signed-in callers only: the session player is the one surface that asks.
--
-- Lock (docs/backend/migration_locks.md): function DDL, REVOKE and GRANT
-- only; no table is touched.

create or replace function private.exercise_demos_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.feature_flag_on_for('exercise_demos', auth.uid());
$$;

revoke execute on function private.exercise_demos_enabled() from public, anon, authenticated, service_role;

create or replace function public.exercise_demos_enabled()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.exercise_demos_enabled();
$$;

revoke execute on function public.exercise_demos_enabled() from public, anon;
grant execute on function public.exercise_demos_enabled() to authenticated, service_role;

comment on function public.exercise_demos_enabled() is
  'Whether the caller sees exercise demonstrations and how-to text in the '
  'session player (issue #1692). Reads the exercise_demos row of '
  'private.feature_flags; absent is off.';
