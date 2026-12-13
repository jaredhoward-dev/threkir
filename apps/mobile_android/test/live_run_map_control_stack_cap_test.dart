import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/live_run_map.dart';

const _heading = ValueKey('heading-up-toggle');
const _recentre = ValueKey('live-run-map-recentre');
const _zoomIn = ValueKey('live-run-map-zoom-in');
const _zoomOut = ValueKey('live-run-map-zoom-out');
const _all = [_heading, _recentre, _zoomIn, _zoomOut];

/// The recording map on a 320 x 568 dp phone: the stats panel takes
/// [bottomPadding] of its foot, the utility cards [lift] above that, and the
/// screen's top overlay ends [topInset] below the map's top.
Future<void> _pump(
  WidgetTester tester, {
  double bottomPadding = 0,
  double lift = 0,
  double? topInset,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              height: 568,
              child: LiveRunMap(
                track: const [],
                currentPosition: Waypoint(lat: 51.5, lng: -0.1),
                bottomPadding: bottomPadding,
                headingUp: false,
                onHeadingUpChanged: (_) {},
                controlStack: true,
                controlStackLift: lift,
                controlStackTopInset: topInset,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

List<ValueKey<String>> _shown(WidgetTester tester) =>
    [for (final k in _all) if (find.byKey(k).evaluate().isNotEmpty) k];

/// Every control drawn is a whole 48 dp target between [top] and [bottom],
/// and takes its own tap.
void _expectWithin(WidgetTester tester, double top, double bottom) {
  final map = tester.getRect(find.byType(LiveRunMap));
  for (final k in _shown(tester)) {
    final rect = tester.getRect(find.byKey(k));
    expect(rect.size, const Size(48, 48), reason: '$k keeps its 48 dp target');
    expect(rect.top, greaterThanOrEqualTo(top), reason: '$k is under the top');
    expect(rect.bottom, lessThanOrEqualTo(bottom),
        reason: '$k is over the seat');
    expect(map.contains(rect.topLeft) && map.contains(rect.bottomRight - const Offset(1, 1)),
        isTrue,
        reason: '$k is on the map');
    final target = tester.renderObject(find.byKey(k));
    expect(
        tester
            .hitTestOnBinding(rect.center)
            .path
            .any((e) => e.target == target),
        isTrue,
        reason: '$k takes its tap');
  }
}

void main() {
  setUpAll(() {
    dotenv.loadFromString(isOptional: true);
  });

  group('LiveRunMap control stack between the top overlay and its seat', () {
    testWidgets('a lift taller than the map leaves no control off the map',
        (tester) async {
      await _pump(tester, bottomPadding: 300, lift: 260);
      expect(tester.takeException(), isNull);
      _expectWithin(tester, 12, 568 - 300 - 12 - 268);
    });

    testWidgets('plenty of room: every control in a column at the lifted seat',
        (tester) async {
      await _pump(tester, bottomPadding: 150, lift: 60, topInset: 90);
      expect(_shown(tester), _all);
      final seat = 568.0 - 150 - 12 - 68;
      expect(tester.getRect(find.byKey(_zoomOut)).bottom, seat);
      expect(tester.getRect(find.byKey(_heading)).top, seat - 216);
      _expectWithin(tester, 98, seat);
    });

    testWidgets('one control short: the heading-up toggle goes first',
        (tester) async {
      // 568 - 200 - 12 - 68 = 288 at the seat, 98 at the top: 190 of room.
      await _pump(tester, bottomPadding: 200, lift: 60, topInset: 90);
      expect(_shown(tester), [_recentre, _zoomIn, _zoomOut]);
      expect(tester.getRect(find.byKey(_zoomOut)).bottom, 288);
      _expectWithin(tester, 98, 288);
    });

    testWidgets('tight: the zoom pair goes next and Re-centre stays',
        (tester) async {
      // 568 - 200 - 12 - 158 = 198 at the seat, 118 at the top: 80 of room.
      await _pump(tester,
          bottomPadding: 200, lift: 150, topInset: 110, textScale: 2);
      expect(_shown(tester), [_recentre]);
      expect(tester.getRect(find.byKey(_recentre)).bottom, 198);
      _expectWithin(tester, 118, 198);
    });

    testWidgets('no room for one 48 dp target: nothing is drawn',
        (tester) async {
      await _pump(tester, bottomPadding: 200, lift: 200, topInset: 110);
      expect(tester.takeException(), isNull);
      expect(_shown(tester), isEmpty);
    });

    testWidgets('the top overlay alone caps a stack that has no lift',
        (tester) async {
      // 568 - 300 - 12 = 256 at the seat, 148 at the top: 108 of room.
      await _pump(tester, bottomPadding: 300, topInset: 140);
      expect(_shown(tester), [_recentre]);
      expect(tester.getRect(find.byKey(_recentre)).bottom, 256);
    });

    testWidgets('a top overlay that draws nothing bounds the stack at 12 dp',
        (tester) async {
      // 568 - 300 - 12 = 256 at the seat, 12 at the top: 244 of room.
      await _pump(tester, bottomPadding: 300, topInset: 0);
      expect(_shown(tester), _all);
      // 568 - 340 - 12 = 216 at the seat: 204 of room, a row before.
      await _pump(tester, bottomPadding: 340, topInset: 0);
      expect(_shown(tester), [_recentre, _zoomIn, _zoomOut]);
      _expectWithin(tester, 12, 216);
    });

    testWidgets('no lift and no top overlay: the column at its usual seat',
        (tester) async {
      await _pump(tester, bottomPadding: 150);
      expect(_shown(tester), _all);
      expect(tester.getRect(find.byKey(_zoomOut)).bottom, 568 - 150 - 12);
      expect(tester.getRect(find.byKey(_heading)).top, 568 - 150 - 12 - 216);
    });

    testWidgets('a host that gives neither bound keeps the row on a short map',
        (tester) async {
      await _pump(tester, bottomPadding: 400);
      expect(_shown(tester), _all);
      expect(tester.getRect(find.byKey(_heading)).top,
          tester.getRect(find.byKey(_zoomOut)).top);
    });
  });
}
