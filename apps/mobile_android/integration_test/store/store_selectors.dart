import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart' show MarkdownBody;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show DetailHero, ListCard, PageBarTitle;
import 'package:run_recorder/run_recorder.dart' show RunRecorder;

import '../../lib/dashboard_layout.dart';
import '../../lib/l10n/gen/app_localizations.dart';
import '../../lib/local_routine_store.dart';
import '../../lib/main.dart';
import '../../lib/screens/club_detail_screen.dart';
import '../../lib/screens/coach_screen.dart';
import '../../lib/screens/home_screen.dart';
import '../../lib/screens/park_course_board_screen.dart';
import '../../lib/screens/plan_detail_screen.dart';
import '../../lib/screens/progress_screen.dart';
import '../../lib/screens/routine_detail_screen.dart';
import '../../lib/screens/run_detail_screen.dart';
import '../../lib/screens/run_screen.dart';
import '../../lib/screens/session_detail_screen.dart';
import '../../lib/screens/today_screen.dart';
import '../../lib/widgets/current_week_strip.dart';
import '../../lib/widgets/live_run_map.dart';
import '../../lib/widgets/old_match_note.dart';
import '../../lib/widgets/pending_sync_banner.dart';
import '../../lib/widgets/race_predictor_card.dart' show raceLadderSlug;
import '../../lib/widgets/safety_nudge_banner.dart';
import 'demo_data.dart';

/// Every place the store capture touches the app's layout, kept in one file so
/// a navigation change is one edit here rather than a hunt through the suite.
///
/// The hero screens are pushed with the same constructors and services the
/// app's own taps use, read off the mounted [RunApp], rather than reached by
/// tapping through the shell: a renamed screen or a changed constructor is
/// then a compile error in `dart analyze`, where a moved tile would be a
/// runtime miss that only the emulator run finds. Only the shell, Today's
/// own cards and the sections the panels crop are matched at runtime, by
/// widget type, state and key, so every locale finds them.
///
/// Every finder is a getter, never a `static final`: a finder keeps what it
/// last found, and the suite pushes and pops the same screen twice, so a
/// shared finder would hand the second screen the first one's unmounted
/// elements (run 44237921645 crashed in `Element.widget` that way).
abstract final class StoreSelectors {
  /// The signed-in shell is up.
  static Finder get shell => find.byType(HomeScreen);

  /// Today has drawn the plan's session for today: the hero in its plan-day
  /// state (before the plan loads it reads "nothing planned").
  static Finder get todayHeroPlanDay => find.byWidgetPredicate((w) =>
      w is TodayHero &&
      w.key == const Key('dashboardTodayHero') &&
      w.state == TodayHeroState.planToday);

  /// The progress card that closes Today, built once the list scrolls to it.
  static Finder get todayProgressSummary =>
      find.byKey(const Key('todayProgressSummary'));

  /// A "missed session" prompt on Today. The plan loads before the device's
  /// runs reach the server and the server links each to its session, so one
  /// shows for yesterday's run until the plan re-reads after the push.
  static Finder get todayMissedPrompt => find.byWidgetPredicate((w) {
    final key = w.key;
    return key is ValueKey<String> &&
        key.value.startsWith('dashboardMissedPrompt-');
  });

  /// The run-detail captures: the hero run's detail page.
  static Widget runDetail(RunApp app, Run run) => RunDetailScreen(
        run: run,
        runStore: app.runStore,
        routeStore: app.routeStore,
        preferences: app.preferences,
        apiClient: app.apiClient,
        settingsSync: app.settingsSync,
      );
  static Finder get runDetailReady => find.byType(LiveRunMap);

  /// The plan capture: the seeded plan's detail page.
  static Widget planDetail(RunApp app) =>
      PlanDetailScreen(training: app.training, planId: kDemoPlanId);
  static Finder get planDetailReady => find.text(kDemoPlanName);

  /// The coach capture: the conversation seeded on the plan.
  static Widget coach(RunApp app) => CoachScreen(
        api: app.apiClient!,
        training: app.training,
        initialPlanId: kDemoPlanId,
      );
  /// The phrase is the thread's last question, below the fold until the
  /// Coach has scrolled the thread to its latest exchange, so an on-screen
  /// match also proves that scroll landed: the panel shows the answer, not
  /// the start of the conversation.
  static Finder get coachReady =>
      find.textContaining(kDemoCoachPhrase, findRichText: true);

