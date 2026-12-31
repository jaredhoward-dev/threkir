// Run detail on a wide layout (840 dp and up) puts the map in a pane of its
// own with the sections scrolling beside it. The map-match status ("Snapping
// to roads…", "Snap failed", Re-match) is a row under that map, so it has the
// pane's width and not the page's: these measure that it stays under the map,
// inside the pane, clear of the stats pane and on the screen.
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/section_scroll_view.dart';

late Directory _runsDir;

/// The owner's read of the run's map-match row answers [info].
class _MatchApi extends ApiClient {
  _MatchApi(this.info);

  final RunMatchInfo info;

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => info;
}

Run _timedRun() {
  final start = DateTime.utc(2026, 4, 15, 7, 30);
  return Run(
    id: 'run-1',
    startedAt: start,
    duration: const Duration(minutes: 5),
    distanceMetres: 1000,
    source: RunSource.app,
    track: [
      for (var i = 0; i <= 10; i++)
        Waypoint(
          lat: -37.8136 + i * 0.0009,
          lng: 144.9631,
          timestamp: start.add(Duration(seconds: i * 30)),
        ),
    ],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required Size screen,
  required double textScale,
  required RunMatchInfo info,
}) async {
  tester.view.physicalSize = screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  _runsDir = Directory.systemTemp.createTempSync('run_detail_wide_match_');
  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: _runsDir);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RunDetailScreen(
        apiClient: _MatchApi(info),
        run: _timedRun(),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(Duration.zero);
  await tester.pump();
}

/// Every status the row shows, and whether it carries Re-match.
final _states = <({
  String name,
  RunMatchInfo info,
  String Function(AppLocalizations) label,
  bool rematch,
})>[
  (
    name: 'pending',
    info: const RunMatchInfo(status: MatchStatus.pending),
    label: (l10n) => l10n.runDetailMatchPending,
    rematch: false,
  ),
  (
    name: 'skipped',
    info: const RunMatchInfo(status: MatchStatus.skipped),
    label: (l10n) => l10n.runDetailMatchSkipped,
    rematch: true,
  ),
  (
    name: 'failed',
    info: const RunMatchInfo(status: MatchStatus.failed),
    label: (l10n) => l10n.runDetailMatchFailed,
    rematch: true,
  ),
  (
    name: 'offline',
    info: const RunMatchInfo(
        status: MatchStatus.matched, trackUnreachable: true),
    label: (l10n) => l10n.runDetailMatchOffline,
    rematch: false,
  ),
];

/// The breakpoint itself, a small tablet on its side and a large one.
const _screens = [Size(840, 600), Size(1000, 700), Size(1280, 800)];

void main() {
  const connectivityChannel =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');

  setUpAll(() {
    dotenv.loadFromString(
      envString: 'TILE_URL_TEMPLATE=offline-no-network://tiles/{z}/{x}/{y}.png',
      isOptional: true,
    );
  });

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      connectivityChannel,
      MockStreamHandler.inline(onListen: (arguments, events) {}),
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(connectivityChannel, null);
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  group('the map-match status under the map pane on a wide layout', () {
    for (final screen in _screens) {
      final size = '${screen.width.toInt()} x ${screen.height.toInt()}';
      for (final scale in const [1.0, 1.5]) {
        for (final state in _states) {
          testWidgets(
              '$size at ${scale}x text, ${state.name}: the status sits under '
              'the map, inside its pane and clear of the stats pane',
              (tester) async {
            await _pump(tester,
                screen: screen, textScale: scale, info: state.info);
            final l10n =
                await AppLocalizations.delegate.load(const Locale('en'));
            final where = '${state.name} at $size, ${scale}x text';

            final map = tester.getRect(find.byType(LiveRunMap));
            final stats = tester.getRect(find.byType(SectionScrollView));
            expect(map.left, 0, reason: 'the map pane starts the row $where');
            expect(stats.left, greaterThanOrEqualTo(map.right - 0.5),
                reason: 'two panes side by side $where');
            expect(stats.right, closeTo(screen.width, 0.5), reason: where);
            final pane = Rect.fromLTRB(map.left, map.top, map.right,
                screen.height);

            final label = find.text(state.label(l10n));
            expect(label, findsOneWidget,
                reason: 'the status is shown $where');
            final pillFinder = find.ancestor(
                of: label, matching: find.byType(MapOverlayChip));
            expect(pillFinder, findsOneWidget, reason: where);
            final pill = tester.getRect(pillFinder);

            expect(
                find.descendant(
                    of: find.byType(LiveRunMap), matching: pillFinder),
                findsNothing,
                reason: 'the status is a row under the map, not on it $where');
            expect(pill.top, greaterThanOrEqualTo(map.bottom),
                reason: 'the status (${pill.top}..${pill.bottom}) starts '
                    'above the foot of the map (${map.bottom}) $where');
            expect(pill.left, greaterThanOrEqualTo(pane.left + AppInsets.gutter),
                reason: 'the status keeps the page gutter $where');
            expect(pill.right, lessThanOrEqualTo(pane.right - AppInsets.gutter),
                reason: 'the status (${pill.left}..${pill.right}) leaves the '
                    'map pane (..${pane.right}) $where');
            expect(pill.overlaps(stats), isFalse,
                reason: 'the status reaches into the stats pane $where');
            expect(pill.bottom, lessThanOrEqualTo(screen.height),
                reason: 'the status (${pill.top}..${pill.bottom}) runs off '
                    'the foot of the screen $where');
            expect(pillFinder.hitTestable(), findsOneWidget,
                reason: 'the status is covered or clipped away $where');

            // The words are drawn inside the pill, with width to draw in.
            final text = tester.getRect(label);
            expect(pill.contains(text.topLeft), isTrue, reason: where);
            expect(pill.contains(text.bottomRight - const Offset(0.5, 0.5)),
                isTrue,
                reason: 'the label ($text) leaves its pill ($pill) $where');
            expect(text.width, greaterThanOrEqualTo(48),
                reason: 'the label has ${text.width} dp to draw in $where');

            final rematch = find.text(l10n.runDetailRematch);
            if (state.rematch) {
              expect(rematch, findsOneWidget,
                  reason: 'the owner can ask again $where');
              final button = find.ancestor(
                  of: rematch,
                  matching: find.byWidgetPredicate((w) => w is TextButton));
              final rect = tester.getRect(button);
              expect(rect.height, greaterThanOrEqualTo(48), reason: where);
              expect(rect.width, greaterThanOrEqualTo(48), reason: where);
              expect(rect.top, greaterThanOrEqualTo(map.bottom),
                  reason: 'Re-match is under the map $where');
              expect(rect.right,
                  lessThanOrEqualTo(pane.right - AppInsets.gutter),
                  reason: 'Re-match leaves the map pane $where');
              expect(rect.bottom, lessThanOrEqualTo(screen.height),
                  reason: 'Re-match runs off the foot of the screen $where');
              expect(button.hitTestable(), findsOneWidget,
                  reason: 'a tap on Re-match lands on something else $where');
            } else {
              expect(rematch, findsNothing, reason: where);
            }

            // The row took its height from the map, which keeps the pane.
            expect(map.height, greaterThanOrEqualTo(screen.height / 3),
                reason: 'the map is ${map.height} dp tall $where');
            expect(tester.takeException(), isNull,
                reason: 'nothing overflows $where');
          });
        }
      }
    }
  });
}
