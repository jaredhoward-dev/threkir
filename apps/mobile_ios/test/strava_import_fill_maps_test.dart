import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/import_failures.dart';
import '../lib/imported_run_id.dart';
import '../lib/local_run_store.dart';
import '../lib/strava_import_service.dart';
import '../lib/strava_photo_id.dart';
import 'strava_archive_helper.dart';

/// Choosing a Strava archive again gives the runs already here without a map
/// the one the archive has, and the photos they are still owed, as web's
/// `fillGaps` does (decisions § 3373).

class _Server extends ApiClient {
  /// Every run the account holds, and whether it has a map.
  final Map<String, bool> hasMap = {};
  final Map<String, Run> given = {};
  bool uploadsFail = false;
  bool tooLarge = false;

  /// Whether other people can see a run that is given a map.
  bool shown = false;
  bool tracklessUnread = false;
  final Map<String, List<String>> owed = {};
  final Map<String, String> photos = {};
  bool photosFail = false;

  static String idOf(String externalId) => 'server-$externalId';

  @override
  String? get userId => 'user-1';

  @override
  Future<bool> fetchHealthDataConsented() async => consent;

  @override
  Future<List<OwnedRunIdentity>> fetchOwnedRunIdentities() async => [
        for (final ext in hasMap.keys)
          (
            id: idOf(ext),
            startedAt: DateTime.utc(2000),
            distanceMetres: 1,
            duration: Duration.zero,
            source: RunSource.strava,
            externalId: ext,
          ),
      ];

  @override
  Future<Map<String, String>> fetchRunIdsWithoutTrack(String prefix) async {
    if (tracklessUnread) throw const SocketException('offline');
    return {
      for (final e in hasMap.entries)
        if (!e.value && e.key.startsWith(prefix)) e.key: idOf(e.key),
    };
  }

  /// Runs whose stored map may be lost, and what the account answers.
  final Map<String, DoubtfulMap> doubtful = {};
  bool consent = true;

  @override
  Future<Map<String, DoubtfulMap>> fetchDoubtfulMaps(String prefix) async =>
      doubtful;

  @override
  Future<TrackAttach> attachImportedTrack({
    required String runId,
    required Run from,
  }) async {
    if (uploadsFail) throw const SocketException('offline');
    if (tooLarge) {
      throw TrackTooLargeException(
          runId: runId, bytes: 2, limitBytes: 1, waypoints: 5);
    }
    given[runId] = from;
    hasMap[from.externalId!] = true;
    return shown ? TrackAttach.storedAndShown : TrackAttach.stored;
  }

  @override
  Future<Map<String, ({String id, List<String> photos})>> fetchRunsOwedPhotos(
          String prefix) async =>
      {
        for (final e in owed.entries)
          if (e.value.isNotEmpty) e.key: (id: idOf(e.key), photos: e.value),
      };

  @override
  Future<PhotoAdd> addImportedRunPhoto({
    required String runId,
    required String photoId,
    required Uint8List bytes,
    required String contentType,
    required String extension,
  }) async {
    if (photosFail) throw const SocketException('offline');
    if (photos.containsKey(photoId)) return PhotoAdd.alreadyThere;
    photos[photoId] = runId;
    return PhotoAdd.added;
  }

  @override
  Future<void> setImportPendingPhotos(String runId, List<String> paths) async {
    if (clearsFailing > 0) {
      clearsFailing--;
      throw const SocketException('offline');
    }
    owed[runId.replaceFirst('server-', '')] = paths;
  }

  /// How many of the next records of what a run is owed fail.
  int clearsFailing = 0;

  /// The queue cannot reach the account.
  bool runsFail = false;

  @override
  Future<RunPushOutcome> saveImportedRuns(
    List<Run> runs, {
    void Function(int saved)? onProgress,
  }) async {
    if (runsFail) throw const SocketException('offline');
    if (tooLarge) {
      return RunPushOutcome(blocked: {
        for (final r in runs)
          if (r.track.isNotEmpty) r.id: RunPushBlockReason.trackTooLarge,
      });
    }
    for (final r in runs) {
      hasMap[r.externalId!] = r.track.isNotEmpty;
      if (r.metadata?[MetadataKeys.importPendingPhotos] case final List p) {
        owed[r.externalId!] = p.cast<String>();
      }
    }
    return const RunPushOutcome();
  }

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async => [
        for (final id in ids)
          Run(
            id: id,
            startedAt: DateTime.utc(2024, 3, 1),
            duration: const Duration(minutes: 30),
            distanceMetres: 5000,
            track: const [],
            source: RunSource.strava,
            externalId: given[id]!.externalId,
            metadata: {'title': 'My own title', 'track_url': 'user-1/$id'},
          ),
      ];
}

