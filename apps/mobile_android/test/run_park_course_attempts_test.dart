import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/park_courses.dart' show RunParkCourseTime, parseParkCourseAppealStatus;
import '../lib/widgets/board_flag_dialog.dart' show kFlagNoteMax;
import '../lib/widgets/park_course_fix_dialogs.dart' show appealNoteValid;
import '../lib/course_timing_note.dart';
import '../lib/widgets/run_park_course_attempts.dart';

ParkCourseAttempt _attempt(
  ParkCourseAttemptOutcome outcome, {
  int progressM = 2100,
  int courseM = 5000,
  int? missedCheckpoint,
  int checkpointCount = 4,
}) => ParkCourseAttempt(
  parkCourseId: 'course-${outcome.name}',
  courseName: 'Beaver Lake Trail',
  parkName: 'Pocahontas State Park',
  region: 'US-VA',
  parkSlug: 'pocahontas',
  courseSlug: 'beaver-lake-trail',
  outcome: outcome,
  progressM: progressM,
  courseM: courseM,
  missedCheckpoint: missedCheckpoint,
  checkpointCount: checkpointCount,
);

class _FakeApi extends ApiClient {
  _FakeApi({
    this.viewerId = 'owner-1',
    this.attempts = const [],
    this.fail = false,
    this.gate,
    this.resolves = false,
    this.times = const [],
  });

  final List<Map<String, dynamic>> times;

  final String? viewerId;
  final List<ParkCourseAttempt> attempts;
  final bool fail;
  final Completer<void>? gate;
  final bool resolves;
  int reads = 0;
  final opened = <String>[];
  final appeals = <String>[];

  @override
  Future<String> appealSegmentEffort({
    required String effortId,
    required String notes,
  }) async {
    appeals.add('$effortId: $notes');
    return 'report-1';
  }

  @override
  String? get userId => viewerId;

  @override
  Future<List<ParkCourseAttempt>> fetchParkCourseAttempts(String runId) async {
    reads++;
    if (gate != null) await gate!.future;
    if (fail) throw Exception('offline');
    return attempts;
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async {
    if (gate != null) await gate!.future;
    if (fail) throw Exception('offline');
    return times;
  }

  @override
  Future<({ParkListing park, ParkCourseListing course})?>
  fetchParkCourseBySlugs(String parkSlug, String courseSlug) async {
    opened.add('$parkSlug/$courseSlug');
    if (!resolves) return null;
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

/// A server whose re-score is still queued until [rescore]: the times already
/// count, because `counts_on_boards` reads the live activity type.
class _RescoreApi extends _FakeApi {
  _RescoreApi() : super(times: [_time(counts: false)]);

  Map<String, String?> stamps = {'effort-1': '2027-03-01T09:00:00Z'};
  List<Map<String, dynamic>>? served;
  bool scored = true;
  bool stampsFail = false;
  int timesFailures = 0;
  int stampReads = 0;
  int timeReads = 0;

  void rescore() => stamps = {'effort-1': '2027-03-01T10:00:00Z'};

  @override
  Future<Map<String, String?>> fetchRunEffortStamps(String runId) async {
    stampReads++;
    if (stampsFail) throw Exception('offline');
    return stamps;
  }

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async => scored;

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async {
    timeReads++;
    if (timesFailures > 0) {
      timesFailures--;
      throw Exception('offline');
    }
    return served ?? times;
  }
}

/// Run detail around the section: the saved activity type comes back down.
class _RescoreHost extends StatefulWidget {
  const _RescoreHost(this.api, this.onLanded);
  final ApiClient api;
  final VoidCallback onLanded;

  @override
  State<_RescoreHost> createState() => _RescoreHostState();
}

class _RescoreHostState extends State<_RescoreHost> {
  String _type = 'cycle';

  @override
  Widget build(BuildContext context) => MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: RunParkCourseAttempts(
        api: widget.api,
        runId: 'run-1',
        unit: DistanceUnit.km,
        activityType: _type,
        onCourseTimeLanded: widget.onLanded,
        onChangeActivityType: (type) async {
          setState(() => _type = type);
          return true;
        },
      ),
    ),
  );
}

Future<void> _changeToRun(
  WidgetTester tester,
  _RescoreApi api, {
  VoidCallback? onLanded,
}) async {
  await tester.pumpWidget(_RescoreHost(api, onLanded ?? () {}));
  await tester.pump();
  await tester.tap(find.byKey(const Key('run-park-course-activity')));
  await tester.pump(const Duration(seconds: 1));
  await tester.tap(find.byKey(const Key('park-course-activity-submit')));
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
  expect(find.textContaining('This can take a few minutes'), findsOneWidget);
  api.served = [_time()];
}

Future<void> _checks(WidgetTester tester, int count) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(kCourseTimeRecheckInterval);
    await tester.pump();
  }
}

