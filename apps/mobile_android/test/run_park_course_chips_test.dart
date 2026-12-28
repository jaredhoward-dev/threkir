import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart';

import '../lib/course_timing_note.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/park_course_board_screen.dart';
import '../lib/widgets/run_park_course_chips.dart';
import 'app_font.dart';

Map<String, dynamic> _row(String name, int? rank, {int? monthRank}) => {
      'effort_id': 'effort-$name',
      'global_segment_id': 'seg-$name',
      'course_name': name,
      'course_slug': 'beaver-lake-trail',
      'park_name': 'Pocahontas State Park',
      'park_slug': 'pocahontas',
      'region_code': 'US-VA',
      'time_seconds': 1452,
      'started_at': '2027-05-01T12:00:00Z',
      'season': 2027,
      'season_rank': rank,
      'month': 5,
      'month_rank': monthRank ?? rank,
    };

class _FakeApi extends ApiClient {
  _FakeApi({this.viewerId = 'owner-1', this.rows = const [], this.failures = 0, this.gate});

  final String? viewerId;
  final List<Map<String, dynamic>> rows;
  final Completer<void>? gate;
  int failures;
  int reads = 0;
  final opened = <String>[];

  @override
  String? get userId => viewerId;

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(String runId) async {
    reads++;
    if (gate != null) await gate!.future;
    if (failures > 0) {
      failures--;
      throw Exception('offline');
    }
    return rows;
  }

  @override
  Future<({ParkListing park, ParkCourseListing course})?> fetchParkCourseBySlugs(
      String parkSlug, String courseSlug) async {
    opened.add('$parkSlug/$courseSlug');
    return null;
  }
}

/// Resolves the course, so the chip pushes the course screen.
class _OpeningApi extends _FakeApi {
  _OpeningApi({super.rows});

  @override
  Future<({ParkListing park, ParkCourseListing course})?> fetchParkCourseBySlugs(
      String parkSlug, String courseSlug) async {
    final created = DateTime.parse('2027-01-01T00:00:00Z');
    return (
      park: ParkListing(
        park: ParkRow(
          id: 'p1',
          slug: parkSlug,
          name: 'Pocahontas State Park',
          kind: 'park',
          agency: 'state',
          regionCode: 'US-VA',
          countryCode: 'US',
          timezone: 'America/New_York',
          isActive: true,
          createdAt: created,
        ),
        season: 2027,
        month: 6,
      ),
      course: ParkCourseListing(
        course: ParkCourseRow(
          id: 'c1',
          parkId: 'p1',
          globalSegmentId: 's1',
          slug: courseSlug,
          courseShape: 'loop',
          status: 'open',
          geometrySource: 'osm',
          checkpoints: const [],
          seasonalClosures: const [],
          seasonOpenEnded: false,
          trailNames: const [],
          createdAt: created,
        ),
        segment: GlobalSegmentRow(
          id: 's1',
          name: 'Beaver Lake Trail',
          waypoints: const [],
          distanceM: 3595,
          surface: 'trail',
          isActive: true,
          createdAt: created,
        ),
      ),
    );
  }
}

Map<String, dynamic> _unclaimed(String name) => {
      ..._row(name, null),
      'month_rank': null,
      'state': 'unclaimed',
      'counts_on_boards': false,
    };

/// Answers Add to board with [outcome] (a state, or the error it throws) and
/// then serves [after] as the run's times.
class _ClaimApi extends _FakeApi {
  _ClaimApi({required this.current, this.outcome = 'ok', this.after, this.claimGate});

  List<Map<String, dynamic>> current;
  final Object outcome;
  final List<Map<String, dynamic>>? after;
  final Completer<void>? claimGate;
  final claims = <String>[];

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(String runId) async {
    reads++;
    return current;
  }

  @override
  Future<String> claimParkCourseEffort(String effortId) async {
    claims.add(effortId);
    if (claimGate != null) await claimGate!.future;
    final result = outcome;
    if (result is! String) throw result;
    if (after != null) current = after!;
    return result;
  }
}

/// Serves [current] as the run's times and [scored] as the server's answer,
/// throwing where one is null.
class _LinkApi extends _FakeApi {
  _LinkApi({required this.current, this.scored = false});

  List<Map<String, dynamic>>? current;
  bool? scored;
  int scoredReads = 0;

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async {
    scoredReads++;
    return scored ?? (throw Exception('offline'));
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(String runId) async {
    reads++;
    return current ?? (throw Exception('offline'));
  }
}

const _linkEvery = Duration(seconds: 30);

Future<void> _pumpLinked(
  WidgetTester tester,
  ApiClient api,
  int routeLinks, {
  VoidCallback? onLinkCheck,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunParkCourseChips(
          api: api,
          runId: 'run-1',
          routeLinks: routeLinks,
          onLinkCheck: onLinkCheck,
          recheckInterval: _linkEvery,
        ),
      ),
    ),
  );
  await _settleClaim(tester);
}

