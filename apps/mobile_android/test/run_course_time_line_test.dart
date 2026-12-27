import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/course_timing_note.dart';
import '../lib/widgets/run_park_course_attempts.dart';
import '../lib/widgets/run_park_course_chips.dart';
import 'pump_until.dart';

class _FakeApi extends ApiClient {
  _FakeApi({this.times = const [], this.fail = false, this.scored = false});

  List<Map<String, dynamic>> times;
  bool fail;
  bool scored;
  bool scoredFails = false;
  bool scoredHangs = false;
  int timeReads = 0;
  int scoredReads = 0;

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async {
    scoredReads++;
    if (scoredHangs) return Completer<bool>().future;
    if (fail || scoredFails) throw Exception('offline');
    return scored;
  }

  @override
  String? get userId => 'owner-1';

  @override
  Future<List<ParkCourseAttempt>> fetchParkCourseAttempts(String runId) async {
    if (fail) throw Exception('offline');
    return const [];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async {
    timeReads++;
    if (fail) throw Exception('offline');
    return times;
  }
}

const _line = Key('run-course-time-line');
const _pending =
    'Your course time is not ready yet. It shows here once this run has '
    'uploaded and been checked.';
const _notStarted =
    'No course time for this run. The clock never started because you did '
    'not set off from inside the start box.';

final _ended = DateTime.utc(2027, 3, 1, 9);

Future<void> _pump(
  WidgetTester tester,
  _FakeApi api, {
  Map<String, dynamic>? metadata,
  Duration since = const Duration(minutes: 5),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunParkCourseAttempts(
          api: api,
          runId: 'run-1',
          unit: DistanceUnit.km,
          metadata: metadata,
          endedAt: _ended,
          now: () => _ended.add(since),
        ),
      ),
    ),
  );
  await tester.pump();
}

final _time = <String, dynamic>{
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
  'state': 'ok',
  'state_reason': null,
  'counts_on_boards': true,
  'appeal_status': null,
};

