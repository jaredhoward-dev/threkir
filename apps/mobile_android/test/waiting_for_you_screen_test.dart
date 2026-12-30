import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/changed_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/waiting_for_you_screen.dart';
import '../lib/server_refresh.dart';
import '../lib/widgets/waiting_for_you_card.dart';
import 'worst_case_layout.dart';

ChangeRequest _edit(String id, {String? app = 'Claude', String? kind}) =>
    ChangeRequest(
      id: id,
      appName: app,
      itemKind: kind ?? 'gym_workout',
      itemId: 'w-$id',
      itemName: 'Leg day',
      itemDate: DateTime.utc(2027, 1, 5, 12),
      action: 'edit',
      status: 'waiting',
      before: const {
        'notes': null,
        'sets': [
          {'exercise': 'Squat', 'reps': 5, 'weight_kg': 100},
        ],
      },
      after: const {
        'notes': 'Felt good',
        'sets': [
          {'exercise': 'Squat', 'reps': 5, 'weight_kg': 105},
        ],
      },
      expiresAt: DateTime.utc(2027, 1, 7, 12),
    );

ChangeRequest _delete(String id) => ChangeRequest(
      id: id,
      appName: 'Claude',
      itemKind: 'gym_workout',
      itemId: 'w-$id',
      itemName: 'Push day',
      action: 'delete',
      status: 'waiting',
      before: const {'title': 'Push day', 'duration_s': 2700, 'set_count': 12},
      expiresAt: DateTime.utc(2027, 1, 7, 12),
    );

ChangeRequest _planEnd(String id, {String? ending = 'abandoned'}) =>
    ChangeRequest(
      id: id,
      appName: 'Claude',
      itemKind: 'training_plan',
      itemId: 'p-$id',
      itemName: 'Autumn 10k',
      action: 'end',
      status: 'waiting',
      before: const {
        'status': 'active',
        'start_date': '2026-09-07',
        'end_date': '2026-11-29',
      },
      after: {'status': ?ending},
      expiresAt: DateTime.utc(2027, 1, 7, 12),
    );

class _Api extends ApiClient {
  _Api(this.requests);

  List<ChangeRequest> requests;
  Object? listError;
  Object? actError;
  ChangeAnswer answer = ChangeAnswer.applied;
  ChangeUndo undo = ChangeUndo.undone;
  Completer<void>? gate;
  final List<String> calls = [];
  String? viewer = 'u1';
  final StreamController<String?> changes = StreamController.broadcast();

  /// What the server does with the answer, before the reply is sent or lost.
  void Function()? onAct;

  @override
  String? get userId => viewer;
  @override
  Stream<String?> get authUserChanges => changes.stream;

  @override
  Future<List<ChangeRequest>> fetchChangeRequests() async {
    calls.add('list');
    final e = listError;
    if (e != null) throw e;
    return requests;
  }

  Future<void> _act(String call) async {
    calls.add(call);
    await gate?.future;
    onAct?.call();
    final e = actError;
    if (e != null) throw e;
  }

  @override
  Future<ChangeAnswer> answerChangeRequest(String id,
      {required bool approve}) async {
    await _act('${approve ? 'approve' : 'refuse'} $id');
    return answer;
  }

  @override
  Future<ChangeUndo> undoChangeRequest(String id) async {
    await _act('undo $id');
    return undo;
  }
}

class _Items extends ChangedItems {
  _Items(this.calls) : super(api: null);

  final List<String> calls;
  bool ready = true;
  bool shows = true;

  @override
  Future<bool> prepare(ChangeRequest request) async {
    calls.add('prepare ${request.id}');
    return ready;
  }

  @override
  Future<bool> show(ChangeRequest request) async {
    calls.add('show ${request.id}');
    return shows;
  }
}

Future<_Items> _pump(WidgetTester tester, _Api api) async {
  final items = _Items(api.calls);
  addTearDown(api.changes.close);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: WaitingForYouScreen(api: api, items: items),
  ));
  await tester.pump();
  await tester.pump();
  api.calls.clear();
  return items;
}

