import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/known_place.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/screens/today_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/near_you_this_week.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

const _weekKey = ValueKey('near-you-week');
const _rowKey = ValueKey('near-you-week-row');

Future<SourcedPlace?> _here() async =>
    (place: (lat: 37.5, lng: -77.5), source: KnownPlaceSource.fix);

HappeningNearRow _event(
  String id,
  Duration ahead, {
  String club = 'c-other',
  String name = 'Saturday long run',
}) =>
    HappeningNearRow(
      kind: 'event',
      id: id,
      name: name,
      distanceM: 1800,
      startsAt: DateTime.now().add(ahead),
      details: {
        'club_id': club,
        'club_slug': 'rrr',
        'club_name': 'Riverside Runners',
      },
    );

/// A race dated today, by the UTC calendar the picker reads.
HappeningNearRow _race(String id, String name) {
  final today = DateTime.now().toUtc();
  final date = '${today.year.toString().padLeft(4, '0')}-'
      '${today.month.toString().padLeft(2, '0')}-'
      '${today.day.toString().padLeft(2, '0')}';
  return HappeningNearRow(
    kind: 'race',
    id: id,
    name: name,
    distanceM: 4000,
    details: {'race_date': date, 'distance_m': 10000},
  );
}

class _Api extends ApiClient {
  _Api({this.runs = 0, this.near = const []});

  final int runs;
  final List<HappeningNearRow> near;
  int profileFetches = 0;
  int nearReads = 0;

  @override
  String? get userId => 'u1';

  @override
  Future<List<
      ({
        Map<String, dynamic> workout,
        List<Map<String, dynamic>> sets
      })>> fetchGymWorkoutsWithSets({int limit = 50}) async =>
      const [];

  @override
  Future<List<Run>> getRuns({int limit = 50, DateTime? before}) async => [
        for (var i = 0; i < runs; i++)
          Run(
            id: 'r$i',
            startedAt: DateTime.now().subtract(const Duration(days: 3)),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: RunSource.app,
          ),
      ];

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async =>
      const [];

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    profileFetches++;
    return null;
  }

  @override
  Future<List<HappeningNearRow>> fetchHappeningNear({
    required double lat,
    required double lng,
    double? radiusM,
  }) async {
    nearReads++;
    return near;
  }
}

/// The runner's memberships by club id and status. The active-only read is
/// the one the row may use: the every-status list counts a pending request
/// as membership, which web does not.
class _Social extends SocialService {
  _Social([this.memberships = const {}]);

  final Map<String, String> memberships;
  int activeReads = 0;

  @override
  Future<Set<String>> fetchMyActiveClubIds() async {
    activeReads++;
    return {
      for (final m in memberships.entries)
        if (m.value == 'active') m.key,
    };
  }

  @override
  Future<List<ClubView>> fetchMyClubs() async =>
      throw StateError('the row reads active memberships only');

  @override
  Future<EventView?> fetchNextRsvpedEvent(
          {Duration window = const Duration(hours: 48)}) async =>
      null;
}

/// With [social] the row reads memberships the production way; without it
/// the [clubs] seam answers, defaulting to no clubs. [noClubsRead] leaves the
/// row with neither.
Future<void> _pumpRow(
  WidgetTester tester, {
  Future<SourcedPlace?> Function() place = _here,
  required Future<List<HappeningNearRow>> Function(KnownPlace) fetch,
  Future<Set<String>> Function()? clubs,
  SocialService? social,
  bool noClubsRead = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NearYouThisWeek(
              api: _Api(),
              social: social,
              padding: const EdgeInsets.only(bottom: 24),
              knownPlace: place,
              fetch: fetch,
              memberClubIds: social != null || noClubsRead
                  ? null
                  : clubs ?? () async => const {},
            ),
            const Text('below', key: ValueKey('below')),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

void _expectHidden(WidgetTester tester) {
  expect(find.byKey(_weekKey), findsNothing);
  expect(find.byKey(_rowKey), findsNothing);
  expect(find.text('This week near you'), findsNothing);
  expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy, 0,
      reason: 'a hidden row leaves no gap');
  expect(tester.takeException(), isNull);
}

final _dirs = <Directory>[];

Directory _tmp(String tag) {
  final d = Directory.systemTemp.createTempSync('near_you_week_$tag');
  _dirs.add(d);
  return d;
}

Future<void> _pumpHome(WidgetTester tester, _Api api) async {
  tester.view.physicalSize = const Size(400, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  final runStore = LocalRunStore();
  final gymStore = LocalGymStore();
  final foodStore = LocalFoodStore();
  await tester.runAsync(() async {
    await prefs.init();
    final runsDir = _tmp('runs');
    if (api.runs > 0) {
      final seed = LocalRunStore();
      await seed.init(overrideDirectory: runsDir);
      await seed.save(Run(
        id: 'r0',
        startedAt: DateTime.now().subtract(const Duration(days: 3)),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        source: RunSource.app,
      ));
    }
    await runStore.init(overrideDirectory: runsDir);
    await gymStore.init(overrideDirectory: _tmp('gym'));
    await foodStore.init(overrideDirectory: _tmp('food'));
  });
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: TodayScreen(
      nearYouPlace: _here,
      apiClient: api,
      social: _Social(),
      runStore: runStore,
      routeStore: LocalRouteStore(),
      gymStore: gymStore,
      foodStore: foodStore,
      preferences: prefs,
    ),
  ));
  await tester.pump();
}

