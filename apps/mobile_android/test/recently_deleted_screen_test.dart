import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/restored_items.dart';
import '../lib/screens/recently_deleted_screen.dart';
import 'worst_case_layout.dart';

final _now = DateTime.utc(2027, 3, 1, 12);

DeletedItem _item(
  String id,
  DeletedItemKind kind,
  String? name, {
  Duration left = const Duration(days: 28),
  bool goneOnStrava = false,
}) =>
    DeletedItem(
      kind: kind,
      id: id,
      name: name,
      itemDate: null,
      deletedAt: _now.add(left).subtract(const Duration(days: 28)),
      expiresAt: _now.add(left),
      goneOnStrava: goneOnStrava,
    );

final _four = [
  _item('f', DeletedItemKind.food, 'Porridge'),
  _item('w', DeletedItemKind.gymWorkout, 'Leg day',
      left: const Duration(days: 5)),
  _item('r', DeletedItemKind.gymRoutine, 'Push day',
      left: const Duration(days: 1)),
  _item('p', DeletedItemKind.sessionPlan, null, left: const Duration(hours: 3)),
];

class _FakeApi implements DeletedItemsApi {
  _FakeApi(this.items) : calls = [];

  List<DeletedItem> items;
  DateTime? next;
  List<DeletedItem> older = const [];
  Object? listError;
  Object? actError;
  RestoreResult result = RestoreResult.restored;
  bool deleted = true;
  Completer<void>? gate;
  final List<String> calls;
  final List<DateTime?> starts = [];

  @override
  Future<DeletedItemsPage> list({
    DateTime? before,
    int limit = kDeletedItemsPageSize,
  }) async {
    starts.add(before);
    final e = listError;
    if (e != null) throw e;
    return before == null
        ? DeletedItemsPage(items: items, next: next)
        : DeletedItemsPage(items: older);
  }

  @override
  Future<RestoreResult> restore(DeletedItem item) async {
    calls.add('restore ${item.key}');
    await gate?.future;
    final e = actError;
    if (e != null) throw e;
    return result;
  }

  @override
  Future<bool> deleteForGood(DeletedItem item) async {
    calls.add('delete ${item.key}');
    final e = actError;
    if (e != null) throw e;
    return deleted;
  }
}

class _FakeRestored extends RestoredItems {
  _FakeRestored(this.calls) : super(api: null);

  final List<String> calls;
  Object? prepareError;
  bool shows = true;

  @override
  Future<void> prepare(DeletedItem item) async {
    calls.add('prepare ${item.key}');
    final e = prepareError;
    if (e != null) throw e;
  }

  @override
  Future<bool> show(DeletedItem item) async {
    calls.add('show ${item.key}');
    return shows;
  }
}

class _Account extends ApiClient {
  String? viewer = 'u1';
  final StreamController<String?> changes = StreamController.broadcast();
  @override
  String? get userId => viewer;
  @override
  Stream<String?> get authUserChanges => changes.stream;
}

Future<_FakeRestored> _pump(WidgetTester tester, _FakeApi api,
    {ApiClient? account}) async {
  final restored = _FakeRestored(api.calls);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: RecentlyDeletedScreen(
      api: api,
      restored: restored,
      apiClient: account,
      now: () => _now,
    ),
  ));
  await tester.pump();
  await tester.pump();
  return restored;
}

Finder _restore(String key) => find.byKey(ValueKey('deleted-item-restore-$key'));
Finder _delete(String key) => find.byKey(ValueKey('deleted-item-delete-$key'));

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pump();
  await tester.tap(button);
  await tester.pump();
  await tester.pump();
}

