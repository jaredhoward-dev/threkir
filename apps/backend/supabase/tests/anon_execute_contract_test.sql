-- The whole-schema contract behind 20270625000001 and 20270626000001: the set
-- of `public` functions an anonymous caller may execute is a closed list, and
-- everything else is withheld in the form that withholds on every image this
-- schema runs on.
--
-- anon_execute_registry_test.sql pins the RULE (with probe functions, against
-- whichever image is running) and the four functions the first migration
-- withheld. This file pins the SET, for the whole schema, so a function added
-- tomorrow without a revoke fails here rather than shipping open.
--
-- ── Reading it on two images ──
-- A fresh `public` function comes up `proacl` NULL — owner + PUBLIC — on a
-- current workstation CLI, and with an explicit {anon, authenticated,
-- service_role} grant on Supabase Cloud and on CI (`supabase/setup-cli` pinned
-- to 2.84.2). decisions.md 799 has the measurement. That gives the two
-- assertions below different strengths, deliberately:
--
--   * (1) reads `has_function_privilege`, which is the literal truth on each
--     image. On CI -- the image prod resembles -- it catches EVERY newly added
--     function that no migration revoked, because such a function arrives
--     anon-granted by name.
--   * (2) reads the ACL SHAPE instead: `proacl` NULL, a PUBLIC entry, or an
--     anon entry. That is what survives a `drop function` + `create function`,
--     which re-issues whichever default the image has, and it is the half that
--     bites on a workstation.
--
-- Both pass on either image. Neither alone is the contract.
--
-- ── Scope ──
-- `public` only: the CLI exposes `public` and `graphql_public` to PostgREST, so
-- a `private` function is unreachable by an anonymous HTTP caller whatever its
-- ACL, and thirteen of them carry a deliberate anon grant because policies on
-- anon-readable tables name them.
--
-- Trigger-returning functions are excluded from (1) and (2) and the exclusion
-- is itself asserted, in (4): no grant makes one callable -- Postgres refuses
-- with 0A000 before privileges are consulted -- so 67 of them still carry the
-- image default and none of it is reachable.
--
-- Extension-owned functions are excluded too. `global_segments_test` installs
-- pgtap `with schema public`, and postgis or pg_trgm could be relocated there
-- by a future stack change; several hundred extension functions arriving with
-- the image default are the extension's business, not this schema's.
--
-- (5) and (6) are the positive control for the second half of 20270626000001,
-- which withheld `authenticated` as well as anon from the cron and job-queue
-- family. Any signed-up account holds the same create-time grant anon does, so
-- on Cloud a logged-in user could drain the queue; and a sweep that revoked
-- EXECUTE from every role would close that while breaking pg_cron's operator
-- hook, which (6) is here to fail on. The over-revoke direction needs no
-- literal registry: 264 pgtap files exercise those functions as
-- `authenticated`, so an over-broad revoke fails in the suite that covers the
-- feature.
--
-- (7) and (8) close the hole (5) cannot. (5) is exactly as complete as the
-- `server_only` fixture, and the fixture is derived from what the repo SAYS —
-- so a new cron routine whose migration simply forgets `authenticated` is in
-- nobody's list and is asserted by nothing. (7) derives its population from
-- `cron.job` instead: a routine pg_cron runs on a schedule is server-only by
-- construction, because cron executes it as `postgres` and needs no grant, and
-- the requirement cannot be removed without unscheduling the job. (8) is (7)'s
-- own control — the same population read a second, independent way — because a
-- name-matching predicate that quietly matched nothing would leave (7) green
-- over an empty set.
--
-- (9) names the anon-callable functions that are not declared read-only. The
-- phone and the web read a 42501 as "signed out"; a function that writes for a
-- signed-in caller, open to anon, answers an ended sign-in with success and
-- changes nothing (decisions § NUM-SRV5). Each name here works the same with
-- or without an account.

begin;

select plan(9);

