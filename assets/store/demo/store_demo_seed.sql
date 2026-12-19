-- The store-screenshot demo account, loaded into the LOCAL Supabase stack the
-- store-screenshots workflow starts. Never applied anywhere else.
--
-- What it holds is what the capture photographs: an active half-marathon plan
-- whose window puts today in week 6 with the race six weeks out, a tempo on
-- today whatever weekday the capture runs, and one coach conversation on that
-- plan. The runs are not here; the capture writes them into the device's run
-- store, because a run's track is a file in Storage that SQL cannot seed
-- (seed.sql § 3). No session is ticked off by hand: the app pushes a run for
-- every past session, and the server's run-to-workout matcher links each one
-- (decisions § 2079), as it does for a real runner. A hand tick on top of a
-- run would count that session twice in the week's distance.
--
-- Separate from seed.sql's runner@test.com on purpose: that account carries
-- the owner's name and years of fixture rows other suites assert on, and a
-- store listing must show neither.
--
-- The plan id and the account's email and password are mirrored in
-- apps/mobile_android/integration_test/store/demo_data.dart; change them
-- together. Every date is relative to current_date, so a capture on any day
-- shows the same mid-plan picture. Re-running the file replaces the account's
-- plan and thread rather than adding a second copy.

BEGIN;

INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change_token_current,
  email_change, phone, phone_change, phone_change_token, reauthentication_token,
  is_sso_user, is_anonymous,
  raw_app_meta_data, raw_user_meta_data
) VALUES (
  '00000000-0000-0000-0000-000000000000',
  '5d000000-0000-4000-8000-000000000001',
  'authenticated', 'authenticated',
  'store-demo@threkir.test',
  extensions.crypt('storedemo', extensions.gen_salt('bf')),
  now(), now(), now(),
  '', '', '', '',
  '', NULL, '', '', '',
  false, false,
  '{"provider":"email","providers":["email"]}',
  '{"email_verified":true}'
) ON CONFLICT (id) DO NOTHING;

INSERT INTO auth.identities (
  id, provider_id, user_id, identity_data, provider, last_sign_in_at, created_at, updated_at
) VALUES (
  '5d000000-0000-4000-8000-000000000001',
  '5d000000-0000-4000-8000-000000000001',
  '5d000000-0000-4000-8000-000000000001',
  jsonb_build_object('sub', '5d000000-0000-4000-8000-000000000001',
                     'email', 'store-demo@threkir.test', 'email_verified', true),
  'email', now(), now(), now()
) ON CONFLICT DO NOTHING;

-- Past every gate a real account clears before the screens shown here render:
-- the Art 8 age and terms stamps, onboarding, and the coach's AI disclosure at
-- the current version. Free tier, because the listing says the analysis is not
-- locked, so nothing in it may come from a paid state; health-data consent,
-- because per-point heart rate is kept only with it and the zones need it.
-- Sex unset, so the plan below is exactly what the generator writes for this
-- profile (a female profile takes a 3% slower pace calibration).
INSERT INTO user_profiles (id, display_name, preferred_unit, subscription_tier,
                           age_confirmed_at, terms_accepted_at, onboarded_at,
                           coach_consent_at, ai_disclosure_version, health_data_consent_at,
                           height_cm, date_of_birth, gender)
VALUES ('5d000000-0000-4000-8000-000000000001', 'Sam Rivera', 'km', 'free',
        now(), now(), now(),
        now(), ai_disclosure_current_version(), now(),
        170.0, '1991-04-18', NULL)
ON CONFLICT (id) DO UPDATE SET
  display_name = EXCLUDED.display_name,
  subscription_tier = EXCLUDED.subscription_tier,
  coach_consent_at = EXCLUDED.coach_consent_at,
  ai_disclosure_version = EXCLUDED.ai_disclosure_version,
  health_data_consent_at = EXCLUDED.health_data_consent_at,
  gender = EXCLUDED.gender;

