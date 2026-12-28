// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';

import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/widgets/unplaced_routes_sheet.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

cm.Route _route(String id, String name, {String userId = ''}) => cm.Route(
      id: id,
      userId: userId,
      name: name,
      waypoints: const [],
      distanceMetres: 5000,
    );

String? _user;

/// A store whose list of sent routes was lost: 'built' was made signed out,
/// and 'theirs' names another account with no word of who it was saved for.
Future<LocalRouteStore> _store(WidgetTester tester,
    {List<String> ids = const ['built', 'theirs']}) async {
  _user = 'me';
  final dir = Directory.systemTemp.createTempSync('unplaced_routes_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final store = LocalRouteStore()..currentUserIdProvider = () => _user;
  settleWritesAfterTest(store.debugWritesSettled);
  await tester.runAsync(() async {
    final before = LocalRouteStore()..currentUserIdProvider = () => null;
    await before.init(overrideDirectory: dir);
    await before.saveBatch([
      if (ids.contains('built')) _route('built', 'River loop'),
      if (ids.contains('theirs'))
        _route('theirs', 'Home to school', userId: 'other'),
    ]);
    File('${dir.path}/synced_route_ids.json').writeAsStringSync('{');
    await store.init(overrideDirectory: dir);
  });
  store.noteUnplaced('me', ids);
  return store;
}

Widget _opener(LocalRouteStore store) => Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showUnplacedRoutesSheet(context,
              store: store, statsOf: (_) => '5.00 km'),
          child: const Text('open'),
        ),
      ),
    );

Future<void> _open(WidgetTester tester, LocalRouteStore store) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: _opener(store),
  ));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Finder _in(String id, String text) => find.descendant(
    of: find.byKey(ValueKey('unplaced-route-$id')), matching: find.text(text));

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pump();
}

void main() {
  worstCaseTestWidgets('the unplaced routes sheet', (tester, locale) async {
    final store = await _store(tester);
    await tester
        .pumpWidget(worstCaseApp(locale: locale, home: _opener(store)));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(UnplacedRoutesSheet), findsOneWidget);
  });

  storeWidgetTest("another person's route is not named, kept or removed",
      (tester) async {
    final store = await _store(tester);
    await _open(tester, store);
    expect(find.text('Home to school'), findsNothing);
    expect(_in('theirs', 'Route from another account'), findsOneWidget);
    expect(_in('theirs', 'Keep as mine'), findsNothing);
    expect(_in('theirs', 'Remove'), findsNothing);
    expect(_in('built', 'River loop'), findsOneWidget);

    await _tap(tester, _in('theirs', 'Not mine'));
    await pumpUntil(tester, () => store.unplacedRoutes.length == 1,
        describe: 'the route to be left for its owner');
    expect(store.ownerTag('theirs'), 'other');
    expect(find.byType(UnplacedRoutesSheet), findsOneWidget);
  });

  storeWidgetTest('keeping the last one queues it and closes the sheet',
      (tester) async {
    final store = await _store(tester, ids: ['built']);
    await _open(tester, store);
    await _tap(tester, _in('built', 'Keep as mine'));
    await pumpUntil(tester, () => store.unplacedRoutes.isEmpty,
        describe: 'the route to be kept');
    var saved = false;
    unawaited(store.debugWritesSettled().whenComplete(() => saved = true));
    await pumpUntil(tester, () => saved, describe: 'the answer to be saved');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(UnplacedRoutesSheet), findsNothing);
    expect(store.unsyncedRoutes.map((r) => r.id), ['built']);
  });

  storeWidgetTest('removing one asks first', (tester) async {
    final store = await _store(tester, ids: ['built']);
    await _open(tester, store);
    await _tap(tester, _in('built', 'Remove'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Remove this route?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.unplacedRoutes, hasLength(1));

    await _tap(tester, _in('built', 'Remove'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Remove')));
    await pumpUntil(tester, () => store.routes.isEmpty,
        describe: 'the route to go');
  });

  storeWidgetTest('an answer after the account changed does nothing and says so',
      (tester) async {
    final store = await _store(tester, ids: ['built']);
    await _open(tester, store);
    _user = 'next';
    await _tap(tester, _in('built', 'Keep as mine'));
    await pumpUntil(
        tester,
        () => find
            .text('The signed-in account changed, so this was not saved.')
            .evaluate()
            .isNotEmpty,
        describe: 'the refusal');
    _user = 'me';
    expect(store.unplacedRoutes.map((r) => r.id), ['built']);
    expect(store.unsyncedRoutes, isEmpty);
    await tester.pump(const Duration(seconds: 10));
  });
}