-- Every `public` non-trigger function an anonymous caller may execute, and the
-- logged-out surface that needs it.
create temporary table anon_callable (fn name, why text);

insert into anon_callable (fn, why) values
  ('app_version_policy',              'an app asks at launch, before any sign-in, whether its build is still supported'),
  ('browse_public_challenges',        'logged-out challenge discovery'),
  ('challenge_leaderboard',           'public challenge board'),
  ('challenge_invite_links_enabled',  'the logged-out join page asks whether invite links are live'),
  ('challenge_invite_preview',        'a follower previews a challenge invite link before signing up'),
  ('clip_route_for_viewer',           'public route page geometry'),
  ('clubless_group_runs_enabled',     'logged-out Near you and Explore decide whether to offer "Post a group run" (issue #1623)'),
  ('clubs_in_bbox',                   'logged-out map discovery'),
  ('confirm_club_verification_email', 'the address at a club''s claimed domain confirms the email proof from a mailed link with no account; the 192-bit single-use token is the capability'),
  ('confirm_safety_contact_by_token', 'a trusted contact confirms from an emailed link with no account'),
  ('discoverable_routes_in_bbox',     'logged-out map discovery'),
  ('event_course_times',             'public event page: course times from one occurrence, under the caller''s own row security (issue #1627)'),
  ('event_distance_m',                'public event page: the event''s distance, or its park course''s when none was given (issue #1627)'),
  ('event_gallery_photos',            'public event page'),
  ('explore_nearest',                 'logged-out map discovery: the empty view''s closest route, race and club event'),
  ('event_next_instance_going_counts','public event page'),
  ('fundraiser_anchor_visible',       'public fundraiser page'),
  ('fundraiser_feed',                 'public fundraiser page'),
  ('fundraiser_totals',               'public fundraiser page'),
  ('get_event_meet_point',            'public event page'),
  ('global_segment_effort_ranks',     'public segment board'),
  ('global_segment_leaderboard',      'public segment board'),
  ('happening_near',                  'logged-out Near you: what is happening around a point, the fallback flag included (issue #1596)'),
  ('heatmap_points_in_bbox',          'logged-out map discovery'),
  ('is_challenge_visible',            'named by two challenge_participants policies `to public`; anon holds SELECT on that table and a policy expression is privilege-checked against the QUERYING role, so withholding turns an anonymous read into 42501'),
  ('is_official',                     'computed field on routes, session_plans and challenges; a logged-out viewer of a public row reads the official badge, and RLS has already admitted the row'),
  ('is_event_visible',                'named by the checkpoint_crossings, event_checkpoints and event_pricing SELECT policies, all `to public`'),
  ('is_public_club_by_id',            'named by the public_routes view'),
  ('is_public_event_by_id',           'named by the public_runs view'),
  ('is_public_route_by_id',           'named by the public_runs view'),
  ('latest_race_pings',               'logged-out spectator tracker'),
  ('race_board_changes',              'logged-out spectator tracker: the runners with a ping since the last read, under the race_pings policy'),
  ('live_overlay_enabled',            'the streamer overlay, an OBS browser source with no session, asks whether the gate is open'),
  ('live_overlay_feed',               'the streamer overlay reads its delayed pings with no session; the token argument is the capability'),
  ('nearby_routes',                   'logged-out route discovery'),
  ('park_course_group_runs',          'the logged-out park and course pages list the upcoming group runs on a course'),
  ('park_month',                      'computed field on parks beside park_season; the course page reads the current month with the season'),
  ('park_season',                     'computed field on parks; the logged-out park and course pages read the current season'),
  ('popular_route_tags',              'logged-out route discovery'),
  ('public_plan_share',               '/share/plan; null while the public_plan_share gate is closed'),
  ('public_events_in_bbox',           'logged-out map discovery: the Explore Events layer (issue #1596)'),
  ('public_plan_share_enabled',       '/share/plan decides whether the gate is open'),
  ('public_profile_by_id',            '/share/profile and the logged-out /live/[id]'),
  ('public_recap_by_id',              '/share/recap'),
  ('public_run_gear',                 'public run page'),
  ('race_listing_photos',             '/share/race page'),
  ('record_share_visit',              'a /share page counts one view in an aggregate bucket; no-op while the share_attribution gate is closed'),
  ('route_conditions_for_viewer',     'public route page'),
  ('route_markers_for_viewer',        'public route page'),
  ('routes_within_box',               'logged-out map discovery'),
  ('run_comment_like_summary',        'public run page'),
  ('run_engagement_counts',           'public run page'),
  ('run_reaction_summary',            'public run page'),
  ('safety_live_pings',               'a safety contact with no account follows an overdue runner from the emailed link; the token argument is the capability'),
  ('safety_live_run',                 'a safety contact with no account follows an overdue runner from the emailed link; the token argument is the capability'),
  ('search_clubs',                    'logged-out search'),
  ('search_public_events',            'logged-out search'),
  ('search_race_listings',            'logged-out search'),
  ('segment_effort_ranks',            'public segment board'),
  ('server_now',                      'the logged-out spectator page counts down to a scheduled GO on the server clock'),
  ('share_attribution_enabled',       'a /share page decides whether to count the view'),
  ('signup_source_enabled',           'a sign-up, made with no session, decides whether to send its first-touch source'),
  ('upcoming_races_in_bbox',          'logged-out map discovery');