INSERT INTO user_settings (user_id, prefs) VALUES (
  '5d000000-0000-4000-8000-000000000001',
  jsonb_build_object(
    'preferred_unit', 'km',
    'week_start_day', 'monday',
    'resting_hr_bpm', 52,
    'max_hr_bpm', 188,
    'weekly_mileage_goal_m', 40000,
    'coach_personality', 'supportive',
    -- Answered, so a capture run after dark shows no live-link prompt.
    'safety_nudge_dismissed_at', to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
  )
) ON CONFLICT (user_id) DO UPDATE SET prefs = EXCLUDED.prefs;

DO $$
DECLARE
  v_user  constant uuid := '5d000000-0000-4000-8000-000000000001';
  v_plan  constant uuid := '5d000000-0000-4000-8000-0000000000a1';
  v_race  constant text := 'Wrenfield Half Marathon';
  -- The Monday five weeks before this one, so today falls in week 6 of 12.
  v_start constant date := date_trunc('week', current_date)::date - 35;
  v_week  uuid;
  v_phase plan_phase;
  v_date  date;
  v_kind  workout_kind;
  v_dist  integer;
  v_pace  integer;
  v_zone  text;
  v_struct jsonb;
  v_notes text;
  -- Monday to Saturday rotate so that today is the tempo; Sunday stays the
  -- long run (and the race). demoSlotFor in demo_data.dart is the same
  -- rotation.
  v_today int := extract(isodow from current_date)::int - 1;
  v_shift int := CASE WHEN v_today = 6 THEN 0 ELSE 3 - v_today END;
  v_slot  int;
  w int;
  d int;
