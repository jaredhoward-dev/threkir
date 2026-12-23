import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/changed_items.dart';
import '../lib/local_gym_store.dart';
import '../lib/offline_sync_store.dart';

final _at = DateTime.utc(2027, 1, 5, 8);

GymWorkoutRow _row(String id, String title) => GymWorkoutRow(
      id: id,
      userId: 'u1',
      title: title,
      startedAt: _at,
      isPublic: false,
      setCount: 1,
      volumeKg: 500,
      lastModifiedAt: _at,
      createdAt: _at,
      metadata: const <String, dynamic>{},
    );

class _Server extends ApiClient {
  final Map<String, GymWorkoutRow> workouts = {};
  final List<String> updates = [];
  String? viewer = 'u1';
  Object? readError;
  Object? writeError;
  void Function()? duringRead;
  Object? listError;
  List<ChangeRequest> requests = const [];

  @override
  String? get userId => viewer;

  @override
  Future<List<ChangeRequest>> fetchChangeRequests() async {
    final e = listError;
    if (e != null) throw e;
    return requests;
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
    final w = workouts[id];
    if (w == null) return null;
    return (
      workout: w,
      sets: [
        GymSetRow(
          id: 's1',
          workoutId: id,
          setIndex: 0,
          exerciseName: 'Squat',
          exerciseKey: 'squat',
          reps: 5,
          weightKg: 105,
          setType: 'working',
        ),
      ],
    );
  }

  @override
  Future<void> updateGymWorkout(
    String id, {
    String? title,
    int? durationS,
    String? notes,
    bool? isPublic,
    DateTime? lastModifiedAt,
    Map<String, dynamic>? metadata,
    List<GymSetInput>? sets,
  }) async {
    final e = writeError;
    if (e != null) throw e;
    updates.add('$id $title');
  }
}

ChangeRequest _request({
  String id = 'r',
  String? item = 'w',
  String kind = 'gym_workout',
  String status = 'waiting',
}) =>
    ChangeRequest(
      id: id,
      itemKind: kind,
      itemId: item,
      action: 'edit',
      status: status,
    );

void main() {
  late Directory tmp;
  late _Server server;
  late LocalGymStore gym;
  late ChangedItems items;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('changed_items_');
    server = _Server();
    gym = LocalGymStore();
    await gym.init(overrideDirectory: tmp);
    items = ChangedItems(api: server, gymStore: gym);
    await gym.persist(StoredGymWorkout(
      row: _row('w', 'Leg day').toJson(),
      sets: const [],
      syncState: SyncState.synced,
      // Ahead of the server's clock, as a phone's can be.
      lastModifiedAt: _at.add(const Duration(days: 1)),
    ));
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('a changed workout is on the phone at once, on disk too', () async {
    server.workouts['w'] = _row('w', 'Legs');
    var told = 0;
    gym.addListener(() => told++);
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w')!.workout.title, 'Legs');
    expect(gym.byId('w')!.sets.single['weight_kg'], 105);
    expect(told, greaterThan(0));
    final reopened = LocalGymStore();
    await reopened.init(overrideDirectory: tmp);
    expect(reopened.byId('w')!.workout.title, 'Legs');
  });

  test('a deleted workout leaves the phone, and an undo brings it back',
      () async {
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w'), isNull);
    final reopened = LocalGymStore();
    await reopened.init(overrideDirectory: tmp);
    expect(reopened.byId('w'), isNull);

    server.workouts['w'] = _row('w', 'Leg day');
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w')!.workout.title, 'Leg day');
  });

  test('an unsent edit survives a delete and a change made elsewhere',
      () async {
    await gym.updateLocal('w', title: 'Mine');
    await items.show(_request());
    expect(gym.byId('w')!.workout.title, 'Mine');
    server.workouts['w'] = _row('w', 'Theirs');
    await items.show(_request());
    expect(gym.byId('w')!.workout.title, 'Mine');
    expect(gym.byId('w')!.syncState, SyncState.pendingUpdate);
  });

  test('an unsent edit goes first, and holds the answer back if it cannot',
      () async {
    expect(await items.prepare(_request()), isTrue);
    expect(server.updates, isEmpty);

    await gym.updateLocal('w', title: 'Mine');
    server.writeError = const SocketException('no network');
    expect(await items.prepare(_request()), isFalse);
    server.writeError = null;
    expect(await items.prepare(_request()), isTrue);
    expect(server.updates, ['w Mine']);
  });

  test('a failed read keeps the copy and says so', () async {
    server.readError = const SocketException('no network');
    expect(await items.show(_request()), isFalse);
    expect(gym.byId('w'), isNotNull);
  });

  test('nothing read for one account is applied for the next', () async {
    server.duringRead = () => server.viewer = 'u2';
    expect(await items.show(_request()), isFalse);
    expect(gym.byId('w'), isNotNull);
    server.viewer = null;
    expect(await items.show(_request()), isFalse);
  });

  test('a kind with no copy on the phone needs nothing', () async {
    server.readError = StateError('not read');
    final other = _request(kind: 'spaceship');
    expect(await items.prepare(other), isTrue);
    expect(await items.show(other), isTrue);
  });

  test('the count is of what waits, and unknown is not none', () async {
    expect(await waitingChangeCount(null), isNull);
    expect(await waitingChangeCount(server), 0);
    server.requests = [
      _request(),
      _request(id: 'r2', status: 'applied'),
    ];
    expect(await waitingChangeCount(server), 1);
    for (final e in [const ChangeRequestsOff(), StateError('down')]) {
      server.listError = e;
      expect(await waitingChangeCount(server), isNull);
    }
    server
      ..listError = null
      ..viewer = null;
    expect(await waitingChangeCount(server), isNull);
  });
}