Finder _button(String press, String id) =>
    find.byKey(ValueKey('waiting-$press-$id'));

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  for (var i = 0; i < 4; i++) {
    await tester.pump();
  }
}

Future<void> _settleBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 7));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('a request says who asks, which item, and only what differs',
      (tester) async {
    await _pump(tester, _Api([_edit('a')]));
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.text('Gym workout, Jan 5, 2027'), findsOneWidget);
    expect(find.text('Claude wants to change this.'), findsOneWidget);
    expect(find.text('Squat, set 1'), findsOneWidget);
    expect(find.text('5 × 100.0 kg'), findsOneWidget);
    expect(find.text('5 × 105.0 kg'), findsOneWidget);
    expect(find.text('None'), findsOneWidget);
    expect(find.text('Felt good'), findsOneWidget);
    expect(find.text('Length'), findsNothing);
    expect(find.textContaining("If you don't answer by"), findsOneWidget);
  });

  testWidgets('a delete says what goes and where to', (tester) async {
    await _pump(tester, _Api([_delete('d')]));
    expect(find.text('Claude wants to delete this.'), findsOneWidget);
    expect(find.text('Length: 45 min'), findsOneWidget);
    expect(find.text('Sets: 12'), findsOneWidget);
    expect(find.textContaining('Recently deleted'), findsOneWidget);
  });

  testWidgets('a saved meal delete says its meal and one whole serving',
      (tester) async {
    await _pump(
        tester,
        _Api([
          ChangeRequest(
            id: 'm',
            appName: 'Claude',
            itemKind: 'saved_meal',
            itemId: 'meal-m',
            itemName: 'Oats',
            action: 'delete',
            status: 'waiting',
            before: const {
              'meal_slot': 'breakfast',
              'per_serving': {
                'calories': 403.5,
                'protein_g': 10.6,
                'carbs_g': 79,
                'fat_g': 5.3,
              },
            },
            expiresAt: DateTime.utc(2027, 1, 7, 12),
          ),
        ]));
    expect(find.text('Claude wants to delete this.'), findsOneWidget);
    expect(find.textContaining('Oats'), findsWidgets);
    expect(find.text('Meal: Breakfast'), findsOneWidget);
    expect(
        find.text(
            'One serving: 403.5 kcal, 10.6 g protein, 79 g carbs, 5.3 g fat'),
        findsOneWidget);
    expect(find.textContaining('Recently deleted'), findsOneWidget);
    expect(_button('approve', 'm'), findsOneWidget);
  });

  testWidgets('an unknown kind and a removed app are still shown',
      (tester) async {
    await _pump(tester, _Api([_edit('a', app: null, kind: 'spaceship')]));
    expect(find.text('Something you logged, Jan 5, 2027'), findsOneWidget);
    expect(find.text('An app you removed wants to change this.'),
        findsOneWidget);
    expect(_button('approve', 'a'), findsOneWidget);
  });

  testWidgets('approve: the phone and the plan readers follow, then the list',
      (tester) async {
    final api = _Api([_edit('a'), _delete('d')])..gate = Completer<void>();
    await _pump(tester, api);
    var forced = 0;
    final refresh = ServerRefresh(
      reads: {'runs': () async => true},
      onServerReached: ({required forced}) => api.calls.add('readers'),
      signedIn: () => true,
    );
    registerActiveServerRefresh(refresh);
    addTearDown(() => registerActiveServerRefresh(null));
    void answered() => forced++;
    changeRequestsAnswered.addListener(answered);
    addTearDown(() => changeRequestsAnswered.removeListener(answered));

    await _tap(tester, _button('approve', 'a'));
    expect(find.text('Sending…'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(_button('refuse', 'd')).enabled,
        isFalse);
    api
      ..requests = [_edit('a').asApplied(), _delete('d')]
      ..gate!.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(api.calls.take(3), ['prepare a', 'approve a', 'show a']);
    expect(api.calls.skip(3), unorderedEquals(['readers', 'list']));
    expect(forced, 1);
    expect(find.text('Leg day is changed. You can undo it here.'),
        findsOneWidget);
    expect(find.text('Changed by Claude'), findsOneWidget);
    expect(find.text('Before'), findsWidgets);
    expect(_button('undo', 'a'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('refuse changes nothing here and says so', (tester) async {
    final api = _Api([_delete('d')])..answer = ChangeAnswer.refused;
    await _pump(tester, api);
    api.onAct = () => api.requests = const [];
    await _tap(tester, _button('refuse', 'd'));
    expect(api.calls, ['refuse d', 'list']);
    expect(find.text('Push day stays as it is.'), findsOneWidget);
    expect(find.text('Nothing is waiting for you'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('undo puts it back', (tester) async {
    final api = _Api([_delete('d').asApplied()]);
    await _pump(tester, api);
    expect(find.text('Deleted by Claude'), findsOneWidget);
    expect(find.textContaining('28 days'), findsNothing);
    registerActiveServerRefresh(ServerRefresh(
      reads: {'runs': () async => true},
      onServerReached: ({required forced}) =>
          api.calls.add('readers, forced $forced'),
      signedIn: () => true,
    ));
    addTearDown(() => registerActiveServerRefresh(null));
    var answered = 0;
    void onAnswered() => answered++;
    changeRequestsAnswered.addListener(onAnswered);
    addTearDown(() => changeRequestsAnswered.removeListener(onAnswered));
    api.onAct = () => api.requests = const [];
    await _tap(tester, _button('undo', 'd'));
    expect(api.calls.take(3), ['prepare d', 'undo d', 'show d']);
    expect(api.calls.skip(3), unorderedEquals(['readers, forced true', 'list']));
    expect(answered, 1);
    expect(find.text('Push day is back to how it was.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a change approved in the chat says so, one approved here not',
      (tester) async {
    ChangeRequest applied(String id, String? answeredIn) => ChangeRequest(
          id: id,
          appName: 'Claude',
          itemKind: 'food',
          itemId: 'f-$id',
          itemName: 'Porridge $id',
          action: 'edit',
          status: 'applied',
          before: const {'calories': 300},
          after: const {'calories': 350},
          expiresAt: DateTime.utc(2027, 1, 7, 12),
          answeredIn: answeredIn,
        );
    Finder inCard(String id) => find.descendant(
        of: find.byKey(ValueKey('waiting-$id')),
        matching: find.text('You said yes to this in the chat.'));
    tester.view.physicalSize = const Size(800, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await _pump(
        tester,
        _Api([
          applied('chat', 'chat'),
          applied('here', 'app'),
          applied('old', null),
          applied('new', 'email'),
          ChangeRequest(
            id: 'asked',
            appName: 'Claude',
            itemKind: 'food',
            itemId: 'f-asked',
            action: 'edit',
            status: 'waiting',
            before: const {'calories': 300},
            after: const {'calories': 350},
            answeredIn: 'chat',
          ),
        ]));
    expect(find.text('Changed by Claude'), findsNWidgets(4));
    expect(inCard('chat'), findsOneWidget);
    for (final id in ['here', 'old', 'new', 'asked']) {
      expect(inCard(id), findsNothing, reason: id);
    }
    expect(_edit('a').asApplied().answeredIn, 'app');
  });

  group('a setting', () {
    ChangeRequest setting({bool applied = false}) {
      final r = ChangeRequest(
        id: 's',
        appName: 'Claude',
        itemKind: 'setting',
        itemId: null,
        action: 'edit',
        status: 'waiting',
        before: const {'setting': 'preferred_unit', 'value': 'km'},
        after: const {'setting': 'preferred_unit', 'value': 'mi'},
        expiresAt: DateTime.utc(2027, 1, 7, 12),
      );
      return applied ? r.asApplied() : r;
    }

    late int settingsReads;
    late bool settingsAnswered;

    void register(_Api api) {
      settingsReads = 0;
      settingsAnswered = true;
      registerActiveServerRefresh(ServerRefresh(
        reads: {
          'settings': () async {
            settingsReads++;
            return settingsAnswered;
          },
          'runs': () async => true,
        },
        onServerReached: ({required forced}) => api.calls.add('readers'),
        signedIn: () => true,
      ));
      addTearDown(() => registerActiveServerRefresh(null));
    }

    const notLoaded = "but this phone couldn't load it";

    testWidgets('approved, the settings are read once', (tester) async {
      final api = _Api([setting()]);
      await _pump(tester, api);
      register(api);
      api.onAct = () => api.requests = [setting(applied: true)];
      await _tap(tester, _button('approve', 's'));
      expect(settingsReads, 1);
      expect(api.calls.take(2), ['prepare s', 'approve s']);
      expect(api.calls.skip(2), unorderedEquals(['readers', 'list']));
      expect(find.textContaining('is changed. You can undo it here.'),
          findsOneWidget);
      expect(find.textContaining(notLoaded), findsNothing);
      await _settleBanner(tester);
      expect(settingsReads, 1);
    });

    testWidgets('undone, the settings are read once', (tester) async {
      final api = _Api([setting(applied: true)]);
      await _pump(tester, api);
      register(api);
      api.onAct = () => api.requests = const [];
      await _tap(tester, _button('undo', 's'));
      expect(settingsReads, 1);
      expect(api.calls, isNot(contains('show s')));
      expect(find.textContaining('is back to how it was.'), findsOneWidget);
      await _settleBanner(tester);
      expect(settingsReads, 1);
    });

    testWidgets('the one read unanswered, the runner is told', (tester) async {
      final api = _Api([setting()]);
      await _pump(tester, api);
      register(api);
      settingsAnswered = false;
      api.onAct = () => api.requests = [setting(applied: true)];
      await _tap(tester, _button('approve', 's'));
      expect(settingsReads, 1);
      expect(api.calls, isNot(contains('show s')));
      expect(find.textContaining(notLoaded), findsOneWidget);
      await _settleBanner(tester);
      expect(settingsReads, 1);
    });

    testWidgets('a lost reply still reads once', (tester) async {
      final api = _Api([setting()])..actError = const SocketException('gone');
      await _pump(tester, api);
      register(api);
      api.onAct = () => api.requests = [setting(applied: true)];
      await _tap(tester, _button('approve', 's'));
      expect(settingsReads, 1);
      expect(api.calls, isNot(contains('show s')));
      await _settleBanner(tester);
    });

    testWidgets('with no refresh to read them, the phone reads its own copy',
        (tester) async {
      final api = _Api([setting()]);
      final items = await _pump(tester, api);
      registerActiveServerRefresh(null);
      items.shows = false;
      api.onAct = () => api.requests = [setting(applied: true)];
      await _tap(tester, _button('approve', 's'));
      expect(api.calls.where((c) => c == 'show s'), hasLength(1));
      expect(find.textContaining(notLoaded), findsOneWidget);
      await _settleBanner(tester);
    });

    testWidgets('any other kind leaves the settings to the refresh alone',
        (tester) async {
      final api = _Api([_edit('a')]);
      await _pump(tester, api);
      register(api);
      api.onAct = () => api.requests = [_edit('a').asApplied()];
      await _tap(tester, _button('approve', 'a'));
      expect(api.calls.where((c) => c == 'show a'), hasLength(1));
      expect(settingsReads, 1);
      await _settleBanner(tester);
    });
  });

  final answers = {
    ChangeAnswer.stale: 'Something changed after the app asked',
    ChangeAnswer.expired: 'The time to answer ran out',
    ChangeAnswer.notFound: 'This request is no longer waiting',
  };
  for (final MapEntry(key: answer, value: words) in answers.entries) {
    testWidgets('approve answered ${answer.wire} never claims a change',
        (tester) async {
      final api = _Api([_edit('a')])..answer = answer;
      await _pump(tester, api);
      api.onAct = () => api.requests = const [];
      await _tap(tester, _button('approve', 'a'));
      expect(find.textContaining(words), findsOneWidget);
      expect(find.textContaining('is changed'), findsNothing);
      expect(api.calls, ['prepare a', 'approve a', 'list']);
      await _settleBanner(tester);
    });
  }

  final undos = {
    ChangeUndo.stale: 'Something has changed since',
    ChangeUndo.expired: 'The time to undo this ran out',
    ChangeUndo.notFound: 'This can no longer be undone',
  };
  for (final MapEntry(key: answer, value: words) in undos.entries) {
    testWidgets('undo answered ${answer.wire} never claims it is back',
        (tester) async {
      final api = _Api([_edit('a').asApplied()])..undo = answer;
      await _pump(tester, api);
      await _tap(tester, _button('undo', 'a'));
      // Still listed, so the reason stays on its card.
      await _settleBanner(tester);
      expect(find.textContaining(words), findsOneWidget);
      expect(find.textContaining('is back to how it was'), findsNothing);
      expect(api.calls, ['prepare a', 'undo a', 'list']);
    });
  }

  testWidgets('offline: it needs a connection, and nothing is sent later',
      (tester) async {
    final api = _Api([_edit('a')])
      ..actError = const SocketException('no network');
    await _pump(tester, api);
    api.listError = const SocketException('no network');
    await _tap(tester, _button('approve', 'a'));
    expect(find.textContaining('You appear to be offline'), findsOneWidget);
    expect(find.text('Leg day'), findsOneWidget);
    api
      ..actError = null
      ..listError = null
      ..calls.clear();
    await tester.pump(const Duration(minutes: 5));
    expect(api.calls, isEmpty);
    expect(
        tester.widget<ButtonStyleButton>(_button('approve', 'a')).enabled,
        isTrue);
  });

  testWidgets('a failure that did nothing says to try again', (tester) async {
    final api = _Api([_edit('a')])..actError = StateError('down');
    await _pump(tester, api);
    await _tap(tester, _button('approve', 'a'));
    expect(find.textContaining("We couldn't confirm your answer"),
        findsOneWidget);
    await _tap(tester, _button('refuse', 'a'));
    expect(find.textContaining("We couldn't confirm your answer"),
        findsOneWidget);
  });

  testWidgets('a lost reply to an approve that landed still reaches the phone',
      (tester) async {
    final api = _Api([_edit('a')])..actError = StateError('reply lost');
    await _pump(tester, api);
    api.onAct = () => api.requests = [_edit('a').asApplied()];
    await _tap(tester, _button('approve', 'a'));
    expect(api.calls, ['prepare a', 'approve a', 'show a', 'list']);
    expect(find.textContaining('This list shows how things stand now'),
        findsOneWidget);
    expect(find.textContaining('Please try again'), findsNothing);
    expect(_button('undo', 'a'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('an unsent edit on this phone holds the approve back',
      (tester) async {
    final api = _Api([_edit('a')]);
    final items = await _pump(tester, api);
    items.ready = false;
    await _tap(tester, _button('approve', 'a'));
    expect(api.calls, ['prepare a', 'list']);
    expect(find.textContaining("isn't in your account yet"), findsOneWidget);
  });

  testWidgets('done, but this phone could not read it', (tester) async {
    final api = _Api([_edit('a')]);
    (await _pump(tester, api)).shows = false;
    api.onAct = () => api.requests = [_edit('a').asApplied()];
    await _tap(tester, _button('approve', 'a'));
    expect(find.textContaining("this phone couldn't load it"), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('leaving mid-answer still updates the phone', (tester) async {
    final api = _Api([_edit('a')])..gate = Completer<void>();
    await _pump(tester, api);
    await _tap(tester, _button('approve', 'a'));
    await tester.pumpWidget(const SizedBox());
    api.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(api.calls, ['prepare a', 'approve a', 'show a']);
  });

  testWidgets('load failures, switched off, and Retry', (tester) async {
    final api = _Api(const [])..listError = StateError('down');
    await _pump(tester, api);
    expect(find.text("Couldn't load what is waiting for you."), findsOneWidget);
    expect(find.text('Nothing is waiting for you'), findsNothing);
    api.listError = const ChangeRequestsOff();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text("Waiting for you isn't available right now."),
        findsOneWidget);
    api.listError = null;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Nothing is waiting for you'), findsOneWidget);
  });

  testWidgets('switched off during an answer empties the page', (tester) async {
    final api = _Api([_edit('a')])..actError = const ChangeRequestsOff();
    await _pump(tester, api);
    api.listError = const ChangeRequestsOff();
    await _tap(tester, _button('approve', 'a'));
    expect(find.text('Leg day'), findsNothing);
    expect(find.text("Waiting for you isn't available right now."),
        findsOneWidget);
  });

  testWidgets('a delete refused with the trash off keeps the other requests',
      (tester) async {
    final api = _Api([_delete('d'), _edit('a')])
      ..actError = const ChangeRequestsOff();
    await _pump(tester, api);
    api.onAct = () => api.requests = [_edit('a')];
    await _tap(tester, _button('approve', 'd'));
    expect(api.calls, ['prepare d', 'approve d', 'list']);
    expect(find.text('Push day'), findsNothing);
    expect(_button('approve', 'a'), findsOneWidget);
    expect(find.textContaining('is in Recently deleted'), findsNothing);
    expect(find.textContaining('This list shows how things stand now'),
        findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a run whose fundraiser took money says why it stays',
      (tester) async {
    final api = _Api([_delete('d')])
      ..actError = const PostgrestException(message: 'in use', code: '55006');
    await _pump(tester, api);
    await _tap(tester, _button('approve', 'd'));
    expect(find.textContaining('its fundraiser has received donations'),
        findsOneWidget);
    expect(_button('approve', 'd'), findsOneWidget);
    expect(find.textContaining('is in Recently deleted'), findsNothing);
  });

  testWidgets("another account never sees the last one's requests",
      (tester) async {
    final api = _Api([_edit('a')])..gate = Completer<void>();
    await _pump(tester, api);
    await _tap(tester, _button('refuse', 'a'));
    api
      ..requests = [_delete('d')]
      ..viewer = 'u2';
    api.changes.add('u2');
    await tester.pump();
    await tester.pump();
    api.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('Leg day'), findsNothing);
    expect(find.text('Push day'), findsOneWidget);
    expect(find.textContaining('stays as it is'), findsNothing);
    expect(tester.widget<ButtonStyleButton>(_button('approve', 'd')).enabled,
        isTrue);
  });

  testWidgets('buttons are 48 dp and name their item', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _Api([_edit('a'), _delete('d').asApplied()]));
    expect(find.bySemanticsLabel('Approve: Leg day'), findsOneWidget);
    expect(find.bySemanticsLabel('Refuse: Leg day'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Squat, set 1\nNow\n5 × 100')),
        findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  worstCaseTestWidgets('Waiting for you', (tester, locale) async {
    final l10n = l10nFor(locale);
    final api = _Api([
      _edit('a'),
      _delete('d'),
      _planEnd('p'),
      _edit('b', app: null).asApplied(),
    ])
      ..actError = StateError('down');
    addTearDown(api.changes.close);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: WaitingForYouScreen(api: api, items: _Items(api.calls)),
    ));
    await tester.pump();
    await tester.pump();
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(_button('approve', 'a'), 200,
        scrollable: list);
    await _tap(tester, _button('approve', 'a'));
    final note = find.text(l10n.waitingAnswerFailed);
    await tester.scrollUntilVisible(note, -100, scrollable: list);
    expect(note, findsOneWidget);
    expectNoOverflow(tester, 'the reason on the card [$locale]');
    await walkScrollable(tester, list, 'the list [$locale]');
  });

  worstCaseTestWidgets('The Today card', (tester, locale) async {
    var taps = 0;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: WaitingForYouCard(count: 2, onTap: () => taps++),
      ),
    ));
    await tester.tap(find.byType(WaitingForYouCard));
    expect(taps, 1);
  });

  group('ending a plan', () {
    Future<void> closeDialog(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }

    testWidgets('says which plan, how it ends and that nothing undoes it',
        (tester) async {
      await _pump(tester, _Api([_planEnd('p')]));
      expect(find.text('Autumn 10k'), findsOneWidget);
      expect(find.text('Training plan'), findsOneWidget);
      expect(find.text('Claude wants to end this plan.'), findsOneWidget);
      expect(find.text('It runs from Sep 7, 2026 to Nov 29, 2026.'),
          findsOneWidget);
      expect(
          find.text('If you approve, it ends as abandoned. '
              'That means you are not going to finish it.'),
          findsOneWidget);
      expect(
          find.text('This cannot be undone. Your weeks, workouts and runs '
              'are kept, but the plan is over.'),
          findsOneWidget);
      expect(find.textContaining('Recently deleted'), findsNothing);
      expect(find.text('Now'), findsNothing);
    });

    testWidgets('filed as completed says so', (tester) async {
      await _pump(tester, _Api([_planEnd('p', ending: 'completed')]));
      expect(find.text('If you approve, it is filed as completed.'),
          findsOneWidget);
    });

    testWidgets('Approve asks first, and Cancel sends nothing',
        (tester) async {
      final api = _Api([_planEnd('p')]);
      await _pump(tester, api);
      await _tap(tester, _button('approve', 'p'));
      expect(find.text('End Autumn 10k?'), findsOneWidget);
      expect(api.calls, isEmpty);
      await tester.tap(find.text('Cancel'));
      await closeDialog(tester);
      expect(find.text('End Autumn 10k?'), findsNothing);
      expect(api.calls, isEmpty);
      expect(_button('approve', 'p'), findsOneWidget);
    });

    testWidgets('End plan sends the yes, and nothing is left to undo',
        (tester) async {
      final api = _Api([_planEnd('p')]);
      await _pump(tester, api);
      await _tap(tester, _button('approve', 'p'));
      api.requests = [];
      await tester.tap(find.byKey(const ValueKey('waiting-end-confirm-p')));
      await closeDialog(tester);
      expect(api.calls.take(3), ['prepare p', 'approve p', 'show p']);
      expect(find.text('Autumn 10k has ended. This cannot be undone.'),
          findsOneWidget);
      expect(_button('undo', 'p'), findsNothing);
      expect(_button('approve', 'p'), findsNothing);
      await _settleBanner(tester);
    });

    testWidgets('a lost list read after the yes does not offer an undo',
        (tester) async {
      final api = _Api([_planEnd('p')]);
      await _pump(tester, api);
      await _tap(tester, _button('approve', 'p'));
      api.onAct = () => api.listError = Exception('offline');
      await tester.tap(find.byKey(const ValueKey('waiting-end-confirm-p')));
      await closeDialog(tester);
      expect(_button('undo', 'p'), findsNothing);
      await _settleBanner(tester);
    });

    testWidgets('one that does not say how it ends offers only Refuse',
        (tester) async {
      await _pump(tester, _Api([_planEnd('p', ending: null)]));
      expect(find.text("Part of this change can't be shown here."),
          findsOneWidget);
      expect(_button('approve', 'p'), findsNothing);
      expect(_button('refuse', 'p'), findsOneWidget);
    });
  });
}
