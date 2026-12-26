import 'dart:io';
import 'dart:typed_data';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_run_store.dart';

/// The account has an import from another source. The copy here gives way only
/// when nothing on it would be lost (decisions § 3211).
void main() {
  late Directory dir;
  late LocalRunStore store;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('yield_to_stored_test_');
    store = LocalRunStore();
    await store.init(overrideDirectory: dir);
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Run import(String id, {Map<String, dynamic>? metadata}) => Run(
        id: id,
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        track: const [],
        source: RunSource.healthconnect,
        externalId: 'healthconnect:$id',
        metadata: metadata,
      );

  Future<Set<String>> yieldRun({Set<String> holdsMore = const {}}) =>
      store.yieldToStored({'r': 'server-id'},
          owner: 'user-1', holdsMore: holdsMore);

  void expectParked(LocalRunStore s) {
    expect(s.hasRun('r'), isTrue);
    expect(s.blockedReason('r'), RunPushBlockReason.alreadyInAccount);
    expect(s.unsyncedRuns, isEmpty, reason: 'no upload, and no retry');
  }

  test('a bare copy gives way', () async {
    await store.save(import('r', metadata: {'title': 'Morning run'}));
    expect(await yieldRun(), isEmpty);
    expect(store.hasRun('r'), isFalse);
    expect(store.blockedCount, 0);
  });

  test('one that holds more is parked, with its heart rate, across a relaunch',
      () async {
    await store.keepImportedHeartRate('r', Uint8List.fromList([1, 2, 3]));
    await store.save(import('r'));
    expect(await yieldRun(holdsMore: {'r'}), isEmpty);
    expectParked(store);
    expect(File('${dir.path}/import_heart_rate/r.hr.json.gz').existsSync(),
        isTrue);

    final reopened = LocalRunStore();
    await reopened.init(overrideDirectory: dir);
    expectParked(reopened);
  });

  test('one edited here is parked with the edit, which is never sent as a mark',
      () async {
    await store.save(import('r', metadata: {'title': 'Morning run'}));
    await store.update(import('r', metadata: {'title': 'With Sam'}));
    await yieldRun();
    expectParked(store);
    final kept = (await store.runById('r'))!;
    expect(kept.metadata!['title'], 'With Sam');
    expect(kept.metadata!['edited_here'], isTrue);
    expect(runMetadataForRow(kept.metadata), isNot(contains('edited_here')));
  });

  test('one that cannot be read is kept', () async {
    await store.saveImportedRuns([import('r')]);
    File('${dir.path}/r.json').writeAsStringSync('{');
    await yieldRun();
    expectParked(store);
  });

  test('retry has it compared again, once', () async {
    await store.save(import('r'));
    await yieldRun(holdsMore: {'r'});
    await store.retryAlreadyInAccount('r');
    expect(store.blockedCount, 0);
    expect(store.unsyncedRuns.single.id, 'r');
    await yieldRun();
    expectParked(store);
  });

  test('one whose other copy is in Recently deleted says so, again after a '
      'retry, and keeps the edit', () async {
    await store.save(import('r', metadata: {'title': 'Morning run'}));
    await store.update(import('r', metadata: {'title': 'With Sam'}));
    Future<void> skipped() => store.yieldToStored({'r': 'r'},
        owner: 'user-1', inTrash: const {'r'});
    await skipped();
    expect(store.blockedReason('r'), RunPushBlockReason.otherCopyInTrash);

    await store.retryAlreadyInAccount('r');
    expect(store.unsyncedRuns.single.id, 'r');
    await skipped();
    final reopened = LocalRunStore();
    await reopened.init(overrideDirectory: dir);
    expect(reopened.blockedReason('r'), RunPushBlockReason.otherCopyInTrash);
    expect((await reopened.runById('r'))!.metadata!['title'], 'With Sam');
  });

  test('a copy read from a file is only told so once Retry did not send it',
      () async {
    await store.save(import('r', metadata: {'exported_run_id': 'first'}));
    await store.update(import('r',
        metadata: {'exported_run_id': 'first', 'title': 'With Sam'}));
    Future<void> skipped() => store.yieldToStored({'r': 'r'},
        owner: 'user-1', inTrash: const {'r'});
    await skipped();
    expect(store.blockedReason('r'), RunPushBlockReason.alreadyInAccount);
    await store.retryAlreadyInAccount('r');
    await skipped();
    expect(store.blockedReason('r'), RunPushBlockReason.otherCopyInTrash);
  });

  test('retry leaves a run parked for another reason alone', () async {
    await store.save(import('r'));
    await store.markBlocked({'r': RunPushBlockReason.trackTooLarge});
    await store.retryAlreadyInAccount('r');
    expect(store.blockedReason('r'), RunPushBlockReason.trackTooLarge);
  });

  test('the account\'s copy arriving first does not drop a waiting import',
      () async {
    await store.saveImportedRuns([import('r')]);
    await store.saveManyFromRemote([
      Run(
        id: 'server-id',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        source: RunSource.healthconnect,
        externalId: 'healthconnect:r',
      ),
    ]);
    expect(store.hasRun('r'), isTrue);
  });
}
