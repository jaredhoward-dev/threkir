// ignore_for_file: avoid_relative_lib_imports
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/screens/runs_screen.dart';
import '../lib/widgets/delete_runs_dialog.dart';
import '../lib/widgets/run_list_tile.dart';
import '../lib/widgets/top_banner.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';
import 'worst_case_layout.dart';

class _Api extends ApiClient {
  _Api({this.on});

  bool? on;

  /// Runs the account answers differently for.
  final Map<String, Object> refuse = {};
  final Set<String> offFor = {};
  final sent = <String>[];

  @override
  String? get userId => 'u1';

  @override
  Future<({List<Run> runs, DateTime? cursor})> getRunsModifiedSince(
          DateTime? cursor) async =>
      (runs: const <Run>[], cursor: cursor);

  @override
  Future<bool?> recentlyDeletedRunsOn() async => on;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    if (refuse[id] case final e?) throw e;
    if (on != true || offFor.contains(id)) return TrashMove.off;
    sent.add('move $id');
    return TrashMove.moved;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async =>
      sent.add('erase $id');

  @override
  Future<void> deleteRunById(String runId,
          {bool Function()? stillWanted}) async =>
      sent.add('remove $runId');
}

Run _run(String id, {int daysAgo = 1}) => Run(
      id: id,
      startedAt: DateTime.now().toUtc().subtract(Duration(days: daysAgo)),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      source: RunSource.app,
    );

Finder _inDialog(String label) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextButton, label));

const _keeps = 'where you can restore';

