import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/connected_apps.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/connected_apps_section.dart';

class _FakeApi implements ConnectedAppsApi {
  _FakeApi(this.notes, {this.apps = const [_claude]});

  List<ConnectedGrant> apps;
  Map<String, bool> notes;
  Object? notesError;
  Object? setError;
  final Map<String, Object> setErrors = {};
  Completer<void>? pending;
  int reads = 0;
  final List<(String, bool)> sets = [];
  final List<(String, ConnectorLevel)> levelSets = [];

  @override
  Future<List<ConnectedGrant>> list() async => apps;
  @override
  Future<void> revoke(String clientId) async {}

  @override
  Future<Map<String, ConnectorAccess>> levels() async => const {
    'c1': ConnectorAccess(level: ConnectorLevel.read, canEdit: true),
    'c2': ConnectorAccess(level: ConnectorLevel.read, canEdit: true),
  };
  @override
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level) async {
    levelSets.add((clientId, level));
    return level;
  }

  @override
  Future<Map<String, bool>> runNotes() async {
    reads++;
    final e = notesError;
    if (e != null) throw e;
    return notes;
  }

  @override
  Future<void> setRunNotes(String clientId, bool allowed) async {
    sets.add((clientId, allowed));
    final e = setErrors[clientId] ?? setError;
    if (e != null) throw e;
    if (pending case final p?) await p.future;
    notes = {...notes, clientId: allowed};
  }
}

const _claude = ConnectedGrant(clientId: 'c1', name: 'Claude', grantedAt: null);
const _claudeAgain =
    ConnectedGrant(clientId: 'c2', name: 'Claude', grantedAt: null);

const _title = 'Claude may read your run titles and notes';
const _hint =
    'Your notes can hold health details, like an injury or how you felt.';

final _tile = find.byKey(const ValueKey('connected-app-run-notes-c1'));
final _levelTile = find.byKey(const ValueKey('connected-app-level-c1'));
final _error = find.byKey(const ValueKey('connected-apps-run-notes-error'));
final _switch = find.descendant(of: _tile, matching: find.byType(Switch));

bool _on(WidgetTester tester) => tester.widget<Switch>(_switch).value;

Future<void> _pump(
  WidgetTester tester,
  _FakeApi api, {
  double scale = 1,
  Locale locale = const Locale('en'),
}) async {
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(child: ConnectedAppsSection(api: api)),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _settleBanner(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 5));

