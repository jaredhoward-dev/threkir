// A Coach question that was not answered (decisions § 3519): back in the box
// when the server never had it, kept in the conversation when it did, and never
// sent twice. A live message stays out of an open archive.
import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/screens/coach_screen.dart';
import '../lib/training_service.dart';
import '../lib/widgets/chat_composer.dart';
import 'pump_until.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

final _en = AppLocalizationsEn();
const _question = 'How should I taper?';
final _archivedAt = DateTime.utc(2026, 1, 5);

CoachMessageRow _row(String id, String role, String content) => CoachMessageRow(
  id: id,
  userId: 'u1',
  role: role,
  content: content,
  createdAt: DateTime.now(),
);

class _Api extends ApiClient {
  bool threadDown = false;
  final thread = <CoachMessageRow>[
    _row('m1', 'user', 'How far today?'),
    _row('m2', 'assistant', 'An easy 5k.'),
  ];

  @override
  String? get userId => 'u1';

  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => const {
    'ai_disclosure_version': 6,
    'coach_consent_at': '2026-01-01T00:00:00Z',
  };

  @override
  Future<List<CoachMessageRow>> fetchCoachMessages({String? planId}) async =>
      threadDown ? throw Exception('down') : [...thread];

  @override
  Future<void> archiveCoachThread({String? planId}) async => thread.clear();

  @override
  Future<List<DateTime>> listCoachArchives({String? planId}) async => [
    _archivedAt,
  ];

  @override
  Future<List<CoachMessageRow>> fetchCoachArchive({
    required DateTime archivedAt,
    String? planId,
  }) async => [
    _row('a1', 'user', 'An old question'),
    _row('a2', 'assistant', 'An old answer'),
  ];

  @override
  Future<int> getCoachUsage() async => 0;

  @override
  Future<bool> isPro() async => true;

  @override
  Future<bool> fetchCoachShareEnabled() async => false;

  @override
  Future<int> countRunsForUser(String userId, {int limit = 100}) async => 5;

  @override
  Future<Map<String, dynamic>?> fetchUserSettingsPrefs(String userId) async =>
      const <String, dynamic>{};
}

class _Training extends TrainingService {
  @override
  Future<List<TrainingPlanRow>> fetchMyPlans() async => const [];
}

/// Answers each turn with the next of [answers] and keeps what was posted.
class _Endpoint {
  _Endpoint(this.answers);
  final List<Future<CoachHttpReply> Function()> answers;
  final posted = <Map<String, dynamic>>[];

  List<String> get modes => [for (final p in posted) p['mode'] as String];
  List<String> get turnIds => [for (final p in posted) p['turn_id'] as String];

  Future<CoachHttpReply> call(String body) {
    posted.add(jsonDecode(body) as Map<String, dynamic>);
    return answers[posted.length - 1]();
  }
}

CoachHttpReply _status(int code, [Map<String, Object?> body = const {}]) =>
    CoachHttpReply(
  statusCode: code,
  contentType: 'application/json',
  body: Stream.value(utf8.encode(jsonEncode(body))),
);

List<int> _event(String event, Map<String, Object?> data) =>
    utf8.encode('event: $event\ndata: ${jsonEncode(data)}\n\n');

CoachHttpReply _stream(Stream<List<int>> body) => CoachHttpReply(
  statusCode: 200,
  contentType: 'text/event-stream; charset=utf-8',
  body: body,
);

CoachHttpReply _answer(String text, String id) => _stream(
  Stream.fromIterable([
    _event('meta', {'user_message_id': null}),
    _event('token', {'text': text}),
    _event('done', {'assistant_message_id': id}),
  ]),
);

final _cut = find.byKey(const Key('coach-answer-cut'));

String _box(WidgetTester tester) =>
    tester.widget<ChatComposer>(find.byType(ChatComposer)).controller.text;

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _open(WidgetTester tester, _Api api, _Endpoint endpoint) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: CoachScreen(
        api: api,
        training: _Training(),
        loadAiPlanAvailable: () async => false,
        postTurn: endpoint.call,
      ),
    ),
  );
  await pumpUntil(
    tester,
    () => find.text('An easy 5k.').evaluate().isNotEmpty,
    describe: 'the conversation',
  );
}

