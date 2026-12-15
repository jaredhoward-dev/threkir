// The Coach screen's context row above the composer: the plan chip and its
// sheet (with the season hint), the runs-window chip and its sheet, the
// settings chips, and the daily allowance at the end of the row; and the
// chat's bar, which is all that stands above the messages.
// Pumped on a 360 dp phone, the narrow end of what the app supports.
import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;
import '../lib/geocoding.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/race_service.dart';
import '../lib/screens/coach_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/settings_destination.dart';
import '../lib/training_service.dart';
import 'pump_until.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

final _en = AppLocalizationsEn();

class _FakeApi extends ApiClient {
  final int usage;

  /// Overrides the context read's run count; a future that never completes
  /// holds the context strip's own chips back.
  final Future<int> Function()? runCount;
  /// Archived threads the history drawer lists.
  final List<DateTime> archives;

  /// The active thread.
  final List<CoachMessageRow> messages;

  /// The runs window of each context read, in order.
  final List<int> runLimits = [];
  _FakeApi({
    this.usage = 0,
    this.runCount,
    this.archives = const [],
    this.messages = const [],
  });

  @override
  String? get userId => 'u1';

  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => const {
        'ai_disclosure_version': 6,
        'coach_consent_at': '2026-01-01T00:00:00Z',
      };

  @override
  Future<List<CoachMessageRow>> fetchCoachMessages({String? planId}) async =>
      messages;

  @override
  Future<List<DateTime>> listCoachArchives({String? planId}) async => archives;

  @override
  Future<List<CoachMessageRow>> fetchCoachArchive({
    required DateTime archivedAt,
    String? planId,
  }) async =>
      const [];

  @override
  Future<int> countRunsForUser(String userId, {int limit = 100}) {
    runLimits.add(limit);
    return runCount?.call() ?? Future.value(5);
  }

  @override
  Future<Map<String, dynamic>?> fetchUserSettingsPrefs(String userId) async =>
      const <String, dynamic>{
        'hr_zones': {'z1': 120, 'z2': 135, 'z3': 150, 'z4': 165, 'z5': 180},
        'weekly_mileage_goal_m': 40000,
      };

  @override
  Future<int> getCoachUsage() async => usage;

  @override
  Future<bool> isPro() async => false;
}

class _Training extends TrainingService {
  final List<TrainingPlanRow> plans;
  _Training(this.plans);

  @override
  Future<List<TrainingPlanRow>> fetchMyPlans() async => plans;

  @override
  Future<({TrainingPlanRow? plan, List<PlanWeekRow> weeks, List<PlanWorkoutRow> workouts})>
      fetchPlan(String id) async => (
            plan: plans.firstWhere((p) => p.id == id),
            weeks: [
              for (var i = 0; i < 5; i++)
                PlanWeekRow(id: '$id-w$i', planId: id, weekIndex: i, phase: 'base'),
            ],
            workouts: const <PlanWorkoutRow>[],
          );
}

class _Races extends RaceService {
  @override
  Future<List<RaceListingView>> searchRaceListings({
    String? query,
    String? distance,
    String? from,
    String? to,
    String? nearPlace,
    String? mapTilerKey,
    Future<GeocodedPlace?> Function(String)? geocoder,
    int limit = 60,
    bool newestFirst = false,
  }) async =>
      const [];
}

TrainingPlanRow _plan(String id, String name, int startDay, int endDay) {
  final today = DateTime.now();
  final day = DateTime(today.year, today.month, today.day);
  return TrainingPlanRow(
    id: id,
    userId: 'u1',
    name: name,
    goalEvent: 'distance_marathon',
    goalDistanceM: 42195,
    startDate: day.add(Duration(days: startDay)),
    endDate: day.add(Duration(days: endDay)),
    daysPerWeek: 4,
    status: 'active',
    source: 'app',
    isTemplate: false,
    isPublicTemplate: false,
  );
}

