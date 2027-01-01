import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../lib/import_queue_drain.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';
import '../lib/strava_import_service.dart';
import '../lib/strava_photo_id.dart';

/// The whole import against a fake server: what is saved, what is sent, and
/// what survives a kill, a second import and an edit.

class _FakeServer extends ApiClient {
  _FakeServer({this.consent = true});

  String? user = 'user-1';
  bool consent;

  /// The consent read fails, as it does offline.
  bool consentUnknown = false;

  /// An earlier answer the session still gives, whatever the server says now.
  bool? remembered;

  final Map<String, Uint8List> series = {};
  int seriesWrites = 0;
  bool runGone = false;

  /// Run while consent is read, and while a series is being attached.
  void Function()? onConsentRead;
  void Function()? onFreshConsentRead;
  void Function()? onAttach;
  bool seriesFail = false;

  /// What the attach throws, and how often it was asked.
  Object? seriesError;
  int seriesAsked = 0;

  /// The attach finds no consent, whatever was read before it.
  bool attachRefused = false;

  /// external id to run id, as `(user_id, external_id)` holds them.
  final Map<String, String> rows = {};
  final List<OwnedRunIdentity> identities = [];
  final List<Run> sent = [];
  int pushes = 0;
  int largestPush = 0;
  bool offline = false;
  bool mapsFail = false;

  /// External ids in Recently deleted: skipped, and said so.
  final Set<String> trashed = {};
  FutureOr<void> Function()? onPush;

  final List<Map<String, dynamic>> gear = [];
  final Map<String, List<String>> worn = {};
  final List<({String runId, Uint8List bytes, String id})> photos = [];
  bool photosFail = false;
  FutureOr<void> Function()? onPhoto;

  @override
  String? get userId => user;

  @override
  Future<List<Map<String, dynamic>>> fetchMyGearWithDistance() async => gear;

  @override
  Future<int> addGearToRuns(String gearId, List<String> runIds) async {
    (worn[gearId] ??= []).addAll(runIds);
    return runIds.length;
  }

  @override
  Future<PhotoAdd> addImportedRunPhoto({
    required String runId,
    required String photoId,
    required Uint8List bytes,
    required String contentType,
    required String extension,
  }) async {
    await onPhoto?.call();
    if (photosFail) throw const SocketException('offline');
    photos.add((runId: runId, bytes: bytes, id: photoId));
    return PhotoAdd.added;
  }

  /// What each run is owed, as last recorded.
  final Map<String, List<String>> owed = {};

  @override
  Future<void> setImportPendingPhotos(String runId, List<String> paths) async =>
      owed[runId] = paths;

  @override
  Future<bool> fetchHealthDataConsented() async {
    await Future<void>.delayed(Duration.zero);
    onConsentRead?.call();
    if (remembered case final answer?) return answer;
    if (consentUnknown) throw const SocketException('offline');
    return consent;
  }

  @override
  Future<bool?> healthDataConsentNow() async {
    await Future<void>.delayed(Duration.zero);
    onFreshConsentRead?.call();
    if (consentUnknown || user == null) return null;
    remembered = null;
    return consent;
  }

  @override
  Future<bool> confirmNoHealthDataConsent() async =>
      await healthDataConsentNow() == false;

  @override
  void forgetHealthDataConsent() =>
      fail('would also drop the saved yes behind offline food logging');

  @override
  Future<HrSeriesAttach> attachImportedHrSeries({
    required String runId,
    required Uint8List gzippedBytes,
  }) async {
    seriesAsked++;
    if (seriesFail) throw const SocketException('offline');
    if (seriesError case final error?) throw error;
    if (attachRefused) return HrSeriesAttach.noConsent;
    if (series.containsKey(runId)) return HrSeriesAttach.alreadyThere;
    if (!runGone) {
      seriesWrites++;
      series[runId] = gzippedBytes;
    }
    onAttach?.call();
    return runGone ? HrSeriesAttach.noRun : HrSeriesAttach.stored;
  }

  @override
  Future<List<OwnedRunIdentity>> fetchOwnedRunIdentities() async {
    if (offline) throw const SocketException('offline');
    return identities;
  }

  @override
  Future<RunPushOutcome> saveImportedRuns(
    List<Run> runs, {
    void Function(int saved)? onProgress,
  }) async {
    if (offline) throw const SocketException('offline');
    pushes++;
    if (runs.length > largestPush) largestPush = runs.length;
    await onPush?.call();
    if (mapsFail) {
      final ids = {for (final r in runs) r.id};
      return RunPushOutcome(
          retryable: ids,
          trackFailed: ids);
    }
    final already = <String, String>{};
    final inTrash = <String>{};
    for (final r in runs) {
      final held = rows[r.externalId];
      if (trashed.contains(r.externalId)) {
        already[r.id] = r.id;
        inTrash.add(r.id);
      } else if (held != null && held != r.id) {
        already[r.id] = held;
      } else {
        rows[r.externalId!] = r.id;
        sent.add(r);
      }
    }
    return RunPushOutcome(alreadyStored: already, inTrash: inTrash);
  }
}

