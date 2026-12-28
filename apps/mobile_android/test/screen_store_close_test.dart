// A screen that opened a store of its own closes it when it goes, and never
// one it was given (decisions § 3457).

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/changed_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_crossings_store.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/screens/checkpoint_checkin_screen.dart';
import '../lib/screens/gym_detail_screen.dart';
import '../lib/screens/gym_screen.dart';
import '../lib/screens/nutrition_screen.dart';
import 'pump_until.dart';

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.path);
  final String path;
  @override
  Future<String?> getApplicationDocumentsPath() async => path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
  @override
  Future<String?> getTemporaryPath() async => path;
}

class _Api extends ApiClient {
  Completer<void>? gate;
  int stamps = 0;

  @override
  String? get userId => null;

  @override
  Future<List<EventCheckpointRow>> fetchEventCheckpoints(
          String eventId) async =>
      [
        EventCheckpointRow(
          id: 'cp-1',
          eventId: eventId,
          name: 'Mile 25',
          ordinal: 0,
          requiresWeighIn: false,
          createdBy: 'organiser',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];

  @override
  Future<List<CheckpointCrossingRow>> fetchCheckpointCrossings(
          String eventId, DateTime instanceStart) async =>
      const [];

  @override
  Future<void> upsertCheckpointCrossing({
    required String eventId,
    required String checkpointId,
    required DateTime instanceStart,
    String? userId,
    String? bib,
    String? runnerName,
    DateTime? inTime,
    DateTime? outTime,
    bool healthConsent = false,
    double? bodyWeightKg,
    double? bodyWeightPct,
    bool? medicalHold,
    String? medicalNote,
  }) async {
    stamps++;
    await gate?.future;
  }
}

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  late Directory docs;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    docs = Directory.systemTemp.createTempSync('screen_store_close_');
    PathProviderPlatform.instance = _Paths(docs.path);
  });
  tearDown(() => docs.deleteSync(recursive: true));

  List<OfflineSyncStore> notClosed(String folder) => [
        for (final store in OfflineSyncStore.debugNotClosed(folder))
          if (store.dir!.path.startsWith(docs.path)) store,
      ];

  Future<T> given<T extends OfflineSyncStore>(
      WidgetTester tester, T store) async {
    await tester.runAsync(() => store.init());
    return store;
  }

  /// Shows [screen], waits for its own stores over [folders], leaves it, and
  /// expects them closed.
  Future<void> closes(
      WidgetTester tester, Widget screen, List<String> folders) async {
    await tester.pumpWidget(_app(screen));
    await pumpUntil(
      tester,
      () => folders.every((f) => notClosed(f).length == 1),
      describe: "the screen's own stores to open",
    );
    // Held here, or one merely collected would pass for closed.
    final own = [for (final f in folders) ...notClosed(f)];
    await tester.pumpWidget(const SizedBox());
    await pumpUntil(
      tester,
      () => folders.every((f) => !notClosed(f).any(own.contains)),
      describe: "the screen's own stores to close",
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 30));
  }

  testWidgets('a workout, its routines', (tester) async {
    final gym = await given(tester, LocalGymStore());
    final made = await tester.runAsync(
        () => gym.createLocal(mark: gym.accountMark(), title: 'Push', startedAt: DateTime.utc(2026)));
    await closes(
      tester,
      GymDetailScreen(api: null, store: gym, workoutId: made!.id),
      ['routines'],
    );
    expect(notClosed('gym'), [gym]);
  });

  testWidgets('the gym tab, its routines, and not ones it was given',
      (tester) async {
    final gym = await given(tester, LocalGymStore());
    await closes(tester, GymScreen(api: null, store: gym), ['routines']);

    final routines = await given(tester, LocalRoutineStore());
    await tester.pumpWidget(
        _app(GymScreen(api: null, store: gym, routineStore: routines)));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    expect(notClosed('routines'), [routines]);
    expect(notClosed('gym'), [gym]);
  });

  testWidgets('nutrition, its saved meals and recipes', (tester) async {
    final food = await given(tester, LocalFoodStore());
    await closes(
      tester,
      NutritionScreen(
        api: null,
        store: food,
        loadPlatePhotoAvailable: () async => false,
      ),
      ['meal_templates', 'recipes'],
    );
    expect(notClosed('food'), [food]);
  });

  testWidgets('a stamp made just before leaving is still sent',
      (tester) async {
    final api = _Api();
    await tester.pumpWidget(_app(CheckpointCheckinScreen(
      eventId: 'evt-1',
      instanceStart: DateTime.utc(2026, 6, 14, 7),
      api: api,
    )));
    await pumpUntil(tester, () => tester.any(find.byType(TextField)),
        describe: 'the bib field');
    await tester.enterText(find.byType(TextField), '101');
    await tester.tap(find.text('Stamp IN'));
    await tester.pumpWidget(const SizedBox());

    await pumpUntil(
      tester,
      () => api.stamps == 1 && notClosed('crossings').isEmpty,
      describe: 'the stamp to go and the store to close',
    );
    final next = LocalCrossingsStore();
    var read = false;
    unawaited(next.init().whenComplete(() => read = true));
    await pumpUntil(tester, () => read, describe: 'the stamps to be read');
    expect(next.rowsById, hasLength(1));
    expect(next.hasPending, isFalse);
  });

  test('the answers page closes what it opened, and not what it was given',
      () async {
    final gym = LocalGymStore();
    await gym.init();
    final items = ChangedItems(api: _Api(), gymStore: gym);
    ChangeRequest about(String kind) => ChangeRequest(
          id: 'r',
          itemKind: kind,
          itemId: 'x',
          action: 'edit',
          status: 'waiting',
        );
    await items.prepare(about('gym_routine'));
    await items.prepare(about('gym_workout'));
    expect(notClosed('routines'), hasLength(1));

    items.dispose();

    expect(notClosed('routines'), isEmpty);
    expect(notClosed('gym'), [gym]);
  });

  test('every place in the UI that opens a store closes it', () {
    const closed = {
      'lib/screens/gym_screen.dart': ['_ownRoutineStore?.dispose()'],
      'lib/screens/gym_detail_screen.dart': ['_routineStore.dispose()'],
      'lib/screens/nutrition_screen.dart': [
        '_templateStore.dispose()',
        '_recipeStore.dispose()',
      ],
      'lib/screens/checkpoint_checkin_screen.dart': ['_ownStore?.dispose()'],
      'lib/screens/event_detail_screen.dart': ['_gymStore?.dispose()'],
      'lib/screens/club_detail_screen.dart': [
        'store?.dispose()',
        'gymStore?.dispose()',
      ],
    };
    final opens = RegExp(
        r'\bLocal(Gym|Food|Gear|Routine|MealTemplate|Recipe|Crossings)Store\(\)');
    final found = [
      for (final folder in ['lib/screens', 'lib/widgets'])
        for (final file
            in Directory(folder).listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart') &&
              opens.hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(found, unorderedEquals(closed.keys));
    for (final MapEntry(key: path, value: calls) in closed.entries) {
      final source = File(path).readAsStringSync();
      for (final call in calls) {
        expect(source, contains(call), reason: path);
      }
    }
  });
}