-- The routines this repo STATES are withheld from `authenticated` as well as
-- anon — the cron and job-queue family (20270626000001, and
-- cleanup_stale_rate_limits by 20270625000001), the privacy oracles
-- (20270521_001), the derived-cache refreshers, and the secret deleters. Kept
-- for service_role where an operator or an Edge Function invokes it by hand.
-- pg_cron runs its own as `postgres` and needs no grant at all.
--
-- **This list is derived, not hand-kept**, and
-- `apps/backend/scripts/check_server_only_registry.mjs` is what makes that
-- true: it replays every migration and fails the PR when a routine some
-- migration revokes from `authenticated` is missing here, when a row here
-- names a routine no migration revokes, or when `keeps_service_role`
-- disagrees with the grant the migrations state. It was hand-kept until
-- 20270710, and it had drifted — 42 non-trigger `public` routines carried
-- such a revoke and 26 were listed, two of the sixteen missing
-- (`enqueue_safety_overdue_emails`, `sweep_challenge_completions`) sitting in
-- the very cron family this fixture is the positive control for.
--
-- The derivation reads the migration TEXT and the assertions below read the
-- CATALOGUE, which is the whole point: deriving the list from `proacl` would
-- make (5) assert that routines without the privilege do not have the
-- privilege. `keeps_service_role` comes from the same replay rather than from
-- a catalogue reading, because on the CI image every fresh routine arrives
-- with a service_role entry by name and a `true` read off it would say
-- nothing.
create temporary table server_only (fn name, keeps_service_role boolean);