const _richmondName = 'Richmond Marathon 2026';
final _richmond = _plan('p-richmond', _richmondName, -14, 20);
final _ultra = _plan('p-ultra', 'Autumn ultra block', 21, 120);

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

final _runsChip = find.byKey(const Key('coach-runs-picker'));
final _row = find.byKey(const Key('coach-context-strip'));

/// A 360 dp phone at [textScale], with the context row loaded.
Future<_FakeApi> _pump(
  WidgetTester tester,
  List<TrainingPlanRow> plans, {
  int usage = 0,
  double textScale = 1.0,
  List<DateTime> archives = const [],
}) async {
  final api = _FakeApi(usage: usage, archives: archives);
  tester.view.physicalSize = const Size(360 * 3, 800 * 3);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: CoachScreen(
        api: api,
        training: _Training(plans),
        loadAiPlanAvailable: () async => false,
        raceService: _Races(),
      ),
    ),
  );
  await pumpUntil(
    tester,
    () => _runsChip.evaluate().isNotEmpty,
    describe: 'the context row with the runs window',
  );
  return api;
}

/// Opens a chip's sheet and lets its entrance run.
Future<void> _openSheet(WidgetTester tester, Finder chip) async {
  await tester.tap(chip);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

/// Opens the chat bar's overflow menu.
Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip(_en.commonMore));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(_ensureSupabase);

  group('the season hint', () {
    testWidgets(
        'with one plan and nothing queued, the plan sheet points to adding '
        'the next race, and the chat carries no standing hint',
        (tester) async {
      await _pump(tester, [_richmond]);
      expect(find.text(_en.coachSeasonHint), findsNothing);
      await tester.tap(find.byKey(const Key('coach-plan-picker')));
      final action = find.byKey(const Key('coach-season-hint-action'));
      await pumpUntil(
        tester,
        () => action.evaluate().isNotEmpty,
        describe: 'the season hint in the opened plan sheet',
      );
      expect(
          find.descendant(
              of: action, matching: find.text(_en.coachSeasonHint)),
          findsOneWidget);
      expect(find.text(_en.coachSeasonOption), findsNothing);
      // The sheet's entrance runs on the fake clock.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(action);
      await pumpUntil(
        tester,
        () => find.byType(RacesScreen).evaluate().isNotEmpty,
        describe: 'the race calendar opening from the season hint',
      );
      await drainRealtimeTimers(tester);
    });

    testWidgets('is gone once a plan is queued, where My season is offered',
        (tester) async {
      await _pump(tester, [_ultra, _richmond]);
      await tester.tap(find.byKey(const Key('coach-plan-picker')));
      await pumpUntil(
        tester,
        () => find.text(_en.coachSeasonOption).evaluate().isNotEmpty,
        describe: 'the My season option in the opened plan sheet',
      );
      expect(find.text(_en.coachSeasonHint), findsNothing);
      expect(find.byKey(const Key('coach-season-hint-action')), findsNothing);
      await drainRealtimeTimers(tester);
    });
  });

  group('the daily allowance', () {
    testWidgets(
        'a count of messages left sits under the composer, outside the '
        'context row, on the neutral surface', (tester) async {
      await _pump(tester, [_richmond]);
      final usage = find.byKey(const Key('coach-limit-banner'));
      final banner = tester.widget<Container>(usage);
      final cs = Theme.of(tester.element(find.byType(CoachScreen))).colorScheme;
      expect(find.descendant(of: usage, matching: find.text(_en.coachMessagesLeft(2))),
          findsOneWidget);
      // Out of the row, as on web: the row is what the Coach reads, and the
      // store capture crops it without the allowance (decisions § 2996).
      expect(find.descendant(of: _row, matching: usage), findsNothing);
      final send = find.byIcon(Icons.send);
      expect(tester.getRect(usage).top,
          greaterThanOrEqualTo(tester.getRect(send).bottom),
          reason: 'the allowance sits under the composer');
      expect((banner.decoration! as BoxDecoration).color,
          cs.surfaceContainerHighest);
      expect(find.text(_en.proUpsellAction), findsNothing);
      await drainRealtimeTimers(tester);
    });

    testWidgets('only an exhausted allowance takes the warning colour',
        (tester) async {
      await _pump(tester, [_richmond], usage: 2);
      final banner = tester.widget<Container>(
          find.byKey(const Key('coach-limit-banner')));
      final theme = Theme.of(tester.element(find.byType(CoachScreen)));
      expect(
          find.descendant(
              of: find.byKey(const Key('coach-limit-banner')),
              matching: find.text(_en.coachLimitReachedFree)),
          findsOneWidget);
      expect((banner.decoration! as BoxDecoration).color,
          AppSemanticColors.ofTheme(theme).warning);
      // The free tier's cap names Pro, so it links there (issue #1374
      // finding 11) rather than telling the runner to go and find it.
      expect(
        find.descendant(
          of: find.byKey(const Key('coach-limit-banner')),
          matching: find.text(_en.proUpsellAction),
        ),
        findsOneWidget,
      );
      await drainRealtimeTimers(tester);
    });

    testWidgets('See Pro on the exhausted allowance asks the shell for Pro',
        (tester) async {
      // The shell turns the request into SettingsProScreen
      // (home_screen_test.dart's settings-destination arms).
      pendingSettingsDestination.value = null;
      addTearDown(() => pendingSettingsDestination.value = null);
      await _pump(tester, [_richmond], usage: 2);
      final link = find.descendant(
        of: find.byKey(const Key('coach-limit-banner')),
        matching: find.text(_en.proUpsellAction),
      );
      // Reachable without scrolling: in the old header, its height cap
      // clipped the banner on this 360 x 800 phone and the tap landed on the
      // list.
      expect(link.hitTestable(), findsOneWidget);
      await tester.tap(link);
      expect(pendingSettingsDestination.value, SettingsDestination.pro);
      await drainRealtimeTimers(tester);
    });

    testWidgets(
        'an archived thread has no composer, no context row and no allowance',
        (tester) async {
      // The allowance sits on the composer it explains (decisions § 2679,
      // § 2726); an archive is read-only, so none of them shows, as on web.
      final archivedAt = DateTime.utc(2026, 3, 1, 10);
      await _pump(tester, [_richmond], usage: 2, archives: [archivedAt]);
      final banner = find.byKey(const Key('coach-limit-banner'));
      expect(banner, findsOneWidget,
          reason: 'negative control: the active thread shows the banner');
      await _openMenu(tester);
      await tester.tap(find.text(_en.coachHistoryTooltip));
      final row = find.byKey(ValueKey(archivedAt.toIso8601String()));
      await pumpUntil(
        tester,
        () => row.evaluate().isNotEmpty,
        describe: 'the archived thread in the history drawer',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(row);
      await pumpUntil(
        tester,
        () => find.text(_en.coachBackToActive).evaluate().isNotEmpty,
        describe: 'the archived thread opening',
      );
      expect(banner, findsNothing);
      expect(_row, findsNothing);
      expect(find.byType(TextField), findsNothing);
      await drainRealtimeTimers(tester);
    });
  });

  group('the context row', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'sits above the composer with the runs window on screen at text '
          'scale $scale', (tester) async {
        await _pump(tester, [_richmond], textScale: scale);
        expect(tester.takeException(), isNull);
        final width = tester.view.physicalSize.width /
            tester.view.devicePixelRatio;
        final runs = tester.getRect(_runsChip);
        expect(runs.right, lessThanOrEqualTo(width));
        expect(runs.left, greaterThanOrEqualTo(0));
        final composer = tester.getRect(find.byType(TextField));
        expect(tester.getRect(_row).bottom, lessThanOrEqualTo(composer.top));
        expect(composer.bottom,
            lessThanOrEqualTo(tester.view.physicalSize.height /
                tester.view.devicePixelRatio));
        await drainRealtimeTimers(tester);
      });
    }

    testWidgets('its sheet chips are 48 dp tap targets', (tester) async {
      await _pump(tester, [_richmond, _ultra]);
      for (final chip in [find.byKey(const Key('coach-plan-picker')), _runsChip]) {
        expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
      }
      await drainRealtimeTimers(tester);
    });

    testWidgets(
        'the runs chip opens a sheet of 10, 20, 50 and 100 with the current '
        'window ticked, and a pick reloads the context', (tester) async {
      final api = await _pump(tester, [_richmond]);
      expect(find.text(_en.coachContextLastRuns(20)), findsOneWidget);
      expect(api.runLimits.last, 20);
      await _openSheet(tester, _runsChip);
      expect(find.text(_en.coachRunsWindowTitle), findsWidgets);
      for (final n in [10, 20, 50, 100]) {
        final tile = tester.widget<ListTile>(
            find.byKey(ValueKey('coach-option-$n')));
        expect(tile.selected, n == 20, reason: 'Last $n runs');
      }
      await tester.tap(find.byKey(const ValueKey('coach-option-50')));
      await pumpUntil(
        tester,
        () => find.text(_en.coachContextLastRuns(50)).evaluate().isNotEmpty,
        describe: 'the runs chip naming the new window',
      );
      expect(api.runLimits.last, 50);
      await drainRealtimeTimers(tester);
    });
  });

  group('the chat bar', () {
    testWidgets(
        'holds New chat beside one overflow, whose menu opens the history '
        'drawer', (tester) async {
      final archivedAt = DateTime.utc(2026, 3, 1, 10);
      await _pump(tester, [_richmond], archives: [archivedAt]);
      expect(find.byTooltip(_en.coachHistoryTooltip), findsNothing);
      expect(find.byType(Drawer), findsNothing);
      await _openMenu(tester);
      expect(find.byKey(const Key('coach-menu-history')), findsOneWidget);
      expect(find.byKey(const Key('coach-menu-guided-runs')), findsOneWidget);
      await tester.tap(find.text(_en.coachHistoryTooltip));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(Drawer), findsOneWidget);
      expect(find.byKey(ValueKey(archivedAt.toIso8601String())),
          findsOneWidget);
      await drainRealtimeTimers(tester);
    });
  });

  group('the plan chip', () {
    testWidgets(
        'opens a sheet of the plan options with the current one ticked, and '
        'a pick changes the plan', (tester) async {
      await _pump(tester, [_richmond, _ultra]);
      final chip = find.byKey(const Key('coach-plan-picker'));
      expect(find.descendant(of: _row, matching: chip), findsOneWidget);
      await _openSheet(tester, chip);
      expect(find.text(_en.coachPlanPickerTooltip), findsWidgets);
      final options = {
        '': _en.coachNoPlanOption,
        kCoachSeasonOption: _en.coachSeasonOption,
        _richmond.id: _en.coachPlanActive(_richmondName),
        _ultra.id: _en.coachPlanActive(_ultra.name),
      };
      for (final MapEntry(key: value, value: label) in options.entries) {
        final option = find.byKey(ValueKey('coach-option-$value'));
        expect(find.descendant(of: option, matching: find.text(label)),
            findsOneWidget);
        expect(tester.widget<ListTile>(option).selected,
            value == _richmond.id,
            reason: label);
      }
      await tester.tap(find.byKey(ValueKey('coach-option-${_ultra.id}')));
      await pumpUntil(
        tester,
        () => find
            .descendant(of: chip, matching: find.textContaining(_ultra.name))
            .evaluate()
            .isNotEmpty,
        describe: 'the plan chip naming the picked plan',
      );
      await drainRealtimeTimers(tester);
    });

    testWidgets('names the plan once, in full, with its weeks', (tester) async {
      await _pump(tester, [_richmond, _ultra]);
      final label = _en.coachContextPlanWeeks(_richmondName, 5);
      expect(find.text(label), findsOneWidget);
      expect(find.textContaining(_richmondName), findsOneWidget);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse);
      expect(find.byKey(const Key('coach-plan-picker')), findsOneWidget);
      await drainRealtimeTimers(tester);
    });

    testWidgets(
        'is usable before the context read lands, so the scope can still '
        'be changed', (tester) async {
      final held = Completer<int>();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CoachScreen(
            api: _FakeApi(runCount: () => held.future),
            training: _Training([_richmond, _ultra]),
            loadAiPlanAvailable: () async => false,
            raceService: _Races(),
          ),
        ),
      );
      final picker = find.byKey(const Key('coach-plan-picker'));
      await pumpUntil(
        tester,
        () => picker.evaluate().isNotEmpty,
        describe: 'the plan picker while the context read is outstanding',
      );
      expect(_runsChip, findsNothing);
      expect(find.text(_richmondName), findsOneWidget);
      await tester.tap(picker);
      await pumpUntil(
        tester,
        () => find.text(_en.coachSeasonOption).evaluate().isNotEmpty,
        describe: 'the My season option in the opened plan sheet',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(_en.coachSeasonOption));
      await pumpUntil(
        tester,
        () => find.text(_en.coachSeasonName).evaluate().isNotEmpty,
        describe: 'the plan chip naming My season',
      );
      held.complete(5);
      await drainRealtimeTimers(tester);
    });

    testWidgets('a long plan name wraps instead of being cut off at 2x text',
        (tester) async {
      const longName = 'Richmond Marathon 2026 build into the autumn season';
      await _pump(tester, [_plan('p-long', longName, -14, 20), _ultra],
          textScale: 2.0);
      expect(tester.takeException(), isNull);
      final label = _en.coachContextPlanWeeks(longName, 5);
      final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
      expect(paragraph.didExceedMaxLines, isFalse);
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(tester.getRect(find.text(label)).right, lessThanOrEqualTo(width));
      await drainRealtimeTimers(tester);
    });
  });

  // The chat at its most crowded: Back, New chat and the overflow in the bar,
  // a long plan name, every context chip and the allowance on the composer.
  worstCaseTestWidgets('the Coach chat', (tester, locale) async {
    final api = _FakeApi(usage: 1, messages: [
      CoachMessageRow(
        id: 'u1',
        userId: 'u1',
        role: 'user',
        content: 'How should I pace Sunday?',
        createdAt: DateTime.utc(2026, 6, 1, 8),
      ),
      CoachMessageRow(
        id: 'a1',
        userId: 'u1',
        role: 'assistant',
        content: 'Start easy and hold back until halfway.',
        createdAt: DateTime.utc(2026, 6, 1, 8, 1),
      ),
    ]);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => CoachScreen(
              api: api,
              training: _Training([
                _plan('p-long', 'Richmond Marathon 2026 autumn build', -14, 20),
                _ultra,
              ]),
              loadAiPlanAvailable: () async => false,
              raceService: _Races(),
            ),
          )),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await pumpUntil(
      tester,
      () => _runsChip.evaluate().isNotEmpty,
      describe: 'the context row with the runs window',
    );
    await tester.pump(const Duration(seconds: 1));
    final l10n = l10nFor(locale);
    expect(find.byType(BackButton), findsOneWidget);
    expect(find.byTooltip(l10n.coachNewChatTooltip), findsOneWidget);
    expect(find.byKey(const Key('coach-limit-banner')), findsOneWidget);
    expect(tester.getRect(find.byType(TextField)).bottom,
        lessThanOrEqualTo(kWorstCasePhone.height - 48));
    expectNoOverflow(tester, 'the Coach chat');
    await tester.tap(find.byTooltip(l10n.commonMore));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expectNoOverflow(tester, 'the Coach bar menu');
    await tester.tapAt(const Offset(10, 10));
    await tester.pump(const Duration(milliseconds: 400));
    await _openSheet(tester, find.byKey(const Key('coach-plan-picker')));
    expectNoOverflow(tester, 'the Coach plan sheet');
    await drainRealtimeTimers(tester);
  });
}