BEGIN
  DELETE FROM training_plans WHERE id = v_plan;

  -- The plan the app's generator writes for this profile and a 1:45:00 half
  -- goal with no recent 5K (store_demo_hero_run_test.dart checks it): VDOT
  -- vdotFromRace(21097.5, 6300) to two places (plan_detail_screen.dart), and
  -- the paces resolveTrainingPaces derives from that goal, which planPaceBag
  -- also hands the phone's workout runner: easy 6:04, marathon 5:17, tempo
  -- 4:50 (Daniels' threshold pace at VDOT 42.6, thresholdPaceSecPerKmFromVdot),
  -- interval 4:29, race 4:59.

  INSERT INTO training_plans (
    id, user_id, name, goal_event, goal_distance_m, goal_time_seconds,
    start_date, end_date, days_per_week, vdot, current_5k_seconds,
    status, source, rules, notes
  ) VALUES (
    v_plan, v_user, v_race, 'distance_half', 21097.5, 6300,
    v_start, v_start + 83, 5, 42.64, NULL,
    'active', 'generated',
    '["Most of the week stays easy","Long run on Sundays","Add no more than 10% a week"]'::jsonb,
    'Goal: 1:45:00 at the Wrenfield Half Marathon.'
  );

  FOR w IN 0..11 LOOP
    v_phase := CASE
      WHEN w < 4 THEN 'base'
      WHEN w < 8 THEN 'build'
      WHEN w < 10 THEN 'peak'
      WHEN w < 11 THEN 'taper'
      ELSE 'race'
    END;
    INSERT INTO plan_weeks (plan_id, week_index, phase)
    VALUES (v_plan, w, v_phase)
    RETURNING id INTO v_week;

    FOR d IN 0..6 LOOP
      v_date := v_start + w * 7 + d;
      v_struct := NULL;
      v_notes := NULL;
      -- Slots 0-5 are rest, quality, easy, tempo, rest, recovery, laid on
      -- Monday to Saturday by v_shift; Sunday (6) is the long run, and race
      -- week tapers into the race on its last Sunday.
      v_slot := CASE WHEN d = 6 THEN 6 ELSE ((d + v_shift) % 6 + 6) % 6 END;
      CASE v_slot
        WHEN 0, 4 THEN
          v_kind := 'rest'; v_dist := NULL; v_pace := NULL; v_zone := NULL;
        WHEN 1 THEN
          IF w < 4 OR w >= 10 THEN
            v_kind := 'easy'; v_dist := 6000; v_pace := 364; v_zone := 'E';
          ELSE
            v_kind := 'interval'; v_dist := 9000; v_pace := 269; v_zone := 'I';
            v_struct := '{"warmup":{"distance_m":2000,"pace":"easy"},"repeats":{"count":5,"distance_m":800,"pace_sec_per_km":269,"recovery_distance_m":400,"recovery_pace":"jog"},"cooldown":{"distance_m":1500,"pace":"easy"}}'::jsonb;
            v_notes := '5 x 800 m at interval pace, 400 m jog between.';
          END IF;
        WHEN 2 THEN
          v_kind := 'easy'; v_dist := CASE WHEN w = 11 THEN 5000 ELSE 7000 END;
          v_pace := 364; v_zone := 'E';
        WHEN 3 THEN
          IF w = 11 THEN
            v_kind := 'easy'; v_dist := 4000; v_pace := 364; v_zone := 'E';
            v_notes := 'Easy with four 20-second strides.';
          ELSE
            v_kind := 'tempo'; v_dist := 8000 + least(w, 8) * 250; v_pace := 290; v_zone := 'T';
            v_struct := '{"warmup":{"distance_m":2000,"pace":"easy"},"steady":{"distance_m":4000,"pace_sec_per_km":290},"cooldown":{"distance_m":2000,"pace":"easy"}}'::jsonb;
            v_notes := '4 km at threshold between an easy warm-up and cool-down.';
          END IF;
        WHEN 5 THEN
          v_kind := 'recovery'; v_dist := 5000; v_pace := 364; v_zone := 'E';
        ELSE
          IF w = 11 THEN
            v_kind := 'race'; v_dist := 21098; v_pace := 299; v_zone := 'MP';
          ELSIF w = 10 THEN
            v_kind := 'long'; v_dist := 12000; v_pace := 364; v_zone := 'E';
          ELSE
            v_kind := 'long'; v_dist := 10000 + least(w, 9) * 1000; v_pace := 364; v_zone := 'E';
          END IF;
      END CASE;

      INSERT INTO plan_workouts (
        week_id, scheduled_date, kind, target_distance_m, target_pace_sec_per_km,
        target_pace_tolerance_sec, pace_zone, structure, notes,
        race_name, race_priority
      ) VALUES (
        v_week, v_date, v_kind, v_dist, v_pace,
        CASE WHEN v_pace IS NULL THEN NULL ELSE 15 END, v_zone, v_struct, v_notes,
        CASE WHEN v_kind = 'race' THEN v_race END,
        CASE WHEN v_kind = 'race' THEN 'A' END
      );
    END LOOP;

    UPDATE plan_weeks SET target_volume_m = (
      SELECT coalesce(sum(target_distance_m), 0) FROM plan_workouts WHERE week_id = v_week
    ) WHERE id = v_week;
  END LOOP;

  -- The latest quality session before today is a raced 10K tune-up, which
  -- the capture's runs fill with 10.02 km in 47:50 (tuneUp10k in
  -- demo_data.dart). It is what the Race-time predictor anchors on: Riegel
  -- from it is a 1:45:19 half.
  UPDATE plan_workouts SET
    kind = 'tempo', target_distance_m = 10000, target_pace_sec_per_km = 287,
    target_pace_tolerance_sec = 10, pace_zone = 'T', structure = NULL,
    notes = '10K tune-up. Race it: it sets your half-marathon pace.'
  WHERE id = (
    SELECT pw.id FROM plan_workouts pw JOIN plan_weeks wk ON wk.id = pw.week_id
    WHERE wk.plan_id = v_plan AND pw.kind = 'interval' AND pw.scheduled_date < current_date
    ORDER BY pw.scheduled_date DESC LIMIT 1
  );
  UPDATE plan_weeks SET target_volume_m = (
    SELECT coalesce(sum(target_distance_m), 0) FROM plan_workouts WHERE week_id = plan_weeks.id
  ) WHERE plan_id = v_plan;

  -- Assistant turns are written by the coach handler with the service role;
  -- this file runs as postgres, which is the same trust level.
  DELETE FROM coach_messages WHERE user_id = v_user;
  INSERT INTO coach_messages (user_id, plan_id, role, content, created_at) VALUES
    (v_user, v_plan, 'user',
     'My legs felt heavy on Sunday''s long run. Should I still do '
     || CASE WHEN v_today = 6 THEN 'Thursday''s' ELSE 'today''s' END || ' tempo?',
     now() - interval '14 minutes'),
    (v_user, v_plan, 'assistant',
     E'You''ve completed every session for five weeks, and Sunday''s long run was right on your easy target, so some heaviness afterwards is normal.\n\n'
     'Keep ' || CASE WHEN v_today = 6 THEN 'Thursday''s' ELSE 'today''s' END || E' tempo, with two changes:\n\n'
     '- **Warm up for 15 minutes** instead of 10, and only start the 4 km at threshold once your legs feel loose.\n'
     '- **Hold 4:55/km**, not 4:50. You still get the threshold work without digging a hole before your long run.\n\n'
     'If your legs are still heavy after the first kilometre at pace, make it an easy run. One tempo won''t change race day; arriving tired might.',
     now() - interval '13 minutes'),
    (v_user, v_plan, 'user',
     'Am I still on track for 1:45?',
     now() - interval '3 minutes'),
    (v_user, v_plan, 'assistant',
     E'Yes. Your 10K tune-up in 47:50 points to about **1:45 to 1:46** for the half, right on your 1:45 goal.\n\n'
     'The next four weeks are the peak of the plan. Keep the long runs easy and you''ll arrive at the start line fresh.',
     now() - interval '2 minutes');
