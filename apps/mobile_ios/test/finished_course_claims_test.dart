import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/run_screen.dart';
import '../lib/widgets/finished_course_claims.dart';

const _name = 'Deep Run Park, 10 km';
const _line = 'You also ran Deep Run Park, 10 km in 48:12';

Map<String, dynamic> _row({String state = 'unclaimed', int seconds = 2890}) => {
  'effort_id': 'effort-1',
  'course_name': _name,
  'course_slug': 'deep-run-park-10k',
  'park_name': 'Deep Run Park',
  'park_slug': 'deep-run',
  'region_code': 'US-VA',
  'time_seconds': seconds,
  'season': 2026,
  'season_rank': null,
  'month': 12,
  'month_rank': null,
  'state': state,
  'counts_on_boards': state == 'ok',
};

class _Api extends ApiClient {
  _Api({
    this.viewerId = 'owner-1',
    this.scoredAfter = 1,
    this.rows,
    this.outcome = 'ok',
    this.readFailures = 0,
  });

  final String? viewerId;

  /// The scored read that first answers true.
  final int scoredAfter;
  final List<Map<String, dynamic>>? rows;
  Object outcome;
  int readFailures;

  /// The run's times once a claim has been made; [rows] when null.
  List<Map<String, dynamic>>? rowsAfterClaim;
  bool failAfterClaim = false;
  int scoredReads = 0;
  final claims = <String>[];

  @override
  String? get userId => viewerId;

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async {
    scoredReads++;
    if (readFailures > 0) {
      readFailures--;
      throw Exception('offline');
    }
    return scoredReads >= scoredAfter;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async {
    if (claims.isNotEmpty) {
      if (failAfterClaim) throw Exception('offline');
      final after = rowsAfterClaim;
      if (after != null) return after;
    }
    return rows ?? [_row()];
  }

  @override
  Future<String> claimParkCourseEffort(String effortId) async {
    claims.add(effortId);
    final o = outcome;
    if (o is String) return o;
    throw o;
  }
}

/// Refuses every claim with P0002 and serves [current] as the run's times.
class _SwitchingApi extends _Api {
  _SwitchingApi()
    : super(outcome: const PostgrestException(message: 'gone', code: 'P0002'));

  List<Map<String, dynamic>> current = [_row()];

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async => current;
}

Widget _host(
  ApiClient? api, {
  bool synced = true,
  bool syncFailed = false,
  List<CoveredCourse> covered = const [
    (name: _name, timeSeconds: 2892.4, segmentId: null, routeId: null, groupRun: false),
  ],
  int pollAttempts = 3,
  Future<void> Function()? retrySync,
  double textScale = 1,
  Size size = const Size(400, 600),
}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: Scaffold(
    body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: FinishedSummary(
          distanceValue: '5.03',
          distanceUnit: 'km',
          timeValue: '28:41',
          movingValue: '27:12',
          primaryLabel: 'Avg pace',
          primaryValue: '5:42',
          primaryUnit: '/km',
          synced: synced,
          syncError: syncFailed ? 'Sync failed' : null,
          onDone: () {},
          courseClaims: covered.isEmpty
              ? null
              : FinishedCourseClaims(
                  api: api,
                  runId: 'run-1',
                  covered: covered,
                  synced: synced,
                  syncFailed: syncFailed,
                  retrySync: retrySync,
                  pollInterval: const Duration(seconds: 3),
                  pollAttempts: pollAttempts,
                ),
        ),
      ),
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump();
  }
}

Finder get _add => find.widgetWithText(OutlinedButton, 'Add to board');
Finder get _errorText =>
    find.byKey(const Key('finished-course-claim-error-$_name'));