void main() {
  testWidgets('a finished course with no time yet says it is pending', (
    tester,
  ) async {
    await _pump(tester, _FakeApi(), metadata: {'course_timing': 'finished'});
    await pumpUntil(
      tester,
      () => find.byKey(_line).evaluate().isNotEmpty,
      describe: 'the course time line',
    );
    expect(find.text(_pending), findsOneWidget);
  });

  testWidgets('timing that never started says so and why', (tester) async {
    await _pump(tester, _FakeApi(), metadata: {'course_timing': 'not_started'});
    await pumpUntil(
      tester,
      () => find.byKey(_line).evaluate().isNotEmpty,
      describe: 'the course time line',
    );
    expect(find.text(_notStarted), findsOneWidget);
  });

  testWidgets('a run on no course shows no line', (tester) async {
    await _pump(tester, _FakeApi(), metadata: {'activity_type': 'run'});
    await tester.pump();
    expect(find.byKey(_line), findsNothing);
  });

  testWidgets('a time the runner added on another course keeps the line', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(times: [
        {..._time, 'added_by_runner': true},
      ]),
      metadata: {'course_timing': 'finished'},
    );
    await pumpUntil(
      tester,
      () => find.byKey(_line).evaluate().isNotEmpty,
      describe: 'the course time line',
    );
    expect(find.text(_pending), findsOneWidget);
  });

  testWidgets('a time on the run replaces the line', (tester) async {
    await _pump(
      tester,
      _FakeApi(times: [_time]),
      metadata: {'course_timing': 'finished'},
    );
    await tester.pump();
    expect(find.byKey(_line), findsNothing);
  });

  testWidgets('a run the server scored onto no course shows no line', (
    tester,
  ) async {
    final api = _FakeApi(scored: true);
    await _pump(tester, api, metadata: {'course_timing': 'finished'});
    await tester.pump();
    expect(api.scoredReads, 1);
    expect(find.byKey(_line), findsNothing);
  });

  testWidgets(
    'the times wait for the scored read, which gives up after four seconds',
    (tester) async {
      final api = _FakeApi()..scoredHangs = true;
      await _pump(tester, api, metadata: {'course_timing': 'finished'});
      await tester.pump(
        kCourseScoredReadTimeout - const Duration(milliseconds: 100),
      );
      expect(api.scoredReads, 1);
      expect(api.timeReads, 0);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();
      expect(api.timeReads, 1);
      expect(find.text(_pending), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a failed scored read leaves a fresh run pending', (
    tester,
  ) async {
    final api = _FakeApi()..scoredFails = true;
    await _pump(tester, api, metadata: {'course_timing': 'started'});
    await pumpUntil(
      tester,
      () => find.byKey(_line).evaluate().isNotEmpty,
      describe: 'the course time line',
    );
    expect(find.text(_pending), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a run the recorder never timed does not ask the server', (
    tester,
  ) async {
    final api = _FakeApi();
    await _pump(tester, api, metadata: {'course_timing': 'not_started'});
    await tester.pump();
    final plain = _FakeApi();
    await _pump(tester, plain, metadata: {'activity_type': 'run'});
    await tester.pump();
    expect(api.scoredReads, 0);
    expect(plain.scoredReads, 0);
  });

  testWidgets(
    'with no answer from the server, pending stops a day after the run ended',
    (tester) async {
      await _pump(
        tester,
        _FakeApi(),
        metadata: {'course_timing': 'finished'},
        since: const Duration(hours: 24),
      );
      await tester.pump();
      expect(find.byKey(_line), findsNothing);
    },
  );

  testWidgets('a failed read shows no line and no error', (tester) async {
    await _pump(
      tester,
      _FakeApi(fail: true),
      metadata: {'course_timing': 'not_started'},
    );
    await tester.pump();
    expect(find.byKey(_line), findsNothing);
    expect(tester.takeException(), isNull);
  });

  const every = Duration(seconds: 30);

  Future<void> pumpDetail(WidgetTester tester, _FakeApi api) async {
    var refresh = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                RunParkCourseChips(api: api, runId: 'run-1', refresh: refresh),
                RunParkCourseAttempts(
                  api: api,
                  runId: 'run-1',
                  unit: DistanceUnit.km,
                  metadata: const {'course_timing': 'finished'},
                  endedAt: _ended,
                  now: () => _ended.add(const Duration(minutes: 5)),
                  recheckInterval: every,
                  onCourseTimeLanded: () => setState(() => refresh++),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text(_pending).evaluate().isNotEmpty,
      describe: 'the pending line',
    );
  }

  testWidgets(
      'a pending time shows as soon as the server has it, without reopening',
      (tester) async {
    final api = _FakeApi();
    await pumpDetail(tester, api);
    expect(find.textContaining('Beaver Lake Trail'), findsNothing);

    api.times = [_time];
    await tester.pump(every);
    await pumpUntil(
      tester,
      () => find.textContaining('Beaver Lake Trail').evaluate().isNotEmpty,
      describe: 'the course time chip',
    );
    expect(find.byKey(_line), findsNothing);

    final reads = api.timeReads;
    await tester.pump(every * 3);
    expect(api.timeReads, reads, reason: 'no read once the line is not pending');
  });

  testWidgets(
    'an unclaimed time on another course shows, and the chosen one is still waited for',
    (tester) async {
      final api = _FakeApi();
      await pumpDetail(tester, api);

      final unclaimed = {
        ..._time,
        'effort_id': 'effort-2',
        'course_name': 'Old Mill Loop',
        'state': 'unclaimed',
        'counts_on_boards': false,
      };
      api.times = [unclaimed];
      await tester.pump(every);
      await pumpUntil(
        tester,
        () => find.textContaining('Old Mill Loop').evaluate().isNotEmpty,
        describe: 'the unclaimed time',
      );
      expect(find.text(_pending), findsOneWidget);

      final reads = api.timeReads;
      await tester.pump(every);
      await tester.pump();
      expect(
        api.timeReads,
        reads + 1,
        reason: 'an unchanged list does not have the chips read again',
      );
      expect(find.text(_pending), findsOneWidget);

      api.times = [unclaimed, _time];
      await tester.pump(every);
      await pumpUntil(
        tester,
        () => find.textContaining('Beaver Lake Trail').evaluate().isNotEmpty,
        describe: 'the course time chip',
      );
      expect(find.byKey(_line), findsNothing);
    },
  );

  testWidgets(
    'the pending line goes when the server says the run was scored, with no time',
    (tester) async {
      final api = _FakeApi();
      await pumpDetail(tester, api);

      api.scored = true;
      await tester.pump(every);
      await pumpUntil(
        tester,
        () => find.byKey(_line).evaluate().isEmpty,
        describe: 'the pending line going',
      );
      expect(find.textContaining('Beaver Lake Trail'), findsNothing);

      final reads = api.scoredReads;
      await tester.pump(every * 3);
      expect(api.scoredReads, reads, reason: 'no read once the run is scored');
    },
  );

  testWidgets('a failed re-read keeps the line and the next one still lands', (
    tester,
  ) async {
    final api = _FakeApi();
    await pumpDetail(tester, api);

    api.fail = true;
    await tester.pump(every);
    await tester.pump();
    expect(find.text(_pending), findsOneWidget);
    expect(tester.takeException(), isNull);

    api
      ..fail = false
      ..times = [_time];
    await tester.pump(every);
    await pumpUntil(
      tester,
      () => find.byKey(_line).evaluate().isEmpty,
      describe: 'the pending line going',
    );
  });

  testWidgets('the re-reads stop at the cap and when the screen closes', (
    tester,
  ) async {
    final api = _FakeApi();
    await pumpDetail(tester, api);
    final first = api.timeReads;
    for (var i = 0; i < kCourseTimeRecheckCap + 5; i++) {
      await tester.pump(every);
      await tester.pump();
    }
    expect(api.timeReads - first, kCourseTimeRecheckCap);

    final api2 = _FakeApi();
    await pumpDetail(tester, api2);
    final before = api2.timeReads;
    await tester.pumpWidget(const SizedBox());
    await tester.pump(every * 2);
    expect(api2.timeReads, before);
  });

  testWidgets('no re-read runs in the background, and one runs on return', (
    tester,
  ) async {
    final api = _FakeApi();
    await pumpDetail(tester, api);
    final before = api.timeReads;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(every * 4);
    await tester.pump();
    expect(api.timeReads, before);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
    expect(api.timeReads, before + 1);
    await tester.pump(every);
    await tester.pump();
    expect(api.timeReads, before + 2);
  });

  testWidgets('a return with nothing pending reads nothing', (tester) async {
    final api = _FakeApi(times: [_time]);
    await _pump(tester, api, metadata: {'course_timing': 'finished'});
    await tester.pump();
    final before = api.timeReads;
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(every);
    expect(api.timeReads, before);
  });
}
