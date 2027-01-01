import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:archive/archive.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/backup.dart';
import '../lib/local_run_store.dart';
import 'supabase_test_init.dart';

/// The backup the phone really makes, `createBackup`, with heart rate waiting
/// to upload: it leaves the phone only with consent on the profile the backup
/// itself read (decisions § 3174).
class _Api extends ApiClient {
  String? user = 'user-1';

  /// Run while the backup reads the account's runs.
  void Function()? onRunsRead;

  @override
  String? get userId => user;

  @override
  Future<List<Map<String, dynamic>>> fetchRunRowsRaw() async {
    onRunsRead?.call();
    return [];
  }

  @override
  Future<List<Map<String, dynamic>>> fetchRouteRowsRaw() async => [];
  @override
  Future<List<Map<String, dynamic>>> fetchGymWorkoutRowsRaw() async => [];
  @override
  Future<List<Map<String, dynamic>>> fetchGymSetRowsRaw() async => [];
  @override
  Future<List<Map<String, dynamic>>> fetchFoodLogRowsRaw() async => [];
}

void main() {
  late HttpServer server;
  late Directory dir;
  late LocalRunStore store;
  late List<Map<String, dynamic>> profiles;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // The binding answers every request with a 400.
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      await req.drain<void>();
      final res = req.response..headers.contentType = ContentType.json;
      res.write(jsonEncode(req.uri.path.endsWith('/rpc/get_my_profile')
          ? profiles
          : const <Object>[]));
      await res.close();
    });
    await initializeTestSupabase(url: 'http://127.0.0.1:${server.port}');
  });
  tearDownAll(() => server.close(force: true));

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('backup_hr_consent_');
    store = LocalRunStore();
    await store.init(overrideDirectory: Directory('${dir.path}/runs'));
    await store.saveImportedRuns([
      Run(
        id: 'belt-1',
        startedAt: DateTime.utc(2026, 4, 10, 8),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        source: RunSource.strava,
        externalId: 'strava:1',
      ),
    ], heartRate: {
      'belt-1': Uint8List.fromList(gzip.encode(utf8.encode('[{"bpm":140}]'))),
    });
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<List<String>> heartRateIn(_Api api) async {
    final out = File('${dir.path}/backup.zip');
    await BackupService(api: api).createBackup(outputFile: out, runStore: store);
    final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
    expect(
        utf8.decode(archive.findFile('runs.json')!.content as List<int>),
        contains('belt-1'),
        reason: 'the run itself is always archived');
    return [
      for (final f in archive.files)
        if (f.name.startsWith('hr/')) f.name,
    ];
  }

  Map<String, dynamic> profile({String? consentAt}) =>
      {'id': 'user-1', 'health_data_consent_at': consentAt};

  test('with consent, the waiting heart rate is archived', () async {
    profiles = [profile(consentAt: '2026-01-01T00:00:00Z')];
    expect(await heartRateIn(_Api()), ['hr/belt-1.hr.json.gz']);
  });

  test('without consent, it is not', () async {
    profiles = [profile()];
    expect(await heartRateIn(_Api()), isEmpty);
  });

  test('without a profile, it is not', () async {
    profiles = [];
    expect(await heartRateIn(_Api()), isEmpty);
  });

  test('once another account has signed in, it is not', () async {
    profiles = [profile(consentAt: '2026-01-01T00:00:00Z')];
    final api = _Api();
    api.onRunsRead = () => api.user = 'user-2';
    expect(await heartRateIn(api), isEmpty);
  });

  test('a track held back is not archived, and its run is (decisions § 3657)',
      () async {
    profiles = [profile()];
    for (final heldBack in [false, true]) {
      final id = 'run-$heldBack';
      await store.save(Run(
        id: id,
        startedAt: DateTime.utc(2026, 5, 10, 8),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        track: const [Waypoint(lat: 1, lng: 1), Waypoint(lat: 1.01, lng: 1)],
        source: RunSource.strava,
        externalId: 'strava:$id',
        metadata: {if (heldBack) MetadataKeys.trackHeldBack: true},
      ));
    }
    final out = File('${dir.path}/backup.zip');
    await BackupService(api: _Api())
        .createBackup(outputFile: out, runStore: store);
    final archive = ZipDecoder().decodeBytes(out.readAsBytesSync());
    expect(utf8.decode(archive.findFile('runs.json')!.content as List<int>),
        allOf(contains('run-false'), contains('run-true')));
    expect([
      for (final f in archive.files)
        if (f.name.startsWith('tracks/')) f.name,
    ], ['tracks/run-false.json.gz']);
  });
}
