import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/connected_apps.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/connected_apps_section.dart';
import 'worst_case_layout.dart';

class _FakeApi implements ConnectedAppsApi {
  _FakeApi(this.access, {this.apps = const [_claude]});

  List<ConnectedGrant> apps;
  Map<String, ConnectorAccess> access;
  Object? levelsError;
  Object? setError;
  final Map<String, Object> setErrors = {};
  Completer<ConnectorLevel?>? pending;

  /// What the server answers, when it is not what was asked for.
  ConnectorLevel? Function(ConnectorLevel asked)? answer;
  int reads = 0;
  final List<(String, ConnectorLevel)> sets = [];

  @override
  Future<List<ConnectedGrant>> list() async => apps;
  @override
  Future<void> revoke(String clientId) async {}

  @override
  Future<Map<String, ConnectorAccess>> levels() async {
    reads++;
    final e = levelsError;
    if (e != null) throw e;
    return access;
  }

  @override
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level) async {
    sets.add((clientId, level));
    final e = setErrors[clientId] ?? setError;
    if (e != null) throw e;
    if (pending case final p?) return p.future;
    final a = answer;
    return a == null ? level : a(level);
  }

  @override
  Future<Map<String, bool>> runNotes() async =>
      throw const ConnectorRunNotesOff();
  @override
  Future<void> setRunNotes(String clientId, bool allowed) =>
      throw const ConnectorRunNotesOff();
}

const _claude = ConnectedGrant(clientId: 'c1', name: 'Claude', grantedAt: null);
const _read = {'c1': ConnectorAccess(level: ConnectorLevel.read, canEdit: true)};
const _add = {'c1': ConnectorAccess(level: ConnectorLevel.add, canEdit: true)};
const _edit = {'c1': ConnectorAccess(level: ConnectorLevel.edit, canEdit: true)};

final _tile = find.byKey(const ValueKey('connected-app-level-c1'));
Finder _option(ConnectorLevel level) =>
    find.byKey(ValueKey('connected-app-level-option-${level.name}'));
final _allow =
    find.byKey(const ValueKey('connected-app-level-edit-confirm'));
Finder _shown(String text) =>
    find.descendant(of: _tile, matching: find.text(text));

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

Future<void> _choose(WidgetTester tester, ConnectorLevel level) async {
  await tester.tap(_tile);
  await tester.pumpAndSettle();
  await tester.tap(_option(level));
  await tester.pumpAndSettle();
}

Future<void> _settleBanner(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 5));

