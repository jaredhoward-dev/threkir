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
  final Map<String, List<Waypoint>?> firstTracks = {};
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

  /// Figures an account's run has other than those of its [_row].
  final Map<String, Map<String, dynamic>> figures = {};
  bool consent = true;

  /// Others can see the run, so a short map stays.
  bool keptShort = false;

  @override
  Future<Map<String, DoubtfulMap>> fetchDoubtfulMaps(String prefix) async =>
      doubtful;

  @override
  Future<TrackAttach> attachImportedTrack({
    required String runId,
    required Run from,
    Duration? elapsed,
    List<Waypoint>? firstTrack,
  }) async {
    if (uploadsFail) throw const SocketException('offline');
    if (tooLarge) {
      throw TrackTooLargeException(
          runId: runId, bytes: 2, limitBytes: 1, waypoints: 5);
    }
    final n = int.parse(runId.split(':').last);
    final row = <String, dynamic>{
      'source': 'strava',
      'started_at': DateTime.utc(2024, 3, n, 6, 30).toIso8601String(),
      'duration_s': 1800,
      'distance_m': 5000,
      ...?figures[from.externalId],
    };
    if (!ApiClient.mapFitsRun(row, from, elapsed)) {
      return TrackAttach.unfit;
    }
    if (keptShort && firstTrack != null) return TrackAttach.shared;
    given[runId] = from;
    firstTracks[runId] = firstTrack;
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
            startedAt: given[id]!.startedAt,
            duration: const Duration(minutes: 30),
            distanceMetres: 5000,
            track: const [],
            source: RunSource.strava,
            externalId: given[id]!.externalId,
            metadata: {'title': 'My own title', 'track_url': 'user-1/$id'},
          ),
      ];
}

FullStravaRow _row(int n,
        {String file = '', double? avgHr, double metres = 5000}) =>
    FullStravaRow(
      avgHr: avgHr,
      id: '$n',
      date: 'Mar $n, 2024, 6:30:00 AM',
      name: 'Run $n',
      file: file,
      metres: metres,
    );

DoubtfulMap _doubt(String id, {required bool missing}) =>
    (id: id, missing: missing, noHeartRate: !missing, mayBeShort: false);