insert into server_only (fn, keeps_service_role) values
  ('_privacy_downsample', false),
  ('achievement_tiers_met', false),
  ('advance_app_attest_counter', true),
  ('app_attest_key', true),
  ('auto_hide_target', false),
  ('award_achievements_for_user', false),
  ('claim_next_job', true),
  ('claim_policy_notice_email', true),
  ('cleanup_account_deletion_receipts', false),
  ('cleanup_deletion_audit_log', true),
  ('cleanup_stale_export_blobs', true),
  ('cleanup_stale_live_run_pings', true),
  ('cleanup_stale_race_pings', true),
  ('cleanup_stale_rate_limits', true),
  ('cleanup_stale_user_coach_usage', true),
  ('clear_device_token', true),
  ('clear_push_subscription', true),
  ('clear_unseen_route_coverage', true),
  ('clip_track_for_user', true),
  ('close_park_courses_for_alerts', true),
  ('club_logo_orphan_paths', true),
  ('club_verifications_due_for_recheck', true),
  ('course_line_survey_source', true),
  ('cron_schedule_status', true),
  ('defer_job', true),
  ('delete_user_integration_secrets', true),
  ('delete_user_provider_secrets', true),
  ('disconnect_deauthorized_athlete', true),
  ('disconnect_integration', true),
  ('dm_image_orphan_paths', true),
  ('drop_parked_integration_tokens', true),
  ('enforce_create_rate_limit', false),
  ('enqueue_course_line_surveys', true),
  ('enqueue_club_logo_orphan_sweep', true),
  ('enqueue_data_export', true),
  ('enqueue_event_reminders', true),
  ('enqueue_export_blob_reap', true),
  ('enqueue_lifecycle_drip', true),
  ('enqueue_park_course_month_notices', true),
  ('enqueue_route_coverage', true),
  ('enqueue_route_photo_orphan_sweep', true),
  ('enqueue_run_climb_backfill', true),
  ('enqueue_run_coverage', true),
  ('enqueue_run_motion_backfill', true),
  ('enqueue_safety_overdue_emails', false),
  ('enqueue_weekly_digests', true),
  ('enqueue_workout_reminders', true),
  ('event_checkout_refused_by_block', true),
  ('event_date_kept_payments', true),
  ('event_date_refund_state', true),
  ('event_occurrence_exists', true),
  ('event_orders_owed_refund', true),
  ('event_place_open', true),
  ('payment_problems', true),
  ('payment_problems_summary', true),
  ('settle_payment_problem', true),
  ('release_coach_turn', true),
  ('start_coach_turn', true),
  ('store_coach_answer', true),
  ('store_coach_question', true),
  ('unmatched_refunds_due', true),
  ('expire_stale_export_jobs', true),
  ('export_connected_app_entries', true),
  ('export_connected_app_food_deletions', true),
  ('export_connected_apps', true),
  ('export_deleted_strava_runs', true),
  ('export_followed_strava_activities', true),
  ('export_former_strava_links', true),
  ('export_held_strava_activities', true),
  ('export_job_counts', true),
  ('export_live_overlay_settings', true),
  ('export_retention_overrun', true),
  ('export_share_link_arrivals', true),
  ('export_share_link_code', true),
  ('export_share_link_visits', true),
  ('export_signup_source', true),
  ('export_withheld_run_hr', true),
  ('find_backlogged_jobs', true),
  ('find_failed_jobs', true),
  ('find_stuck_jobs', true),
  ('finish_job', true),
  ('finish_policy_notice_email', true),
  ('follows_strava_activity', true),
  ('get_apple_refresh_token', true),
  ('insert_strava_run', true),
  ('invoke_club_verification_recheck', true),
  ('invoke_event_refund_sweep', true),
  ('invoke_park_closures_sweep', true),
  ('invoke_race_listings_sweep', true),
  ('jobs_backlog_summary', true),
  ('jobs_failed_summary', true),
  ('jobs_stuck_summary', true),
  ('health_data_consented', true),
  ('link_strava_gear', true),
  ('live_heart_rate_shared', true),
  ('map_match_track_source', true),
  ('mark_run_track_same_samples', true),
  ('mcp_add_gear', true),
  ('mcp_add_water', true),
  ('mcp_badges_and_streaks', true),
  ('mcp_challenges', true),
  ('mcp_correct_added_water', true),
  ('mcp_create_gym_routine', true),
  ('mcp_create_session_plan', true),
  ('mcp_delete_food_entry', true),
  ('mcp_delete_gym_routine', true),
  ('mcp_delete_session_plan', true),
  ('mcp_discard_training_plan_draft', true),
  ('mcp_draft_plan_change', true),
  ('mcp_draft_race_change', true),
  ('mcp_draft_training_plan', true),
  ('mcp_get_goals', true),
  ('mcp_get_saved_meal', true),
  ('mcp_gym_routines', true),
  ('mcp_gym_workouts', true),
  ('mcp_hand_entered_runs', true),
  ('mcp_hidden_run_counts', true),
  ('mcp_link_run_to_route', true),
  ('mcp_list_food_log', true),
  ('mcp_list_gear', true),
  ('mcp_list_saved_meals', true),
  ('mcp_list_saved_routes', true),
  ('mcp_list_run_notes', true),
  ('mcp_change_question', true),
  ('mcp_answer_change_request', true),
  ('mcp_change_request_status', true),
  ('mcp_list_settings', true),
  ('mcp_log_body_weight', true),
  ('mcp_log_food', true),
  ('mcp_log_gym_workout', true),
  ('mcp_log_manual_run', true),
  ('mcp_log_saved_meal', true),
  ('mcp_log_session', true),
  ('mcp_mark_planned_workout', true),
  ('mcp_marked_done_workouts', true),
  ('mcp_nutrition_plan', true),
  ('mcp_nutrition_targets', true),
  ('mcp_pause_training_plan', true),
  ('mcp_personal_records', true),
  ('mcp_plan_workouts', true),
  ('mcp_record_tool_call', true),
  ('mcp_rename_saved_route', true),
  ('mcp_rename_training_plan', true),
  ('mcp_request_gym_workout_delete', true),
  ('mcp_request_gym_workout_edit', true),
  ('mcp_request_plan_end', true),
  ('mcp_request_food_entry_edit', true),
  ('mcp_request_food_entry_delete', true),
  ('mcp_request_run_delete', true),
  ('mcp_request_run_edit', true),
  ('mcp_request_gym_routine_edit', true),
  ('mcp_request_gym_routine_delete', true),
  ('mcp_request_saved_meal_delete', true),
  ('mcp_request_saved_meal_edit', true),
  ('mcp_request_setting_change', true),
  ('mcp_request_water_total', true),
  ('mcp_resume_training_plan', true),
  ('mcp_retire_gear', true),
  ('mcp_run_laps', true),
  ('mcp_run_motion', true),
  ('mcp_save_plan_change', true),
  ('mcp_search_races', true),
  ('mcp_session_plan_usage', true),
  ('mcp_session_workouts', true),
  ('mcp_set_goals', true),
  ('mcp_set_nutrition_plan', true),
  ('mcp_spend_tool_call', true),
  ('mcp_tag_run_gear', true),
  ('mcp_tool_failures_summary', true),
  ('mcp_tool_flags', true),
  ('mcp_training_load', true),
  ('mcp_consent_page', true),
  ('mcp_training_plans', true),
  ('mcp_training_prefs', true),
  ('mcp_undo_gym_workout', true),
  ('mcp_undo_manual_run', true),
  ('mcp_undo_plan_change', true),
  ('mcp_undoable_gym_workouts', true),
  ('mcp_undoable_runs', true),
  ('mcp_update_food_entry', true),
  ('mcp_update_session_plan', true),
  ('mcp_waiting_changes', true),
  ('mcp_water_intake', true),
  ('narrow_trashed_strava_run', true),
  ('notify_data_export_failed', true),
  ('notify_data_export_ready', true),
  ('park_alert_watch_targets', true),
  ('park_nps_sweep_targets', true),
  ('park_usfs_sweep_targets', true),
  ('plan_calendar_feed_events', true),
  ('privacy_aware_route_geom', false),
  ('privacy_aware_start_point', false),
  ('privacy_coarsen_coord', false),
  ('privacy_distance_m', false),
  ('privacy_in_any_zone', false),
  ('prune_sign_in_devices', true),
  ('purge_finished_unmatched_payments', true),
  ('purge_stale_mcp_tool_calls', true),
  ('purge_stale_plan_change_drafts', true),
  ('purge_stale_training_plan_drafts', true),
  ('race_sessions_tick', true),
  ('recompute_event_ranks', false),
  ('record_club_verification_check', true),
  ('record_course_line_survey', true),
  ('record_integration_refresh_refusal', true),
  ('record_map_match_result', true),
  ('record_park_course_attempts', true),
  ('record_park_nps_alerts', true),
  ('record_run_attestation', true),
  ('record_run_climb', true),
  ('record_run_motion', true),
  ('record_run_signal_quality', true),
  ('record_route_coverage', true),
  ('record_segment_match', true),
  ('refresh_club_member_count', false),
  ('refresh_gym_workout_totals', false),
  ('refresh_route_run_count', false),
  ('register_app_attest_key', true),
  ('remove_run_deleted_on_strava', true),
  ('report_strava_deletion', true),
  ('review_run_signal_quality', true),
  ('revoke_unmet_distance_achievements', false),
  ('route_coverage_run_source', true),
  ('route_coverage_runs', true),
  ('route_photo_orphan_paths', true),
  ('run_attestation_source', true),
  ('run_file_erase_paths', true),
  ('runs_track_object_version', true),
  ('segment_backfill_runs', true),
  ('segment_match_run_source', true),
  ('set_apple_refresh_token', true),
  ('set_club_strava_link', true),
  ('settle_park_alert_closures', true),
  ('settle_strava_track', true),
  ('sign_in_browser_class', true),
  ('sign_in_platform_class', true),
  ('strava_links_of_athlete', true),
  ('strava_tracks_owed', true),
  ('submit_park_course_report', true),
  ('sweep_challenge_completions', false),
  ('take_strava_edit', true),
  ('trashed_runs_for_health_erase', true),
  ('try_consume_strava_quota', true);

