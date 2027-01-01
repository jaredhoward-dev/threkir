-- Withdrawing health-data consent also clears the heart-rate targets kept
-- inside plan_adjustments.changes (issue #1753, decisions § 3688).
--
-- An adjustment records each session as it was, heart-rate targets included,
-- in `restore`, so that Keep the original week can put it back. The withdrawal
-- nulled the targets on plan_workouts and left that copy, which the runner's
-- export and the plan's coach could still read.
--
--   * private.without_adjustment_hr(changes) is the same array with both
--     targets null in every `restore`; the rest of a change is untouched, so
--     the week can still be put back.
--   * private.erase_consent_gated_values, which the RPC and the transition
--     trigger both run, applies it to the runner's own rows. It locks their
--     plans first, as apply_plan_adjustment and revert_plan_adjustment do, so
--     an adjustment being recorded in another session is committed before the
--     clearing reads the table, and a revert cannot deadlock with it. A
--     heart-rate edit holds its workout and then waits for the plan
--     (private.check_plan_workout_hr_target), the other way round, so the two
--     can deadlock. No order suits both, so the clearing releases its locks
--     and goes again: a withdrawal is never the one that fails.
--   * private.erase_values_held_without_consent applies it to every runner
--     without consent.
--   * The backfill clears what earlier withdrawals left.
--
-- Lock: functions, and row locks on the plan_adjustments rows of runners
-- without consent that still hold a target (at most one row per plan and
-- occurrence, not a high-volume table, docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function private.without_adjustment_hr(p_changes jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select jsonb_agg(
           case when num_nonnulls(c.value -> 'restore' ->> 'target_hr_min_bpm',
                                  c.value -> 'restore' ->> 'target_hr_max_bpm') > 0
             then jsonb_set(c.value, '{restore}', (c.value -> 'restore')
                    || '{"target_hr_min_bpm": null, "target_hr_max_bpm": null}'::jsonb)
             else c.value end
           order by c.ordinality)
  from jsonb_array_elements(p_changes) with ordinality c;
$$;

revoke execute on function private.without_adjustment_hr(jsonb) from public, anon, authenticated;
grant execute on function private.without_adjustment_hr(jsonb) to service_role;

-- From 20280220100000_session_plan_checkin.sql, plus the adjustments.
create or replace function private.erase_consent_gated_values(p_user_id uuid)
returns void
language plpgsql
security definer
set search_path = public, private
as $$
declare
  v_keys text[] := private.health_consent_pref_keys();
  v_tries integer := 0;
begin
  if p_user_id is null then
    return;
  end if;
  -- `date_of_birth` stays: the column is the child-safety age record, not an
  -- Art 9 value (§ 721). Its health-use mirror is in v_keys.
  update public.user_profiles
     set height_cm = null, gender = null
   where id = p_user_id
     and (height_cm is not null or gender is not null);

  delete from public.body_metrics where user_id = p_user_id;

  loop
    begin
      perform 1 from public.training_plans tp
       where tp.user_id = p_user_id
       order by tp.id
       for no key update;

      update public.plan_workouts pw
         set target_hr_min_bpm = null, target_hr_max_bpm = null
        from public.plan_weeks pwk
        join public.training_plans tp on tp.id = pwk.plan_id
       where pw.week_id = pwk.id
         and tp.user_id = p_user_id
         and (pw.target_hr_min_bpm is not null or pw.target_hr_max_bpm is not null);

      update public.plan_adjustments pa
         set changes = private.without_adjustment_hr(pa.changes)
       where pa.user_id = p_user_id
         and pa.changes is distinct from private.without_adjustment_hr(pa.changes);
      exit;
    exception when deadlock_detected then
      v_tries := v_tries + 1;
      if v_tries >= 5 then
        raise;
      end if;
    end;
  end loop;

  update public.user_settings
     set prefs = prefs - v_keys
   where user_id = p_user_id
     and prefs ?| v_keys;

  update public.gym_workouts
     set metadata = metadata - 'session_checkin',
         last_modified_at = greatest(now(), last_modified_at + interval '1 microsecond')
   where user_id = p_user_id
     and metadata ? 'session_checkin';
end;
$$;

revoke execute on function private.erase_consent_gated_values(uuid) from public, anon, authenticated;
grant execute on function private.erase_consent_gated_values(uuid) to service_role;

-- From 20271231002547_health_values_need_consent.sql, plus the adjustments.
create or replace function private.erase_values_held_without_consent()
returns void
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
begin
  update user_profiles
     set height_cm = null, gender = null
   where health_data_consent_at is null
     and (height_cm is not null or gender is not null);

  delete from body_metrics b
   where not exists (
     select 1 from user_profiles p
      where p.id = b.user_id and p.health_data_consent_at is not null
   );

  update plan_workouts pw
     set target_hr_min_bpm = null, target_hr_max_bpm = null
    from plan_weeks pwk
    join training_plans tp on tp.id = pwk.plan_id
   where pw.week_id = pwk.id
     and (pw.target_hr_min_bpm is not null or pw.target_hr_max_bpm is not null)
     and not exists (
       select 1 from user_profiles p
        where p.id = tp.user_id and p.health_data_consent_at is not null
     );

  update plan_adjustments pa
     set changes = private.without_adjustment_hr(pa.changes)
   where pa.changes is distinct from private.without_adjustment_hr(pa.changes)
     and not exists (
       select 1 from user_profiles p
        where p.id = pa.user_id and p.health_data_consent_at is not null
     );
end;
$$;

revoke execute on function private.erase_values_held_without_consent() from public, anon, authenticated;

update public.plan_adjustments pa
   set changes = private.without_adjustment_hr(pa.changes)
 where pa.changes is distinct from private.without_adjustment_hr(pa.changes)
   and not exists (
     select 1 from public.user_profiles p
      where p.id = pa.user_id and p.health_data_consent_at is not null
   );