  /// The session-plan capture: the seeded yoga plan, as the Sessions
  /// library pushes it.
  static Widget sessionPlan(RunApp app) => SessionDetailScreen(
        api: app.apiClient!,
        gymStore: app.gymStore,
        planId: kDemoSessionPlanId,
      );
  /// The plan's title block, drawn only once the plan and its steps have
  /// loaded (the skeleton and the not-found state have none).
  static Finder get sessionHero => find.descendant(
      of: find.byType(SessionDetailScreen), matching: find.byType(DetailHero));
  /// One row per expanded step (a per-side hold is two rows).
  static Finder get sessionMovementRows => find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> &&
            key.value.startsWith('session-movement-');
      });

  /// The gym-routine capture: the demo routine's page, as the Gym tab's
  /// routine library pushes it.
  static Widget gymRoutine(RunApp app, LocalRoutineStore store, String id) =>
      RoutineDetailScreen(
        api: app.apiClient,
        store: store,
        gymStore: app.gymStore,
        routineId: id,
        social: app.social,
      );
  static Finder get routineHero => find.descendant(
      of: find.byType(RoutineDetailScreen), matching: find.byType(DetailHero));
  /// The card an exercise of the routine is drawn on, found by its name.
  static Finder routineExerciseCard(String name) => find
      .ancestor(
        of: find.descendant(
            of: find.byType(RoutineDetailScreen), matching: find.text(name)),
        matching: find.byType(ListCard),
      )
      .first;

  /// The live-run capture: the Run page as the shell builds it, recording on
  /// the suite's scripted location (scripted_location.dart). The recorder is
  /// the platform-stream one, as the App Preview's: the shell's default on
  /// Android also opens the receiver's own GNSS stream and prefers it, and
  /// the emulator's receiver sits still at its default fix, so the scripted
  /// fixes would never move the distance the capture checks.
  static Widget runScreen(RunApp app) => RunScreen(
        apiClient: app.apiClient,
        runStore: app.runStore,
        routeStore: app.routeStore,
        preferences: app.preferences,
        audioCues: app.audioCues,
        settingsSync: app.settingsSync,
        social: app.social,
        raceController: app.raceController,
        training: app.training,
        heartRate: app.heartRate,
        treadmill: app.treadmill,
        recorderFactory: RunRecorder.new,
      );
  static Finder get runIdleStart => find.byKey(const ValueKey('run-idle-start'));
  static Finder get liveStats => find.byType(LiveStatsOverlay);
  static Finder get liveMap => find.descendant(
      of: find.byType(RunScreen), matching: find.byType(LiveRunMap));

  /// The club capture: the seeded club's page, on its feed, as Social's
  /// club list pushes it.
  static Widget club(RunApp app) => ClubDetailScreen(
        social: app.social,
        training: app.training,
        apiClient: app.apiClient,
        routeStore: app.routeStore,
        slug: kDemoClubSlug,
      );
  /// The next-event card, drawn only once the club's events have loaded.
  static Finder get clubNextEvent => find.descendant(
      of: find.byType(ClubDetailScreen),
      matching: find.text(kDemoClubEventTitle));
  /// The club's name in the app bar, shown once the hero has scrolled under
  /// it.
  static Finder get clubNameInBar => find.descendant(
      of: find.descendant(
          of: find.byType(ClubDetailScreen), matching: find.byType(PageBarTitle)),
      matching: find.byWidgetPredicate(
          (w) => w is AnimatedOpacity && w.opacity == 1));
  /// One card per post on the club's feed.
  static Finder get clubPostCards => find.descendant(
      of: find.byType(ClubDetailScreen), matching: find.byType(ListCard));

  /// The park-course capture: the seeded course's leaderboard, as the card on
  /// its page pushes it.
  static Widget parkCourseBoard(ApiClient api,
          ({ParkListing park, ParkCourseListing course}) found) =>
      ParkCourseBoardScreen(
          api: api, listing: found.park, course: found.course);
  static Finder get parkBoardControls =>
      find.byKey(const Key('park-board-controls'));
  static Finder parkBoardYearChip(AppLocalizations l10n, int season) =>
      find.descendant(
          of: parkBoardControls,
          matching: find.text(l10n.parksSeasonThisYear(season)));

  /// One row per runner on the board (a private widget, so by type name).
  static Finder get parkBoardRows => find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_ParkBoardRow');

  // ---- Sections the panels crop (assets/store/README.md, bounds.json).
  // Each is a keyed widget in the app; a renamed key fails the capture with
  // the section's name rather than shipping a panel cropped from nowhere.

  /// Run detail: "Heart rate zones", from its title to the end of the legend.
  static Finder get hrZonesTitle =>
      find.byKey(const Key('run-detail-hr-zones-title'));
  static Finder get hrZonesLegend =>
      find.byKey(const Key('run-detail-hr-zones-legend'));
  static Finder hrZoneRow(int zone) =>
      find.byKey(ValueKey('run-detail-hr-zone-$zone'));

  /// Run detail: the Splits section.
  static Finder get splitsTitle =>
      find.byKey(const Key('run-detail-splits-title'));
  static Finder get pacingCard =>
      find.byKey(const Key('run-detail-pacing-card'));
  static Finder get gapHeader => find.byKey(const Key('run-detail-gap-header'));
  static Finder splitRow(int km) =>
      find.byKey(ValueKey('run-detail-split-row-$km'));
  static Finder get splitsHint =>
      find.byKey(const Key('run-detail-splits-hint'));

  /// The Progress page, pushed as Today's "Progress" link pushes it.
  static Widget progress(RunApp app) => ProgressScreen(
        apiClient: app.apiClient,
        training: app.training,
        runStore: app.runStore,
        routeStore: app.routeStore,
        gymStore: app.gymStore,
        preferences: app.preferences,
        settingsSync: app.settingsSync,
      );
  static Finder get predictorCard =>
      find.byKey(const Key('race-predictor-card'));
  static Finder predictorRow(double distanceM) =>
      find.byKey(ValueKey('race-predictor-row-${raceLadderSlug(distanceM)}'));

  /// Plan detail: the race title and the header card, the week grid, and
  /// the "Plan progress" disclosure.
  static Finder get planTitle => find.byType(DetailHero);
  static Finder get planHeroCard => find.byKey(const Key('planDetailHeroCard'));
  static Finder get planWeek => find.byType(CurrentWeekStrip);
  static Finder get planProgress =>
      find.byKey(const ValueKey('plan-disclosure-progress'));

  /// Coach: the context chip row.
  static Finder get coachContext =>
      find.byKey(const Key('coach-context-strip'));

  /// Coach: the seeded thread's last question, as its bubble.
  static Finder get coachLastQuestion => find
      .ancestor(
        of: find.textContaining(kDemoCoachPhrase, findRichText: true),
        matching: find.byType(Container),
      )
      .first;

  /// Coach: the answer bubble that closes the thread (the last one drawn).
  static Finder get coachLastAnswer => find
      .ancestor(of: find.byType(MarkdownBody).last, matching: find.byType(Container))
      .first;

  /// Never inside a coach crop: the usage line or upgrade banner, and the
  /// typing indicator (spec, demo data items 2 and 3).
  static Map<String, Finder> get coachForbidden => {
    'coach-limit-banner': find.byKey(const Key('coach-limit-banner')),
    'coach-typing': find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_Dot'),
  };

  /// The note above a board that still holds efforts timed by the older rule.
  static Map<String, Finder> get parkBoardForbidden => {
    'old-match-note': find.descendant(
        of: find.byType(OldMatchNote), matching: find.byType(Text)),
  };

  /// The after-dark prompt to share a live link, over the recording map.
  static Map<String, Finder> get liveRunForbidden => {
    'safety-nudge': find.byType(SafetyNudgeBanner),
  };

  /// The banner over a routine that has not reached the server.
  static Map<String, Finder> get gymRoutineForbidden => {
    'pending-sync-banner': find.descendant(
        of: find.byType(PendingSyncBanner), matching: find.byType(Text)),
  };
}