-- (1) The literal reading. On CI this is the contract in full: a function added
-- without a revoke arrives anon-granted by name and lands here.
select is(
  (select coalesce(string_agg(p.proname, ', ' order by p.proname), '')
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
    where p.prorettype <> 'trigger'::regtype
      and has_function_privilege('anon', p.oid, 'EXECUTE')
      and p.proname not in (select fn from anon_callable)
      and not exists (select 1 from pg_depend d
                       where d.classid = 'pg_proc'::regclass and d.objid = p.oid
                         and d.deptype = 'e')),
  '',
  'no public function outside the anon_callable list is executable by anon'
);

-- (2) The ACL shape, which is what a drop-and-recreate restores and what a
-- `revoke ... from anon` alone leaves behind on a workstation.
select is(
  (select coalesce(string_agg(p.proname || ' (' || coalesce(p.proacl::text, 'proacl is null') || ')', ', ' order by p.proname), '')
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
    where p.prorettype <> 'trigger'::regtype
      and p.proname not in (select fn from anon_callable)
      and not exists (select 1 from pg_depend d
                       where d.classid = 'pg_proc'::regclass and d.objid = p.oid
                         and d.deptype = 'e')
      and (p.proacl is null
           or exists (select 1 from aclexplode(p.proacl) a
                       where a.privilege_type = 'EXECUTE'
                         and (a.grantee = 0 or a.grantee = 'anon'::regrole)))),
  '',
  'no public function outside the list carries a PUBLIC or anon EXECUTE entry'
);