FullStravaRow _row(int n, {String file = '', double? avgHr}) =>
    FullStravaRow(
      avgHr: avgHr,
      id: '$n',
      date: 'Mar $n, 2024, 6:30:00 AM',
      name: 'Run $n',
      file: file,
      metres: 5000,
    );

/// The smallest JPEG the EXIF strip reads.
const jpeg = [0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02, 0x01, 0x02, 0xFF, 0xD9];

void main() {
  late Directory dir;
  late LocalRunStore store;
  late _Server server;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('strava_fill_maps_');
    store = LocalRunStore();
    await store.init(overrideDirectory: Directory('${dir.path}/runs'));
    server = _Server();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<StravaImportService> import(
      List<FullStravaRow> rows, Map<String, List<int>> files) async {
    final zip = writeStravaZip('${dir.path}/export.zip', {
      'activities.csv': utf8.encode(fullStravaCsv(rows)),
      ...files,
    });
    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final service = StravaImportService.of(store)..start(zip.path, api: server);
    await service.debugRunning;
    expect(service.progress.phase, StravaImportPhase.done);
    return service;
  }

  test('a run here without a map gets it, and one that has a map keeps its own',
      () async {
    server.hasMap.addAll({'strava:1': false, 'strava:2': true});
    final rows = [
      _row(1, file: 'activities/1.fit'),
      _row(2, file: 'activities/2.fit'),
    ];
    final files = {
      'activities/1.fit': gpsFit(),
      'activities/2.fit': gpsFit(),
    };
    final service = await import(rows, files);
    expect(server.given.keys, ['server-strava:1']);
    expect(server.given.values.single.track, hasLength(5));
    expect(service.progress.filledMaps, 1);
    expect(service.progress.alreadyHere, 2);
    expect(service.progress.added, 0);
    final here = await store.runById('server-strava:1');
    expect(here!.metadata!['title'], 'My own title');
    expect(here.metadata!['track_url'], isNotNull);

    final again = await import(rows, files);
    expect(again.progress.filledMaps, 0);
    expect(server.given, hasLength(1));
  });

  test('a map that did not land is counted apart, and the next pass gives it',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..uploadsFail = true;
    final rows = [_row(1, file: 'activities/1.fit')];
    final files = {'activities/1.fit': gpsFit()};
    final service = await import(rows, files);
    expect(service.progress.filledMaps, 0);
    expect(service.missingMaps.items.single.name, 'Run 1');
    expect(service.unreadableMaps.isEmpty, isTrue);
    expect(service.failures.isEmpty, isTrue);

    // The count is still there when the app is opened again.
    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.missingMaps.total, 1);

    server.uploadsFail = false;
    final again = await import(rows, files);
    expect(again.progress.filledMaps, 1);
    expect(again.missingMaps.isEmpty, isTrue);
  });

  test('maps given to runs other people can see are counted, and still are '
      'when the app is opened again', () async {
    server
      ..hasMap['strava:1'] = false
      ..shown = true;
    final service = await import([
      _row(1, file: 'activities/1.fit'),
    ], {
      'activities/1.fit': gpsFit(),
    });
    expect(service.progress.filledMaps, 1);
    expect(service.progress.shownMaps, 1);

    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.progress.shownMaps, 1);
  });

  test('a map too large for the account is never one to try again', () async {
    server
      ..hasMap['strava:1'] = false
      ..tooLarge = true;
    final rows = [_row(1, file: 'activities/1.fit')];
    final files = {'activities/1.fit': gpsFit()};
    for (var pass = 0; pass < 2; pass++) {
      final service = await import(rows, files);
      expect(service.tooLargeMaps.items.map((f) => (f.name, f.reason)),
          [('Run 1', ImportFailureReason.tooLarge)]);
      expect(service.missingMaps.isEmpty, isTrue);
      expect(service.progress.filledMaps, 0);
    }

    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.tooLargeMaps.total, 1);
    await reopened.dismiss();
    expect(reopened.tooLargeMaps.isEmpty, isTrue);
  });

  test('a new run whose map is too large stays here with it, and is named until '
      'it is sent without', () async {
    server.tooLarge = true;
    final rows = [_row(1, file: 'activities/1.fit')];
    final files = {'activities/1.fit': gpsFit()};
    final id = importedRunId('user-1', 'strava:1');
    for (final added in [1, 0]) {
      final service = await import(rows, files);
      expect(service.progress.added, added);
      expect(service.toUpload, 0);
      expect(service.tooLargeMaps.items.single.name, 'Run 1');
      expect(service.missingMaps.isEmpty, isTrue);
      expect((await store.runById(id))!.track, hasLength(5));
    }
    await store.clearBlocked([id]);
    expect(StravaImportService.of(store).tooLargeMaps.isEmpty, isTrue);
  });

  test('a second pass names again the maps the archive cannot give', () async {
    server.hasMap.addAll({
      'strava:1': false,
      'strava:2': false,
      'strava:3': false,
      'strava:4': false,
    });
    final service = await import([
      _row(1, file: 'activities/1.fit.gz'),
      _row(2, file: 'activities/gone.fit'),
      _row(3, file: 'activities/3.fit'),
      _row(4),
    ], {
      'activities/1.fit.gz': utf8.encode('this is not gzip'),
      'activities/3.fit': utf8.encode('this is not a FIT'),
    });
    expect(service.unreadableMaps.items.map((f) => f.name),
        ['Run 1', 'Run 2', 'Run 3']);
    expect(service.failures.isEmpty, isTrue);
    expect(service.missingMaps.isEmpty, isTrue);
    expect(service.progress.alreadyHere, 4);
    expect(server.given, isEmpty);
  });

  test('a run still owed photos gets them, and keeps the list of the rest',
      () async {
    server.hasMap.addAll({'strava:1': true, 'strava:2': true});
    server.owed.addAll({
      'strava:1': ['media/a.jpg', 'media/gone.jpg'],
      'strava:9': ['media/a.jpg'],
    });
    server.photosFail = true;
    final first = await import([_row(1), _row(2)], {'media/a.jpg': jpeg});
    expect(first.progress.filledPhotos, 0);
    expect(first.progress.missingPhotos, 1);
    expect(first.progress.photos, 1, reason: 'the archive has no gone.jpg');
    expect(server.owed['strava:1'], hasLength(2));

    server.photosFail = false;
    final service = await import([_row(1), _row(2)], {'media/a.jpg': jpeg});
    expect(service.progress.filledPhotos, 1);
    expect(service.progress.missingPhotos, 0,
        reason: 'this file has nothing more to give');
    expect(service.progress.photos, 1);
    expect(server.photos,
        {stravaPhotoId('server-strava:1', 'media/a.jpg'): 'server-strava:1'});
    expect(server.owed, {
      'strava:1': ['media/gone.jpg'],
      'strava:9': ['media/a.jpg'],
    }, reason: 'a run this archive has no row for is not touched');
  });

  test('the pass that sends a waiting run also sends its photos', () async {
    const row = FullStravaRow(
      id: '1',
      date: 'Mar 1, 2024, 6:30:00 AM',
      name: 'Run 1',
      metres: 5000,
      media: 'media/a.jpg',
    );
    server.runsFail = true;
    final first = await import([row], {'media/a.jpg': jpeg});
    expect(first.progress.missingPhotos, 1);

    final stillWaiting = await import([row], {'media/a.jpg': jpeg});
    expect(stillWaiting.toUpload, 1);
    expect(stillWaiting.progress.missingPhotos, 1);

    server.runsFail = false;
    final sent = await import([row], {'media/a.jpg': jpeg});
    expect(sent.toUpload, 0);
    expect(sent.progress.filledPhotos, 1);
    expect(sent.progress.missingPhotos, 0);
    expect(server.photos, hasLength(1));
    expect(server.owed['strava:1'], isEmpty);
  });

  test('photos of a run held here by its map wait for the runner to send it '
      'without, and the next pass brings them', () async {
    const row = FullStravaRow(
      id: '1',
      date: 'Mar 1, 2024, 6:30:00 AM',
      name: 'Run 1',
      file: 'activities/1.fit',
      metres: 5000,
      media: 'media/a.jpg',
    );
    final files = {'activities/1.fit': gpsFit(), 'media/a.jpg': jpeg};
    final id = importedRunId('user-1', 'strava:1');
    server.tooLarge = true;
    late StravaImportService service;
    for (var pass = 0; pass < 2; pass++) {
      service = await import([row], files);
      expect(service.photosHeldByMap, 1, reason: 'pass $pass');
      expect(service.missingPhotos, 0, reason: 'pass $pass');
    }

    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.photosHeldByMap, 1);

    await store.dropTrack(id);
    expect(reopened.photosHeldByMap, 0);
    expect(reopened.missingPhotos, 1,
        reason: 'choosing the file again is now what is left to do');

    server.tooLarge = false;
    await server.saveImportedRuns([(await store.runById(id))!]);
    server.tooLarge = true;
    await store.markSynced(id);
    final sent = await import([row], files);
    expect(sent.photosHeldByMap, 0);
    expect(sent.missingPhotos, 0);
    expect(sent.progress.filledPhotos, 1);
    expect(server.photos, hasLength(1));
  });

  test('a photo that can never be stored is given up, and said once', () async {
    server.hasMap['strava:1'] = true;
    server.owed['strava:1'] = ['media/a.jpg'];
    final heic = [0, 0, 0, 0x18, ...ascii.encode('ftypheic'), 0, 0, 0, 0];
    final first = await import([_row(1)], {'media/a.jpg': heic});
    expect(first.progress.photos, 1);
    expect(first.progress.missingPhotos, 0);
    expect(server.owed['strava:1'], isEmpty);

    final second = await import([_row(1)], {'media/a.jpg': heic});
    expect(second.progress.photos, 0);
  });

  test('a photo already there is not counted as added, and the list is '
      'cleared on a second try', () async {
    server.hasMap['strava:1'] = true;
    server.owed['strava:1'] = ['media/a.jpg'];
    server.clearsFailing = 2;
    final first = await import([_row(1)], {'media/a.jpg': jpeg});
    expect(first.progress.filledPhotos, 1);
    expect(server.owed['strava:1'], ['media/a.jpg']);

    server.clearsFailing = 1;
    final second = await import([_row(1)], {'media/a.jpg': jpeg});
    expect(second.progress.filledPhotos, 0);
    expect(server.owed['strava:1'], isEmpty);
  });

  test('a run whose copy on this phone holds a track is left alone', () async {
    final id = _Server.idOf('strava:1');
    await store.save(Run(
      id: id,
      startedAt: DateTime.utc(2024, 3, 1, 6, 30),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1.01, lng: 1)],
      source: RunSource.strava,
      externalId: 'strava:1',
    ));
    server.hasMap['strava:1'] = false;
    final service = await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': gpsFit()});
    expect(server.given, isEmpty);
    expect(service.progress.filledMaps, 0);
    expect((await store.runById(id))!.track, hasLength(2));
  });

  test('a run whose stored map is lost is offered the archive\'s '
      '(decisions § 3626)', () async {
    server.hasMap.addAll({'strava:1': true, 'strava:2': true});
    server.doubtful['strava:1'] =
        (id: _Server.idOf('strava:1'), missing: true);
    final service = await import([
      _row(1, file: 'activities/1.fit'),
      _row(2, file: 'activities/2.fit'),
    ], {
      'activities/1.fit': gpsFit(),
      'activities/2.fit': gpsFit(),
    });
    expect(server.given.keys, ['server-strava:1']);
    expect(service.progress.filledMaps, 1);
  });

  test('a run without heart rate whose row has it has its map looked at, and '
      'only with consent', () async {
    final id = _Server.idOf('strava:1');
    for (final (consent, avgHr, offline, looked) in [
      (true, 150.0, false, true),
      (true, null, false, false),
      (false, 150.0, false, false),
      (true, 150.0, true, false),
    ]) {
      server
        ..given.clear()
        ..consent = consent
        ..uploadsFail = offline
        ..hasMap['strava:1'] = true
        ..doubtful['strava:1'] = (id: id, missing: false);
      final service = await import([
        _row(1, file: 'activities/1.fit', avgHr: avgHr),
      ], {
        'activities/1.fit': gpsFit(),
      });
      expect(server.given.keys, looked ? [id] : isEmpty);
      expect(service.missingMaps.isEmpty, isTrue,
          reason: 'nothing says its map is lost');
      expect(service.unreadableMaps.isEmpty, isTrue);
    }
  });

  test('a lost map is put back from the copy on this phone', () async {
    final id = _Server.idOf('strava:1');
    await store.save(Run(
      id: id,
      startedAt: DateTime.utc(2024, 3, 1, 6, 30),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: const [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1.01, lng: 1)],
      source: RunSource.strava,
      externalId: 'strava:1',
    ));
    server.hasMap['strava:1'] = true;
    server.doubtful['strava:1'] = (id: id, missing: true);
    await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': gpsFit()});
    expect(server.given[id]!.track, hasLength(2));
  });

  test('with the runs without a map unread, the import goes on without them',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..tracklessUnread = true;
    final service = await import(
        [_row(1, file: 'activities/1.fit'), _row(2)],
        {'activities/1.fit': gpsFit()});
    expect(service.progress.added, 1);
    expect(service.progress.alreadyHere, 1);
    expect(server.given, isEmpty);
    expect(store.hasRun(importedRunId('user-1', 'strava:2')), isTrue);
  });
}