Future<void> _settleClaim(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

Future<void> _pump(WidgetTester tester, ApiClient api) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: RunParkCourseChips(api: api, runId: 'run-1')),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('a placed course shows its name, time, month and season places', (tester) async {
    await _pump(tester, _FakeApi(rows: [_row('Beaver Lake Trail', 3, monthRank: 2)]));
    expect(find.byKey(const Key('run-park-courses')), findsOneWidget);
    expect(find.text('Beaver Lake Trail · 24:12 · #2 in May, #3 in 2027'), findsOneWidget);
    expect(find.bySemanticsLabel('Park courses on this run'), findsOneWidget);
  });

  for (final scale in [1.0, 2.0, 3.0]) {
    testWidgets('at ${scale}x on a 320 dp phone the whole chip can be read',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await loadAppFont();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: RunParkCourseChips(
              api: _FakeApi(
                  rows: [_row('Beaver Lake Trail', 3, monthRank: 2)]),
              runId: 'run-1',
            ),
          ),
        ),
      );
      await tester.pump();
      const words = 'Beaver Lake Trail · 24:12 · #2 in May, #3 in 2027';
      final name = tester.renderObject<RenderParagraph>(find.descendant(
          of: find.text(words), matching: find.byType(RichText)));
      final whole = TextPainter(
        text: name.text,
        textDirection: name.textDirection,
        textScaler: name.textScaler,
      )..layout(maxWidth: name.size.width);
      expect(name.size.height, greaterThanOrEqualTo(whole.height - 0.5));
      expect(whole.width, lessThanOrEqualTo(name.size.width + 0.5));
      whole.dispose();
      final chip = tester.getRect(find.byType(ActionChip));
      expect(chip.right, lessThanOrEqualTo(320 - 16));
      expect(chip.height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a month place without a season place shows the month alone', (tester) async {
    await _pump(tester, _FakeApi(rows: [_row('Beaver Lake Trail', null, monthRank: 14)]));
    expect(find.text('Beaver Lake Trail · 24:12 · #14 in May'), findsOneWidget);
  });

  testWidgets('an unranked course shows no place', (tester) async {
    await _pump(tester, _FakeApi(rows: [_row('Swift Creek 5K', null)]));
    expect(find.text('Swift Creek 5K · 24:12'), findsOneWidget);
    expect(find.textContaining('#'), findsNothing);
  });

  testWidgets('nothing shows while loading or for a run with no course', (tester) async {
    final gate = Completer<void>();
    final api = _FakeApi(rows: const [], gate: gate);
    await _pump(tester, api);
    expect(find.byType(ActionChip), findsNothing);
    expect(find.byKey(const Key('run-park-courses-error')), findsNothing);
    gate.complete();
    await tester.pump();
    expect(find.byKey(const Key('run-park-courses')), findsNothing);
    expect(find.byKey(const Key('run-park-courses-error')), findsNothing);
  });

  testWidgets('a signed-out viewer is never asked for', (tester) async {
    final api = _FakeApi(viewerId: null, rows: [_row('Beaver Lake Trail', 1)]);
    await _pump(tester, api);
    expect(api.reads, 0);
    expect(find.byType(ActionChip), findsNothing);
  });

  testWidgets('a failed read is a quiet line, and Retry loads the chips', (tester) async {
    final api = _FakeApi(rows: [_row('Beaver Lake Trail', 1)], failures: 1);
    await _pump(tester, api);
    expect(find.text("Couldn't load your park course times."), findsOneWidget);
    expect(find.byType(ActionChip), findsNothing);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    expect(api.reads, 2);
    expect(find.text('Beaver Lake Trail · 24:12 · #1 in May, #1 in 2027'), findsOneWidget);
    expect(find.byKey(const Key('run-park-courses-error')), findsNothing);
  });

  testWidgets('a chip opens its course on the effort\'s month', (tester) async {
    final api = _OpeningApi(rows: [_row('Beaver Lake Trail', 3, monthRank: 2)]);
    await _pump(tester, api);
    await tester.tap(find.byType(ActionChip));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    final screen = tester.widget<ParkCourseBoardScreen>(
        find.byType(ParkCourseBoardScreen));
    expect(screen.initialPeriod?.season, 2027);
    expect(screen.initialPeriod?.month, 5);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a course that can no longer be opened says so', (tester) async {
    final api = _FakeApi(rows: [_row('Beaver Lake Trail', 1)]);
    await _pump(tester, api);
    await tester.tap(find.byType(ActionChip));
    await tester.pump();
    expect(api.opened, ['pocahontas/beaver-lake-trail']);
    expect(find.text("Couldn't open this course."), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  group('Add to board', () {
    const line = 'You also ran Deep Run Park, 10 km in 24:12';
    const claimKey = Key('run-park-course-claim-effort-Deep Run Park, 10 km');

    testWidgets('an unclaimed time is a line with Add to board, never a chip', (tester) async {
      final api = _ClaimApi(current: [_unclaimed('Deep Run Park, 10 km')]);
      await _pump(tester, api);
      expect(find.text(line), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Add to board'), findsOneWidget);
      expect(find.text('Not on the board'), findsOneWidget);
      expect(
        find.text("Only you can see this time. It doesn't count for your best time, "
            'done parks or achievements until you add it to the board.'),
        findsOneWidget,
      );
      expect(find.byType(ActionChip), findsNothing);
      expect(api.claims, isEmpty);
    });

    for (final locale in AppLocalizations.supportedLocales) {
      testWidgets('$locale: Add to board leaves the sentence its width at 1.5x text',
          (tester) async {
        await loadAppFont();
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(32),
                child: Builder(
                  builder: (context) => CourseClaimLine(
                    courseName: 'Burke Lake',
                    time: '24:10',
                    note: AppLocalizations.of(context).courseClaimPrivateNote,
                    onAdd: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.textContaining('Burke Lake')).width,
            greaterThan(200));
      });
    }

    testWidgets('the line uses the course\'s short name when it has one', (tester) async {
      final api = _ClaimApi(current: [
        {..._unclaimed('Deep Run Park, 10 km'), 'course_short_name': 'Deep Run 10K'},
      ]);
      await _pump(tester, api);
      await tester.pump();
      expect(find.text('You also ran Deep Run 10K in 24:12'), findsOneWidget);
    });

    testWidgets('a counted time keeps its chip beside an unclaimed line', (tester) async {
      final api = _ClaimApi(current: [
        _row('Beaver Lake Trail', 3, monthRank: 2),
        _unclaimed('Deep Run Park, 10 km'),
      ]);
      await _pump(tester, api);
      expect(find.byType(ActionChip), findsOneWidget);
      expect(find.text('Beaver Lake Trail · 24:12 · #2 in May, #3 in 2027'), findsOneWidget);
      expect(find.text(line), findsOneWidget);
    });

    testWidgets('the tap adds the time, which then reads as a course time with its place', (tester) async {
      var claimed = 0;
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        after: [_row('Deep Run Park, 10 km', 9, monthRank: 2)],
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: RunParkCourseChips(
                api: api, runId: 'run-1', onClaimed: () => claimed++),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(api.claims, ['effort-Deep Run Park, 10 km']);
      expect(claimed, 1);
      expect(find.byKey(claimKey), findsNothing);
      expect(find.text('Deep Run Park, 10 km · 24:12 · #2 in May, #9 in 2027'), findsOneWidget);
      final banner = find.text('Deep Run Park, 10 km: your time is on the board.');
      expect(banner, findsOneWidget);
      expect(
        tester.getSemantics(banner).getSemanticsData().flagsCollection.isLiveRegion,
        isTrue,
        reason: 'the banner is what a screen reader hears',
      );
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a second tap while the first is in flight sends nothing', (tester) async {
      final gate = Completer<void>();
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        after: [_row('Deep Run Park, 10 km', 9)],
        claimGate: gate,
      );
      await _pump(tester, api);
      await tester.tap(find.text('Add to board'));
      await tester.pump();
      expect(find.text('Add to board'), findsNothing);
      expect(find.bySemanticsLabel('Adding your time to the board'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
      await tester.tap(find.byType(OutlinedButton), warnIfMissed: false);
      await tester.pump();
      expect(api.claims, hasLength(1));
      gate.complete();
      await _settleClaim(tester);
      expect(api.claims, hasLength(1));
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a time held after the claim says it is under review', (tester) async {
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        outcome: 'under_review',
        after: [
          {
            ..._row('Deep Run Park, 10 km', null),
            'month_rank': null,
            'state': 'under_review',
            'counts_on_boards': false,
          },
        ],
      );
      await _pump(tester, api);
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(find.byKey(claimKey), findsNothing);
      expect(
        find.text("Deep Run Park, 10 km: your 24:12 is under review, and it's off "
            'the board until someone has checked it.'),
        findsOneWidget,
      );
      expect(find.text('Deep Run Park, 10 km · 24:12'), findsOneWidget);
      expect(find.textContaining('is on the board'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a time the run keeps from counting is not said to be on the board', (tester) async {
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        after: [
          {..._row('Deep Run Park, 10 km', null), 'month_rank': null, 'counts_on_boards': false},
        ],
      );
      await _pump(tester, api);
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(
        find.text("Added, but your Deep Run Park, 10 km time isn't counted on the board."),
        findsOneWidget,
      );
      expect(find.textContaining('is on the board'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a closed course refuses inline and keeps the line', (tester) async {
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        outcome: const PostgrestException(message: 'closed', code: '55000'),
      );
      await _pump(tester, api);
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(find.text(line), findsOneWidget);
      expect(
        find.text('This course is closed, so its board takes no new times.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(OutlinedButton, 'Add to board'), findsOneWidget);
    });

    testWidgets('a time no longer the runner\'s to add says so and reads again', (tester) async {
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        outcome: const PostgrestException(message: 'not found', code: 'P0002'),
      );
      await _pump(tester, api);
      expect(api.reads, 1);
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(api.reads, 2);
      expect(
        find.text("This time can't be added to the board any more."),
        findsOneWidget,
      );
    });

    testWidgets('a failed call keeps the line, says it failed, and can be tried again', (tester) async {
      final api = _ClaimApi(
        current: [_unclaimed('Deep Run Park, 10 km')],
        outcome: Exception('offline'),
      );
      await _pump(tester, api);
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(find.text(line), findsOneWidget);
      expect(
        find.text("Couldn't add your time to the board. Try again."),
        findsOneWidget,
      );
      await tester.tap(find.text('Add to board'));
      await _settleClaim(tester);
      expect(api.claims, hasLength(2));
    });
  });

  group('after the run is linked to a route', () {
    const checking =
        'Your time is being checked for the board. This can take a few minutes.';
    const slow = 'This is taking a while. Open this run again later to see '
        'whether your time is on the board.';
    final add = find.widgetWithText(OutlinedButton, 'Add to board');

    testWidgets('a time the link put on the board becomes a chip at once', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')], scored: true);
      var checks = 0;
      await _pumpLinked(tester, api, 0, onLinkCheck: () => checks++);
      expect(add, findsOneWidget);
      expect(api.scoredReads, 0);

      api.current = [_row('Mill Loop', 3)];
      await _pumpLinked(tester, api, 1, onLinkCheck: () => checks++);
      expect(add, findsNothing);
      expect(find.byType(ActionChip), findsOneWidget);
      expect(checks, 1);

      final reads = api.reads;
      await tester.pump(_linkEvery * 2);
      expect(api.reads, reads, reason: 'no read once the times are settled');
    });

    testWidgets('a time on a course the route is not for is offered again', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')], scored: true);
      await _pumpLinked(tester, api, 0);
      await _pumpLinked(tester, api, 1);
      expect(add, findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('Add to board is held back until the server has scored the run', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')]);
      await _pumpLinked(tester, api, 0);
      await _pumpLinked(tester, api, 1);
      expect(add, findsNothing);
      expect(find.text(checking), findsOneWidget);
      expect(find.text('Not on the board'), findsNothing);

      api.scored = true;
      api.current = [_row('Mill Loop', 3)];
      await tester.pump(_linkEvery);
      await _settleClaim(tester);
      expect(find.byType(ActionChip), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('chips first built after the link hold it back too', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')]);
      await _pumpLinked(tester, api, 1);
      expect(add, findsNothing);
      expect(find.text(checking), findsOneWidget);
    });

    testWidgets('the checks stop at the cap and say it can take a while', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')], scored: null);
      await _pumpLinked(tester, api, 0);
      await _pumpLinked(tester, api, 1);
      for (var i = 1; i < kCourseLinkRecheckCap; i++) {
        expect(find.text(checking), findsOneWidget);
        await tester.pump(_linkEvery);
        await _settleClaim(tester);
      }
      expect(api.scoredReads, kCourseLinkRecheckCap);
      expect(find.text(slow), findsOneWidget);
      expect(add, findsNothing);
      await tester.pump(_linkEvery * 3);
      expect(api.scoredReads, kCourseLinkRecheckCap);
    });

    testWidgets('a times read that fails keeps the line and offers nothing', (tester) async {
      final api = _LinkApi(current: [_unclaimed('Mill Loop')], scored: true);
      await _pumpLinked(tester, api, 0);
      api.current = null;
      await _pumpLinked(tester, api, 1);
      expect(find.text('You also ran Mill Loop in 24:12'), findsOneWidget);
      expect(find.text(checking), findsOneWidget);
      expect(add, findsNothing);
    });
  });

  testWidgets('a time in a state this build cannot name shows no place', (tester) async {
    await _pump(tester, _FakeApi(rows: [
      {..._row('Mill Loop', 1), 'state': 'something_new'},
    ]));
    expect(find.text('Mill Loop · 24:12'), findsOneWidget);
  });
}