Future<void> _ask(WidgetTester tester, [String text = _question]) async {
  await tester.enterText(find.byKey(const ValueKey('message-composer')), text);
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('message-send')));
  await _settle(tester);
}

Future<void> _archive(WidgetTester tester) async {
  // The failure banner covers the button until it goes.
  await tester.pump(const Duration(seconds: 7));
  await _settle(tester);
  await tester.tap(find.byIcon(Icons.add_comment_outlined));
  await _settle(tester);
  await tester.tap(find.text(_en.coachArchiveConfirm));
  await _settle(tester);
}

/// Lets a failure banner go before the tree does.
Future<void> _finish(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await _settle(tester);
  await drainRealtimeTimers(tester);
}

void _live(WidgetTester tester, String id, String role, String content) =>
    (tester.state(find.byType(CoachScreen)) as dynamic).onLiveRow(
      <String, dynamic>{
        'id': id,
        'role': role,
        'content': content,
        'plan_id': null,
        'archived_at': null,
      },
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  testWidgets('a question the server never had goes back in the box, and is '
      'sent when asked again', (tester) async {
    final endpoint = _Endpoint([
      () async => _status(503),
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, _Api(), endpoint);
    await _ask(tester);
    expect(_box(tester), _question);
    expect(find.text(_question), findsOneWidget, reason: 'only in the box');
    expect(_cut, findsNothing);

    await tester.tap(find.byKey(const ValueKey('message-send')));
    await _settle(tester);
    expect(endpoint.modes, ['send', 'send']);
    expect(endpoint.turnIds.toSet(), hasLength(1));
    expect(_box(tester), isEmpty);
    expect(find.text('Cut a third.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('a question the server kept stays in the conversation, and Retry '
      'asks for its answer only', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        return _status(502);
      },
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    expect(_box(tester), isEmpty);
    expect(find.text(_question), findsOneWidget);
    expect(_cut, findsOneWidget);

    await tester.tap(
      find.descendant(of: _cut, matching: find.text(_en.errorStateRetry)),
    );
    await _settle(tester);
    expect(endpoint.modes, ['send', 'regenerate']);
    expect(endpoint.posted.last['anchor_message_id'], isNull);
    expect((endpoint.posted.last['messages'] as List).last, {
      'role': 'user',
      'content': _question,
    });
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(_cut, findsNothing);
    await _finish(tester);
  });

  testWidgets('a retry while the first request is still answering waits for '
      'that answer', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        throw Exception('connection lost');
      },
      () async => _status(409, {'code': 'coach_turn_answering'}),
      () async => _answer('Easy.', 'm6'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    await tester.tap(
      find.descendant(of: _cut, matching: find.text(_en.errorStateRetry)),
    );
    await _settle(tester);
    expect(endpoint.modes, ['send', 'regenerate']);
    expect(endpoint.turnIds.toSet(), hasLength(1));
    expect(_cut, findsNothing, reason: 'it is still on its way');

    api.thread.add(_row('m4', 'assistant', 'Cut a third.'));
    await tester.pump(const Duration(seconds: 3));
    await _settle(tester);
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(find.text(_question), findsOneWidget);
    expect(_cut, findsNothing);
    expect(find.text(_en.coachUnavailable), findsNothing);
    expect(endpoint.posted, hasLength(2));

    await _ask(tester);
    expect(endpoint.turnIds.toSet(), hasLength(2),
        reason: 'the same words again are a new question');
    await _finish(tester);
  });

  testWidgets('an answer that never comes is offered again under the same id', (
    tester,
  ) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        throw Exception('connection lost');
      },
      () async => _status(409, {'code': 'coach_turn_answering'}),
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    final retry = find.descendant(
      of: _cut,
      matching: find.text(_en.errorStateRetry),
    );
    await tester.tap(retry);
    await _settle(tester);
    for (var i = 0; i < 17; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    await _settle(tester);
    expect(_cut, findsOneWidget);
    await tester.tap(retry);
    await _settle(tester);
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(endpoint.modes, ['send', 'regenerate', 'regenerate']);
    expect(endpoint.turnIds.toSet(), hasLength(1));
    await _finish(tester);
  });

  testWidgets('a retry of a question already answered shows the answer', (
    tester,
  ) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async => throw Exception('connection lost'),
      () async {
        api.thread
          ..add(_row('m3', 'user', _question))
          ..add(_row('m4', 'assistant', 'Cut a third.'));
        return _status(409, {'code': 'coach_turn_answered'});
      },
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    expect(_box(tester), _question);
    await tester.tap(find.byKey(const ValueKey('message-send')));
    await _settle(tester);
    expect(endpoint.modes, ['send', 'send']);
    expect(endpoint.turnIds.toSet(), hasLength(1));
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(find.text(_question), findsOneWidget);
    expect(_box(tester), isEmpty);
    await _finish(tester);
  });

  testWidgets('a question answered out of sight is asked again under a new '
      'id', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        throw Exception('connection lost');
      },
      () async => _status(409, {'code': 'coach_turn_answered'}),
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    final retry = find.descendant(
      of: _cut,
      matching: find.text(_en.errorStateRetry),
    );
    await tester.tap(retry);
    await _settle(tester);
    expect(_cut, findsOneWidget);
    await tester.tap(retry);
    await _settle(tester);
    expect(endpoint.modes, ['send', 'regenerate', 'regenerate']);
    expect(endpoint.turnIds[1], endpoint.turnIds[0]);
    expect(endpoint.turnIds[2], isNot(endpoint.turnIds[0]));
    expect(find.text('Cut a third.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('the same words after a live answer are a new question', (
    tester,
  ) async {
    final endpoint = _Endpoint([
      () async => _status(503),
      () async => _answer('Easy.', 'm6'),
    ]);
    await _open(tester, _Api(), endpoint);
    await _ask(tester);
    _live(tester, 'm3', 'user', _question);
    _live(tester, 'm4', 'assistant', 'Cut a third.');
    await tester.pump();
    await _ask(tester);
    expect(endpoint.modes, ['send', 'send']);
    expect(endpoint.turnIds.toSet(), hasLength(2));
    expect(find.text(_question), findsNWidgets(2));
    await _finish(tester);
  });

  testWidgets('a question asked again in a new conversation is a new one', (
    tester,
  ) async {
    final endpoint = _Endpoint([
      () async => _status(503),
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, _Api(), endpoint);
    await _ask(tester);
    expect(_box(tester), _question);
    await _archive(tester);
    expect(find.text('An easy 5k.'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('message-send')));
    await _settle(tester);
    expect(endpoint.modes, ['send', 'send']);
    expect(endpoint.turnIds.toSet(), hasLength(2));
    expect(find.text('Cut a third.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('the cut question typed again asks for its answer only', (
    tester,
  ) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        return _status(502);
      },
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    expect(_cut, findsOneWidget);
    await _ask(tester);
    expect(endpoint.modes, ['send', 'regenerate']);
    expect(endpoint.turnIds.toSet(), hasLength(1));
    expect(find.text(_question), findsOneWidget);
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(_box(tester), isEmpty);
    await _finish(tester);
  });

  testWidgets('a cut question that has since gone is sent when typed again', (
    tester,
  ) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        return _status(502);
      },
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    api.thread.clear();
    await _ask(tester);
    expect(endpoint.modes, ['send', 'send']);
    expect(endpoint.turnIds.toSet(), hasLength(2));
    expect(find.text(_question), findsOneWidget);
    expect(find.text('Cut a third.'), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('the cut question typed again comes back when another was asked '
      'since', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        return _status(502);
      },
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    api.thread
      ..add(_row('m4', 'assistant', 'Cut a third.'))
      ..add(_row('m5', 'user', 'And the week after?'))
      ..add(_row('m6', 'assistant', 'Race.'));
    await _ask(tester);
    expect(endpoint.posted, hasLength(1));
    expect(_box(tester), _question);
    await _finish(tester);
  });

  testWidgets('the cut question typed again comes back when the conversation '
      'cannot be read', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.thread.add(_row('m3', 'user', _question));
        return _status(502);
      },
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    api.threadDown = true;
    await _ask(tester);
    expect(endpoint.posted, hasLength(1));
    expect(_box(tester), _question);
    await _finish(tester);
  });

  testWidgets('a question that may have been saved is looked up before it is '
      'sent again', (tester) async {
    final api = _Api();
    final endpoint = _Endpoint([
      () async {
        api.threadDown = true;
        throw Exception('connection lost');
      },
      () async => _answer('Cut a third.', 'm4'),
    ]);
    await _open(tester, api, endpoint);
    await _ask(tester);
    expect(_box(tester), _question);

    api.threadDown = false;
    api.thread.add(_row('m3', 'user', _question));
    await tester.tap(find.byKey(const ValueKey('message-send')));
    await _settle(tester);
    expect(endpoint.modes, ['send', 'regenerate']);
    expect(find.text(_question), findsOneWidget);
    expect(_box(tester), isEmpty);
    await _finish(tester);
  });

  testWidgets('a failed question that turns up saved leaves the box', (
    tester,
  ) async {
    final endpoint = _Endpoint([() async => throw Exception('lost')]);
    await _open(tester, _Api(), endpoint);
    await _ask(tester);
    expect(_box(tester), _question);
    _live(tester, 'm3', 'user', _question);
    await tester.pump();
    expect(_box(tester), isEmpty);
    expect(find.text(_question), findsOneWidget);
    await _finish(tester);
  });

  testWidgets(
    'an answer cut part-way keeps the question and what was written',
    (tester) async {
      final endpoint = _Endpoint([
        () async => _stream(
          Stream.fromIterable([
            _event('meta', {'user_message_id': 'm3'}),
            _event('token', {'text': 'Cut a'}),
          ]),
        ),
      ]);
      await _open(tester, _Api(), endpoint);
      await _ask(tester);
      expect(find.text(_question), findsOneWidget);
      expect(find.text('Cut a'), findsOneWidget);
      expect(_box(tester), isEmpty);
      expect(_cut, findsOneWidget);

      _live(tester, 'm4', 'assistant', 'Cut a third.');
      await tester.pump();
      expect(find.text('Cut a'), findsNothing);
      expect(find.text('Cut a third.'), findsOneWidget);
      expect(_cut, findsNothing);
      await _finish(tester);
    },
  );

  testWidgets('a failed edit goes back in its form, with the conversation as '
      'it was', (tester) async {
    final endpoint = _Endpoint([() async => _status(403)]);
    await _open(tester, _Api(), endpoint);
    await tester.tap(find.byTooltip(_en.coachActionEdit));
    await tester.pump();
    final form = find.widgetWithText(TextField, _en.coachEditMessageLabel);
    await tester.enterText(form, 'How far tomorrow?');
    await tester.tap(find.text(_en.coachEditSaveResend));
    await _settle(tester);
    expect(endpoint.modes, ['edit']);
    expect(find.text('How far tomorrow?'), findsOneWidget);
    expect(form, findsOneWidget);
    expect(find.text('An easy 5k.'), findsOneWidget);
    expect(_box(tester), isEmpty);
    await _finish(tester);
  });

  testWidgets('a reply and a live message stay out of an open archive', (
    tester,
  ) async {
    final body = StreamController<List<int>>();
    final endpoint = _Endpoint([() async => _stream(body.stream)]);
    await _open(tester, _Api(), endpoint);
    await _ask(tester);
    body.add(_event('meta', {'user_message_id': 'm3'}));
    await _settle(tester);

    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await _settle(tester);
    await tester.tap(find.text(_en.coachArchiveTapToView));
    await _settle(tester);
    expect(find.text('An old answer'), findsOneWidget);

    body.add(_event('token', {'text': 'Cut a third.'}));
    _live(tester, 'x1', 'user', 'Asked on another device');
    await _settle(tester);
    expect(find.text('An old question'), findsOneWidget);
    expect(find.text('An old answer'), findsOneWidget);
    expect(find.text('Cut a third.'), findsNothing);
    expect(find.text('Asked on another device'), findsNothing);

    await tester.tap(find.text(_en.coachBackToActive));
    await _settle(tester);
    expect(find.text('An old answer'), findsNothing);
    expect(find.text('Cut a third.'), findsOneWidget);
    expect(find.text('Asked on another device'), findsOneWidget);

    body.add(_event('done', {'assistant_message_id': 'm4'}));
    await body.close();
    await _settle(tester);
    expect(find.text('Cut a third.'), findsOneWidget);
    await _finish(tester);
  });
}