void main() {
  installStoreWriteWatch();

  tearDown(() {
    for (final d in _dirs) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    _dirs.clear();
  });

  group('This week near you row', () {
    testWidgets('shows the soonest event with its badge, title and meta',
        (tester) async {
      await _pumpRow(tester,
          fetch: (_) async => [
                _event('later', const Duration(days: 5), name: 'Later run'),
                _event('e1', const Duration(days: 3)),
              ]);
      expect(find.byKey(_weekKey), findsOneWidget);
      expect(find.text('This week near you'), findsOneWidget);
      expect(find.byKey(_rowKey), findsOneWidget);
      expect(find.text('Saturday long run'), findsOneWidget);
      expect(find.text('Later run'), findsNothing);
      expect(find.textContaining('Riverside Runners · '), findsOneWidget);
      expect(find.byIcon(Icons.event), findsOneWidget);
      expect(tester.getTopLeft(find.byKey(const ValueKey('below'))).dy,
          tester.getBottomLeft(find.byKey(_weekKey)).dy + 24);
    });

    testWidgets('draws nothing with no known place, and never reads',
        (tester) async {
      var reads = 0;
      await _pumpRow(tester, place: () async => null, fetch: (_) async {
        reads++;
        return [_event('e1', const Duration(days: 3))];
      });
      _expectHidden(tester);
      expect(reads, 0);
    });

    testWidgets('draws nothing when the place lookup throws', (tester) async {
      await _pumpRow(tester,
          place: () async => throw StateError('no place'),
          fetch: (_) async => [_event('e1', const Duration(days: 3))]);
      _expectHidden(tester);
    });

    testWidgets('draws nothing on a failed read', (tester) async {
      await _pumpRow(tester, fetch: (_) async => throw Exception('offline'));
      _expectHidden(tester);
    });

    testWidgets('draws nothing when nothing qualifies', (tester) async {
      await _pumpRow(tester,
          fetch: (_) async => [
                _event('far', const Duration(days: 9)),
                const HappeningNearRow(
                    kind: 'park_course', id: 'p1', name: 'Belle Isle loop'),
                const HappeningNearRow(kind: 'route', id: 'r1', name: 'Loop'),
              ]);
      _expectHidden(tester);
    });

    testWidgets("skips an event of the runner's own club", (tester) async {
      await _pumpRow(
        tester,
        clubs: () async => {'c-mine'},
        fetch: (_) async => [
          _event('mine', const Duration(days: 1),
              club: 'c-mine', name: 'My club run'),
          _event('e1', const Duration(days: 3)),
        ],
      );
      expect(find.text('My club run'), findsNothing);
      expect(find.text('Saturday long run'), findsOneWidget);
    });

    testWidgets('a pending membership is not membership: the event shows',
        (tester) async {
      final social = _Social({'c-asked': 'pending', 'c-invited': 'invited'});
      await _pumpRow(
        tester,
        social: social,
        fetch: (_) async => [
          _event('asked', const Duration(days: 1),
              club: 'c-asked', name: 'Asked to join run'),
          _event('e1', const Duration(days: 3)),
        ],
      );
      expect(social.activeReads, 1);
      expect(find.text('Asked to join run'), findsOneWidget);
      expect(find.text('Saturday long run'), findsNothing);
    });

    testWidgets('an active membership is: the event is skipped',
        (tester) async {
      final social = _Social({'c-mine': 'active', 'c-asked': 'pending'});
      await _pumpRow(
        tester,
        social: social,
        fetch: (_) async => [
          _event('mine', const Duration(days: 1),
              club: 'c-mine', name: 'My club run'),
          _event('e1', const Duration(days: 3)),
        ],
      );
      expect(social.activeReads, 1);
      expect(find.text('My club run'), findsNothing);
      expect(find.text('Saturday long run'), findsOneWidget);
    });

    testWidgets('draws no event when nothing can read the clubs',
        (tester) async {
      await _pumpRow(
        tester,
        noClubsRead: true,
        fetch: (_) async => [_event('e1', const Duration(days: 3))],
      );
      _expectHidden(tester);
    });

    testWidgets('a race shows even when nothing can read the clubs',
        (tester) async {
      await _pumpRow(
        tester,
        noClubsRead: true,
        fetch: (_) async => [
          _race('x1', 'Riverside 10K'),
          _event('e1', const Duration(days: 3)),
        ],
      );
      expect(find.text('Riverside 10K'), findsOneWidget);
    });

    testWidgets('draws nothing when the clubs read fails', (tester) async {
      await _pumpRow(
        tester,
        clubs: () async => throw Exception('offline'),
        fetch: (_) async => [_event('e1', const Duration(days: 3))],
      );
      _expectHidden(tester);
    });

    testWidgets('a race needs no clubs read', (tester) async {
      var clubReads = 0;
      await _pumpRow(
        tester,
        clubs: () async {
          clubReads++;
          return const {};
        },
        fetch: (_) async => [
          _race('x1', 'Riverside 10K'),
          _event('e1', const Duration(days: 3)),
        ],
      );
      expect(find.text('Riverside 10K'), findsOneWidget);
      expect(find.byIcon(Icons.flag_outlined), findsOneWidget);
      expect(clubReads, 0);
    });

    testWidgets('a tap opens the event screen', (tester) async {
      await _pumpRow(tester,
          fetch: (_) async => [_event('e1', const Duration(days: 3))]);
      expect(find.byType(EventDetailScreen), findsNothing);
      await tester.tap(find.byKey(_rowKey));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(EventDetailScreen), findsOneWidget);
    });

    testWidgets('fits a 320 dp phone at 1.5x text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pumpRow(tester,
          fetch: (_) async => [
                _event('e1', const Duration(days: 3),
                    name:
                        'Saturday long run along the river with coffee after'),
              ]);
      expect(find.byKey(_rowKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('This week near you on Home', () {
    testWidgets('a runner with runs gets the one row, low in the stack',
        (tester) async {
      final api = _Api(runs: 1, near: [_event('e1', const Duration(days: 3))]);
      await _pumpHome(tester, api);
      await pumpUntil(
          tester, () => find.byKey(_rowKey).evaluate().isNotEmpty,
          describe: 'the This week near you row');
      expect(find.text('Saturday long run'), findsOneWidget);
      expect(find.byKey(const ValueKey('near-you')), findsNothing,
          reason: 'the full section is the runless Home\'s');
      final rowTop = tester.getTopLeft(find.byKey(_weekKey)).dy;
      expect(
          rowTop,
          greaterThan(tester
              .getBottomLeft(find.byKey(const Key('dashboardTodayHero')))
              .dy));
      expect(
          rowTop,
          lessThan(tester
              .getTopLeft(find.byKey(const Key('todayProgressSummary')))
              .dy));
      expect(tester.takeException(), isNull);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('a runner with runs and nothing this week sees no row',
        (tester) async {
      final api = _Api(runs: 1, near: [_event('far', const Duration(days: 9))]);
      await _pumpHome(tester, api);
      await pumpUntil(
          tester, () => api.nearReads > 0 && api.profileFetches > 0,
          describe: 'the near-you read to finish');
      await tester.pump();
      expect(find.byKey(_weekKey), findsNothing);
      expect(find.byKey(const Key('todayProgressSummary')), findsOneWidget);
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('a runless runner gets the full section, not the row',
        (tester) async {
      final api = _Api(near: [_event('e1', const Duration(days: 3))]);
      await _pumpHome(tester, api);
      await pumpUntil(
          tester,
          () => find
              .byKey(const ValueKey('near-you-row-event-e1'))
              .evaluate()
              .isNotEmpty,
          describe: 'the full Near you section');
      expect(find.byKey(_weekKey), findsNothing);
      expect(find.text('This week near you'), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
    });
  });
}