END $$;

-- The session plan the session-plan capture opens: a yoga session the demo
-- runner keeps for after long runs (kDemoSessionPlanId and its title are
-- mirrored in demo_data.dart). Private to the account, as a plan the runner
-- built in the app would be. Re-running the file replaces it.
DELETE FROM session_plans WHERE id = '5d000000-0000-4000-8000-0000000000c1';
INSERT INTO session_plans (id, author_id, title, discipline, equipment, est_duration_min, is_public)
VALUES ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-000000000001',
        'Runner''s yoga: hips and hamstrings', 'Yoga', 'Mat', 20, false);
INSERT INTO session_plan_blocks (id, plan_id, position, name) VALUES
  ('5d000000-0000-4000-8000-0000000000c2', '5d000000-0000-4000-8000-0000000000c1', 0, 'Warm up'),
  ('5d000000-0000-4000-8000-0000000000c3', '5d000000-0000-4000-8000-0000000000c1', 1, 'Standing'),
  ('5d000000-0000-4000-8000-0000000000c4', '5d000000-0000-4000-8000-0000000000c1', 2, 'Floor');
INSERT INTO session_plan_items (plan_id, block_id, position, movement_name, kind, duration_s, reps, per_side, cue) VALUES
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c2', 0, 'Cat-cow', 'flow', 60, NULL, false, 'Move with the breath.'),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c2', 1, 'Downward dog', 'hold', 45, NULL, false, 'Pedal the heels.'),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c3', 2, 'Low lunge', 'hold', 45, NULL, true, 'Hips square, back knee down.'),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c3', 3, 'Pyramid', 'hold', 30, NULL, true, 'Long spine over the front leg.'),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c4', 4, 'Pigeon', 'hold', 60, NULL, true, NULL),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c4', 5, 'Glute bridge', 'reps', NULL, 10, false, 'Squeeze at the top.'),
  ('5d000000-0000-4000-8000-0000000000c1', '5d000000-0000-4000-8000-0000000000c4', 6, 'Supine twist', 'hold', 45, NULL, true, NULL);