void main() {
  group('parseConnectorLevels', () {
    test('reads each level and whether the page is the current one', () {
      final got = parseConnectorLevels([
        {'client_id': 'a', 'level': 'read', 'page_version': 3, 'page_is_current': true},
        {'client_id': 'b', 'level': 'add', 'page_version': 1, 'page_is_current': false},
        {'client_id': 'c', 'level': 'edit', 'page_version': 3, 'page_is_current': true},
      ]);
      expect([for (final a in got.values) a.level],
          [ConnectorLevel.read, ConnectorLevel.add, ConnectorLevel.edit]);
      expect([for (final a in got.values) a.olderPage], [false, true, false]);
      expect([for (final a in got.values) a.canEdit], [true, false, true]);
    });

    test('a level this build does not know is null, never a known one', () {
      for (final odd in ['admin', 'EDIT', '', null, 2]) {
        final got = parseConnectorLevels([{'client_id': 'a', 'level': odd}]);
        expect(got['a']!.level, isNull, reason: '$odd');
        expect(got['a']!.olderPage, isFalse);
      }
    });

    test('anything else reads as no rows', () {
      expect(parseConnectorLevels({'error': 'x'}), isEmpty);
      expect(parseConnectorLevels([1, {'level': 'edit'}, {'client_id': ''}]), isEmpty);
    });
  });

  test('editing is offered from the consent page the database asks for', () {
    final define = RegExp(
        r'create (?:or replace )?function private\.connector_edit_page\(\)[\s\S]*?as \$\$([\s\S]*?)\$\$');
    final files = Directory('../backend/supabase/migrations')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.sql'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    String? body;
    for (final f in files) {
      for (final m in define.allMatches(f.readAsStringSync())) {
        body = m.group(1);
      }
    }
    expect(body, isNotNull, reason: 'no migration defines private.connector_edit_page()');
    expect(RegExp(r'^select (\d+);$').firstMatch(body!.trim())?.group(1), '$kEditLevelPage');
  });

  // The same cases as web's `consent.test.ts`.
  test('an app row shows one level for all its connections, or none when they differ', () {
    final levels = parseConnectorLevels([
      for (final (id, level, page) in [('a', 'edit', 3), ('b', 'add', 3), ('old', 'add', 1)])
        {'client_id': id, 'level': level, 'page_version': page, 'page_is_current': page == 3},
    ]);
    (ConnectorLevel?, bool, bool)? of(List<String> ids) {
      final a = appLevel(levels, ids);
      return a == null ? null : (a.level, a.canEdit, a.olderPage);
    }

    expect(of(['a']), (ConnectorLevel.edit, true, false));
    expect(of(['a', 'b']), (null, true, false));
    expect(of(['b', 'old']), (ConnectorLevel.add, false, true));
    expect(of(['a', 'just connected'])?.$2, isFalse,
        reason: 'a connection the list lacks is not guessed at');
    expect(of(['gone']), isNull);
  });

  test('connections that differ are mixed; one level nobody knows is not', () {
    const odd = {
      'x': ConnectorAccess(level: null),
      'y': ConnectorAccess(level: null),
      'e': ConnectorAccess(level: ConnectorLevel.edit),
    };
    expect(appLevel(odd, ['x', 'y'])!.mixed, isFalse);
    expect(appLevel(odd, ['e', 'x'])!.mixed, isTrue);
    expect(appLevel(odd, ['e', 'x'])!.level, isNull);
  });

  group('one app connected from two places', () {
    const two = [_claude, ConnectedGrant(clientId: 'c2', name: 'claude', grantedAt: null)];
    const differ = {
      'c1': ConnectorAccess(level: ConnectorLevel.read, canEdit: true),
      'c2': ConnectorAccess(level: ConnectorLevel.edit, canEdit: true),
    };
    const bothEdit = {
      'c1': ConnectorAccess(level: ConnectorLevel.edit, canEdit: true),
      'c2': ConnectorAccess(level: ConnectorLevel.edit, canEdit: true),
    };
    const partial =
        'Saved for some of your connections to Claude, but not all. Please try again.';
    const mixed = 'Your connections to Claude have different settings. '
        'Choose one to use it for all of them.';

    testWidgets('different levels say so, and one choice sets both', (tester) async {
      final api = _FakeApi(differ, apps: two);
      await _pump(tester, api);
      expect(find.byKey(const ValueKey('connected-app-level-c2')), findsNothing);
      expect(_shown(mixed), findsOneWidget);
      await _choose(tester, ConnectorLevel.read);
      expect(api.sets, [('c1', ConnectorLevel.read), ('c2', ConnectorLevel.read)]);
      expect(_shown('Read only'), findsOneWidget);
      expect(find.text('Claude is now set to “Read only”.'), findsOneWidget);
      await _settleBanner(tester);
    });

    testWidgets('one connection that could not be lowered is said, and both are read again', (tester) async {
      final api = _FakeApi(bothEdit, apps: two)..setErrors['c1'] = Exception('down');
      await _pump(tester, api);
      api.levelsError = Exception('down');
      await _choose(tester, ConnectorLevel.read);
      expect(api.sets, hasLength(2), reason: 'the first failing does not spare the second');
      expect(find.text(partial), findsOneWidget);
      expect(find.textContaining('is now set to'), findsNothing);
      expect(_shown(mixed), findsOneWidget);
      expect(api.reads, 2);
      await _settleBanner(tester);
    });

    testWidgets('a server that answers two levels is not called saved', (tester) async {
      final answers = [ConnectorLevel.read, ConnectorLevel.edit];
      final api = _FakeApi(bothEdit, apps: two)..answer = (_) => answers.removeAt(0);
      await _pump(tester, api);
      api.access = differ;
      await _choose(tester, ConnectorLevel.read);
      expect(find.text(partial), findsOneWidget);
      expect(_shown(mixed), findsOneWidget);
      await _settleBanner(tester);
    });

    testWidgets('editing is offered only when both were approved for it', (tester) async {
      await _pump(tester, _FakeApi(const {
        'c1': ConnectorAccess(level: ConnectorLevel.add, canEdit: true),
        'c2': ConnectorAccess(level: ConnectorLevel.add, olderPage: true),
      }, apps: two));
      expect(find.byKey(const ValueKey('connected-app-older-page-c1')), findsOneWidget);
      await _choose(tester, ConnectorLevel.edit);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('To choose “Add, edit and delete”, first connect it again from Claude.'),
          findsOneWidget);
    });
  });

  worstCaseTestWidgets('Connected apps, two differing connections', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: SingleChildScrollView(
          child: ConnectedAppsSection(
            api: _FakeApi(const {
              'c1': ConnectorAccess(level: ConnectorLevel.read, canEdit: true),
              'c2': ConnectorAccess(level: ConnectorLevel.add, olderPage: true),
            }, apps: const [
              _claude,
              ConnectedGrant(clientId: 'c2', name: 'Claude', grantedAt: null),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(_shown(l10nFor(locale).connectedAppsLevelMixed('Claude')), findsOneWidget);
    expect(find.text(l10nFor(locale).connectedAppsConnections(2)), findsOneWidget);
  });

  testWidgets('switched off, the section shows nothing about levels', (tester) async {
    final api = _FakeApi(const {})..levelsError = const ConnectorLevelsUnavailable();
    await _pump(tester, api);
    expect(api.reads, 1);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('Remove access'), findsOneWidget);
    expect(_tile, findsNothing);
    expect(find.byKey(const ValueKey('connected-apps-levels-error')), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(2),
        reason: 'the app and the access list, as before');
  });

  for (final (access, words) in [
    (_read, 'Read only'),
    (_add, 'Add new things'),
    (_edit, 'Add, edit and delete'),
  ]) {
    testWidgets('shows "$words" and marks it in the choice', (tester) async {
      await _pump(tester, _FakeApi(access));
      expect(_shown('How much Claude may change'), findsOneWidget);
      expect(_shown(words), findsOneWidget);

      await tester.tap(_tile);
      await tester.pumpAndSettle();
      for (final level in ConnectorLevel.values) {
        final option = tester.widget<RadioListTile<ConnectorLevel>>(_option(level));
        expect(option.subtitle, isNotNull);
      }
      expect(
        tester.widget<RadioGroup<ConnectorLevel>>(
            find.byType(RadioGroup<ConnectorLevel>)).groupValue,
        access['c1']!.level,
      );
    });
  }

  testWidgets('an unknown level and an app with no row say so', (tester) async {
    for (final access in [
      const {'c1': ConnectorAccess(level: null)},
      const <String, ConnectorAccess>{},
    ]) {
      await _pump(tester, _FakeApi(access));
      expect(_shown('Not known. Tap to choose.'), findsOneWidget);
      expect(find.text('Add, edit and delete'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('raising to Add new things does not ask again', (tester) async {
    final api = _FakeApi(_read);
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.add);
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.sets, [('c1', ConnectorLevel.add)]);
    expect(_shown('Add new things'), findsOneWidget);
    expect(find.text('Claude is now set to “Add new things”.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('raising to Add, edit and delete asks, naming the app', (tester) async {
    final api = _FakeApi(_add);
    await _pump(tester, api);

    await _choose(tester, ConnectorLevel.edit);
    expect(find.text('Let Claude edit and delete?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.sets, isEmpty);
    expect(_shown('Add new things'), findsOneWidget);

    await _choose(tester, ConnectorLevel.edit);
    await tester.tap(_allow);
    await tester.pumpAndSettle();
    expect(api.sets, [('c1', ConnectorLevel.edit)]);
    expect(_shown('Add, edit and delete'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('lowering does not ask', (tester) async {
    final api = _FakeApi(_edit);
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.read);
    expect(find.byType(AlertDialog), findsNothing);
    expect(_shown('Read only'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('choosing the level in force closes the choice and sends nothing', (tester) async {
    final api = _FakeApi(_edit);
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.edit);
    expect(_option(ConnectorLevel.edit), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(api.sets, isEmpty);
  });

  testWidgets('shows the level the server returned, not the one asked for', (tester) async {
    final api = _FakeApi(_read)..answer = (_) => ConnectorLevel.read;
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.add);
    expect(api.sets, hasLength(1));
    expect(_shown('Read only'), findsOneWidget);
    expect(find.text('Claude is now set to “Read only”.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('an answer this build does not know is not shown as the choice', (tester) async {
    final api = _FakeApi(_read)..answer = (_) => null;
    await _pump(tester, api);
    api.levelsError = Exception('offline');
    await _choose(tester, ConnectorLevel.add);
    expect(_shown('Not known. Tap to choose.'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a failed change keeps the old level, says so and reads again', (tester) async {
    final api = _FakeApi(_edit)..setError = Exception('offline');
    await _pump(tester, api);
    api.levelsError = Exception('offline');
    await _choose(tester, ConnectorLevel.read);
    expect(_shown('Add, edit and delete'), findsOneWidget);
    expect(find.text("Couldn't save this. Please try again."), findsOneWidget);
    expect(find.byKey(const ValueKey('connected-apps-levels-error')), findsNothing);
    expect(api.reads, 2);
    await _settleBanner(tester);
  });

  testWidgets('an app approved before editing was offered cannot be raised to it', (tester) async {
    final api = _FakeApi(const {
      'c1': ConnectorAccess(level: ConnectorLevel.read, olderPage: true),
    });
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.edit);
    expect(
      find.text('To choose “Add, edit and delete”, first connect it again from Claude.'),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(_option(ConnectorLevel.add));
    await tester.pumpAndSettle();
    expect(api.sets, [('c1', ConnectorLevel.add)]);
    await _settleBanner(tester);
  });

  testWidgets('an app whose consent screen did not offer editing says to connect it again', (tester) async {
    final api = _FakeApi(_add)..setError = const ConnectorReconnectRequired();
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.edit);
    await tester.tap(_allow);
    await tester.pumpAndSettle();
    expect(find.textContaining('first connect it again from Claude.'), findsOneWidget);
    expect(_shown('Add new things'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a change that timed out but was applied shows what holds now', (tester) async {
    final api = _FakeApi(_add)..setError = TimeoutException('slow');
    await _pump(tester, api);
    api.access = _edit;
    await _choose(tester, ConnectorLevel.edit);
    await tester.tap(_allow);
    await tester.pumpAndSettle();
    expect(_shown('Add, edit and delete'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('switched off between the read and the change, the levels go', (tester) async {
    final api = _FakeApi(_read)..setError = const ConnectorLevelsUnavailable();
    await _pump(tester, api);
    api.levelsError = const ConnectorLevelsUnavailable();
    await _choose(tester, ConnectorLevel.add);
    expect(_tile, findsNothing);
    expect(find.text('Remove access'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('while a change saves, nothing else can be sent', (tester) async {
    final api = _FakeApi(_read)..pending = Completer();
    await _pump(tester, api);
    await _choose(tester, ConnectorLevel.add);
    expect(_shown('Saving…'), findsOneWidget);
    await tester.tap(_tile);
    await tester.pumpAndSettle();
    expect(_option(ConnectorLevel.read), findsNothing);
    expect(
      tester.widget<TextButton>(
          find.byKey(const ValueKey('connected-app-revoke-c1'))).onPressed,
      isNull,
    );
    api.pending!.complete(ConnectorLevel.add);
    await tester.pumpAndSettle();
    expect(api.sets, hasLength(1));
    expect(_shown('Add new things'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('levels that could not be read say so and leave the apps', (tester) async {
    final api = _FakeApi(_add)..levelsError = Exception('offline');
    await _pump(tester, api);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text("Couldn't load how much each app may change."), findsOneWidget);
    api.levelsError = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(_shown('Add new things'), findsOneWidget);
    expect(find.text("Couldn't load how much each app may change."), findsNothing);
  });

  testWidgets('only an app on an older consent page says what it is held to', (tester) async {
    await _pump(tester, _FakeApi(const {
      'c1': ConnectorAccess(level: ConnectorLevel.read, olderPage: true),
      'c2': ConnectorAccess(level: ConnectorLevel.read),
    }, apps: const [
      _claude,
      ConnectedGrant(clientId: 'c2', name: 'Other', grantedAt: null),
    ]));
    expect(
      find.textContaining('To give it the rest, connect it again from Claude.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('connected-app-older-page-c2')), findsNothing);
  });

  testWidgets('a screen reader hears the app, its level and that it opens', (tester) async {
    final handle = tester.ensureSemantics();
    await _pump(tester, _FakeApi(_add));
    expect(
      tester.getSemantics(_tile),
      isSemantics(
        label: 'How much Claude may change\nAdd new things',
        isButton: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(_tile);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(_option(ConnectorLevel.add)),
      isSemantics(
        label: 'Add new things\nIt can do what is listed under “It can change”, '
            'and undo what it added.',
        isChecked: true,
        isInMutuallyExclusiveGroup: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('2x text on a 320 dp phone fits, in every language', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final locale in AppLocalizations.supportedLocales) {
      await _pump(
        tester,
        _FakeApi(const {'c1': ConnectorAccess(level: ConnectorLevel.read, canEdit: true, olderPage: true)}),
        scale: 2,
        locale: locale,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      await tester.ensureVisible(_tile);
      await tester.pumpAndSettle();
      await tester.tap(_tile);
      await tester.pumpAndSettle();
      // The option is taller than the sheet's window at this size.
      final edit = find.descendant(
        of: _option(ConnectorLevel.edit),
        matching: find.text(lookupAppLocalizations(locale).connectedAppsLevelEdit),
      );
      await tester.ensureVisible(edit);
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      await tester.ensureVisible(_allow);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      await tester.tap(_allow);
      await tester.pumpAndSettle();
      expect(_shown(lookupAppLocalizations(locale).connectedAppsLevelEdit), findsOneWidget,
          reason: '$locale');
      await _settleBanner(tester);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('2x text on a 320 dp phone fits when the levels were not read', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final locale in AppLocalizations.supportedLocales) {
      await _pump(
        tester,
        _FakeApi(const {})..levelsError = Exception('offline'),
        scale: 2,
        locale: locale,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(find.byKey(const ValueKey('connected-apps-levels-error')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