-- (3) The positive control for (1) and (2): revoking anon from everything
-- would satisfy both while 42501-ing every logged-out page in the app.
select is(
  (select coalesce(string_agg(w.fn, ', ' order by w.fn), '')
     from anon_callable w
     join pg_proc p on p.proname = w.fn
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
    where not has_function_privilege('anon', p.oid, 'EXECUTE')),
  '',
  'every function on the anon_callable list is still executable by anon'
);

-- (4) Why (1) and (2) may skip trigger-returning functions: Postgres refuses
-- the call before privileges are consulted, so the 67 that still carry the
-- image default are unreachable even by the role that holds EXECUTE on them.
-- `clubs_member_count_trigger` is one of those 67, asserted as anon.
set local role anon;
select throws_ok(
  $$select clubs_member_count_trigger()$$,
  '0A000',
  null,
  'a trigger function anon HOLDS execute on is still not callable directly'
);
reset role;

-- (5) The half of 20270626000001 that is not about anon at all.
select is(
  (select coalesce(string_agg(s.fn, ', ' order by s.fn), '')
     from server_only s
     join pg_proc p on p.proname = s.fn
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
    where has_function_privilege('authenticated', p.oid, 'EXECUTE')),
  '',
  'no cron or job-queue function is executable by a signed-in account'
);