-- The other people in the demo's world, for the club and park-course panels:
-- five fictional runners with no password, who never sign in. Re-running the
-- file keeps them and replaces everything they wrote below.
INSERT INTO auth.users (
  instance_id, id, aud, role, email, encrypted_password,
  email_confirmed_at, created_at, updated_at,
  confirmation_token, recovery_token, email_change_token_new, email_change_token_current,
  email_change, phone, phone_change, phone_change_token, reauthentication_token,
  is_sso_user, is_anonymous, raw_app_meta_data, raw_user_meta_data
)
SELECT '00000000-0000-0000-0000-000000000000', m.id::uuid, 'authenticated', 'authenticated',
       m.email, '', now(), now(), now(), '', '', '', '', '', NULL, '', '', '',
       false, false, '{"provider":"email","providers":["email"]}', '{"email_verified":true}'
FROM (VALUES
  ('5d000000-0000-4000-8000-000000000002', 'store-demo-maya@threkir.test'),
  ('5d000000-0000-4000-8000-000000000003', 'store-demo-leo@threkir.test'),
  ('5d000000-0000-4000-8000-000000000004', 'store-demo-priya@threkir.test'),
  ('5d000000-0000-4000-8000-000000000005', 'store-demo-tom@threkir.test'),
  ('5d000000-0000-4000-8000-000000000006', 'store-demo-ines@threkir.test')
) AS m(id, email)
ON CONFLICT (id) DO NOTHING;

INSERT INTO user_profiles (id, display_name, preferred_unit, subscription_tier,
                           age_confirmed_at, terms_accepted_at, onboarded_at)
SELECT m.id::uuid, m.name, 'km', 'free', now(), now(), now()
FROM (VALUES
  ('5d000000-0000-4000-8000-000000000002', 'Maya Lindqvist'),
  ('5d000000-0000-4000-8000-000000000003', 'Leo Marchetti'),
  ('5d000000-0000-4000-8000-000000000004', 'Priya Natarajan'),
  ('5d000000-0000-4000-8000-000000000005', 'Tom Okonkwo'),
  ('5d000000-0000-4000-8000-000000000006', 'Ines Duarte')
) AS m(id, name)
ON CONFLICT (id) DO UPDATE SET display_name = EXCLUDED.display_name;

-- The club the club panel opens (kDemoClubSlug in demo_data.dart): a public
-- running club Maya owns, with the demo runner and three others as members,
-- Saturday's long run two days out with five going, and three posts from
-- the others. The enroll_club_owner trigger adds Maya's owner row. Deleting
-- the club takes its members, events, RSVPs and posts with it.
DELETE FROM clubs WHERE id = '5d000000-0000-4000-8000-0000000000d1';
INSERT INTO clubs (id, owner_id, name, slug, description, location_label, is_public, join_policy)
VALUES ('5d000000-0000-4000-8000-0000000000d1', '5d000000-0000-4000-8000-000000000002',
        'Wrenfield Harriers', 'wrenfield-harriers',
        'Tuesday tempo, Saturday long run. Every pace welcome.', 'Wrenfield', true, 'open');
INSERT INTO club_members (club_id, user_id, role, status)
SELECT '5d000000-0000-4000-8000-0000000000d1', m.id::uuid, 'member', 'active'
FROM (VALUES
  ('5d000000-0000-4000-8000-000000000001'),
  ('5d000000-0000-4000-8000-000000000003'),
  ('5d000000-0000-4000-8000-000000000004'),
  ('5d000000-0000-4000-8000-000000000005')
) AS m(id)
ON CONFLICT DO NOTHING;

INSERT INTO events (id, club_id, title, description, starts_at, timezone, duration_min,
                    meet_label, distance_m, pace_target_sec, author_id)
VALUES ('5d000000-0000-4000-8000-0000000000d2', '5d000000-0000-4000-8000-0000000000d1',
        'Saturday long run', '16 km at conversation pace, two groups. Coffee after.',
        ((current_date + 2) + time '07:30') AT TIME ZONE 'America/New_York', 'America/New_York', 100,
        'Wrenfield Common, south gate', 16000, 360, '5d000000-0000-4000-8000-000000000002');
INSERT INTO event_attendees (event_id, user_id, status, instance_start)
SELECT '5d000000-0000-4000-8000-0000000000d2', m.id::uuid, 'going',
       ((current_date + 2) + time '07:30') AT TIME ZONE 'America/New_York'