Future<void> _pump(
  WidgetTester tester,
  ApiClient api, {
  DistanceUnit unit = DistanceUnit.km,
  String? activityType,
  Map<String, dynamic>? metadata,
  Future<bool> Function(String activityType)? onChangeActivityType,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunParkCourseAttempts(
          api: api,
          runId: 'run-1',
          unit: unit,
          activityType: activityType,
          metadata: metadata,
          onChangeActivityType: onChangeActivityType,
        ),
      ),
    ),
  );
  await tester.pump();
}

Map<String, dynamic> _time({
  String state = 'ok',
  String? reason,
  bool counts = true,
  String? appeal,
}) => {
  'effort_id': 'effort-1',
  'course_name': 'Beaver Lake Trail',
  'course_slug': 'beaver-lake-trail',
  'park_name': 'Pocahontas State Park',
  'park_slug': 'pocahontas',
  'region_code': 'US-VA',
  'time_seconds': 1302,
  'season': 2026,
  'season_rank': null,
  'month': 11,
  'month_rank': null,
  'state': state,
  'state_reason': reason,
  'counts_on_boards': counts,
  'appeal_status': appeal,
};

const _barLabel = 'How far along the course you got';

/// The screen reader's value on the progress bar node named [_barLabel].
String _barValue(WidgetTester tester) => tester
    .getSemantics(find.bySemanticsLabel(_barLabel))
    .getSemanticsData()
    .value;