void main() {
  test('only a row the server marks allowed is allowed', () {
    expect(
      parseConnectorRunNotes([
        {'client_id': 'a', 'run_notes_allowed': true},
        {'client_id': 'b', 'run_notes_allowed': false},
        {'client_id': 'c'},
        {'client_id': 'd', 'run_notes_allowed': 'true'},
        {'client_id': '', 'run_notes_allowed': true},
        7,
      ]),
      {'a': true, 'b': false, 'c': false, 'd': false},
    );
    expect(parseConnectorRunNotes({'error': 'x'}), isEmpty);
  });

  test('a row is on when any connection is, and says when they differ', () {
    AppRunNotes of(Map<String, bool> notes) =>
        appRunNotes(notes, const ['a', 'b']);
    expect(of(const {}).allowed, isFalse);
    expect(of(const {}).mixed, isFalse);
    expect(of(const {'a': true, 'b': true}).allowed, isTrue);
    expect(of(const {'a': true, 'b': true}).mixed, isFalse);
    expect(of(const {'a': true}).allowed, isTrue);
    expect(of(const {'a': true}).mixed, isTrue);
    expect(of(const {'a': false, 'b': false}).mixed, isFalse);
  });

  testWidgets('off until it is turned on, with the health sentence',
      (tester) async {
    final api = _FakeApi(const {});
    await _pump(tester, api);
    expect(find.descendant(of: _tile, matching: find.text(_title)),
        findsOneWidget);
    expect(find.descendant(of: _tile, matching: find.text(_hint)),
        findsOneWidget);
    expect(_on(tester), isFalse);
    expect(api.sets, isEmpty);
  });

  testWidgets('turning it on saves it, then shows it on', (tester) async {
    final api = _FakeApi(const {'c1': false})..pending = Completer<void>();
    await _pump(tester, api);
    await tester.tap(_switch);
    await tester.pump();
    expect(api.sets, [('c1', true)]);
    expect(_on(tester), isFalse, reason: 'not saved yet');
    expect(find.descendant(of: _tile, matching: find.text('Saving…')),
        findsOneWidget);
    expect(tester.widget<Switch>(_switch).onChanged, isNull);
    expect(tester.widget<ListTile>(_levelTile).onTap, isNull);

    api.pending!.complete();
    await tester.pump();
    await tester.pump();
    expect(_on(tester), isTrue);
    expect(find.text('Claude can now read your run titles and notes.'),
        findsOneWidget);
    expect(api.reads, 1);
    await _settleBanner(tester);
  });

  testWidgets('turning it off saves it, then shows it off', (tester) async {
    final api = _FakeApi(const {'c1': true});
    await _pump(tester, api);
    expect(_on(tester), isTrue);
    await tester.tap(_switch);
    await tester.pump();
    await tester.pump();
    expect(api.sets, [('c1', false)]);
    expect(_on(tester), isFalse);
    expect(find.text('Claude can no longer read your run titles and notes.'),
        findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a failed save keeps it off, says so and reads again',
      (tester) async {
    final api = _FakeApi(const {'c1': false})..setError = Exception('offline');
    await _pump(tester, api);
    api.notesError = Exception('offline');
    await tester.tap(_switch);
    await tester.pump();
    await tester.pump();
    expect(_on(tester), isFalse);
    expect(find.text("Couldn't save this. Please try again."), findsOneWidget);
    expect(_error, findsNothing);
    expect(api.reads, 2);
    await _settleBanner(tester);
  });

  testWidgets('a save that timed out but was applied shows what holds now',
      (tester) async {
    final api = _FakeApi(const {'c1': false})
      ..setError = TimeoutException('slow');
    await _pump(tester, api);
    api.notes = const {'c1': true};
    await tester.tap(_switch);
    await tester.pump();
    await tester.pump();
    expect(_on(tester), isTrue);
    await _settleBanner(tester);
  });

  testWidgets(
      'choices that could not be read show no switch, and the levels still work',
      (tester) async {
    final api = _FakeApi(const {'c1': true})
      ..notesError = Exception('no such function');
    await _pump(tester, api);
    expect(find.text('Claude'), findsOneWidget);
    expect(_switch, findsNothing);
    expect(
      find.descendant(
          of: _tile, matching: find.text('Not available right now.')),
      findsOneWidget,
    );
    expect(_error, findsOneWidget);

    await tester.tap(_levelTile);
    await tester.pumpAndSettle();
    await tester.tap(
        find.byKey(const ValueKey('connected-app-level-option-add')));
    await tester.pumpAndSettle();
    expect(api.levelSets, [('c1', ConnectorLevel.add)]);
    expect(
      find.descendant(of: _levelTile, matching: find.text('Add new things')),
      findsOneWidget,
    );
    await _settleBanner(tester);

    api.notesError = null;
    await tester.tap(
        find.descendant(of: _error, matching: find.text('Try again')));
    await tester.pumpAndSettle();
    expect(_error, findsNothing);
    expect(_on(tester), isTrue);
  });

  testWidgets('switched off on the server, nothing about it is drawn',
      (tester) async {
    final api = _FakeApi(const {})..notesError = const ConnectorRunNotesOff();
    await _pump(tester, api);
    expect(_levelTile, findsOneWidget);
    expect(_tile, findsNothing);
    expect(_error, findsNothing);
  });

  group('one app connected from two places', () {
    testWidgets('one allowed reads as on and says so; off sets both',
        (tester) async {
      final api = _FakeApi(const {'c1': false, 'c2': true},
          apps: const [_claude, _claudeAgain]);
      await _pump(tester, api);
      expect(_on(tester), isTrue);
      expect(find.textContaining('Only some of your connections to Claude'),
          findsOneWidget);
      await tester.tap(_switch);
      await tester.pump();
      await tester.pump();
      expect(api.sets.toSet(), {('c1', false), ('c2', false)});
      expect(_on(tester), isFalse);
      expect(find.text(_hint), findsOneWidget);
      await _settleBanner(tester);
    });

    testWidgets('one that could not be turned off is said, and stays on',
        (tester) async {
      final api = _FakeApi(const {'c1': true, 'c2': true},
          apps: const [_claude, _claudeAgain])
        ..setErrors['c2'] = Exception('down');
      await _pump(tester, api);
      api.notesError = Exception('offline');
      await tester.tap(_switch);
      await tester.pump();
      await tester.pump();
      expect(_on(tester), isTrue);
      expect(find.textContaining('Only some of your connections to Claude'),
          findsOneWidget);
      expect(find.textContaining('Saved for some of your connections to Claude'),
          findsOneWidget);
      expect(api.reads, 2);
      await _settleBanner(tester);
    });
  });

  testWidgets('a screen reader hears the app, the sentence and the state',
      (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _FakeApi(const {'c1': true}));
    expect(
      tester.getSemantics(_tile),
      isSemantics(
        label: '$_title\n$_hint',
        hasToggledState: true,
        isToggled: true,
        hasTapAction: true,
      ),
    );
    handle.dispose();
  });

  for (final scale in [1.5, 2.0]) {
    testWidgets('${scale}x text on a 320 dp phone fits, in every language',
        (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final locale in AppLocalizations.supportedLocales) {
        for (final api in [
          _FakeApi(const {'c1': true, 'c2': false},
              apps: const [_claude, _claudeAgain]),
          _FakeApi(const {})..notesError = Exception('offline'),
        ]) {
          await _pump(tester, api, scale: scale, locale: locale);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: '$locale');
          expect(_tile, findsOneWidget);
          if (api.notesError == null) {
            await tester.ensureVisible(_switch);
            await tester.pumpAndSettle();
            await tester.tap(_switch);
            await tester.pump();
            await tester.pump();
            expect(tester.takeException(), isNull, reason: '$locale');
            expect(_on(tester), isFalse, reason: '$locale');
            await _settleBanner(tester);
          }
          await tester.pumpWidget(const SizedBox());
        }
      }
    });
  }
}