/// The file of [_row].
Uint8List _fit(int n) => gpsFit(at: DateTime.utc(2024, 3, n, 6, 30));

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
      'activities/1.fit': _fit(1),
      'activities/2.fit': _fit(2),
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
    final files = {'activities/1.fit': _fit(1)};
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
      'activities/1.fit': _fit(1),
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
    final files = {'activities/1.fit': _fit(1)};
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
    final files = {'activities/1.fit': _fit(1)};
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
    final files = {'activities/1.fit': _fit(1), 'media/a.jpg': jpeg};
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
        {'activities/1.fit': _fit(1)});
    expect(server.given, isEmpty);
    expect(service.progress.filledMaps, 0);
    expect((await store.runById(id))!.track, hasLength(2));
  });

  test('a run whose stored map is lost is offered the archive\'s '
      '(decisions § 3657)', () async {
    server.hasMap.addAll({'strava:1': true, 'strava:2': true});
    server.doubtful['strava:1'] =
        _doubt(_Server.idOf('strava:1'), missing: true);
    final service = await import([
      _row(1, file: 'activities/1.fit'),
      _row(2, file: 'activities/2.fit'),
    ], {
      'activities/1.fit': _fit(1),
      'activities/2.fit': _fit(2),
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
        ..doubtful['strava:1'] = _doubt(id, missing: false);
      final service = await import([
        _row(1, file: 'activities/1.fit', avgHr: avgHr),
      ], {
        'activities/1.fit': _fit(1),
      });
      expect(server.given.keys, looked ? [id] : isEmpty);
      expect(service.missingMaps.isEmpty, isTrue,
          reason: 'nothing says its map is lost');
      expect(service.unreadableMaps.isEmpty, isTrue);
    }
  });

  /// The run of [_row] 1 as an earlier pull and a look at its page left it.
  Run held({
    double metres = 5000,
    Duration duration = const Duration(minutes: 30),
    List<Waypoint> track = const [],
  }) =>
      Run(
        id: _Server.idOf('strava:1'),
        startedAt: DateTime.utc(2024, 3, 1, 6, 30),
        duration: duration,
        distanceMetres: metres,
        track: track,
        source: RunSource.strava,
        externalId: 'strava:1',
        metadata: {MetadataKeys.trackUrl: 'user-1/${_Server.idOf('strava:1')}'},
      );
  const whole = [
    Waypoint(lat: 1, lng: 1),
    Waypoint(lat: 1.01, lng: 1),
    Waypoint(lat: 1.02, lng: 1),
  ];

  test('a run cropped on Strava, pulled, and its map lost: what the runner '
      'took off is not sent, from the phone or from the archive', () async {
    final id = _Server.idOf('strava:1');
    await store.saveFromRemote(held(track: whole));
    await store.saveFromRemote(held(metres: 4000));
    expect((await store.runById(id))!.track, isEmpty);
    server
      ..hasMap['strava:1'] = true
      ..figures['strava:1'] = {'distance_m': 4000}
      ..doubtful['strava:1'] = _doubt(id, missing: true);
    // Downloaded before the crop, then after it with the file as recorded.
    for (final (row, file) in [
      (_row(1, file: 'activities/1.fit'), _fit(1)),
      (
        _row(1, file: 'activities/1.fit', metres: 4000),
        gpsFit(at: DateTime.utc(2024, 3, 1, 6, 29)),
      ),
      (
        _row(1, file: 'activities/1.fit', metres: 4000),
        gpsFit(at: DateTime.utc(2024, 3, 1, 7, 2)),
      ),
    ]) {
      final service = await import([row], {'activities/1.fit': file});
      expect(server.given, isEmpty);
      expect(service.progress.filledMaps, 0);
    }
    // The cropped track itself, had the archive held it.
    await import([_row(1, file: 'activities/1.fit', metres: 4000)],
        {'activities/1.fit': _fit(1)});
    expect(server.given.keys, [id]);
  });

  test('a run from an archive whose file\'s tracks are joined is offered the '
      'whole, and the copy here takes it (decisions § 3764)', () async {
    String trk(int from, {String name = 'Morning'}) =>
        '<trk><name>$name</name><trkseg>${[
          for (var i = from; i < from + 3; i++)
            '<trkpt lat="${47.37 + i * 0.0005}" lon="8.54">'
                '<time>2024-03-01T06:${30 + i}:00Z</time></trkpt>',
        ].join()}</trkseg></trk>';
    final id = _Server.idOf('strava:1');
    final row = _row(1, file: 'activities/1.gpx');
    final joined = '<gpx>${trk(0)}${trk(3)}</gpx>';
    DoubtfulMap asked({bool mayBeShort = true}) =>
        (id: id, missing: false, noHeartRate: false, mayBeShort: mayBeShort);
    server.hasMap['strava:1'] = true;
    for (final (gpx, doubt) in [
      ('<gpx>${trk(0)}</gpx>', asked()),
      ('<gpx>${trk(0)}${trk(3, name: 'Evening')}</gpx>', asked()),
      (joined, asked(mayBeShort: false)),
    ]) {
      server.doubtful['strava:1'] = doubt;
      await import([row], {'activities/1.gpx': utf8.encode(gpx)});
      expect(server.given, isEmpty);
    }

    server.doubtful['strava:1'] = asked();
    final first = [
      for (var i = 0; i < 3; i++)
        Waypoint(
            lat: 47.37 + i * 0.0005,
            lng: 8.54,
            timestamp: DateTime.utc(2024, 3, 1, 6, 30 + i)),
    ];
    server.uploadsFail = true;
    await store.saveFromRemote(held(track: first));
    final offline = await import([row], {'activities/1.gpx': utf8.encode(joined)});
    expect(offline.missingMaps.isEmpty, isTrue);
    expect((await store.runById(id))!.track, hasLength(3));

    server
      ..uploadsFail = false
      ..keptShort = true;
    final shared = await import([row], {'activities/1.gpx': utf8.encode(joined)});
    expect(shared.sharedMaps.items.map((f) => f.name), ['Run 1']);
    expect(shared.unfitMaps.isEmpty, isTrue);
    expect(shared.progress.filledMaps, 0);
    expect((await store.runById(id))!.track, hasLength(3));
    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.sharedMaps.total, 1);
    await reopened.dismiss();
    expect(reopened.sharedMaps.isEmpty, isTrue);

    server.keptShort = false;
    for (final (local, kept, gz) in [(first, 6, true), (whole, 3, false)]) {
      server.given.clear();
      await store.delete(id);
      await store.saveFromRemote(held(track: local));
      final bytes = utf8.encode(joined);
      final name = gz ? 'activities/1.gpx.gz' : 'activities/1.gpx';
      final service = await import(
          [_row(1, file: name)], {name: gz ? gzip.encode(bytes) : bytes});
      expect(server.given[id]!.track, hasLength(6));
      expect(server.firstTracks[id], hasLength(3));
      expect(service.progress.filledMaps, 1);
      final here = (await store.runById(id))!;
      expect(here.track, hasLength(kept));
      expect(here.metadata!['title'], 'My own title');
    }
  });

  test('a lost map is never put back from the copy on this phone', () async {
    final id = _Server.idOf('strava:1');
    await store.saveFromRemote(held(track: whole));
    server
      ..hasMap['strava:1'] = true
      ..doubtful['strava:1'] = _doubt(id, missing: true);
    await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': _fit(1)});
    expect(server.given[id]!.track, hasLength(5));
  });

  test('a run whose track is held back is given the archive\'s when that fits, '
      'and the held one goes', () async {
    final id = _Server.idOf('strava:1');
    Run unmapped(double metres, [List<Waypoint> track = const []]) => Run(
          id: id,
          startedAt: DateTime.utc(2024, 3, 1, 6, 30),
          duration: const Duration(minutes: 30),
          distanceMetres: metres,
          track: track,
          source: RunSource.strava,
          externalId: 'strava:1',
        );
    await store.saveFromRemote(unmapped(5000, whole));
    await store.saveFromRemote(unmapped(4000));
    bool isHeld(Run run) => run.metadata?[MetadataKeys.trackHeldBack] == true;
    expect(isHeld((await store.runById(id))!), isTrue);
    server
      ..hasMap['strava:1'] = false
      ..figures['strava:1'] = {'distance_m': 4000};

    await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': _fit(1)});
    expect(server.given, isEmpty, reason: 'the archive is from before the crop');
    var here = (await store.runById(id))!;
    expect(isHeld(here), isTrue);
    expect(here.track, hasLength(3));

    final service = await import(
        [_row(1, file: 'activities/1.fit', metres: 4000)],
        {'activities/1.fit': _fit(1)});
    expect(server.given[id]!.track, hasLength(5),
        reason: 'the archive\'s track, not the phone\'s three points');
    expect(service.progress.filledMaps, 1);
    here = (await store.runById(id))!;
    expect(here.track, isEmpty);
    expect(isHeld(here), isFalse);
    expect(here.metadata![MetadataKeys.trackUrl], 'user-1/$id');
  });

  test('a run without a map that was cropped is not given the archive\'s',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..figures['strava:1'] = {'duration_s': 1500, 'distance_m': 4000};
    final service = await import([_row(1, file: 'activities/1.fit')],
        {'activities/1.fit': _fit(1)});
    expect(server.given, isEmpty);
    expect(service.unfitMaps.items.map((f) => (f.name, f.startedAt)),
        [('Run 1', '2024-03-01T06:30:00.000Z')]);
    expect(service.missingMaps.isEmpty, isTrue,
        reason: 'choosing the file again would not add it');
    expect(service.unreadableMaps.isEmpty, isTrue);

    StravaImportService.debugUseStateFile(
        store, File('${dir.path}/strava_import.json'));
    final reopened = StravaImportService.of(store);
    await reopened.resume();
    expect(reopened.unfitMaps.total, 1);
    await reopened.dismiss();
    expect(reopened.unfitMaps.isEmpty, isTrue);
  });

  test('with the runs without a map unread, the import goes on without them',
      () async {
    server
      ..hasMap['strava:1'] = false
      ..tracklessUnread = true;
    final service = await import(
        [_row(1, file: 'activities/1.fit'), _row(2)],
        {'activities/1.fit': _fit(1)});
    expect(service.progress.added, 1);
    expect(service.progress.alreadyHere, 1);
    expect(server.given, isEmpty);
    expect(store.hasRun(importedRunId('user-1', 'strava:2')), isTrue);
  });
}