FROM (VALUES
  ('5d000000-0000-4000-8000-000000000001'),
  ('5d000000-0000-4000-8000-000000000002'),
  ('5d000000-0000-4000-8000-000000000003'),
  ('5d000000-0000-4000-8000-000000000004'),
  ('5d000000-0000-4000-8000-000000000005')
) AS m(id);

INSERT INTO club_posts (club_id, author_id, body, created_at) VALUES
  ('5d000000-0000-4000-8000-0000000000d1', '5d000000-0000-4000-8000-000000000002',
   'Saturday we split at the gate: 5:30 and 6:15 groups. Water at the reservoir.',
   now() - interval '3 hours'),
  ('5d000000-0000-4000-8000-0000000000d1', '5d000000-0000-4000-8000-000000000004',
   'Tempo tonight felt great. Thanks for pacing the last rep, Leo!',
   now() - interval '20 hours'),
  ('5d000000-0000-4000-8000-0000000000d1', '5d000000-0000-4000-8000-000000000003',
   'Anyone up for an easy 8 km on Thursday morning? Meeting at 6:45.',
   now() - interval '2 days');

-- The park course the park-course panel opens (kDemoParkSlug and
-- kDemoParkCourseSlug in demo_data.dart): Wrenfield Common, a fictional park
-- like the Wrenfield race, laid on the loop the hero run follows
-- (hero_route.dart taken every 200 m) so its map draws a real line, with
-- this season's board of the five other runners. Each time is a public run
-- of theirs this year in the park's timezone, placed between the start of
-- the year and now so a capture on 1 January still has a board. The demo
-- runner's own runs are pushed by the capture and never matched here. Each
-- effort is timed line to line (`gate`), or the board would open with the
-- note about efforts measured the older way.
DELETE FROM global_segment_efforts WHERE global_segment_id = '5d000000-0000-4000-8000-0000000000e1';
DELETE FROM runs WHERE id IN (
  '5d000000-0000-4000-8000-0000000000e2', '5d000000-0000-4000-8000-0000000000e3',
  '5d000000-0000-4000-8000-0000000000e4', '5d000000-0000-4000-8000-0000000000e5',
  '5d000000-0000-4000-8000-0000000000e6');
DELETE FROM parks WHERE id = '5d000000-0000-4000-8000-0000000000e0';
DELETE FROM global_segments WHERE id = '5d000000-0000-4000-8000-0000000000e1';

INSERT INTO global_segments (id, name, description, waypoints, distance_m, elevation_m, surface, region, country_code)
VALUES ('5d000000-0000-4000-8000-0000000000e1', 'Wrenfield Common loop',
        'The full loop of park drives, counter-clockwise from the south gate.',
        '[{"lat":40.76927,"lng":-73.97992},{"lat":40.7678,"lng":-73.9788},{"lat":40.76723,"lng":-73.97664},{"lat":40.76877,"lng":-73.9755},{"lat":40.76993,"lng":-73.97386},{"lat":40.76977,"lng":-73.97169},{"lat":40.7712,"lng":-73.97033},{"lat":40.77254,"lng":-73.96889},{"lat":40.77427,"lng":-73.96907},{"lat":40.77549,"lng":-73.96738},{"lat":40.77723,"lng":-73.96694},{"lat":40.77881,"lng":-73.96587},{"lat":40.7803,"lng":-73.9646},{"lat":40.78153,"lng":-73.963},{"lat":40.78173,"lng":-73.96073},{"lat":40.78329,"lng":-73.95955},{"lat":40.78486,"lng":-73.9584},{"lat":40.78644,"lng":-73.95726},{"lat":40.78818,"lng":-73.95688},{"lat":40.78986,"lng":-73.95729},{"lat":40.79137,"lng":-73.95602},{"lat":40.79287,"lng":-73.95504},{"lat":40.79461,"lng":-73.95458},{"lat":40.7959,"lng":-73.95353},{"lat":40.79572,"lng":-73.95562},{"lat":40.79724,"lng":-73.95461},{"lat":40.79882,"lng":-73.95494},{"lat":40.79944,"lng":-73.95712},{"lat":40.79856,"lng":-73.95845},{"lat":40.79735,"lng":-73.95705},{"lat":40.79573,"lng":-73.95739},{"lat":40.79469,"lng":-73.95919},{"lat":40.79369,"lng":-73.96103},{"lat":40.79219,"lng":-73.96229},{"lat":40.79084,"lng":-73.96372},{"lat":40.78918,"lng":-73.96429},{"lat":40.78823,"lng":-73.96626},{"lat":40.78674,"lng":-73.96751},{"lat":40.78499,"lng":-73.96711},{"lat":40.78345,"lng":-73.96821},{"lat":40.78205,"lng":-73.96944},{"lat":40.78048,"lng":-73.97027},{"lat":40.77917,"lng":-73.97187},{"lat":40.77799,"lng":-73.97365},{"lat":40.77629,"lng":-73.97407},{"lat":40.77473,"lng":-73.97473},{"lat":40.77349,"lng":-73.97627},{"lat":40.77182,"lng":-73.97712},{"lat":40.77055,"lng":-73.9788},{"lat":40.76927,"lng":-73.97992}]', 9773, 45, 'road', 'Wrenfield', 'US');