void main() {
  testWidgets('the line shows at once from the phone, before the upload', (
    tester,
  ) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, synced: false));
    await tester.pump();
    expect(find.text(_line), findsOneWidget);
    expect(_add, findsOneWidget);
    expect(find.text('Not on the board'), findsOneWidget);
    expect(api.scoredReads, 0);
    expect(api.claims, isEmpty);
  });

  testWidgets('a plain run that covered no course shows nothing', (
    tester,
  ) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, covered: const []));
    await _settle(tester);
    expect(find.textContaining('You also ran'), findsNothing);
    expect(_add, findsNothing);
    expect(find.byKey(const Key('finished-course-claims')), findsNothing);
    expect(api.scoredReads, 0);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('once the run is scored the tap adds the server time', (
    tester,
  ) async {
    final api = _Api();
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    expect(
      find.text('You also ran Deep Run Park, 10 km in 48:10'),
      findsOneWidget,
      reason: "the server's time replaces the phone's",
    );

    await tester.tap(_add);
    await _settle(tester);
    expect(api.claims, ['effort-1']);
    expect(find.textContaining('You also ran'), findsNothing);
    expect(
      find.text('Deep Run Park, 10 km: your time is on the board.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a claimed time the run keeps from counting is not said to be on the board', (
    tester,
  ) async {
    final api = _Api()
      ..rowsAfterClaim = [
        {..._row(state: 'ok'), 'counts_on_boards': false},
      ];
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    await tester.tap(_add);
    await _settle(tester);
    expect(api.claims, ['effort-1']);
    expect(find.textContaining("isn't counted on the board"), findsOneWidget);
    expect(find.textContaining('is on the board'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a claimed time held by the time it is read again says so', (
    tester,
  ) async {
    final api = _Api()..rowsAfterClaim = [_row(state: 'under_review')];
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    await tester.tap(_add);
    await _settle(tester);
    expect(find.textContaining('is on the board'), findsNothing);
    expect(find.textContaining('48:10'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets("when the read after a claim fails, the claim's answer stands", (
    tester,
  ) async {
    final api = _Api()..failAfterClaim = true;
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    await tester.tap(_add);
    await _settle(tester);
    expect(
      find.text('Deep Run Park, 10 km: your time is on the board.'),
      findsOneWidget,
    );
    expect(find.textContaining('You also ran'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'a tap before the upload waits, then claims when the effort lands',
    (tester) async {
      final api = _Api(scoredAfter: 2);
      await tester.pumpWidget(_host(api, synced: false));
      await tester.pump();
      await tester.tap(_add);
      await tester.pump();
      expect(
        find.bySemanticsLabel('Adding your time to the board'),
        findsOneWidget,
      );
      expect(api.claims, isEmpty);
      expect(api.scoredReads, 0);

      await tester.pumpWidget(_host(api));
      await _settle(tester);
      expect(api.scoredReads, 1);
      expect(api.claims, isEmpty);

      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(api.scoredReads, 2);
      expect(api.claims, ['effort-1']);
      expect(
        find.text('Deep Run Park, 10 km: your time is on the board.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('a failed claim says so, keeps the line and can be retried', (
    tester,
  ) async {
    final api = _Api(outcome: Exception('offline'));
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    await tester.tap(_add);
    await _settle(tester);
    expect(api.claims, hasLength(1));
    expect(_errorText, findsOneWidget);
    expect(
      find.text("Couldn't add your time to the board. Try again."),
      findsOneWidget,
    );
    expect(find.textContaining('You also ran'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);

    api.outcome = 'ok';
    await tester.tap(_add);
    await _settle(tester);
    expect(api.claims, hasLength(2));
    expect(_errorText, findsNothing);
    expect(find.textContaining('You also ran'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a closed course refuses in its own words', (tester) async {
    final api = _Api(
      outcome: const PostgrestException(message: 'closed', code: '55000'),
    );
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    await tester.tap(_add);
    await _settle(tester);
    expect(
      find.text('This course is closed, so its board takes no new times.'),
      findsOneWidget,
    );
  });

  testWidgets('a tap on a run whose upload failed fails in words', (
    tester,
  ) async {
    final api = _Api();
    var retries = 0;
    Future<void> retry() async {
      retries++;
      throw Exception('offline');
    }

    await tester.pumpWidget(
      _host(api, synced: false, syncFailed: true, retrySync: retry),
    );
    await tester.pump();
    await tester.tap(_add);
    await _settle(tester);
    expect(retries, 1);
    expect(_errorText, findsOneWidget);
    expect(api.scoredReads, 0);
    expect(api.claims, isEmpty);
    expect(find.text(_line), findsOneWidget);

    await tester.tap(_add);
    await _settle(tester);
    expect(retries, 2, reason: 'Try again uploads again');
  });

  testWidgets('Try again after a failed upload uploads, then adds the time', (
    tester,
  ) async {
    final api = _Api();
    var synced = false;
    late StateSetter rebuild;
    Future<void> retry() async => rebuild(() => synced = true);

    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) {
          rebuild = setState;
          return _host(
            api,
            synced: synced,
            syncFailed: !synced,
            retrySync: retry,
          );
        },
      ),
    );
    await tester.pump();
    await tester.tap(_add);
    await _settle(tester);
    expect(api.claims, ['effort-1']);
    expect(_errorText, findsNothing);
    expect(
      find.text('Deep Run Park, 10 km: your time is on the board.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets(
    'with no way to upload again, a tap on a failed upload still asks the '
    'server, which a background sync may have reached',
    (tester) async {
      final api = _Api();
      await tester.pumpWidget(_host(api, synced: false, syncFailed: true));
      await tester.pump();
      await tester.tap(_add);
      await _settle(tester);
      expect(api.scoredReads, 1);
      expect(api.claims, ['effort-1']);
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets(
    'a time the server already counts says it is on the board: no button, '
    'no "Not on the board", no refusal',
    (tester) async {
      final api = _Api(rows: [_row(state: 'ok')]);
      await tester.pumpWidget(_host(api, synced: false));
      await tester.pump();
      await tester.tap(_add);
      await tester.pump();
      await tester.pumpWidget(_host(api));
      await _settle(tester);
      expect(
        find.text('Deep Run Park, 10 km: your time is on the board.'),
        findsOneWidget,
      );
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.text('Not on the board'), findsNothing);
      expect(find.textContaining("can't be added"), findsNothing);
      expect(find.textContaining('You also ran'), findsNothing);
      expect(api.claims, isEmpty);
    },
  );

  testWidgets('a standing time the run keeps from counting is not said to be on the board', (
    tester,
  ) async {
    final api = _Api(rows: [
      {..._row(state: 'ok'), 'counts_on_boards': false},
    ]);
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    expect(find.textContaining("isn't counted on the board"), findsOneWidget);
    expect(find.textContaining('is on the board'), findsNothing);
  });

  testWidgets(
    'a claim refused because the time was added elsewhere reads the times '
    'again and says where it stands',
    (tester) async {
      final api = _SwitchingApi();
      await tester.pumpWidget(_host(api));
      await _settle(tester);
      expect(_add, findsOneWidget);
      api.current = [_row(state: 'ok')];
      await tester.tap(_add);
      await _settle(tester);
      expect(api.claims, ['effort-1']);
      expect(find.byType(OutlinedButton), findsNothing);
      expect(
        find.text('Deep Run Park, 10 km: your time is on the board.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('the lines use the short name, the phone\'s and the server\'s', (
    tester,
  ) async {
    final api = _Api(
      rows: [
        {..._row(), 'course_short_name': 'Deep Run 10K', 'global_segment_id': 'seg-1'},
      ],
    );
    const covered = [
      (name: 'Deep Run 10K', timeSeconds: 2892.4, segmentId: 'seg-1', routeId: null, groupRun: false),
    ];
    await tester.pumpWidget(_host(api, synced: false, covered: covered));
    await tester.pump();
    expect(find.text('You also ran Deep Run 10K in 48:12'), findsOneWidget);
    await tester.tap(_add);
    await tester.pump();
    await tester.pumpWidget(_host(api, covered: covered));
    await _settle(tester);
    expect(api.claims, ['effort-1']);
    expect(
      find.text('Deep Run 10K: your time is on the board.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a waiting tap fails in words when the upload then fails', (
    tester,
  ) async {
    final api = _Api();
    await tester.pumpWidget(_host(api, synced: false));
    await tester.pump();
    await tester.tap(_add);
    await tester.pump();
    await tester.pumpWidget(_host(api, synced: false, syncFailed: true));
    await tester.pump();
    expect(_errorText, findsOneWidget);
    expect(_add, findsOneWidget);
    expect(api.claims, isEmpty);
  });

  testWidgets(
    'reads that keep failing give up: a waiting tap fails in words and the '
    'summary is untouched',
    (tester) async {
      final api = _Api(readFailures: 99);
      await tester.pumpWidget(_host(api, pollAttempts: 2));
      await _settle(tester);
      await tester.tap(_add);
      await tester.pump();
      expect(_errorText, findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(api.scoredReads, 2);
      expect(_errorText, findsOneWidget);
      expect(find.text(_line), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);
      expect(api.claims, isEmpty);

      await tester.pump(const Duration(seconds: 10));
      expect(api.scoredReads, 2, reason: 'no read after giving up');
    },
  );

  testWidgets('the server timing no such course takes the line away', (
    tester,
  ) async {
    final api = _Api(rows: const []);
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    expect(find.textContaining('You also ran'), findsNothing);
    expect(_add, findsNothing);
  });

  testWidgets('a waiting tap the server then has no time for is refused', (
    tester,
  ) async {
    final api = _Api(rows: const []);
    await tester.pumpWidget(_host(api, synced: false));
    await tester.pump();
    await tester.tap(_add);
    await tester.pump();
    await tester.pumpWidget(_host(api));
    await _settle(tester);
    expect(
      find.text("This time can't be added to the board any more."),
      findsOneWidget,
    );
    expect(find.text(_line), findsOneWidget);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNull,
    );
    expect(api.claims, isEmpty);
  });

  testWidgets('signed out, the time shows with no button', (tester) async {
    await tester.pumpWidget(_host(_Api(viewerId: null)));
    await _settle(tester);
    expect(find.text(_line), findsOneWidget);
    expect(find.byType(OutlinedButton), findsNothing);
  });

  testWidgets('the summary still fits at 2x text on a compact pane', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(_Api(), textScale: 2, size: const Size(360, 324)),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('You also ran'), findsOneWidget);
  });

  const checking =
      'Your time is being checked for the board. This can take a few minutes.';
  const afterUpload =
      'Your time will be checked for the board once this run has uploaded.';
  List<CoveredCourse> covered(bool? groupRun) => [
    (
      name: _name,
      timeSeconds: 2892.4,
      segmentId: null,
      routeId: null,
      groupRun: groupRun,
    ),
  ];

  testWidgets(
    "a group run's time is being checked until the server says it is on the "
    'board, with no button to press',
    (tester) async {
      final api = _Api(rows: [_row(state: 'ok')], scoredAfter: 2);
      await tester.pumpWidget(
        _host(api, synced: false, covered: covered(true)),
      );
      await tester.pump();
      expect(find.text(_line), findsOneWidget);
      expect(find.text(afterUpload), findsOneWidget);
      expect(find.text('Not on the board'), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);

      await tester.pumpWidget(_host(api, covered: covered(true)));
      await _settle(tester);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(afterUpload), findsNothing);
      expect(find.text('Not on the board'), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);

      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(
        find.text('Deep Run Park, 10 km: your time is on the board.'),
        findsOneWidget,
      );
      expect(find.text(checking), findsNothing);
      expect(api.claims, isEmpty);
    },
  );

  testWidgets(
    "a group run's time the server leaves unclaimed gets the button and "
    '"Not on the board"',
    (tester) async {
      await tester.pumpWidget(_host(_Api(), covered: covered(true)));
      await _settle(tester);
      expect(find.text('Not on the board'), findsOneWidget);
      expect(find.text(checking), findsNothing);
      expect(_add, findsOneWidget);
    },
  );

  testWidgets(
    'a server that has not answered by the last read leaves the time being '
    'checked, not off the board',
    (tester) async {
      final api = _Api(scoredAfter: 99);
      await tester.pumpWidget(
        _host(api, covered: covered(true), pollAttempts: 2),
      );
      await _settle(tester);
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(api.scoredReads, 2);
      expect(find.text(checking), findsOneWidget);
      expect(find.text('Not on the board'), findsNothing);
    },
  );

  testWidgets(
    'a failed upload says the check waits for the upload',
    (tester) async {
      await tester.pumpWidget(
        _host(_Api(), synced: false, syncFailed: true, covered: covered(true)),
      );
      await tester.pump();
      expect(find.text(afterUpload), findsOneWidget);
      expect(find.text(checking), findsNothing);
    },
  );

  testWidgets(
    'a time the phone cannot place is being checked, and can still be added',
    (tester) async {
      final api = _Api(scoredAfter: 2);
      await tester.pumpWidget(_host(api, covered: covered(null)));
      await _settle(tester);
      expect(find.text(checking), findsOneWidget);
      expect(find.text('Not on the board'), findsNothing);
      await tester.tap(_add);
      await tester.pump(const Duration(seconds: 3));
      await _settle(tester);
      expect(api.claims, ['effort-1']);
      await tester.pump(const Duration(seconds: 5));
    },
  );

  testWidgets('signed out, nothing is said to be checked', (tester) async {
    await tester.pumpWidget(
      _host(_Api(viewerId: null), synced: false, covered: covered(null)),
    );
    await _settle(tester);
    expect(find.text('Not on the board'), findsOneWidget);
    expect(find.text(afterUpload), findsNothing);
  });

  testWidgets('the checking line fits at 2x text on a compact pane', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        _Api(scoredAfter: 99),
        covered: covered(null),
        pollAttempts: 1,
        textScale: 2,
        size: const Size(360, 324),
      ),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull);
    expect(find.text(checking), findsOneWidget);
  });
}