void main() {
  late Directory dir;
  late LocalRunStore store;
  late File state;

  Future<LocalRunStore> openStore() async {
    final s = LocalRunStore();
    await s.init(overrideDirectory: Directory('${dir.path}/runs'));
    return s;
  }

  StravaImportService serviceOf(LocalRunStore s) {
    StravaImportService.debugUseStateFile(s, state);
    return StravaImportService.of(s);
  }

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('strava_import_service_');
    state = File('${dir.path}/strava_import.json');
    store = await openStore();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  String archive(int runs, {String extra = ''}) {
    final csv = StringBuffer('Activity ID,Activity Date,Activity Name,'
        'Activity Type,Moving Time,Distance,Average Heart Rate,Filename\n');
    for (var i = 1; i <= runs; i++) {
      final date = DateTime.utc(2020, 1, i);
      csv.writeln('$i,${date.toIso8601String()},Run $i,Run,1800,5,150,');
    }
    csv.write(extra);
    final bytes = utf8.encode('$csv');
    final path = '${dir.path}/strava.zip';
    File(path).writeAsBytesSync(ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('activities.csv', bytes.length, bytes))));
    return path;
  }

  Future<StravaImportService> run(String path, ApiClient? api) async {
    final service = serviceOf(store);
    service.start(path, api: api);
    await service.debugRunning;
    return service;
  }

  test('every run is saved, sent in small pushes, and none stays in memory',
      () async {
    final server = _FakeServer();
    final service = await run(
        archive(50, extra: '90,"Jan 1, 2021, 7:00:00 AM",Ride,Ride,9,9,,\n'),
        server);
    final p = service.progress;
    expect(p.phase, StravaImportPhase.done);
    expect(p.rows, 51);
    expect(p.added, 50);
    expect(p.leftOut, {StravaLeftOutKind.ride: 1});
    expect(p.firstRun, DateTime.utc(2020, 1, 1));
    expect(p.lastRun, DateTime.utc(2020, 2, 19));
    expect(server.sent, hasLength(50));
    expect(server.largestPush, lessThanOrEqualTo(16));
    expect(service.toUpload, 0);
    expect(store.runs, isEmpty, reason: 'imported tracks are not resident');
    expect(store.unsyncedCount, 0);
    expect(store.summaries.every((s) => s.synced), isTrue);

    final reopened = await openStore();
    expect(reopened.summaries, hasLength(50));
    expect(reopened.unsyncedCount, 0);
    expect(reopened.queuedImportCount, 0);
  });

  test('the oldest run goes up first, so the server compares a recent one with '
      'the whole history', () async {
    final server = _FakeServer();
    await run(archive(50), server);
    final sent = [for (final r in server.sent) r.startedAt];
    expect(server.pushes, greaterThan(1));
    expect(sent, [...sent]..sort());
  });

  test('importing it again adds nothing and keeps an edited title and notes',
      () async {
    final server = _FakeServer();
    final path = archive(3);
    await run(path, server);
    final id = importedRunId('user-1', 'strava:2');
    final mine = (await store.runById(id))!;
    await store.update(Run(
      id: mine.id,
      startedAt: mine.startedAt,
      duration: mine.duration,
      distanceMetres: mine.distanceMetres,
      track: mine.track,
      source: mine.source,
      externalId: mine.externalId,
      metadata: {...?mine.metadata, 'title': 'My title', 'notes': 'My note'},
    ));
    server.sent.clear();

    final again = await run(path, server);
    expect(again.progress.added, 0);
    expect(again.progress.alreadyHere, 3);
    expect(server.sent, isEmpty);
    final kept = (await store.runById(id))!;
    expect(kept.metadata!['title'], 'My title');
    expect(kept.metadata!['notes'], 'My note');
  });

  test('a run web already imported is skipped, and never sent', () async {
    final server = _FakeServer()
      ..rows['strava:1'] = 'web-id'
      ..identities.add((
        id: 'web-id',
        startedAt: DateTime.utc(2020, 1, 1),
        distanceMetres: 5000,
        duration: const Duration(minutes: 30),
        source: RunSource.strava,
        externalId: 'strava:1',
      ));
    final service = await run(archive(2), server);
    expect(service.progress.added, 1);
    expect(service.progress.alreadyHere, 1);
    expect(server.sent.map((r) => r.externalId), ['strava:2']);
    expect(server.rows['strava:1'], 'web-id');
  });

  test('the repeat after one already here from Strava is added, on this '
      'phone and on the account', () async {
    final held = Run(
      id: 'held',
      startedAt: DateTime.utc(2020, 1, 1),
      duration: const Duration(seconds: 90),
      distanceMetres: 400,
      track: const [],
      source: RunSource.strava,
      externalId: 'strava:900',
    );
    await store.save(held);
    final server = _FakeServer()
      ..rows['strava:900'] = 'held'
      ..identities.add((
        id: 'held',
        startedAt: held.startedAt,
        distanceMetres: 400,
        duration: held.duration,
        source: RunSource.strava,
        externalId: 'strava:900',
      ));
    final service = await run(
        archive(0,
            extra: '901,2020-01-01T00:02:30.000Z,Rep 2,Run,90,0.4,150,\n'
                '902,2020-01-01T00:00:20.000Z,Rep 1 again,Run,90,0.4,150,\n'),
        server);
    expect(service.progress.added, 1);
    expect(service.progress.alreadyHere, 1);
    expect(server.sent.map((r) => r.externalId), contains('strava:901'));
    expect(server.sent.map((r) => r.externalId), isNot(contains('strava:902')));
  });

  test('the repeat after one the account holds, not on this phone, is added',
      () async {
    final server = _FakeServer()
      ..identities.add((
        id: 'garmin-lap',
        startedAt: DateTime.utc(2020, 1, 1),
        distanceMetres: 400,
        duration: const Duration(seconds: 90),
        source: RunSource.garmin,
        externalId: 'garmin:1',
      ));
    final service = await run(
        archive(0,
            extra: '901,2020-01-01T00:02:30.000Z,Rep 2,Run,90,0.4,150,\n'
                '902,2020-01-01T00:00:20.000Z,Rep 1 again,Run,90,0.4,150,\n'),
        server);
    expect(service.progress.alreadyHere, 1);
    expect(server.sent.map((r) => r.externalId), ['strava:901']);
  });

  test('a Strava run only the account holds is told from a repeat by Strava\'s '
      'own rule, and any other by start and distance (decisions § 3657)',
      () async {
    for (final (source, added) in [
      (RunSource.strava, 1),
      (RunSource.garmin, 0),
    ]) {
      final server = _FakeServer()
        ..identities.add((
          id: 'held',
          startedAt: DateTime.utc(2020, 1, 1),
          distanceMetres: 400,
          duration: Duration.zero,
          source: source,
          externalId: '${source.name}:900',
        ));
      final service = await run(
          archive(0,
              extra: '901,2020-01-01T00:02:30.000Z,Rep 2,Run,90,0.4,150,\n'),
          server);
      expect(service.progress.added, added, reason: source.name);
      for (final s in store.summaries.toList()) {
        await store.delete(s.id);
      }
    }
  });

  test('imported offline over a web copy, the server row wins at upload',
      () async {
    final server = _FakeServer()
      ..rows['strava:1'] = 'web-id'
      ..offline = true;
    final service = await run(archive(2), server);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.progress.added, 2);
    expect(service.toUpload, 2, reason: 'they wait on the phone');

    server.offline = false;
    expect(await drainImportQueue(server, store), ImportDrain.finished);
    expect(server.rows['strava:1'], 'web-id');
    expect(store.summaries.map((s) => s.externalId), ['strava:2'],
        reason: 'the second copy is gone and the pull brings the server row');
  });

  test('signed out, the runs are kept and go up after sign-in', () async {
    final service = await run(archive(2), null);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.toUpload, 2);
    final reopened = await openStore();
    expect(reopened.queuedImportCount, 2);
    expect(reopened.unsyncedRuns, isEmpty,
        reason: 'queued imports must not be loaded at launch');
    final server = _FakeServer();
    await drainImportQueue(server, reopened);
    expect(server.sent, hasLength(2));
  });

  test('when no map in a batch goes up, the drain stops and keeps them all',
      () async {
    await run(archive(40), null);
    final server = _FakeServer()..mapsFail = true;
    expect(await drainImportQueue(server, store), ImportDrain.stopped);
    expect(server.pushes, 1);
    expect(store.queuedImportCount, 40);

    server.mapsFail = false;
    expect(await drainImportQueue(server, store), ImportDrain.finished);
    expect(store.queuedImportCount, 0);
  });

  test('runs in Recently deleted are counted, whoever uploads them, until the '
      'result is closed', () async {
    store.currentUserIdProvider = () => 'user-1';
    final server = _FakeServer()..trashed.addAll(['strava:1', 'strava:3']);
    var service = await run(archive(4), server);
    expect(service.inTrash, 2);
    expect(store.summaries, hasLength(2));
    service = await run(archive(4), server);
    expect(service.inTrash, 2, reason: 'the same two again, not four');
    await service.dismiss();
    expect(service.inTrash, 0);

    // Offline first: the background task sends them, from its own store.
    server.offline = true;
    service = await run(archive(4), server);
    expect(service.inTrash, 0);
    server.offline = false;
    await drainImportQueue(server, await openStore());
    expect(service.inTrash, 2);
    store.currentUserIdProvider = () => 'other';
    expect(service.inTrash, 0);
  });

  test('killed while reading, the next launch carries on from there', () async {
    final path = archive(50);
    final service = serviceOf(store);
    final killed = Completer<void>();
    service.addListener(() {
      if (service.progress.added >= 20 && !killed.isCompleted) {
        killed.complete();
      }
    });
    service.start(path);
    await killed.future;
    // The position as it was on disk at that moment.
    final snapshot = await _waitForRow(state, 20);
    await service.debugRunning;
    final partial = await _storeWith(
        '${dir.path}/runs2', await store.loadQueuedImports(20));
    state.writeAsStringSync(jsonEncode(snapshot));

    StravaImportService.debugUseStateFile(partial, state);
    final next = StravaImportService.of(partial);
    final server = _FakeServer();
    await next.resume(api: server);
    expect(next.progress.running, isTrue);
    await next.debugRunning;
    expect(next.progress.phase, StravaImportPhase.done);
    expect(next.progress.added, 50);
    expect(next.progress.alreadyHere, 0);
    expect(server.sent.map((r) => r.id).toSet(), hasLength(50));
  });

  test('an account change stops the import, and the first account finishes it',
      () async {
    final server = _FakeServer();
    store.currentUserIdProvider = () => server.user;
    final service = serviceOf(store);
    service.addListener(() {
      if (service.progress.added == 20) server.user = 'user-2';
    });
    service.start(archive(50), api: server);
    await service.debugRunning;
    expect(service.progress.phase, StravaImportPhase.failed);
    expect(service.progress.error, isA<ImportAccountChanged>());
    expect(server.sent, isEmpty);
    expect(store.summaries, isEmpty, reason: 'the first account\'s, not theirs');

    server.user = 'user-1';
    expect(store.summaries, hasLength(20));
    final later = await openStore();
    later.currentUserIdProvider = () => server.user;
    final next = serviceOf(later);
    await next.resume(api: server);
    await next.debugRunning;
    expect(next.progress.phase, StravaImportPhase.done);
    expect(server.sent.map((r) => r.id).toSet(), {
      for (final r in later.summaries) importedRunId('user-1', r.externalId!),
    });
    expect(later.summaries, hasLength(50));
  });

  test('an archive that stops the app is not tried on every launch', () async {
    final path = archive(2);
    Map<String, Object?> at(int tries) => {
          'v': 1, 'path': path, 'owner': null, 'phase': 'reading',
          'tries': tries, 'rows': 2, 'next_row': 1, 'added': 1,
          'already_here': 0, 'left_out': <String, int>{}, 'photos': 0,
          'heart_rate_dropped': 0, 'first_run': null, 'last_run': null,
          'failures': <Object>[], 'failures_truncated': 0,
        };
    state.writeAsStringSync(jsonEncode(at(2)));
    final service = serviceOf(store);
    await service.resume();
    expect(service.progress.phase, StravaImportPhase.failed);
    expect(store.summaries, isEmpty);
  });

  test('the result outlives the app until it is dismissed', () async {
    await run(archive(2), _FakeServer());
    final later = await openStore();
    final service = serviceOf(later);
    await service.resume();
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.progress.added, 2);
    await service.dismiss();
    expect(service.progress.phase, StravaImportPhase.idle);
    expect(state.existsSync(), isFalse);
  });

  test('without health-data consent the runs come in without heart rate',
      () async {
    final server = _FakeServer(consent: false);
    final service = await run(archive(2), server);
    expect(service.progress.heartRateDropped, 2);
    expect(server.sent.any(runHasHeartRate), isFalse);
  });

  /// One treadmill run, its heart rate in a TCX with no positions, and one
  /// run with no file, or with [both] another treadmill run.
  String treadmillArchive({bool both = false}) {
    final csv = 'Activity ID,Activity Date,Activity Name,Activity Type,'
        'Moving Time,Distance,Filename\n'
        '1,2020-01-01T07:00:00Z,Belt,Run,1800,5,activities/1.tcx\n'
        '2,2020-01-02T07:00:00Z,Road,Run,1800,5,'
        '${both ? 'activities/2.tcx' : ''}\n';
    const tcx = '<TrainingCenterDatabase><Activities><Activity><Lap><Track>'
        '<Trackpoint><Time>2020-01-01T07:00:00Z</Time>'
        '<HeartRateBpm><Value>140</Value></HeartRateBpm></Trackpoint>'
        '<Trackpoint><Time>2020-01-01T07:00:01Z</Time>'
        '<HeartRateBpm><Value>141</Value></HeartRateBpm></Trackpoint>'
        '</Track></Lap></Activity></Activities></TrainingCenterDatabase>';
    final path = '${dir.path}/strava.zip';
    File(path).writeAsBytesSync(ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('activities.csv', csv.length, utf8.encode(csv)))
      ..addFile(
          ArchiveFile('activities/1.tcx', tcx.length, utf8.encode(tcx)))
      ..addFile(
          ArchiveFile('activities/2.tcx', tcx.length, utf8.encode(tcx)))));
    return path;
  }

  final belt = importedRunId('user-1', 'strava:1');

  test('with consent, a treadmill run gets its heart rate on the server, once',
      () async {
    final server = _FakeServer();
    final path = treadmillArchive();
    final service = await run(path, server);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.progress.heartRateDropped, 0);
    expect(server.series.keys, [belt]);
    expect(jsonDecode(utf8.decode(gzip.decode(server.series[belt]!))), [
      {'bpm': 140, 'ts': '2020-01-01T07:00:00.000Z'},
      {'bpm': 141, 'ts': '2020-01-01T07:00:01.000Z'},
    ]);
    expect(store.hasImportedHeartRate, isFalse);

    await run(path, server);
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 1);
  });

  test('without consent, the heart rate is neither stored nor sent, and the '
      'run is counted', () async {
    final server = _FakeServer(consent: false);
    final service = await run(treadmillArchive(), server);
    expect(service.progress.added, 2);
    expect(service.progress.heartRateDropped, 1);
    expect(store.hasImportedHeartRate, isFalse);
    expect(server.sent, hasLength(2));
    expect(server.seriesWrites, 0);
  });

  test('with consent unknown, the heart rate waits on the phone for an answer',
      () async {
    final server = _FakeServer()..consentUnknown = true;
    await run(treadmillArchive(), server);
    expect(server.sent, hasLength(2));
    expect(server.seriesWrites, 0);
    expect(store.hasImportedHeartRate, isTrue);

    final reopened = await openStore();
    server.consentUnknown = false;
    await drainImportQueue(server, reopened);
    expect(server.series.keys, [belt]);
    expect(reopened.hasImportedHeartRate, isFalse);
  });

  test('an unknown answer that turns out to be no drops the heart rate',
      () async {
    final server = _FakeServer(consent: false)..consentUnknown = true;
    await run(treadmillArchive(), server);
    server.consentUnknown = false;
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 0);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('a heart rate that fails to upload is kept, and holds up no run',
      () async {
    final server = _FakeServer()..seriesFail = true;
    final service = await run(treadmillArchive(), server);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.toUpload, 0);
    expect(store.hasImportedHeartRate, isTrue);

    server.seriesFail = false;
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 1);
  });

  test('a remembered no stops the upload but keeps the heart rate until the '
      'server confirms it', () async {
    final server = _FakeServer()..consentUnknown = true;
    await run(treadmillArchive(), server);

    server.remembered = false;
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 0);
    expect(store.waitingHeartRateIds, {belt}, reason: 'offline');

    server.consentUnknown = false;
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 0);
    expect(store.waitingHeartRateIds, {belt}, reason: 'given on the web');

    await drainImportQueue(server, store);
    expect(server.series.keys, [belt]);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('an attach refused for consent keeps the heart rate until the server '
      'confirms it', () async {
    final server = _FakeServer()..attachRefused = true;
    await run(treadmillArchive(), server);
    expect(store.waitingHeartRateIds, {belt});

    server.onConsentRead = () {
      server.remembered = true;
      server.consent = false;
    };
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 0);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('importing again sends a heart rate still waiting, with no run left to '
      'upload', () async {
    final server = _FakeServer()..seriesFail = true;
    final path = treadmillArchive();
    await run(path, server);
    expect(store.queuedImportCount, 0);
    expect(store.waitingHeartRateIds, {belt});

    server.seriesFail = false;
    final service = await run(path, server);
    expect(service.progress.added, 0);
    expect(server.seriesWrites, 1);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('a store that has not seen another\'s import leaves its heart rate',
      () async {
    final server = _FakeServer();
    final other = await openStore();
    await other.saveImportedRuns([
      Run(
        id: belt,
        startedAt: DateTime.utc(2020, 1, 1, 7),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        source: RunSource.strava,
        externalId: 'strava:1',
      ),
    ], heartRate: {
      belt: Uint8List.fromList([1, 2, 3]),
    });

    // Queued, its series written and its own file not yet.
    final file = File('${dir.path}/runs/$belt.json');
    final aside = file.renameSync('${dir.path}/aside.json');
    await drainImportQueue(server, store);
    expect(other.waitingHeartRateIds, {belt});
    aside.renameSync(file.path);

    // Uploaded, so off the queue.
    await other.settleImports([belt]);
    await drainImportQueue(server, store);
    expect(other.waitingHeartRateIds, {belt});
    expect(server.seriesWrites, 0);

    await drainImportQueue(server, other);
    expect(server.series.keys, [belt]);
    expect(other.hasImportedHeartRate, isFalse);
  });

  group('a treadmill run the server holds under another id', () {
    late _FakeServer server;
    setUp(() {
      server = _FakeServer()..rows['strava:1'] = 'web-1';
      store.currentUserIdProvider = () => server.user;
    });

    test('gets the heart rate this phone read', () async {
      await run(treadmillArchive(), server);
      expect(server.series.keys, ['web-1']);
      expect(jsonDecode(utf8.decode(gzip.decode(server.series['web-1']!))),
          hasLength(2));
      expect(store.hasRun(belt), isFalse);
      expect(store.hasImportedHeartRate, isFalse);
    });

    test('keeps the heart rate it has', () async {
      final own = Uint8List.fromList([9]);
      server.series['web-1'] = own;
      await run(treadmillArchive(), server);
      expect(server.series['web-1'], own);
      expect(server.seriesWrites, 0);
      expect(store.hasImportedHeartRate, isFalse);
    });

    test('gets it later when it could not be sent, from the same account only',
        () async {
      server.seriesFail = true;
      await run(treadmillArchive(), server);
      expect(store.hasRun(belt), isFalse);

      final reopened = await openStore();
      reopened.currentUserIdProvider = () => server.user;
      expect(reopened.waitingHeartRateIds, {'web-1'});
      server
        ..seriesFail = false
        ..user = 'user-2';
      expect(reopened.waitingHeartRateIds, isEmpty);
      await drainImportQueue(server, reopened);
      await reopened.dropWaitingHeartRate();
      expect(server.seriesWrites, 0);

      server.user = 'user-1';
      await drainImportQueue(server, reopened);
      expect(server.series.keys, ['web-1']);
      expect(reopened.hasImportedHeartRate, isFalse);
    });

    test('takes it along when it is deleted or consent is withdrawn', () async {
      server.seriesFail = true;
      await run(treadmillArchive(), server);
      expect(store.waitingHeartRateIds, {'web-1'});
      await store.delete('web-1');
      expect(store.hasImportedHeartRate, isFalse);

      await run(treadmillArchive(), server);
      expect(store.waitingHeartRateIds, {'web-1'});
      await store.dropWaitingHeartRate();
      expect(store.hasImportedHeartRate, isFalse);
    });

    test('leaves the phone\'s run in place when the series cannot be moved',
        () async {
      final folder = Directory('${dir.path}/runs/import_heart_rate')
        ..createSync(recursive: true);
      final inTheWay = File('${folder.path}/user-1')..writeAsBytesSync([1]);
      await run(treadmillArchive(), server);
      expect(store.queuedImportIds, [belt]);
      expect(store.waitingHeartRateIds, {belt});

      inTheWay.deleteSync();
      await drainImportQueue(server, store);
      expect(server.series.keys, ['web-1']);
      expect(store.hasRun(belt), isFalse);
    });
  });

  test('a withdrawal still waiting for the store when the account changes '
      'drops nothing', () async {
    final server = _FakeServer()..seriesFail = true;
    store.currentUserIdProvider = () => server.user;
    server.user = 'user-2';
    await run(treadmillArchive(), server);
    server.user = 'user-1';
    final drop = store.dropWaitingHeartRate();
    server.user = 'user-2';
    await drop;
    expect(store.waitingHeartRateIds, {importedRunId('user-2', 'strava:1')});
  });

  test('deleting the run deletes the heart rate that was waiting', () async {
    final server = _FakeServer()..seriesFail = true;
    await run(treadmillArchive(), server);
    await store.delete(belt);
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('another account does not send it', () async {
    String? user = 'user-1';
    store.currentUserIdProvider = () => user;
    final server = _FakeServer()..seriesFail = true;
    await run(treadmillArchive(), server);
    server.seriesFail = false;
    user = 'user-2';
    await drainImportQueue(server, store);
    expect(server.seriesWrites, 0);
    expect(store.hasImportedHeartRate, isTrue);
  });

  group('the account changes during a drain', () {
    final other = importedRunId('user-1', 'strava:2');

    /// Two of user-1's runs on the server, their heart rate still waiting.
    Future<_FakeServer> twoWaiting() async {
      final server = _FakeServer()..seriesFail = true;
      store.currentUserIdProvider = () => server.user;
      await run(treadmillArchive(both: true), server);
      expect(store.waitingHeartRateIds, {belt, other});
      return server..seriesFail = false;
    }

    /// user-1 is back: whatever was kept goes up, once.
    Future<void> expectAllSentLater(_FakeServer server) async {
      server
        ..user = 'user-1'
        ..consent = true
        ..runGone = false
        ..onConsentRead = null
        ..onAttach = null;
      expect(store.waitingHeartRateIds, {belt, other});
      await drainImportQueue(server, store);
      expect(server.series.keys, unorderedEquals([belt, other]));
      expect(server.seriesWrites, 2);
      expect(store.hasImportedHeartRate, isFalse);
    }

    test('to one without consent, between two files', () async {
      final server = await twoWaiting();
      server.onAttach = () {
        server.user = 'user-2';
        server.consent = false;
      };
      await drainImportQueue(server, store);
      expect(server.seriesWrites, 1);
      await expectAllSentLater(server);
    });

    test('to one without consent, while consent is read', () async {
      final server = await twoWaiting();
      server.onConsentRead = () {
        server.user = 'user-2';
        server.consent = false;
      };
      await drainImportQueue(server, store);
      expect(server.seriesWrites, 0);
      await expectAllSentLater(server);
    });

    test('to one with consent, which has no such run', () async {
      final server = await twoWaiting();
      server.runGone = true;
      server.onAttach = () {
        server.user = 'user-2';
      };
      await drainImportQueue(server, store);
      expect(server.seriesWrites, 0);
      await expectAllSentLater(server);
    });

    test('to nobody, whose consent reads as no', () async {
      final server = await twoWaiting();
      server.onConsentRead = () {
        server.user = null;
        server.consent = false;
      };
      await drainImportQueue(server, store);
      expect(server.seriesWrites, 0);
      await expectAllSentLater(server);
    });
  });

  test('a heart rate whose run the server does not have is kept', () async {
    final server = _FakeServer()..runGone = true;
    await run(treadmillArchive(), server);
    expect(store.waitingHeartRateIds, {belt});
  });

  group('a heart rate the server refuses', () {
    const tooLarge = StorageException('The object exceeded the maximum size',
        statusCode: '413');
    late DateTime now;

    /// One drain, long after the last.
    Future<void> later(_FakeServer server, [LocalRunStore? of]) async {
      now = now.add(const Duration(days: 2));
      final s = of ?? store;
      s.clock = () => now;
      await drainImportQueue(server, s);
    }

    Future<_FakeServer> refusing({Object? error, bool noRun = false}) async {
      now = DateTime.utc(2026);
      store.clock = () => now;
      final server = _FakeServer()
        ..seriesError = error
        ..runGone = noRun;
      await run(treadmillArchive(), server);
      expect(server.seriesAsked, 1);
      return server;
    }

    test('is parked after three tries, kept, and stays parked', () async {
      for (final noRun in [false, true]) {
        await store.delete(belt);
        await store.delete(importedRunId('user-1', 'strava:2'));
        final server =
            await refusing(error: noRun ? null : tooLarge, noRun: noRun);
        await drainImportQueue(server, store);
        expect(server.seriesAsked, 1, reason: 'just refused');
        await later(server);
        await later(server);
        expect(server.seriesAsked, 3);
        await later(server);
        await later(server, await openStore());
        expect(server.seriesAsked, 3);
        expect(store.waitingHeartRateIds, {belt}, reason: 'in the backup');
        expect(await store.readImportedHeartRate(belt), isNotEmpty);
      }
    });

    Future<_FakeServer> parked({Object? error, bool noRun = false}) async {
      final server = await refusing(error: error, noRun: noRun);
      await later(server);
      await later(server);
      await later(server);
      expect(server.seriesAsked, 3);
      return server
        ..seriesError = null
        ..runGone = false;
    }

    test('is tried again once its run is edited', () async {
      final server = await parked(error: tooLarge);
      await store.update((await store.runById(belt))!);
      await drainImportQueue(server, store);
      expect(server.series.keys, [belt]);
      expect(store.hasImportedHeartRate, isFalse);
      expect(File('${dir.path}/runs/import_heart_rate/refused.json')
          .existsSync(), isFalse);
    });

    test('is counted, tried once more a week later, and then no more',
        () async {
      final server = await parked(error: tooLarge);
      expect(store.parkedHeartRateCount, 1);
      server.seriesError = tooLarge;
      now = now.add(const Duration(days: 6));
      await later(server);
      expect(server.seriesAsked, 4);
      for (var i = 0; i < 9; i++) {
        await later(server, await openStore());
      }
      expect(server.seriesAsked, 4);
      expect(store.parkedHeartRateCount, 1);
      expect(store.waitingHeartRateIds, {belt});
    });

    test('put right on the server alone, goes up with that try', () async {
      final server = await parked(error: tooLarge);
      now = now.add(const Duration(days: 6));
      await later(server);
      expect(server.series.keys, [belt]);
      expect(store.parkedHeartRateCount, 0);
    });

    test('is tried once each time the runner asks', () async {
      final server = await parked(error: tooLarge);
      server.seriesError = tooLarge;
      expect(await store.retryParkedHeartRate(), 1);
      expect(store.parkedHeartRateCount, 0);
      await drainImportQueue(server, store);
      expect(server.seriesAsked, 4);
      expect(store.parkedHeartRateCount, 1);
      await drainImportQueue(server, store);
      expect(server.seriesAsked, 4);

      await store.retryParkedHeartRate();
      server.seriesError = const SocketException('offline');
      await drainImportQueue(server, store);
      expect(store.parkedHeartRateCount, 0, reason: 'no answer is no refusal');
      server.seriesError = null;
      await drainImportQueue(server, store);
      expect(server.series.keys, [belt]);
      expect(await store.retryParkedHeartRate(), 0);
    });

    test('is not another account\'s to count or retry', () async {
      var user = 'user-1';
      store.currentUserIdProvider = () => user;
      await parked(error: tooLarge);
      user = 'user-2';
      expect(store.parkedHeartRateCount, 0);
      expect(await store.retryParkedHeartRate(), 0);
      user = 'user-1';
      expect(store.parkedHeartRateCount, 1);
    });

    test('is tried again once its file is put back', () async {
      final server = await parked(error: tooLarge);
      await store.keepImportedHeartRate(
          belt, (await store.readImportedHeartRate(belt))!);
      await drainImportQueue(server, store);
      expect(server.series.keys, [belt]);
    });

    test('is tried again once the missing run lands or is pulled', () async {
      final landed = await parked(noRun: true);
      await store.markSynced(belt);
      await drainImportQueue(landed, store);
      expect(landed.series.keys, [belt]);

      await store.delete(belt);
      await store.delete(importedRunId('user-1', 'strava:2'));
      final pulled = await parked(noRun: true);
      await store.saveManyFromRemote([(await store.runById(belt))!]);
      await drainImportQueue(pulled, store);
      expect(pulled.series.keys, [belt]);
    });

    test('for its size is not tried again because its run was pulled',
        () async {
      final server = await parked(error: tooLarge);
      await store.saveManyFromRemote([(await store.runById(belt))!]);
      await drainImportQueue(server, store);
      expect(server.seriesAsked, 3);
      expect(store.waitingHeartRateIds, {belt});
    });

    test('is not counted for a failure that may pass', () async {
      for (final error in const [
        SocketException('offline'),
        StorageException('bad gateway', statusCode: '502'),
        StorageException('slow down', statusCode: '429'),
        StorageException('SocketException', statusCode: '_ClientSocketException'),
      ]) {
        await store.delete(belt);
        await store.delete(importedRunId('user-1', 'strava:2'));
        final server = await refusing(error: error);
        for (var i = 0; i < 5; i++) {
          await drainImportQueue(server, store);
        }
        expect(server.seriesAsked, 6, reason: '$error');
      }
    });

    test('is not counted while consent cannot be read, and is dropped when it '
        'was withdrawn', () async {
      const policy = StorageException('row-level security', statusCode: '403');
      final server = await refusing(error: SocketException('offline'));
      server.seriesError = policy;
      server.onFreshConsentRead = () => server.consentUnknown = true;
      for (var i = 0; i < 5; i++) {
        server.consentUnknown = false;
        await drainImportQueue(server, store);
      }
      expect(server.seriesAsked, 6);
      expect(store.waitingHeartRateIds, {belt});

      server
        ..consentUnknown = false
        ..onFreshConsentRead = () => server.consent = false;
      await drainImportQueue(server, store);
      expect(store.hasImportedHeartRate, isFalse);
    });

    test('is not counted when the account changed meanwhile', () async {
      final server = await refusing(error: const SocketException('offline'));
      server
        ..seriesError = null
        ..runGone = true
        ..onAttach = () => server.user = 'user-2';
      await drainImportQueue(server, store);
      server
        ..user = 'user-1'
        ..runGone = false
        ..onAttach = null;
      await drainImportQueue(server, store);
      expect(server.series.keys, [belt]);
    });
  });

  test('a withdrawal drops this account\'s waiting heart rate only', () async {
    final server = _FakeServer()..seriesFail = true;
    store.currentUserIdProvider = () => server.user;
    await run(treadmillArchive(), server);
    server.user = 'user-2';
    await store.dropWaitingHeartRate();
    expect(store.hasImportedHeartRate, isTrue);
    server.user = 'user-1';
    await store.dropWaitingHeartRate();
    expect(store.hasImportedHeartRate, isFalse);
  });

  test('a write cut short is cleared at the next start, one in hand is not',
      () async {
    final folder = Directory('${dir.path}/runs/import_heart_rate')
      ..createSync(recursive: true);
    final old = File('${folder.path}/a.hr.json.gz.tmp')
      ..writeAsBytesSync([1])
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 2)));
    final fresh = File('${folder.path}/b.hr.json.gz.tmp')
      ..writeAsBytesSync([1]);
    await openStore();
    expect(old.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
  });

  test('a run edited while it uploads is still to be sent', () async {
    final server = _FakeServer();
    final id = importedRunId('user-1', 'strava:1');
    server.onPush = () async {
      server.onPush = null;
      final r = (await store.runById(id))!;
      await store.update(Run(
        id: r.id,
        startedAt: r.startedAt,
        duration: r.duration,
        distanceMetres: r.distanceMetres,
        source: r.source,
        externalId: r.externalId,
        metadata: {...?r.metadata, 'title': 'Mine'},
      ));
    };
    await run(archive(1), server);
    expect(store.isSynced(id), isFalse);
    expect(store.unsyncedRuns.single.metadata!['title'], 'Mine');
  });

  test('a pulled server row replaces the sent copy under another id', () async {
    await run(archive(2), _FakeServer());
    await store.markManySynced([
      for (final s in store.summaries) (await store.runById(s.id))!,
    ]);
    await store.saveManyFromRemote([
      Run(
        id: '11111111-1111-4111-8111-111111111111',
        startedAt: DateTime.utc(2020, 1, 1),
        duration: const Duration(minutes: 30),
        distanceMetres: 5000,
        source: RunSource.strava,
        externalId: 'strava:1',
        metadata: const {'title': 'From web'},
      ),
    ]);
    expect(store.summaries.map((s) => s.title), unorderedEquals(['From web', 'Run 2']));
  });

  /// A JPEG carrying an EXIF (APP1) segment, as a phone camera writes one.
  Uint8List jpegWithExif() => Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xE1, 0x00, 0x08, 0x45, 0x78, 0x69, 0x66, 0x00, 0x00, // APP1
        0xFF, 0xDA, 0x00, 0x02, 0x01, 0x02, // SOS + data
        0xFF, 0xD9, // EOI
      ]);

  String archiveWithExtras() {
    const csv = 'Activity ID,Activity Date,Activity Name,Activity Type,'
        'Moving Time,Distance,Activity Gear,Filename,Media\n'
        '1,2020-01-01T07:00:00Z,Run 1,Run,1800,5,Pegasus 39,,'
        'media/a.jpg|media/b.heic|media/gone.jpg\n'
        '2,2020-01-02T07:00:00Z,Run 2,Run,1800,5,Someone else,,\n';
    final bytes = utf8.encode(csv);
    final photo = jpegWithExif();
    final path = '${dir.path}/strava.zip';
    File(path).writeAsBytesSync(ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('activities.csv', bytes.length, bytes))
      ..addFile(ArchiveFile('media/a.jpg', photo.length, photo))
      ..addFile(ArchiveFile('media/b.heic', 4, [0, 0, 0, 0]))));
    return path;
  }

  test('a run gets its shoe and its photos, stripped, once it is on the server',
      () async {
    final server = _FakeServer()
      ..gear.addAll([
        {'id': 'shoe-1', 'kind': 'shoe', 'name': 'Pegasus 39'},
        {'id': 'bike-1', 'kind': 'bike', 'name': 'Someone else'},
      ]);
    final service = await run(archiveWithExtras(), server);

    expect(service.progress.phase, StravaImportPhase.done);
    final first = importedRunId('user-1', 'strava:1');
    expect(server.worn, {
      'shoe-1': [first],
    });
    expect(server.photos.map((p) => (p.runId, p.id)),
        [(first, stravaPhotoId(first, 'media/a.jpg'))]);
    expect(server.owed, {first: isEmpty});
    expect(
        server.sent
            .firstWhere((r) => r.id == first)
            .metadata![MetadataKeys.importPendingPhotos],
        ['media/a.jpg'],
        reason: 'the run goes up saying what it is owed');
    expect(server.photos.single.bytes, isNot(contains(0xE1)),
        reason: 'the EXIF segment never leaves the phone');
    expect(service.progress.photos, 2,
        reason: 'the HEIC cannot be cleaned and the other is not in the zip');
    expect(service.progress.missingPhotos, 0);
  });

  test('a run read signed out and taken up keeps its shoe and photos',
      () async {
    final server = _FakeServer()
      ..gear.add({'id': 'shoe-1', 'kind': 'shoe', 'name': 'Pegasus 39'});
    final service = serviceOf(store);
    server.user = null;
    store.currentUserIdProvider = () => server.user;
    // Signed in once the rows are read, before anything goes up.
    service.addListener(() {
      if (service.progress.phase == StravaImportPhase.uploading) {
        server.user = 'user-1';
      }
    });
    service.start(archiveWithExtras(), api: server);
    await service.debugRunning;

    final first = importedRunId('user-1', 'strava:1');
    expect(server.sent.map((r) => r.id), contains(first));
    expect(server.worn, {
      'shoe-1': [first],
    });
    expect(server.photos.map((p) => p.runId), [first]);
    expect(service.progress.missingPhotos, 0);
  });

  test('two accounts on one phone each import the archive', () async {
    final path = archive(3);
    final alice = _FakeServer();
    store.currentUserIdProvider = () => alice.user;
    await run(path, alice);
    final ben = _FakeServer()..user = 'user-2';
    store.currentUserIdProvider = () => ben.user;
    final path2 = archive(3);
    final service = await run(path2, ben);
    expect(service.progress.added, 3);
    expect(ben.sent.map((r) => r.id).toSet().intersection(
        alice.sent.map((r) => r.id).toSet()), isEmpty);
    expect(ben.sent, hasLength(3));
  });

  test('importing again what an older build brought in adds nothing', () async {
    final server = _FakeServer();
    final old = stableRunIdFromExternalId('strava:1');
    await store.saveImportedRuns([
      Run(
        id: old,
        startedAt: DateTime.utc(2021),
        duration: const Duration(minutes: 30),
        distanceMetres: 9000,
        track: const [],
        source: RunSource.strava,
        externalId: 'strava:1',
      ),
    ]);
    await store.settleImports([old]);
    server.rows['strava:1'] = old;
    final service = await run(archive(1), server);
    expect(service.progress.added, 0);
    expect(service.progress.alreadyHere, 1);
    expect(server.sent, isEmpty);
    expect(store.summaryRuns.single.id, old);
  });

  test('offline, the photos wait with nothing sent, and are counted as missed',
      () async {
    final server = _FakeServer()..offline = true;
    final service = await run(archiveWithExtras(), server);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(server.photos, isEmpty);
    expect(server.worn, isEmpty);
    expect(service.progress.photos, 2);
    expect(service.progress.missingPhotos, 1);
    expect(server.owed, isEmpty, reason: 'the run still says it is owed it');
  });

  test('a photo that fails to upload is counted, and the run stays', () async {
    final server = _FakeServer()..photosFail = true;
    final service = await run(archiveWithExtras(), server);
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.progress.added, 2);
    expect(service.progress.photos, 2);
    expect(service.progress.missingPhotos, 1);
    expect(server.owed, isEmpty, reason: 'the run still says it is owed it');
  });

  test('deleting the account stops the uploads', () async {
    final server = _FakeServer();
    final service = serviceOf(store);
    store.currentUserIdProvider = () => server.user;
    Future<bool>? erased;
    server.onPush = () async {
      erased ??= service.eraseOwner('user-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    };
    service.start(archive(50), api: server);
    await service.debugRunning;
    expect(await erased, isTrue);
    expect(server.pushes, 1);
  });

  test('deleting the account stops the photos', () async {
    const media = 'media/a.jpg|media/b.jpg|media/c.jpg';
    final csv = utf8.encode('Activity ID,Activity Date,Activity Name,'
        'Activity Type,Moving Time,Distance,Activity Gear,Filename,Media\n'
        '1,2020-01-01T07:00:00Z,Run 1,Run,1800,5,,,$media\n');
    final photo = jpegWithExif();
    final zip = Archive()
      ..addFile(ArchiveFile('activities.csv', csv.length, csv));
    for (final name in media.split('|')) {
      zip.addFile(ArchiveFile(name, photo.length, photo));
    }
    final path = '${dir.path}/strava.zip';
    File(path).writeAsBytesSync(ZipEncoder().encode(zip));

    final server = _FakeServer();
    final service = serviceOf(store);
    store.currentUserIdProvider = () => server.user;
    Future<bool>? erased;
    server.onPhoto = () async {
      erased ??= service.eraseOwner('user-1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    };
    service.start(path, api: server);
    await service.debugRunning;
    expect(await erased, isTrue);
    expect(server.photos, hasLength(1));
  });

  test('a second start is ignored while one is running', () async {
    final service = serviceOf(store);
    service.start(archive(30));
    service.start('${dir.path}/nothing.zip');
    await service.debugRunning;
    expect(service.progress.phase, StravaImportPhase.done);
    expect(service.progress.added, 30);
  });
}

Future<Map<String, Object?>> _waitForRow(File state, int row) async {
  while (true) {
    try {
      final j = jsonDecode(state.readAsStringSync()) as Map<String, Object?>;
      if (j['next_row'] == row) return j;
      if ((j['next_row'] as int) > row) return {...j, 'next_row': row, 'added': row, 'phase': 'reading'};
    } catch (_) {/* being replaced */}
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<LocalRunStore> _storeWith(String path, Iterable<Run> runs) async {
  final s = LocalRunStore();
  await s.init(overrideDirectory: Directory(path));
  await s.saveImportedRuns(runs.toList());
  return s;
}