INSERT INTO parks (id, slug, name, description, agency, region_code, country_code, timezone,
                   centroid_lat, centroid_lng, bbox_min_lat, bbox_min_lng, bbox_max_lat, bbox_max_lng)
VALUES ('5d000000-0000-4000-8000-0000000000e0', 'wrenfield-common', 'Wrenfield Common',
        'A loop of park drives closed to cars, with a lake at the north end.', 'other', 'US-NY', 'US',
        'America/New_York', 40.78340, -73.96536, 40.76718, -73.97997, 40.79956, -73.95330);

INSERT INTO park_courses (id, park_id, global_segment_id, slug, course_shape, status,
                          geometry_source, source_ref, difficulty, checkpoints)
VALUES ('5d000000-0000-4000-8000-0000000000e7', '5d000000-0000-4000-8000-0000000000e0',
        '5d000000-0000-4000-8000-0000000000e1', 'full-loop', 'loop', 'open',
        'osm', 'store demo', 'moderate', '[]');

DO $$
DECLARE
  v_year_start timestamptz :=
    date_trunc('year', now() AT TIME ZONE 'America/New_York') AT TIME ZONE 'America/New_York';
  v_from timestamptz := greatest(v_year_start + interval '1 minute', now() - interval '40 days');
  v_span interval := now() - v_from;
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('5d000000-0000-4000-8000-0000000000e2'::uuid, '5d000000-0000-4000-8000-000000000003'::uuid, 2391, 0.15),
    ('5d000000-0000-4000-8000-0000000000e3'::uuid, '5d000000-0000-4000-8000-000000000002'::uuid, 2458, 0.35),
    ('5d000000-0000-4000-8000-0000000000e4'::uuid, '5d000000-0000-4000-8000-000000000005'::uuid, 2547, 0.55),
    ('5d000000-0000-4000-8000-0000000000e5'::uuid, '5d000000-0000-4000-8000-000000000004'::uuid, 2689, 0.7),
    ('5d000000-0000-4000-8000-0000000000e6'::uuid, '5d000000-0000-4000-8000-000000000006'::uuid, 2902, 0.85)
  ) AS t(run_id, user_id, secs, at)
  LOOP
    INSERT INTO runs (id, user_id, started_at, duration_s, distance_m, source, is_public, metadata)
    VALUES (r.run_id, r.user_id, v_from + v_span * r.at, r.secs + 30, 9790, 'app', true,
            '{"activity_type":"run","title":"Park loop"}');
    INSERT INTO global_segment_efforts (global_segment_id, run_id, user_id, time_seconds, started_at, matched_by)
    VALUES ('5d000000-0000-4000-8000-0000000000e1', r.run_id, r.user_id, r.secs,
            v_from + v_span * r.at + interval '10 seconds', 'gate');
  END LOOP;
END $$;

COMMIT;