void main() {
  testWidgets(
    'a run that stopped short says how far it got and where to finish',
    (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(
        tester,
        _FakeApi(attempts: [_attempt(ParkCourseAttemptOutcome.stoppedShort)]),
      );
      expect(find.byKey(const Key('run-park-course-attempts')), findsOneWidget);
      expect(
        find.text(
          'Beaver Lake Trail: no time. You ran 2.10 km of 5.00 km. '
          'Run the whole course to get a time.',
        ),
        findsOneWidget,
      );
      expect(find.text('2.10 km of 5.00 km'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Park courses with no time'),
        findsOneWidget,
      );
      expect(_barValue(tester), '2.10 km of 5.00 km');
      handle.dispose();
    },
  );

  testWidgets('the distances follow the runner\'s unit', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(
      tester,
      _FakeApi(
        attempts: [
          _attempt(
            ParkCourseAttemptOutcome.stoppedShort,
            progressM: 1610,
            courseM: 4828,
          ),
        ],
      ),
      unit: DistanceUnit.mi,
    );
    expect(find.text('1.00 mi of 3.00 mi'), findsOneWidget);
    expect(find.textContaining('km'), findsNothing);
    expect(_barValue(tester), '1.00 mi of 3.00 mi');
    handle.dispose();
  });

  testWidgets('progress under a kilometre or a mile reads in the small unit, as on web', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(
        attempts: [
          _attempt(
            ParkCourseAttemptOutcome.stoppedShort,
            progressM: 350,
            courseM: 5000,
          ),
        ],
      ),
    );
    expect(find.text('350 m of 5.00 km'), findsOneWidget);
  });

  testWidgets('progress under a mile reads in yards', (tester) async {
    await _pump(
      tester,
      _FakeApi(
        attempts: [
          _attempt(
            ParkCourseAttemptOutcome.stoppedShort,
            progressM: 350,
            courseM: 5000,
          ),
        ],
      ),
      unit: DistanceUnit.mi,
    );
    expect(find.text('383 yd of 3.11 mi'), findsOneWidget);
  });

  testWidgets('a missed checkpoint names which one, out of how many', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(
        attempts: [
          _attempt(
            ParkCourseAttemptOutcome.skippedCheckpoint,
            missedCheckpoint: 2,
            checkpointCount: 5,
          ),
        ],
      ),
    );
    expect(
      find.text(
        'Beaver Lake Trail: no time. You missed checkpoint 2 of 5. '
        'Stay on the course line to pass every one.',
      ),
      findsOneWidget,
    );
    expect(find.text('2.10 km of 5.00 km'), findsOneWidget);
  });

  testWidgets('running off the course and running it backwards each say so', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(
        attempts: [
          _attempt(ParkCourseAttemptOutcome.offCourse, progressM: 5000),
          _attempt(ParkCourseAttemptOutcome.wrongDirection, progressM: 0),
        ],
      ),
    );
    expect(
      find.text(
        'Beaver Lake Trail: no time. You ran too far off the course. '
        'Stay on the course line.',
      ),
      findsOneWidget,
    );
    expect(
      find.text(
        'Beaver Lake Trail: no time. You ran it the wrong way round. '
        'Follow the arrows on the course map.',
      ),
      findsOneWidget,
    );
    expect(find.text('5.00 km of 5.00 km'), findsOneWidget);
    expect(find.text('0 m of 5.00 km'), findsOneWidget);
  });

  testWidgets('a gap at the finish says the recording could not be timed', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(
        attempts: [_attempt(ParkCourseAttemptOutcome.gpsGap, progressM: 5000)],
      ),
    );
    expect(
      find.text(
        "Beaver Lake Trail: no time. Your recording has a gap where you "
        "reached the finish, so we couldn't time it. Keep recording until "
        "you're past the line.",
      ),
      findsOneWidget,
    );
    expect(find.text('5.00 km of 5.00 km'), findsOneWidget);
  });

  testWidgets('a card opens its course', (tester) async {
    final api = _FakeApi(
      attempts: [_attempt(ParkCourseAttemptOutcome.stoppedShort)],
      resolves: true,
    );
    await _pump(tester, api);
    await tester.tap(
      find.byKey(const Key('run-park-course-attempt-course-stoppedShort')),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(api.opened, ['pocahontas/beaver-lake-trail']);
    final screen = tester.widget<ParkCourseScreen>(
      find.byType(ParkCourseScreen),
    );
    expect(screen.course?.course.slug, 'beaver-lake-trail');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a course that can no longer be opened says so', (tester) async {
    final api = _FakeApi(
      attempts: [_attempt(ParkCourseAttemptOutcome.offCourse)],
    );
    await _pump(tester, api);
    await tester.tap(
      find.byKey(const Key('run-park-course-attempt-course-offCourse')),
    );
    await tester.pump();
    expect(find.text("Couldn't open this course."), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nothing shows while loading or for a run with no attempt', (
    tester,
  ) async {
    final gate = Completer<void>();
    await _pump(tester, _FakeApi(gate: gate));
    expect(find.byKey(const Key('run-park-course-attempts')), findsNothing);
    gate.complete();
    await tester.pump();
    expect(find.byKey(const Key('run-park-course-attempts')), findsNothing);
  });

  testWidgets('a signed-out viewer is never asked for', (tester) async {
    final api = _FakeApi(
      viewerId: null,
      attempts: [_attempt(ParkCourseAttemptOutcome.stoppedShort)],
    );
    await _pump(tester, api);
    expect(api.reads, 0);
    expect(find.byKey(const Key('run-park-course-attempts')), findsNothing);
  });

  testWidgets('a failed read leaves the section out and shows no error', (
    tester,
  ) async {
    final api = _FakeApi(
      fail: true,
      attempts: [_attempt(ParkCourseAttemptOutcome.stoppedShort)],
    );
    await _pump(tester, api);
    expect(api.reads, 1);
    expect(find.byKey(const Key('run-park-course-attempts')), findsNothing);
    expect(find.byType(TextButton), findsNothing);
  });

  test('the bar fraction is clamped to the course', () {
    expect(
      parkCourseAttemptFraction(
        _attempt(ParkCourseAttemptOutcome.stoppedShort, progressM: 2500),
      ),
      0.5,
    );
    expect(
      parkCourseAttemptFraction(
        _attempt(ParkCourseAttemptOutcome.offCourse, progressM: 6000),
      ),
      1.0,
    );
  });

  group('appealNoteValid (decisions § 2669)', () {
    test('an empty or blank note is allowed', () {
      expect(appealNoteValid(''), isTrue);
      expect(appealNoteValid('   '), isTrue);
    });

    test('the limit counts code points, not UTF-16 units', () {
      expect(appealNoteValid('a' * kFlagNoteMax), isTrue);
      expect(appealNoteValid('a' * (kFlagNoteMax + 1)), isFalse);
      expect(appealNoteValid('\u{1F3C3}' * kFlagNoteMax), isTrue);
    });
  });

  group('why a time is off the board (issue #1455)', () {
    testWidgets('an excluded time names the course, the time and the reason', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(
          times: [
            _time(state: 'excluded', reason: 'The pace is faster than a person can run.'),
          ],
        ),
      );
      expect(find.byKey(const Key('run-park-course-standing')), findsOneWidget);
      expect(
        find.text(
          "Beaver Lake Trail: your 21:42 isn't on the board. The pace is faster than a person can run.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('an under-review time says it is off until someone checks it', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(state: 'under_review')]),
      );
      expect(
        find.text(
          "Beaver Lake Trail: your 21:42 is under review, and it's off the board until someone has checked it.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('an ok time on a run that counts says nothing', (tester) async {
      await _pump(tester, _FakeApi(times: [_time()]));
      expect(find.byKey(const Key('run-park-course-standing')), findsNothing);
    });

    testWidgets('a ride says its activity type keeps the times off', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        activityType: 'cycle',
      );
      expect(
        find.textContaining('because its activity type is Cycle'),
        findsOneWidget,
      );
    });

    testWidgets('a manual import says it was entered by hand', (tester) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        metadata: {'import_provenance': 'manual'},
      );
      expect(find.textContaining('entered by hand'), findsOneWidget);
    });

    testWidgets('a mocked-location refusal says to record again', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(
          attempts: [
            _attempt(ParkCourseAttemptOutcome.mockedLocation, progressM: 5000),
          ],
        ),
      );
      expect(
        find.text(
          "Beaver Lake Trail: no time. Some of your location fixes came from a mock-location app, so the time can't count. Turn mock location off and record the course again.",
        ),
        findsOneWidget,
      );
    });

    testWidgets('a counted time says nothing, whatever the metadata says', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(times: [_time()]),
        metadata: {'import_provenance': 'manual'},
      );
      expect(find.byKey(const Key('run-park-course-standing')), findsNothing);
    });

    testWidgets('an excluded time offers a review; sending it files the appeal', (
      tester,
    ) async {
      final api = _FakeApi(times: [_time(state: 'excluded', reason: 'Too fast.')]);
      await _pump(tester, api);
      await tester.tap(find.byKey(const Key('run-park-course-appeal-effort-1')));
      await tester.pumpAndSettle();
      expect(find.text('Ask for a review?'), findsOneWidget);
      expect(find.text('Beaver Lake Trail · 21:42'), findsOneWidget);
      final submit = find.byKey(const Key('park-course-appeal-submit'));
      // The note is optional (decisions § 2669).
      expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
      expect(find.text('Optional'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('park-course-appeal-note')),
        '  I ran it on foot.  ',
      );
      await tester.pump();
      await tester.tap(submit);
      await tester.pump();
      await tester.pump();
      expect(api.appeals, ['effort-1: I ran it on foot.']);
      expect(
        find.byKey(const Key('run-park-course-appeal-requested-effort-1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('run-park-course-appeal-effort-1')), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('an appeal with no note is filed', (tester) async {
      final api = _FakeApi(times: [_time(state: 'under_review')]);
      await _pump(tester, api);
      await tester.tap(find.byKey(const Key('run-park-course-appeal-effort-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('park-course-appeal-submit')));
      await tester.pump();
      await tester.pump();
      expect(api.appeals, ['effort-1: ']);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a pending appeal from the server reads as requested, with no button', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(state: 'excluded', reason: 'Too fast.', appeal: 'pending')]),
      );
      expect(
        find.byKey(const Key('run-park-course-appeal-requested-effort-1')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('run-park-course-appeal-effort-1')), findsNothing);
    });

    testWidgets('a reviewed appeal says a person kept it off, beside their reason', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(
          times: [
            _time(
              state: 'excluded',
              reason: 'Faster than the course allows on foot.',
              appeal: 'reviewed',
            ),
          ],
        ),
      );
      expect(
        find.byKey(const Key('run-park-course-appeal-reviewed-effort-1')),
        findsOneWidget,
      );
      expect(
        find.text('Reviewed: a person checked this time and kept it off the board.'),
        findsOneWidget,
      );
      expect(find.textContaining('Faster than the course allows on foot.'), findsOneWidget);
      expect(find.byKey(const Key('run-park-course-appeal-effort-1')), findsNothing);
    });

    test('appealView: reviewed outranks requested; one sent here reads as requested', () {
      StandingNote note(String? status) => StandingNote('e1', '', appealStatus: status);
      expect(appealView(note(null), {}), AppealView.ask);
      expect(appealView(note(null), {'e1'}), AppealView.requested);
      expect(appealView(note(null), {'e2'}), AppealView.ask);
      expect(appealView(note('pending'), {}), AppealView.requested);
      expect(appealView(note('reviewed'), {'e1'}), AppealView.reviewed);
    });

    test('parseParkCourseAppealStatus: the two known states, anything else none', () {
      expect(parseParkCourseAppealStatus('pending'), 'pending');
      expect(parseParkCourseAppealStatus('reviewed'), 'reviewed');
      expect(parseParkCourseAppealStatus(null), isNull);
      expect(parseParkCourseAppealStatus('decided'), isNull);
    });

    test('appealNoteValid: optional, at most 500 code points after trimming', () {
      expect(appealNoteValid(''), isTrue);
      expect(appealNoteValid('   '), isTrue);
      expect(appealNoteValid('x' * 500), isTrue);
      expect(appealNoteValid(' ${'x' * 500} '), isTrue);
      expect(appealNoteValid('x' * 501), isFalse);
      expect(appealNoteValid('🏃' * 500), isTrue);
    });

    testWidgets('a ride offers the activity change and saves the chosen type', (
      tester,
    ) async {
      final changed = <String>[];
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        activityType: 'cycle',
        onChangeActivityType: (type) async {
          changed.add(type);
          return true;
        },
      );
      await tester.tap(find.byKey(const Key('run-park-course-activity')));
      await tester.pumpAndSettle();
      expect(find.text("Change this run's activity type?"), findsOneWidget);
      expect(find.byKey(const ValueKey('park-course-activity-cycle')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('park-course-activity-walk')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('park-course-activity-submit')));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(changed, ['walk']);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a ride with no edit path offers no change', (tester) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        activityType: 'cycle',
      );
      expect(find.byKey(const Key('run-park-course-activity')), findsNothing);
    });

    testWidgets('a run already on foot says its times are being checked again', (
      tester,
    ) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        activityType: 'run',
        onChangeActivityType: (_) async => true,
      );
      expect(find.textContaining('being checked again'), findsOneWidget);
      expect(find.byKey(const Key('run-park-course-activity')), findsNothing);
    });

    test('parkCourseTimesRechecking: only an uncounted ok time on a run already on foot', () {
      final off = [RunParkCourseTime.fromRow(_time(counts: false))];
      expect(parkCourseTimesRechecking(off, {}, 'run'), isTrue);
      expect(parkCourseTimesRechecking(off, {}, null), isTrue);
      expect(parkCourseTimesRechecking(off, {}, 'cycle'), isFalse);
      expect(
        parkCourseTimesRechecking(off, {'import_provenance': 'manual'}, 'run'),
        isFalse,
      );
      expect(
        parkCourseTimesRechecking([RunParkCourseTime.fromRow(_time())], {}, 'run'),
        isFalse,
      );
      expect(
        parkCourseTimesRechecking(
          [RunParkCourseTime.fromRow(_time(state: 'excluded', counts: false))],
          {},
          'run',
        ),
        isFalse,
      );
      expect(parkCourseTimesRechecking([], {}, 'run'), isFalse);
    });

    testWidgets('the note stays while the re-score is queued and goes once it has run', (
      tester,
    ) async {
      final api = _RescoreApi();
      var landed = 0;
      await _changeToRun(tester, api, onLanded: () => landed++);
      final reads = api.timeReads;
      await _checks(tester, 3);
      expect(find.textContaining('This can take a few minutes'), findsOneWidget);
      expect(api.timeReads, reads);

      api.rescore();
      api.scored = false;
      await _checks(tester, 1);
      expect(api.timeReads, reads, reason: 'the attempts are not written yet');

      api.scored = true;
      await _checks(tester, 1);
      expect(find.textContaining('This can take a few minutes'), findsNothing);
      expect(landed, 1);
      final stampReads = api.stampReads;
      await _checks(tester, 3);
      expect(api.stampReads, stampReads);
    });

    testWidgets('a times read that fails after the re-score is tried again', (
      tester,
    ) async {
      final api = _RescoreApi();
      var landed = 0;
      await _changeToRun(tester, api, onLanded: () => landed++);
      final reads = api.timeReads;
      api
        ..rescore()
        ..timesFailures = 1;
      await _checks(tester, 1);
      expect(api.timeReads, reads + 1);
      expect(find.textContaining('This can take a few minutes'), findsOneWidget);
      expect(landed, 0);

      await _checks(tester, 1);
      expect(api.timeReads, reads + 2);
      expect(find.textContaining('This can take a few minutes'), findsNothing);
      expect(landed, 1);
      final stampReads = api.stampReads;
      await _checks(tester, 3);
      expect(api.stampReads, stampReads);
    });

    testWidgets('times reads that keep failing end at the cap', (tester) async {
      final api = _RescoreApi();
      await _changeToRun(tester, api);
      final reads = api.timeReads;
      api
        ..rescore()
        ..timesFailures = 99;
      await _checks(tester, kCourseTimeRecheckCap + 3);
      expect(api.timeReads - reads, kCourseTimeRecheckCap);
    });

    testWidgets('at the cap the times are read once more and the checks end', (
      tester,
    ) async {
      final api = _RescoreApi();
      await _changeToRun(tester, api);
      final reads = api.timeReads;
      await _checks(tester, kCourseTimeRecheckCap - 1);
      expect(api.timeReads, reads);
      await _checks(tester, 1);
      expect(api.timeReads, reads + 1);
      final stampReads = api.stampReads;
      await _checks(tester, 3);
      expect(api.stampReads, stampReads);
      expect(api.timeReads, reads + 1);
    });

    testWidgets('a failed check says nothing about the re-score', (tester) async {
      final api = _RescoreApi();
      await _changeToRun(tester, api);
      final reads = api.timeReads;
      api.stampsFail = true;
      await _checks(tester, 2);
      expect(api.timeReads, reads);
      expect(find.textContaining('This can take a few minutes'), findsOneWidget);
    });

    testWidgets('no check runs in the background, and one runs on return', (
      tester,
    ) async {
      final api = _RescoreApi();
      await _changeToRun(tester, api);
      final before = api.stampReads;
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await _checks(tester, 4);
      expect(api.stampReads, before);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(api.stampReads, before + 1);
      await _checks(tester, 1);
      expect(api.stampReads, before + 2);
    });

    testWidgets('a manual import offers neither fix', (tester) async {
      await _pump(
        tester,
        _FakeApi(times: [_time(counts: false)]),
        activityType: 'cycle',
        metadata: {'import_provenance': 'manual'},
        onChangeActivityType: (_) async => true,
      );
      expect(find.byKey(const Key('run-park-course-activity')), findsNothing);
      expect(find.byType(OutlinedButton), findsNothing);
    });

    test('the on-foot types match the boards; a missing type is a run', () {
      expect(kOnFootActivityTypes, ['run', 'walk', 'hike', 'stroller']);
      expect(isOnFootActivity(null), isTrue);
      expect(isOnFootActivity('stroller'), isTrue);
      expect(isOnFootActivity('cycle'), isFalse);
    });

    test('provenance names its own reason, else the activity type', () {
      expect(runBoardBlock(null), RunBoardBlock.activity);
      expect(runBoardBlock({'import_provenance': 'recorded'}), RunBoardBlock.activity);
      expect(runBoardBlock({'import_provenance': 'trainer'}), RunBoardBlock.trainer);
      expect(runBoardBlock({'import_provenance': 'flagged'}), RunBoardBlock.flagged);
      expect(runBoardBlock({'import_provenance': 'gps'}), RunBoardBlock.imported);
    });
  });
}