Future<void> _settleBanner(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 7));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('each item says its name, kind, date and time left',
      (tester) async {
    await _pump(
        tester,
        _FakeApi([
          _four[0],
          _four[1],
          _item('n', DeletedItemKind.run, 'Morning loop',
              left: const Duration(days: 9)),
        ]));
    expect(find.text('Morning loop'), findsOneWidget);
    expect(find.text('Run'), findsOneWidget);
    expect(find.text('Porridge'), findsOneWidget);
    expect(find.text('Food entry'), findsOneWidget);
    expect(find.text('28 days left'), findsOneWidget);
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.text('Gym workout'), findsOneWidget);
    expect(find.text('5 days left'), findsOneWidget);
    expect(find.textContaining('Deleted '), findsNWidgets(3));
  });

  testWidgets('the last day, and an item with no name', (tester) async {
    await _pump(tester, _FakeApi([_four[2], _four[3]]));
    expect(find.text('1 day left'), findsOneWidget);
    expect(find.text('Less than a day left'), findsOneWidget);
    expect(find.text('Session plan'), findsOneWidget);
  });

  testWidgets('a saved meal and a recipe say their kind and can be restored',
      (tester) async {
    final api = _FakeApi([
      _item('m', DeletedItemKind.savedMeal, 'Race breakfast'),
      _item('c', DeletedItemKind.recipe, null,
          left: const Duration(days: 3)),
    ]);
    final restored = await _pump(tester, api);
    expect(find.text('Race breakfast'), findsOneWidget);
    expect(find.text('Saved meal'), findsOneWidget);
    expect(find.text('Recipe'), findsWidgets);
    expect(find.text('3 days left'), findsOneWidget);

    await _tap(tester, _restore('saved_meal:m'));
    expect(restored.calls, [
      'prepare saved_meal:m',
      'restore saved_meal:m',
      'show saved_meal:m',
    ]);
    expect(find.text('Race breakfast'), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('a run says its day, which stands in for a missing name',
      (tester) async {
    DeletedItem run(String id, String? name) => DeletedItem(
          kind: DeletedItemKind.run,
          id: id,
          name: name,
          itemDate: DateTime.utc(2026, 11, 3, 12),
          deletedAt: _now,
          expiresAt: _now.add(const Duration(days: 28)),
        );
    await _pump(tester, _FakeApi([run('a', null), run('b', 'Morning loop')]));
    expect(find.text('Run · Nov 3, 2026'), findsNWidgets(2));
    expect(find.text('Morning loop'), findsOneWidget);
  });

  testWidgets('loading, then empty', (tester) async {
    final api = _FakeApi(const []);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RecentlyDeletedScreen(api: api, restored: _FakeRestored([])),
    ));
    expect(find.text('Nothing here'), findsNothing);
    await tester.pump();
    await tester.pump();
    expect(find.text('Nothing here'), findsOneWidget);
  });

  testWidgets('a failed load says so and Retry reads again', (tester) async {
    final api = _FakeApi([_four[0]])..listError = StateError('down');
    await _pump(tester, api);
    expect(find.text("Couldn't load your recently deleted items."),
        findsOneWidget);
    expect(find.text('Nothing here'), findsNothing);
    api.listError = null;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Porridge'), findsOneWidget);
  });

  testWidgets('offline and switched off are said as such', (tester) async {
    final api = _FakeApi(const [])
      ..listError = const SocketException('no network');
    await _pump(tester, api);
    expect(find.textContaining('You appear to be offline'), findsOneWidget);
    api.listError = const DeletedItemsOff();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text("Recently deleted isn't available right now."),
        findsOneWidget);
  });

  testWidgets('Load more starts after the last page and keeps what is there',
      (tester) async {
    final from = DateTime.utc(2027, 2, 1);
    final api = _FakeApi([_four[0]])
      ..next = from
      ..older = [_four[0], _four[1]];
    await _pump(tester, api);
    api.listError = StateError('down');
    await _tap(tester, find.text('Load more'));
    expect(find.text("Couldn't load more."), findsOneWidget);
    expect(find.text('Porridge'), findsOneWidget);

    api.listError = null;
    await _tap(tester, find.text('Load more'));
    expect(api.starts, [null, from, from]);
    expect(find.text('Porridge'), findsOneWidget);
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('Restore takes back a waiting delete first, then shows the item',
      (tester) async {
    final api = _FakeApi([_four[1], _four[2]])..gate = Completer<void>();
    await _pump(tester, api);
    await _tap(tester, _restore('gym_workout:w'));
    expect(find.text('Restoring…'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(_delete('gym_routine:r')).enabled,
        isFalse);
    api.gate!.complete();
    await tester.pump();
    await tester.pump();
    expect(api.calls, [
      'prepare gym_workout:w',
      'restore gym_workout:w',
      'show gym_workout:w',
    ]);
    expect(find.text('Leg day is restored.'), findsOneWidget);
    expect(find.text('Leg day'), findsNothing);
    expect(find.text('Push day'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('nothing is restored while a waiting delete may still land',
      (tester) async {
    final api = _FakeApi([_four[1]]);
    final restored = await _pump(tester, api);
    restored.prepareError = StateError('locked');
    await _tap(tester, _restore('gym_workout:w'));
    expect(api.calls, ['prepare gym_workout:w']);
    expect(find.text("Couldn't restore Leg day. Please try again."),
        findsOneWidget);
    expect(find.text('Leg day'), findsOneWidget);
  });

  testWidgets('an item already back is shown, and one gone is not',
      (tester) async {
    final api = _FakeApi([_four[1], _four[2]])
      ..result = RestoreResult.alreadyRestored;
    await _pump(tester, api);
    await _tap(tester, _restore('gym_workout:w'));
    expect(find.text('Leg day was already restored.'), findsOneWidget);
    expect(api.calls.last, 'show gym_workout:w');

    api.result = RestoreResult.notFound;
    await _tap(tester, _restore('gym_routine:r'));
    expect(
        find.text("Push day can't be restored. "
            'It is no longer in Recently deleted.'),
        findsOneWidget);
    expect(api.calls.last, 'restore gym_routine:r');
    expect(find.text('Nothing here'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('a run deleted on Strava is not promised to stay once restored',
      (tester) async {
    const note = 'It was deleted on Strava, so it is erased for good within '
        '2 days, even if you restore it.';
    final api = _FakeApi([
      _item('x', DeletedItemKind.run, 'Tempo',
          left: const Duration(hours: 40), goneOnStrava: true),
      _four[1],
    ]);
    await _pump(tester, api);
    expect(find.text(note), findsOneWidget);
    await _tap(tester, _restore('run:x'));
    expect(find.text('Tempo is restored. $note'), findsOneWidget);
    await _settleBanner(tester);
    expect(find.text(note), findsNothing);
  });

  testWidgets('a conflict keeps the item and says why on it', (tester) async {
    final api = _FakeApi([_four[1]])..result = RestoreResult.conflict;
    await _pump(tester, api);
    await _tap(tester, _restore('gym_workout:w'));
    await _settleBanner(tester);
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.textContaining('something you added later took its place'),
        findsOneWidget);
    expect(api.calls, isNot(contains('show gym_workout:w')));
  });

  testWidgets('a restore this phone could not read back says so',
      (tester) async {
    final api = _FakeApi([_four[1]]);
    (await _pump(tester, api)).shows = false;
    await _tap(tester, _restore('gym_workout:w'));
    expect(find.textContaining('Leg day is restored in your account'),
        findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('offline, the item stays and the reason is on it',
      (tester) async {
    final api = _FakeApi([_four[1]])
      ..actError = const SocketException('no network');
    await _pump(tester, api);
    await _tap(tester, _restore('gym_workout:w'));
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.textContaining('You appear to be offline'), findsOneWidget);
  });

  testWidgets('Delete for good asks first; Cancel changes nothing',
      (tester) async {
    final api = _FakeApi([_four[1]]);
    await _pump(tester, api);
    await _tap(tester, _delete('gym_workout:w'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Leg day for good?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(api.calls, isEmpty);

    await _tap(tester, _delete('gym_workout:w'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete for good')));
    await tester.pump();
    await tester.pump();
    expect(api.calls, ['delete gym_workout:w']);
    expect(find.text('Leg day is deleted for good.'), findsOneWidget);
    expect(find.text('Nothing here'), findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('deleting one that had left the list says so', (tester) async {
    final api = _FakeApi([_four[1]])..deleted = false;
    await _pump(tester, api);
    await _tap(tester, _delete('gym_workout:w'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete for good')));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Leg day is no longer in Recently deleted.'),
        findsOneWidget);
    await _settleBanner(tester);
  });

  testWidgets('older items load when the last one on screen goes',
      (tester) async {
    final api = _FakeApi([_four[0]])..next = DateTime.utc(2027, 2, 1);
    await _pump(tester, api);
    api
      ..items = [_four[1]]
      ..next = null;
    await _tap(tester, _restore('food:f'));
    await tester.pump();
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.text('Nothing here'), findsNothing);
    await _settleBanner(tester);
  });

  testWidgets('another account never sees the last one\'s items',
      (tester) async {
    final account = _Account();
    addTearDown(account.changes.close);
    final api = _FakeApi([_four[0]]);
    await _pump(tester, api, account: account);
    api.items = [_four[1]];
    account.viewer = 'u2';
    account.changes.add('u2');
    await tester.pump();
    await tester.pump();
    expect(find.text('Porridge'), findsNothing);
    expect(find.text('Leg day'), findsOneWidget);
  });

  testWidgets('buttons are 48 dp and name their item', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _FakeApi([_four[1]]));
    expect(find.bySemanticsLabel('Restore Leg day'), findsOneWidget);
    expect(find.bySemanticsLabel('Delete Leg day for good'), findsOneWidget);
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    semantics.dispose();
  });

  worstCaseTestWidgets('Recently deleted', (tester, locale) async {
    final api = _FakeApi(_four)
      ..next = DateTime.utc(2027, 2, 1)
      ..result = RestoreResult.conflict;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RecentlyDeletedScreen(
        api: api,
        restored: _FakeRestored([]),
        now: () => _now,
      ),
    ));
    await tester.pump();
    await tester.pump();
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(_restore('food:f'), 200, scrollable: list);
    await _tap(tester, _restore('food:f'));
    final l10n = l10nFor(locale);
    final note = find.text(l10n.recentlyDeletedConflict('Porridge'));
    await tester.scrollUntilVisible(note, 100, scrollable: list);
    expect(note, findsOneWidget);
    expectNoOverflow(tester, 'the conflict note [$locale]');

    await _tap(tester, _delete('food:f'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recentlyDeletedConfirmBody), findsOneWidget);
    expectNoOverflow(tester, 'the confirmation [$locale]');
    final cancel = find.descendant(
        of: find.byType(AlertDialog), matching: find.text(l10n.commonCancel));
    final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.recentlyDeletedForGood));
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    final more = find.byKey(const ValueKey('deleted-items-more'));
    await tester.scrollUntilVisible(more, 200, scrollable: list);
    api.listError = StateError('down');
    await _tap(tester, more);
    expect(find.text(l10n.recentlyDeletedLoadMoreFailed), findsOneWidget);
    await walkScrollable(tester, list, 'the list [$locale]');
  });
}