-- (6) And the control on (5): service_role keeps the operator hook.
select is(
  (select coalesce(string_agg(s.fn, ', ' order by s.fn), '')
     from server_only s
     join pg_proc p on p.proname = s.fn
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
    where s.keeps_service_role
      and not has_function_privilege('service_role', p.oid, 'EXECUTE')),
  '',
  'each server-only function service_role was kept for is still executable by it'
);


-- (7) Every `public` routine pg_cron runs on a schedule is withheld from BOTH
-- client roles. Derived from `cron.job`, which is neither the fixture above nor
-- the ACL being graded: a migration that schedules a routine and forgets the
-- revoke lands here, and the only way to make the requirement go away is to
-- stop scheduling the job.
select is(
  (select coalesce(string_agg(p.proname || ' (' || r.role || ')', ', ' order by p.proname, r.role), '')
     from pg_proc p
     join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
     cross join (values ('anon'::name), ('authenticated'::name)) r(role)
    where p.prorettype <> 'trigger'::regtype
      and exists (select 1 from cron.job j
                   where j.command ~ ('\m' || p.proname || '\M\s*\('))
      and has_function_privilege(r.role, p.oid, 'EXECUTE')),
  '',
  'no scheduled function is executable by anon or by a signed-in account');

-- (8) The control on (7). Its predicate walks every `public` routine name
-- against every cron command; if that ever matched nothing — a regex flavour
-- change, an empty `cron.job` on some image — (7) would pass over an empty set
-- and report a contract it never checked. This reads the same population from
-- the other end, per JOB rather than per routine: every scheduled command of
-- the form `select <fn>()` naming a `public` routine must be one (7) found.
-- The captured name is lowercased and this reader is case-insensitive where
-- (7)'s `~` is not, deliberately: a command written `SELECT ENQUEUE_...()`
-- names a routine (7) silently skips, and a control that skipped it too would
-- agree with (7) about a function neither of them had looked at.
select is(
  (select coalesce(string_agg(c.fn, ', ' order by c.fn), '')
     from cron.job j
     cross join lateral (select lower((regexp_match(j.command, '^\s*select\s+(?:public\.)?([a-z_0-9]+)\s*\(', 'i'))[1]) as fn) c
    where c.fn is not null
      and exists (select 1 from pg_proc p
                   join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
                  where p.proname = c.fn and p.prorettype <> 'trigger'::regtype)
      and not exists (select 1 from pg_proc p
                       join pg_namespace n on n.oid = p.pronamespace and n.nspname = 'public'
                      where p.proname = c.fn
                        and p.prorettype <> 'trigger'::regtype
                        and exists (select 1 from cron.job k
                                     where k.command ~ ('\m' || p.proname || '\M\s*\(')))),
  '',
  'and the scheduled set (7) reads is the same one the schedule itself names');

select is(
  (select string_agg(p.proname, ', ' order by p.proname)
     from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.prorettype <> 'trigger'::regtype
      and p.provolatile = 'v'
      and has_function_privilege('anon', p.oid, 'EXECUTE')
      and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')),
  'confirm_club_verification_email, confirm_safety_contact_by_token, is_challenge_visible, record_share_visit',
  'the only anon-callable functions that may write are two that act on a mailed token and the share page counter; is_challenge_visible only reads');

select * from finish();
rollback;
