import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/board_prompt.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/widgets/run_park_course_attempts.dart';

class _FakeApi extends ApiClient {
  _FakeApi({this.viewerId = 'owner-1', this.times = const []});

  final String? viewerId;
  final List<Map<String, dynamic>> times;

  @override
  String? get userId => viewerId;

  @override
  Future<List<ParkCourseAttempt>> fetchParkCourseAttempts(String runId) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async => times;
}

Map<String, dynamic> _time({
  String state = 'ok',
  String? reason,
  bool counts = true,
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
  'appeal_status': null,
};

const _prompt = Key('run-board-prompt');
const _body =
    'Other runners cannot see your 21:42 on Beaver Lake Trail because this run '
    'is private. Making it public shows the run and its track to anyone, with '
    'your privacy zones cut out.';

class _Taps {
  int makePublic = 0;
  int dismiss = 0;
}

Future<_Taps> _pump(
  WidgetTester tester,
  ApiClient api, {
  bool isPrivate = true,
  bool dismissed = false,
  bool wired = true,
  Locale locale = const Locale('en'),
}) async {
  final taps = _Taps();
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunParkCourseAttempts(
          api: api,
          runId: 'run-1',
          unit: DistanceUnit.km,
          isPrivate: isPrivate,
          boardPromptDismissed: dismissed,
          onMakePublic: wired ? () => taps.makePublic++ : null,
          onDismissBoardPrompt: wired ? () => taps.dismiss++ : null,
        ),
      ),
    ),
  );
  await tester.pump();
  return taps;
}

void main() {
  testWidgets(
    'a private run with a counted time asks, naming the course and the time',
    (tester) async {
      await _pump(tester, _FakeApi(times: [_time()]));
      expect(find.byKey(_prompt), findsOneWidget);
      expect(find.text('Show this run on the board?'), findsOneWidget);
      expect(find.text(_body), findsOneWidget);
    },
  );

  testWidgets('Make public and Not now each call the screen, and only that', (
    tester,
  ) async {
    final taps = await _pump(tester, _FakeApi(times: [_time()]));
    await tester.tap(find.byKey(const Key('run-board-prompt-make-public')));
    expect((taps.makePublic, taps.dismiss), (1, 0));
    await tester.tap(find.widgetWithText(TextButton, 'Not now'));
    expect((taps.makePublic, taps.dismiss), (1, 1));
  });

  testWidgets('a run answered Not now is not asked about', (tester) async {
    await _pump(tester, _FakeApi(times: [_time()]), dismissed: true);
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('a run that is not private is not asked about', (tester) async {
    await _pump(tester, _FakeApi(times: [_time()]), isPrivate: false);
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('a run with no course time is not asked about', (tester) async {
    await _pump(tester, _FakeApi());
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('a time off the board for another reason shows its note and no prompt', (
    tester,
  ) async {
    await _pump(
      tester,
      _FakeApi(
        times: [_time(state: 'excluded', reason: 'It looks like a bike ride.', counts: false)],
      ),
    );
    expect(find.byKey(const Key('run-park-course-standing')), findsOneWidget);
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('a signed-out viewer is never asked', (tester) async {
    await _pump(tester, _FakeApi(viewerId: null, times: [_time()]));
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('a screen with no make-public path shows no prompt', (
    tester,
  ) async {
    await _pump(tester, _FakeApi(times: [_time()]), wired: false);
    expect(find.byKey(_prompt), findsNothing);
  });

  testWidgets('the prompt is translated', (tester) async {
    await _pump(tester, _FakeApi(times: [_time()]), locale: const Locale('de'));
    expect(find.text('Diesen Lauf in der Bestenliste zeigen?'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Nicht jetzt'), findsOneWidget);
  });

  test('Not now is remembered per run across a cold start, newest last', () async {
    SharedPreferences.setMockInitialValues({});
    final a = Preferences();
    await a.init();
    expect(a.boardPromptDismissed('run-1'), isFalse);
    await a.dismissBoardPrompt('run-1');
    await a.dismissBoardPrompt('run-2');
    await a.dismissBoardPrompt('run-1');

    final b = Preferences();
    await b.init();
    expect(b.boardPromptDismissed('run-1'), isTrue);
    expect(b.boardPromptDismissed('run-2'), isTrue);
    expect(b.boardPromptDismissed('run-3'), isFalse);
    final stored = (await SharedPreferences.getInstance())
        .getStringList('board_prompt_dismissed_runs');
    expect(stored, ['run-2', 'run-1']);
    expect(parseDismissedRuns(stored), stored);
  });
}