void main() {
  late Directory dir;
  late LocalRunStore store;
  late Preferences prefs;

  setUpAll(() {
    initializeDateFormatting();
    dotenv.loadFromString(isOptional: true);
  });
  setUp(() {
    recentlyDeletedRunsSwitch.debugSet(null, null);
    dir = Directory.systemTemp.createTempSync('delete_runs_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
  });
  tearDown(() {
    hideTopBanner();
    recentlyDeletedRunsSwitch.debugSet(null, null);
    dir.deleteSync(recursive: true);
  });

  Future<void> seed(WidgetTester tester,
      {List<String> synced = const [], List<String> onlyHere = const []}) async {
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all', 'sort': 'newest'}),
    });
    prefs = Preferences();
    await prefs.init();
    store = LocalRunStore();
    await store.init(overrideDirectory: dir);
    await tester.runAsync(() async {
      await store.saveManyFromRemote(
          [for (final (i, id) in synced.indexed) _run(id, daysAgo: i + 1)]);
      for (final id in onlyHere) {
        await store.save(_run(id, daysAgo: 20));
      }
    });
  }

  Widget app(Widget home) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      );

  Future<void> selectAll(WidgetTester tester, _Api api) async {
    await tester.pumpWidget(app(RunsScreen(
      apiClient: api,
      runStore: store,
      routeStore: LocalRouteStore(),
      preferences: prefs,
    )));
    await tester.pumpAndSettle();
    final tiles = find.byType(RunListTile);
    await tester.longPress(tiles.first);
    await tester.pumpAndSettle();
    for (var i = 1; i < tiles.evaluate().length; i++) {
      await tester.tap(tiles.at(i));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
  }

  Future<void> choose(
      WidgetTester tester, String label, bool Function() done) async {
    await tester.runAsync(() => tester.tap(_inDialog(label)));
    await pumpUntil(tester, done, describe: 'the delete to settle');
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump(const Duration(milliseconds: 400));
  }

  bool shows(String text) => find.textContaining(text).evaluate().isNotEmpty;

  testWidgets('bulk: the runs go to Recently deleted, and it says for how long',
      (tester) async {
    await seed(tester, synced: ['a', 'b']);
    final api = _Api(on: true);
    await selectAll(tester, api);
    expect(find.textContaining(_keeps), findsOneWidget);
    await choose(tester, 'Delete', () => shows('Deleted 2 runs. You can'));
    expect(api.sent, unorderedEquals(['move a', 'move b']));
    expect(store.summaryRuns, isEmpty);
  });

  testWidgets('bulk: Delete for good skips it', (tester) async {
    await seed(tester, synced: ['a', 'b']);
    final api = _Api(on: true);
    await selectAll(tester, api);
    await choose(tester, 'Delete for good', () => shows('Deleted 2 runs'));
    expect(shows('You can restore'), isFalse);
    expect(api.sent,
        unorderedEquals(['erase a', 'remove a', 'erase b', 'remove b']));
  });

  testWidgets('bulk: a refused run is kept, stays selected and is counted',
      (tester) async {
    await seed(tester, synced: ['a', 'b']);
    final api = _Api(on: true)
      ..refuse['b'] = const PostgrestException(message: 'no', code: '55006');
    await selectAll(tester, api);
    await choose(tester, 'Delete', () => shows('1 run was kept'));
    expect(shows('Deleted 1 run. You can restore it'), isTrue);
    expect(find.text('1 selected'), findsOneWidget);
    expect(store.hasRun('b'), isTrue);
  });

  testWidgets('bulk: switched off part way, it asks again about the rest',
      (tester) async {
    await seed(tester, synced: ['a', 'b']);
    final api = _Api(on: true)..offFor.add('b');
    await selectAll(tester, api);
    await choose(tester, 'Delete', () => shows('This cannot be undone'));
    expect(find.textContaining('Delete run?'), findsOneWidget);
    expect(store.hasRun('b'), isTrue);
    await choose(tester, 'Delete', () => !store.hasRun('b'));
    expect(api.sent, ['move a', 'erase b', 'remove b']);
  });

  testWidgets('bulk: a run that was never uploaded is said to be beyond restore',
      (tester) async {
    await seed(tester, synced: ['a'], onlyHere: ['b']);
    await selectAll(tester, _Api(on: true));
    expect(find.textContaining('1 run was never uploaded'), findsOneWidget);
  });

  for (final (on, says, never) in [
    (true, _keeps, 'cannot be undone'),
    (false, 'cannot be undone', _keeps),
    (null, 'deletes the run with its map', 'cannot be undone'),
  ]) {
    testWidgets('run page, switch $on: the dialog says what will happen',
        (tester) async {
      await seed(tester, synced: ['a']);
      final api = _Api(on: on);
      await tester.pumpWidget(app(Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => RunDetailScreen(
                  run: store.summaryRuns.single,
                  runStore: store,
                  routeStore: LocalRouteStore(),
                  preferences: prefs,
                  apiClient: api,
                ),
              )),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete run'));
      await tester.pumpAndSettle();
      expect(find.textContaining(says), findsOneWidget);
      expect(find.textContaining(never), findsNothing);
      expect(_inDialog('Delete for good'),
          on == true ? findsOneWidget : findsNothing);
      await choose(tester, 'Delete', () => !store.hasRun('a'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
      expect(find.byType(RunDetailScreen), findsNothing);
      expect(api.sent, switch (on) {
        true => ['move a'],
        // It said nothing brings it back, so an older copy goes as well.
        false => ['erase a', 'remove a'],
        null => ['remove a'],
      });
      expect(shows('You can restore it for 28 days'), on == true);
      expect(store.hasRun('a'), isFalse);
    });
  }

  testWidgets('several runs said to be gone for good are not kept for 28 days',
      (tester) async {
    await seed(tester, synced: ['a', 'b']);
    await tester.runAsync(() => store.parkDeletedElsewhere('b'));
    recentlyDeletedRunsSwitch.debugSet('u1', true);
    late Future<DeletePromise?> answer;
    await tester.pumpWidget(app(Builder(
      builder: (context) => TextButton(
        onPressed: () => answer = confirmDeleteRuns(context,
            api: _Api(on: true), store: store, ids: {'a', 'b'}),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This cannot be undone'), findsOneWidget);
    await tester.tap(_inDialog('Delete'));
    await tester.pumpAndSettle();
    expect(await answer, DeletePromise.forGood);
  });

  Future<void> openDeleteOnRunPage(WidgetTester tester, _Api api) async {
    await tester.pumpWidget(app(Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => RunDetailScreen(
                run: store.summaryRuns.single,
                runStore: store,
                routeStore: LocalRouteStore(),
                preferences: prefs,
                apiClient: api,
              ),
            )),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete run'));
    await tester.pumpAndSettle();
  }

  testWidgets('run page: switched off since it was offered, it asks again',
      (tester) async {
    await seed(tester, synced: ['a']);
    final api = _Api(on: true)..offFor.add('a');
    await openDeleteOnRunPage(tester, api);
    expect(find.textContaining(_keeps), findsOneWidget);
    await choose(tester, 'Delete', () => shows('This cannot be undone'));
    expect(find.textContaining(_keeps), findsNothing);
    expect(_inDialog('Delete for good'), findsNothing);
    expect(api.sent, isEmpty, reason: 'nothing goes before the second answer');
    expect(store.hasRun('a'), isTrue);

    await choose(tester, 'Delete', () => !store.hasRun('a'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(api.sent, ['erase a', 'remove a']);
    expect(find.byType(RunDetailScreen), findsNothing);
  });

  testWidgets('run page: a run the account refuses stays, and it says so',
      (tester) async {
    await seed(tester, synced: ['a']);
    final api = _Api(on: true)
      ..refuse['a'] = const PostgrestException(message: 'no', code: '55006');
    await openDeleteOnRunPage(tester, api);
    final said = lookupAppLocalizations(const Locale('en'))
        .recentlyDeletedRunInUse;
    await choose(tester, 'Delete', () => shows(said));
    expect(api.sent, isEmpty);
    expect(store.hasRun('a'), isTrue);
    expect(find.byType(RunDetailScreen), findsOneWidget);
  });

  worstCaseTestWidgets('the choice for several runs', (tester, locale) async {
    await seed(tester, synced: ['a', 'b'], onlyHere: ['c']);
    recentlyDeletedRunsSwitch.debugSet('u1', true);
    final l10n = lookupAppLocalizations(locale);
    expect(
        l10n.recentlyDeletedChoiceMany, contains(l10n.recentlyDeletedForGood),
        reason: 'the body names the button');
    late Future<DeletePromise?> answer;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => answer = confirmDeleteRuns(context,
              api: _Api(on: true), store: store, ids: {'a', 'b', 'c'}),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await expectDialogReadable(
        tester,
        '${l10n.recentlyDeletedChoiceMany}\n\n'
        '${l10n.recentlyDeletedRunsNeverSent(1)}');
    await tester.tap(
        find.widgetWithText(TextButton, l10n.historyDelete).hitTestable());
    await tester.pumpAndSettle();
    expect(await answer, DeletePromise.restorable);
  });
}
