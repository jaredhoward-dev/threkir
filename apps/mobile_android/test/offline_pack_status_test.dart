import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show ProgressBar;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/preferences.dart';
import '../lib/screens/route_detail_screen.dart';
import '../lib/tile_pack.dart';
import '../lib/widgets/offline_pack_status.dart';
import 'pump_until.dart';

const _id = 'a1b2c3d4-0000-4000-8000-00000000000a';

List<cm.Waypoint> _line({double degrees = 0.02}) => [
      const cm.Waypoint(lat: 51.5, lng: -0.1),
      cm.Waypoint(lat: 51.5, lng: -0.1 + degrees),
    ];

/// Built on this phone and not yet pushed, so it has no owner id: the page
/// draws the line of such a route without an account to ask.
cm.Route _route({double degrees = 0.02}) => cm.Route(
      id: _id,
      name: 'Test loop',
      waypoints: _line(degrees: degrees),
      distanceMetres: 1400,
      createdAt: DateTime.utc(2026),
    );

/// Pins in memory; the page's own store writes are not what is tested here.
class _PinStore extends LocalRouteStore {
  _PinStore({this.pinned = false, this.failing = false});
  bool pinned;
  final bool failing;

  @override
  bool isOfflinePinned(String routeId) => pinned;

  @override
  Future<void> keepOffline(cm.Route route) async {
    if (failing) throw const FileSystemException('disk full');
    pinned = true;
  }

  @override
  Future<void> unpinOffline(String routeId) async => pinned = false;
}

void main() {
  late Directory root;
  late Preferences prefs;

  /// What the tile server does with the next request.
  late FutureOr<Uint8List?> Function() server;
  late OfflineTilePackStore packs;

  setUp(() async {
    dotenv.loadFromString(
        envString: 'TILE_URL_TEMPLATE=http://localhost/{z}/{x}/{y}.png');
    root = Directory.systemTemp.createTempSync('offline_pack_status_test');
    packs = OfflineTilePackStore(
        root: () async => root, fetcher: (_) async => server());
    SharedPreferences.setMockInitialValues({});
    prefs = Preferences();
    await prefs.init();
  });

  tearDown(() {
    dotenv.loadFromString(isOptional: true);
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Widget app(Widget home, {double textScale = 1}) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: home,
      );

  Future<void> pumpRow(WidgetTester tester,
          {double degrees = 0.02, double textScale = 1}) =>
      tester.pumpWidget(app(
        Scaffold(
          body: OfflinePackStatusRow(
              routeId: _id, line: _line(degrees: degrees), packs: packs),
        ),
        textScale: textScale,
      ));

  Future<void> pumpPage(WidgetTester tester, LocalRouteStore store,
      {double degrees = 0.02}) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(RouteDetailScreen(
      route: _route(degrees: degrees),
      routeStore: store,
      preferences: prefs,
      tilePacks: packs,
    )));
    await tester.pump();
  }

  Future<void> untilShown(WidgetTester tester, String text) => pumpUntil(
      tester, () => find.text(text).evaluate().isNotEmpty,
      describe: '"$text"');

  bool switchOn(WidgetTester tester, String title) => tester
      .widget<SwitchListTile>(find.ancestor(
          of: find.text(title), matching: find.byType(SwitchListTile)))
      .value;

  testWidgets('saving shows how far it has got, then that the map is saved',
      (tester) async {
    final gates = <Completer<void>>[];
    server = () async {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
      return Uint8List(4);
    };
    await pumpRow(tester);
    await untilShown(tester, 'Saving map: 0%');
    expect(find.byType(ProgressBar), findsOneWidget);

    final total = tilesForRoute(
        [for (final w in _line()) (lat: w.lat, lng: w.lng)]).length;
    expect(packs.progressFor(_id).total, total);
    await pumpUntil(tester, () {
      for (final gate in gates) {
        if (!gate.isCompleted) gate.complete();
      }
      return find.text('Map saved for offline').evaluate().isNotEmpty;
    }, describe: 'the pack to be whole');
    expect(find.byType(ProgressBar), findsNothing);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('a map cut short says so and Retry finishes it', (tester) async {
    var served = 0;
    server = () => served++ < 5 ? Uint8List(4) : null;
    await pumpRow(tester);
    await pumpUntil(tester, () => find.text('Retry').evaluate().isNotEmpty,
        describe: 'the retry');
    expect(find.textContaining('Map partly saved: '), findsOneWidget);

    server = () => Uint8List(4);
    await tester.tap(find.text('Retry'));
    await untilShown(tester, 'Map saved for offline');
  });

  testWidgets('a map with nothing saved does not claim to be partly saved',
      (tester) async {
    server = () => null;
    await pumpRow(tester);
    await untilShown(tester, 'Map not saved yet');
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('the row fits a 320 dp phone at twice the text size',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    server = () => null;
    await pumpRow(tester, textScale: 2);
    await untilShown(tester, 'Map not saved yet');
    expect(tester.takeException(), isNull);
  });

  testWidgets('saving a route claims no map until there is one',
      (tester) async {
    final gate = Completer<void>();
    server = () async {
      await gate.future;
      return Uint8List(4);
    };
    await pumpPage(tester, _PinStore());

    await tester.tap(find.text('Save for offline'));
    await untilShown(tester, 'Saving map: 0%');
    expect(find.text('Route saved on this phone.'), findsOneWidget);
    expect(find.text('Saved for offline'), findsNothing);
    expect(switchOn(tester, 'Save for offline'), isTrue);

    gate.complete();
    await untilShown(tester, 'Map saved for offline');
    expect(switchOn(tester, 'Saved for offline'), isTrue);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a route too long for a pack says its map is not saved',
      (tester) async {
    server = () => fail('nothing may be fetched');
    await pumpPage(tester, _PinStore(pinned: true), degrees: 40);

    await untilShown(
        tester,
        'This route is too long to save its map. The route itself is saved.');
    expect(find.text('Saved for offline'), findsNothing);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('opening a saved route finishes a map cut short earlier',
      (tester) async {
    var served = 0;
    server = () => served++ < 5 ? Uint8List(4) : null;
    await tester.runAsync(() => packs.downloadPack(
        _id,
        [for (final w in _line()) (lat: w.lat, lng: w.lng)],
        'http://localhost/{z}/{x}/{y}.png'));
    packs = OfflineTilePackStore(
        root: () async => root, fetcher: (_) async => Uint8List(4));

    await pumpPage(tester, _PinStore(pinned: true));

    await untilShown(tester, 'Map saved for offline');
  });

  testWidgets('turning it off removes the map and its status', (tester) async {
    server = () => Uint8List(4);
    await pumpPage(tester, _PinStore(pinned: true));
    await untilShown(tester, 'Map saved for offline');

    await tester.tap(find.text('Saved for offline'));
    await pumpUntil(tester, () => !Directory('${root.path}/$_id').existsSync(),
        describe: 'the pack to be deleted');

    expect(find.text('Save for offline'), findsOneWidget);
    expect(find.text('Map saved for offline'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a save that fails turns the switch back off', (tester) async {
    server = () => fail('nothing may be fetched');
    await pumpPage(tester, _PinStore(failing: true));

    await tester.tap(find.text('Save for offline'));
    await tester.pump();
    await tester.pump();

    expect(switchOn(tester, 'Save for offline'), isFalse);
    expect(find.text('Route saved on this phone.'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });
}
