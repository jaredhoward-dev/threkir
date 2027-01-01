import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/account_erasure.dart' show eraseAccountPrefs;
import '../lib/account_erasure_markers.dart';
import '../lib/deleted_items.dart' show DeletePromise;
import '../lib/gym_discards_owed.dart';

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);
  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;
  @override
  Future<String?> getTemporaryPath() async => '$root/temp';
}

void main() {
  const a = '11111111-2222-4333-8444-555555555555';
  const b = '99999999-2222-4333-8444-555555555555';
  final at = DateTime.utc(2026, 12, 28, 9);

  Future<Map<String, Object?>> owed(String userId) async => {
        for (final MapEntry(:key, :value)
            in (await GymDiscardsOwed.load(userId)).entries)
          key: value.asOf ?? (value.open, value.promise),
      };

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('each account has its own, and the last one leaves nothing', () async {
    await GymDiscardsOwed.add(a, 'w1', at);
    await GymDiscardsOwed.add(a, 'w2', at);
    await GymDiscardsOwed.add(b, 'w3', at);
    expect(await owed(a), {'w1': at, 'w2': at});
    expect(await owed(b), {'w3': at});

    await GymDiscardsOwed.forget(a, 'w1');
    await GymDiscardsOwed.forget(a, 'w2');
    expect((await SharedPreferences.getInstance()).getKeys(),
        {GymDiscardsOwed.keyFor(b)});
  });

  test('two made at once are both kept', () async {
    await Future.wait([
      GymDiscardsOwed.add(a, 'w1', at),
      GymDiscardsOwed.add(a, 'w2', at),
    ]);
    expect(await GymDiscardsOwed.load(a), hasLength(2));
  });

  test('what cannot be read is no discard', () async {
    for (final raw in ['not json', '[]', '{"w1":"soon","w2":3}']) {
      SharedPreferences.setMockInitialValues({GymDiscardsOwed.keyFor(a): raw});
      expect(await GymDiscardsOwed.load(a), isEmpty, reason: raw);
    }
  });

  test('a deleted account takes its own with it, and is owed nothing after: a '
      'session left open over the deletion can still be discarded', () async {
    const gone = '00000000-2222-4333-8444-555555555555';
    await GymDiscardsOwed.add(gone, 'w1', at);
    await GymDiscardsOwed.add(b, 'w3', at);
    await eraseAccountPrefs(gone);
    expect(await GymDiscardsOwed.load(gone), isEmpty);
    await GymDiscardsOwed.add(gone, 'w1', at);
    expect(await GymDiscardsOwed.load(gone), isEmpty);
    expect(await GymDiscardsOwed.load(b), hasLength(1));
  });

  test('a promise this version does not know keeps the most', () async {
    SharedPreferences.setMockInitialValues({
      GymDiscardsOwed.keyFor(a): jsonEncode({
        'w1': {'open': false, 'promise': 'later'},
        'w2': {'as_of': at.toIso8601String(), 'promise': 'for_good'},
      }),
    });
    final read = await GymDiscardsOwed.load(a);
    expect(read['w1']!.promise, DeletePromise.restorable);
    expect(read['w2']!.asOf, at);
    expect(read['w2']!.promise, DeletePromise.forGood);
  });

  group('deletes a sign-out finds waiting', () {
    late Directory root;
    late Directory gym;

    setUp(() {
      root = Directory.systemTemp.createTempSync('gym_owed_');
      gym = Directory('${root.path}/gym')..createSync();
    });
    tearDown(() => root.deleteSync(recursive: true));

    File put(String id,
            {String state = 'pending_delete',
            String? promise,
            Map<String, Object?> row = const {}}) =>
        File('${gym.path}/$id.json')
          ..writeAsStringSync(jsonEncode({
            'row': {'id': id, 'title': 'Legs', 'notes': 'sore', ...row},
            'sets': [
              {'exercise_name': 'Squat', 'reps': 5},
            ],
            'sync_state': state,
            'delete_promise': ?promise,
          }));

    test('are kept as ids and flags, and nothing else of them', () async {
      put('w1', promise: 'restorable');
      put('w2', row: {
        'metadata': {'gym_session_draft': <String, Object?>{}},
      });
      put('w3', state: 'pending_update');
      File('${gym.path}/w4.json').writeAsStringSync('"pending_delete"');
      await GymDiscardsOwed.rememberDeletes(gym, owner: a);
      expect(await owed(a), {
        'w1': (false, DeletePromise.restorable),
        'w2': (true, DeletePromise.none),
      });
      expect(
        jsonDecode((await SharedPreferences.getInstance())
            .getString(GymDiscardsOwed.keyFor(a))!),
        {
          'w1': {'open': false, 'promise': 'restorable'},
          'w2': {'open': true},
        },
      );
    });

    test('with nobody known to have left, are those of who they name',
        () async {
      put('w1', row: {'user_id': b});
      put('w2');
      await GymDiscardsOwed.rememberDeletes(gym, owner: null);
      expect(await owed(b), {'w1': (false, DeletePromise.none)});
      expect((await SharedPreferences.getInstance()).getKeys(),
          {GymDiscardsOwed.keyFor(b)});
    });

    test('a discard already owed is still that, unless a later version was '
        'deleted since', () async {
      await GymDiscardsOwed.add(a, 'w1', at);
      await GymDiscardsOwed.add(a, 'w2', at);
      put('w1', row: {'last_modified_at': at.toIso8601String()});
      put('w2', row: {
        'last_modified_at':
            at.add(const Duration(minutes: 1)).toIso8601String(),
      });
      await GymDiscardsOwed.rememberDeletes(gym, owner: a);
      expect(await owed(a), {'w1': at, 'w2': (false, DeletePromise.none)});
    });

    test('the app closed in the sign-out, the next start keeps them before the '
        'files go, and no later one', () async {
      final markers = AccountErasureMarkers(root);
      final waiting = put('w1', promise: 'for_good')
        ..setLastModifiedSync(
            DateTime.now().subtract(const Duration(hours: 1)));
      markers.noteSignOut(a);
      final since = put('w2')
        ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      PathProviderPlatform.instance = _Paths(root.path);
      await AccountErasureMarkers.sweepAtLaunch();
      expect(waiting.existsSync(), isFalse);
      expect(since.existsSync(), isTrue);
      expect(await owed(a), {'w1': (false, DeletePromise.forGood)});
    });
  });
}
