import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/parks_screen.dart'
    show ParksListScreen, ParksScreen, parksViewSheetSlivers;
import '../lib/widgets/error_state.dart' show AppErrorState;
import '../lib/widgets/park_course_map.dart' show ParkMapPin;
import 'supabase_test_init.dart';

// Decisions § 2939: a park the reader has a collection tick in ends its row in
// the Parks sheet with a check read as Done, never colour alone; with no
// ticks (signed out, or a failed read) the rows are as they were.

ParkMapPin _pin(String id, String name) => ParkMapPin(
      id: id,
      name: name,
      regionCode: 'US-VA',
      courseCount: 2,
      point: (lat: 37, lng: -77),
    );

Future<void> _pump(WidgetTester tester, Set<String> ticked) =>
    tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => CustomScrollView(
            slivers: parksViewSheetSlivers(
              context,
              inView: [_pin('p1', 'Pocahontas'), _pin('p2', 'Douthat')],
              spot: null,
              ticked: ticked,
              onFit: (_) {},
              onOpenPark: (_) {},
              onClearSpot: () {},
            ),
          ),
        ),
      ),
    ));

ParkListing _listing(String id, String name, double lat) => ParkListing(
      park: ParkRow(
        id: id,
        slug: id,
        name: name,
        kind: 'park',
        agency: 'state',
        regionCode: 'US-VA',
        countryCode: 'US',
        timezone: 'America/New_York',
        centroidLat: lat,
        centroidLng: -77,
        isActive: true,
        createdAt: DateTime.utc(2026),
      ),
      season: 2026,
      month: 12,
    );

/// The Parks screen's reads: two Virginia parks, no courses, and the
/// reader's ticks as each test sets them.
class _Api extends ApiClient {
  _Api({this.ticked = const [], this.failTicks = false, this.signedIn = true});

  final List<String> ticked;
  final bool failTicks;
  final bool signedIn;
  int tickReads = 0;

  @override
  String? get userId => signedIn ? 'u1' : null;

  @override
  Future<List<ParkListing>> fetchParks() async => [
        _listing('p1', 'Pocahontas', 37.4),
        _listing('p2', 'Douthat', 37.9),
      ];

  @override
  Future<List<ParkCourseSummary>> fetchAllParkCourses() async => const [];

  @override
  Future<List<ParkCollectionTickRow>> fetchParkCollectionTicks() async {
    tickReads++;
    if (failTicks) throw StateError('offline');
    return [
      for (final id in ticked)
        ParkCollectionTickRow(
          collectionId: 'c1',
          unitKey: 'unit-$id',
          doneAt: '2026-06-01',
          parkId: id,
        ),
    ];
  }
}

Future<void> _pumpScreen(WidgetTester tester, _Api api) async {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: ParksScreen(api: api),
  ));
  // The fake reads resolve as microtasks; no pumpAndSettle, since the map's
  // tile layer keeps timers alive.
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
  await tester.drag(
      find.byKey(const Key('parks-sheet-title')), const Offset(0, -300));
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

/// The tile layer's timers outlive the frame; unmount the map and let them
/// run out.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    dotenv.loadFromString(isOptional: true);
    await initializeTestSupabase();
  });

  group('ParksScreen', () {
    testWidgets("reads the reader's ticks and marks a done park's sheet row",
        (tester) async {
      final api = _Api(ticked: ['p1']);
      await _pumpScreen(tester, api);
      expect(api.tickReads, 1);
      expect(find.byKey(const ValueKey('parks-sheet-park-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-sheet-park-done-p1')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('parks-sheet-park-done-p2')),
          findsNothing);
      await _unmount(tester);
    });

    // Decisions § 2945: the same set ticks the map's pins and, through
    // ParksListScreen, the full list's cards.
    testWidgets("a done park's map pin carries the check and is read as Done",
        (tester) async {
      final semantics = tester.ensureSemantics();
      final api = _Api(ticked: ['p1']);
      await _pumpScreen(tester, api);
      expect(find.byKey(const ValueKey('parks-map-pin-done-p1')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('parks-map-pin-done-p2')),
          findsNothing);
      expect(find.bySemanticsLabel(RegExp(r'^Pocahontas, .*Done$')),
          findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Douthat.*Done')), findsNothing);
      semantics.dispose();
      await _unmount(tester);
    });

    testWidgets("Full list ticks a done park's card from the same read",
        (tester) async {
      final api = _Api(ticked: ['p1']);
      await _pumpScreen(tester, api);
      await tester.tap(find.byKey(const Key('parks-full-list')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(ParksListScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('park-card-done-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('park-card-done-p2')), findsNothing);
      expect(api.tickReads, 1);
      await _unmount(tester);
    });

    testWidgets('a failed ticks read leaves the rows unmarked and no error',
        (tester) async {
      final api = _Api(ticked: ['p1'], failTicks: true);
      await _pumpScreen(tester, api);
      expect(api.tickReads, 1);
      expect(find.byKey(const ValueKey('parks-sheet-park-p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-sheet-park-p2')), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      expect(find.byType(AppErrorState), findsNothing);
      expect(find.byKey(const Key('parks-courses-failed')), findsNothing);
      await _unmount(tester);
    });

    testWidgets('signed out, no ticks read is made and no row is marked',
        (tester) async {
      final api = _Api(ticked: ['p1'], signedIn: false);
      await _pumpScreen(tester, api);
      expect(api.tickReads, 0);
      expect(find.byKey(const ValueKey('parks-sheet-park-p1')), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsNothing);
      await _unmount(tester);
    });
  });

  testWidgets('a ticked park ends its row with a check read as Done',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, {'p1'});
    expect(find.byKey(const ValueKey('parks-sheet-park-done-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('parks-sheet-park-done-p2')), findsNothing);
    final row = tester.getSemantics(
        find.byKey(const ValueKey('parks-sheet-park-p1')));
    expect(row.label, contains('Pocahontas'));
    expect(row.label, contains('Done'));
    final other = tester.getSemantics(
        find.byKey(const ValueKey('parks-sheet-park-p2')));
    expect(other.label, isNot(contains('Done')));
    semantics.dispose();
  });

  testWidgets('with no ticks no row carries a check', (tester) async {
    await _pump(tester, const {});
    expect(find.byKey(const ValueKey('parks-sheet-park-p1')), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });
}
