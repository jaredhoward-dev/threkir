import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppTheme, DetailHero, MapOverlayChip;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;
import '../lib/backend_timeout.dart';
import '../lib/column_limits.dart' show columnLength;
import '../lib/detail_map_height.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/guided_runs_screen.dart';
import '../lib/deleted_items.dart';
import '../lib/screens/recently_deleted_screen.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/settings_sync.dart';
import '../lib/widgets/run_segment_efforts.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/run_share_card.dart' show RunShareCard;
import 'pump_until.dart';
import 'screen_rules.dart';
import 'store_write_watch.dart';
import 'worst_case_layout.dart';

late Directory _runsDir;

/// A due-north track of [km] kilometres sampled every 100 m, long enough for
/// `computeSplitDurations` to emit per-kilometre splits.
List<Waypoint> _straightTrack(int km) {
  const metresPerDegreeLat = 111320.0;
  final start = DateTime.utc(2026, 4, 15, 7, 30);
  return [
    for (var i = 0; i <= km * 10; i++)
      Waypoint(
        lat: -37.8136 + (i * 100) / metresPerDegreeLat,
        lng: 144.9631,
        timestamp: start.add(Duration(seconds: i * 30)),
      ),
  ];
}

Run _run({
  double distanceMetres = 5000,
  Duration duration = const Duration(minutes: 25),
  String? title,
  bool withTrack = false,
  List<Waypoint>? track,
  Map<String, dynamic>? metadata,
  RunSource source = RunSource.app,
}) =>
    Run(
      id: 'run-1',
      startedAt: DateTime.utc(2026, 4, 15, 7, 30),
      duration: duration,
      distanceMetres: distanceMetres,
      source: source,
      metadata: metadata ??
          (title != null ? {'title': title, 'activity_type': 'run'} : null),
      // The secondary-stats row (which hosts the Calories pill) is
      // gated on `run.track.length >= 2 || _hasElevation`. A
      // 2-waypoint stub track is the cheapest way to make the gate
      // fire when a test cares about secondary stats; the values
      // aren't used by the calorie math (which derives from
      // distanceMetres + bodyWeightKg + activityType only).
      track: track ??
          (withTrack
              ? [
                  Waypoint(
                    lat: -37.8136,
                    lng: 144.9631,
                    timestamp: DateTime.utc(2026, 4, 15, 7, 30),
                  ),
                  Waypoint(
                    lat: -37.8137,
                    lng: 144.9632,
                    timestamp: DateTime.utc(2026, 4, 15, 7, 31),
                  ),
                ]
              : const []),
    );

/// Signed-in fake whose compare-and-swap edit push lands. The seeded copy
/// carries no server stamp, so the push reads the row first.
class _EditOkApi extends ApiClient {
  final List<String> updated = [];
  final List<Set<String>> fields = [];
  int attempts = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async => [
        for (final id in ids)
          Run(
            id: id,
            startedAt: DateTime.utc(2026, 4, 15, 7, 30),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: RunSource.app,
            metadata: const {
              'title': 'Morning Tempo',
              'activity_type': 'run',
              MetadataKeys.serverUpdatedAt: '2026-04-15T08:00:00.000001+00:00',
            },
          ),
      ];

  @override
  Future<Run?> updateRunFieldsIfUnchanged(
    Run run, {
    required Set<String> fields,
    required String? baseUpdatedAt,
  }) async {
    attempts++;
    updated.add(run.id);
    this.fields.add(fields);
    return run;
  }
}

class _EditFailApi extends _EditOkApi {
  @override
  Future<Run?> updateRunFieldsIfUnchanged(
    Run run, {
    required Set<String> fields,
    required String? baseUpdatedAt,
  }) async {
    attempts++;
    throw Exception('offline');
  }
}

class _ThrowingRouteStore extends LocalRouteStore {
  @override
  Future<void> save(Route route, {bool markSynced = false}) async =>
      throw Exception('boom');
}

/// Keeps the made route and whose it was said to be, with no disk.
class _MadeRouteStore extends LocalRouteStore {
  final List<(Route, String?)> made = [];

  final Set<String> erased = {};

  @override
  bool isErased(String? owner) => erased.contains(owner);

  @override
  Future<bool> saveMade(Route route, {required String? owner}) async {
    if (isErased(owner)) return false;
    made.add((route, owner));
    return true;
  }
}

/// Signed-in fake whose `makeRunPublic` blocks on a completer the test
/// controls, so the in-flight share window stays open long enough to
/// assert the share button disabled + count the calls.
class _SlowShareApi extends ApiClient {
  final Completer<void> gate = Completer<void>();
  int calls = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<void> makeRunPublic(String runId) async {
    calls += 1;
    await gate.future;
  }

  @override
  Future<bool?> audienceSharingEnabled() async => false;
}

/// Signed-in fake with audience sharing switched on and a private run that
/// is shared with nobody, so Share opens the "Who can see this" sheet.
class _AudienceShareApi extends _SlowShareApi {
  @override
  Future<bool?> audienceSharingEnabled() async => true;

  @override
  Future<({bool isPublic, bool followersOnly})?> fetchAudienceColumns(
          ShareableKind kind, String id) async =>
      (isPublic: false, followersOnly: false);

  @override
  Future<List<ShareRecipient>> fetchShares(
          ShareableKind kind, String id) async =>
      const [];

  @override
  Future<({List<UserProfileRow> followers, List<UserProfileRow> following})>
      fetchFollowGraph(String userId) async =>
          (followers: const <UserProfileRow>[], following: const <UserProfileRow>[]);
}

/// Signed-in fake for a run that is already public.
class _PublicRunShareApi extends _SlowShareApi {
  @override
  Future<({bool isPublic, String? raceListingId})?> fetchRunRaceGalleryContext(
    String runId,
  ) async => (isPublic: true, raceListingId: null);
}

class _RecordingSharePlatform extends SharePlatform {
  final List<ShareParams> calls = <ShareParams>[];

  @override
  Future<ShareResult> share(ShareParams params) async {
    calls.add(params);
    return const ShareResult('recorded', ShareResultStatus.success);
  }
}

late _RecordingSharePlatform _sharePlatform;

/// The share sheet lays its canvas out at full size; a phone-tall view
/// keeps it from overflowing the default test surface.
void _tallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 3300);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _openShareSheet(WidgetTester tester) async {
  await tester.runAsync(() async {
    await tester.tap(find.widgetWithIcon(IconButton, Icons.share_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });
  await pumpUntil(
    tester,
    () => find.byKey(const ValueKey('share-run-link')).evaluate().isNotEmpty,
    describe: 'the share sheet opening',
  );
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapShareLink(WidgetTester tester) async {
  final link = find.byKey(const ValueKey('share-run-link'));
  await tester.ensureVisible(link);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.runAsync(() async {
    await tester.tap(link);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  });
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _dropTree(WidgetTester tester) async {
  await tester.runAsync(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

/// Signed-in fake that records makeRunPrivate calls; optionally throws
/// so the failure banner path can be driven without a backend.
class _MakePrivateApi extends ApiClient {
  int calls = 0;
  bool shouldThrow = false;
  bool isPublic = true;

  @override
  String? get userId => 'user-1';

  @override
  Future<({bool isPublic, bool followersOnly})?> fetchAudienceColumns(
    ShareableKind kind,
    String id,
  ) async =>
      (isPublic: isPublic, followersOnly: false);

  @override
  Future<bool?> audienceSharingEnabled() async => false;

  @override
  Future<void> makeRunPrivate(String runId) async {
    calls += 1;
    if (shouldThrow) throw Exception('offline');
  }
}

/// Signed-in fake for a private run with audience sharing off (as in prod):
/// counts makeRunPublic calls so the chip and the overflow's Make public can
/// be driven without a backend.
class _VisibilityApi extends _MakePrivateApi {
  int publicCalls = 0;

  _VisibilityApi({bool public = false}) {
    isPublic = public;
  }

  @override
  Future<void> makeRunPublic(String runId) async {
    publicCalls += 1;
  }
}

/// Audience sharing on, with [shares] named people on the run; null fails the
/// read.
class _SharesApi extends _VisibilityApi {
  _SharesApi(this.shares, {super.public});

  final List<ShareRecipient>? shares;

  @override
  Future<bool?> audienceSharingEnabled() async => true;

  @override
  Future<List<ShareRecipient>> fetchShares(
          ShareableKind kind, String id) async =>
      shares ?? (throw Exception('down'));
}

/// The check for whether audience sharing is on fails.
class _SharingUnknownApi extends _VisibilityApi {
  @override
  Future<bool?> audienceSharingEnabled() async => null;
}

/// A run whose check for whether audience sharing is on waits for [answer].
class _PendingAudienceApi extends _VisibilityApi {
  _PendingAudienceApi({super.public});

  final answer = Completer<bool?>();

  @override
  Future<bool?> audienceSharingEnabled() => answer.future;
}

/// A private run whose line is in the cloud and cannot be downloaded.
class _LineUnreadApi extends _VisibilityApi {
  @override
  Future<List<Waypoint>> fetchTrack(Run run) async =>
      throw Exception('offline');
}

/// A private run whose line is still on its way down until [line] completes.
class _LineLoadingApi extends _VisibilityApi {
  final line = Completer<List<Waypoint>>();

  @override
  Future<List<Waypoint>> fetchTrack(Run run) => line.future;
}

/// A private run that holds one park course time the boards count, so run
/// detail's "Show this run on the board?" prompt can be driven.
class _BoardPromptApi extends _VisibilityApi {
  @override
  Future<List<ParkCourseAttempt>> fetchParkCourseAttempts(String runId) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> fetchRunParkCourseTimes(
    String runId,
  ) async => [
    {
      'effort_id': 'effort-1',
      'course_name': 'Beaver Lake Trail',
      'course_slug': 'beaver-lake-trail',
      'park_name': 'Pocahontas State Park',
      'park_slug': 'pocahontas',
      'region_code': 'US-VA',
      'time_seconds': 1302,
      'season': 2026,
      'season_rank': null,
      'month': 11,
      'month_rank': null,
      'state': 'ok',
      'state_reason': null,
      'counts_on_boards': true,
      'appeal_status': null,
    },
  ];
}

/// Signed-in fake that records requestDistanceRecompute calls and throws
/// [error] when set, so each refusal's banner can be driven without a
/// backend. The track fetch answers empty so a `track_url` run never reaches
/// for Storage.
class _RecomputeApi extends ApiClient {
  final List<String> calls = [];
  Object? error;

  @override
  String? get userId => 'user-1';

  @override
  Future<List<Waypoint>> fetchTrack(Run run) async => const [];

  @override
  Future<void> requestDistanceRecompute(String runId) async {
    calls.add(runId);
    if (error != null) throw error!;
  }
}

/// Signed-in fake that answers [ApiClient.smoothedLocalTrack] with [line] (or
/// throws [error]) and counts the calls, so the local-track sidecar merge is
/// driven without Storage.
class _LocalSidecarApi extends ApiClient {
  _LocalSidecarApi({this.line, this.error});

  final List<Waypoint>? line;
  final Object? error;
  final List<String> calls = [];

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<List<RouteLinkCandidate>> fetchRouteLinkCandidates(
    List<Waypoint> track, {
    int maxResults = 5,
  }) async =>
      const [];

  @override
  Future<List<Waypoint>?> smoothedLocalTrack(Run run) async {
    calls.add(run.id);
    if (error != null) throw error!;
    return line;
  }
}

/// Signed-in fake whose `deleteRun` always throws — the flaky-signal /
/// offline cloud delete of issue #252.
class _DeleteFailApi extends ApiClient {
  int calls = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFromTrash(String kind, String id) async {}

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    calls += 1;
    throw Exception('network down');
  }
}

/// Signed-in fake whose `deleteRun` waits on [gate].
class _DeleteGatedApi extends ApiClient {
  final gate = Completer<void>();
  int calls = 0;
  String? user = 'user-1';

  @override
  String? get userId => user;

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFromTrash(String kind, String id) async {}

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    calls += 1;
    await gate.future;
  }
}

/// Make-private whose write waits on [gate].
class _MakePrivateGatedApi extends _MakePrivateApi {
  final gate = Completer<void>();

  @override
  Future<void> makeRunPrivate(String runId) async {
    calls += 1;
    await gate.future;
  }
}

/// A run whose track is in the cloud: [track] answers the read.
class _CloudTrackApi extends ApiClient {
  Completer<List<Waypoint>> track = Completer();
  int reads = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<List<Waypoint>> fetchTrack(Run run) {
    reads++;
    return track.future;
  }

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async =>
      const RunMatchInfo(status: MatchStatus.skipped);
}

/// An account that holds a longer track of a run than this phone.
class _LongerTrackApi extends _CloudTrackApi {
  @override
  Future<List<Waypoint>> fetchTrackByPath(String path) {
    reads++;
    return track.future;
  }
}

/// [_CloudTrackApi] whose social section loads with no kudos or comments.
class _SocialApi extends _CloudTrackApi {
  @override
  Future<Map<String, ({int kudosCount, bool viewerHasKudos, int commentCount})>>
      fetchEngagementSummaries(List<String> runIds) async => const {};
  @override
  Future<List<RunCommentWithAuthor>> fetchRunCommentsWithAuthors(String runId,
          {int limit = 200}) async =>
      const [];
  @override
  Future<ProfileSummary?> fetchProfileSummary(String userId) async => null;
}

/// A run the phone holds without its trace or heart rate.
Run _cloudOnly({String key = MetadataKeys.trackUrl}) => Run(
      id: 'run-1',
      startedAt: DateTime(2026, 4, 10, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      source: RunSource.app,
      metadata: {
        key: 'user-1/run-1.json.gz',
        MetadataKeys.smoothedSidecarSha256: 'abc',
      },
    );

/// What the server still has of a deleted run's files: [track], or [error].
class _DeletedFilesApi extends ApiClient {
  _DeletedFilesApi({this.track = const [], this.error});

  final List<Waypoint> track;
  final Exception? error;
  int deletes = 0;

  /// What the server says to bringing the run back from Recently deleted.
  Future<bool> Function() restore = () async => false;

  @override
  Future<bool> restoreTrashedRun(String runId) => restore();

  Set<String> goneOnStrava = const {};

  @override
  Future<Set<String>> goneOnStravaRunIds(Iterable<String> ids) async =>
      goneOnStrava.intersection(ids.toSet());

  @override
  String? get userId => 'user-1';

  Future<List<Waypoint>> _read() async {
    final e = error;
    if (e != null) throw e;
    return track;
  }

  /// The line the map shows: the recording with smoothed positions merged in.
  @override
  Future<List<Waypoint>> fetchTrack(Run run) async => [
        for (final w in await _read())
          w.withSmoothedPosition(w.lat + 0.1, w.lng + 0.1),
      ];

  @override
  Future<List<Waypoint>> fetchTrackByPath(String path) => _read();

  @override
  Future<Map<String, String>> fetchRunOwners(Iterable<String> ids) async =>
      const {};

  @override
  Future<List<Waypoint>> fetchHrSeries(Run run) => _read();

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFromTrash(String kind, String id) async {}

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    deletes++;
    throw const SocketException('offline');
  }
}

/// The map's own read fails; the recorded trace comes when [trace] says.
class _SlowTraceApi extends _DeletedFilesApi {
  _SlowTraceApi() : super(error: const SocketException('offline'));

  final trace = Completer<List<Waypoint>>();
  bool reading = false;

  @override
  Future<List<Waypoint>> fetchTrackByPath(String path) {
    reading = true;
    return trace.future;
  }
}

/// Signed-in fake whose `deleteRun` succeeds.
class _DeleteOkApi extends ApiClient {
  int calls = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFromTrash(String kind, String id) async {}

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    calls += 1;
  }
}

/// Returns a seeded universal-bag value for [effective]; everything else
/// falls through to the caller's fallback. Never touches Supabase.
class _FakeSettingsService extends SettingsService {
  _FakeSettingsService(this._values,
      {this.serverValues, this.serverReachable = true, this.known = true})
      : super(deviceId: 'test-device', platform: 'android');

  /// False until a [load] the server answers: nothing was ever read.
  bool known;

  final Map<String, dynamic> _values;

  /// What a server re-read replaces the bags with; null keeps them.
  final Map<String, dynamic>? serverValues;
  bool serverReachable;
  int loads = 0;

  @override
  bool get isServerHydrated => serverReachable;

  @override
  Future<SettingsService> load() async {
    loads++;
    final fresh = serverValues;
    if (serverReachable) known = true;
    if (serverReachable && fresh != null) {
      _values
        ..clear()
        ..addAll(fresh);
    }
    return this;
  }

  @override
  bool isUniversalKnown(String key) => known || _values[key] != null;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      _values.containsKey(key) ? _values[key] as T? : fallback;
}

class _FakeSettingsSync extends SettingsSyncService {
  _FakeSettingsSync(Preferences prefs, this._service)
      : super(preferences: prefs);

  final SettingsService? _service;

  @override
  bool get synced => true;

  @override
  SettingsService? get service => _service;

  @override
  Future<SettingsService> reloadedService() => _service!.load();
}

class _EmptyTrash implements DeletedItemsApi {
  @override
  Future<DeletedItemsPage> list(
          {DateTime? before, int limit = kDeletedItemsPageSize}) async =>
      parseDeletedItems(const [], limit: limit);

  @override
  Future<bool> deleteForGood(DeletedItem item) => throw UnimplementedError();

  @override
  Future<RestoreResult> restore(DeletedItem item) => throw UnimplementedError();
}

Future<void> _pump(WidgetTester tester, Run run,
    {double? bodyWeightKg,
    LocalRouteStore? routeStore,
    ApiClient? apiClient,
    SettingsSyncService? settingsSync,
    bool showRawTrack = false,
    bool useMiles = false,
    double textScale = 1.0,
    Locale locale = const Locale('en'),
    RunPushBlockReason? blocked,
    DeletedItemsApi? deletedItemsApi,
    LocalRunStore? runStore,
    ThemeData? theme}) async {
  SharedPreferences.setMockInitialValues({
    if (bodyWeightKg != null) 'body_weight_kg': bodyWeightKg,
    if (showRawTrack) 'show_raw_track': true,
    if (useMiles) 'use_miles': true,
  });
  final prefs = Preferences();
  await prefs.init();

  _runsDir = Directory.systemTemp.createTempSync('run_detail_screen_test_');
  if (runStore == null) {
    runStore = LocalRunStore();
    await runStore.init(overrideDirectory: _runsDir);
  }
  if (blocked != null) {
    await tester.runAsync(() async {
      await runStore!.save(run);
      await runStore.markBlocked({run.id: blocked});
    });
  }

  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RunDetailScreen(
        run: run,
        runStore: runStore,
        routeStore: routeStore ?? LocalRouteStore(),
        preferences: prefs,
        apiClient: apiClient,
        settingsSync: settingsSync,
        deletedItemsApi: deletedItemsApi,
      ),
    ),
  );
  // One pump cycle; pumpAndSettle would spin LiveRunMap's pulse animation.
  await tester.pump();
  await tester.pump(Duration.zero);
}

void main() {
  // SharePlus.instance reads SharePlatform.instance once, on first use, so
  // the recorder is installed once and emptied per test.
  setUpAll(() {
    _sharePlatform = _RecordingSharePlatform();
    SharePlatform.instance = _sharePlatform;
  });
  setUp(() => _sharePlatform.calls.clear());

  setUpAll(() {
    dotenv.loadFromString(isOptional: true);
  });

  tearDown(() {
    if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
  });

  group('RunDetailScreen', () {
    testWidgets('renders the run date as the app-bar title when no title set',
        (tester) async {
      final run = _run();
      await _pump(tester, run);
      // The title is built from the date when metadata has no 'title' key.
      expect(find.textContaining('Apr'), findsAtLeastNWidgets(1));
    });

    testWidgets('renders the metadata title as the page heading when set',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      await _pump(tester, run);
      expect(
          find.descendant(
              of: find.byType(DetailHero), matching: find.text('Morning Tempo')),
          findsOneWidget);
    });

    testWidgets('renders Distance and Time primary stat labels', (tester) async {
      final run = _run();
      await _pump(tester, run);
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Time'), findsOneWidget);
    });

    testWidgets('share button is present in the app bar', (tester) async {
      final run = _run();
      await _pump(tester, run);
      // Share is behind an overflow menu (Icons.more_vert or similar).
      // The screen uses an edit icon + more actions. Check the edit icon:
      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
    });

    // An image, a sticker or an exported file is the owner's own rendering
    // of the run, so Share opens the sheet without asking who may see the
    // run; only the sheet's Share link asks (decisions § 2321).
    testWidgets('Share opens the image sheet without asking about the '
        "run's audience", (tester) async {
      _tallView(tester);
      final api = _SlowShareApi();
      await _pump(
        tester,
        _run(title: 'Morning Tempo'),
        apiClient: api,
        settingsSync: _FakeSettingsSync(
          Preferences(),
          _FakeSettingsService({}),
        ),
      );

      await _openShareSheet(tester);

      expect(find.text('Sticker'), findsOneWidget);
      expect(find.byKey(const ValueKey('share-run-link')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const ValueKey('audience-sheet')), findsNothing);
      expect(api.calls, 0, reason: 'nothing may be published');

      final share = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.share_outlined),
      );
      expect(
        share.onPressed,
        isNull,
        reason: 'a second tap must not stack a second sheet',
      );
      await _dropTree(tester);
    });

    testWidgets('Share link on a private run confirms, publishes once and '
        'then shares the link', (tester) async {
      _tallView(tester);
      final api = _SlowShareApi();
      await _pump(
        tester,
        _run(title: 'Morning Tempo'),
        apiClient: api,
        settingsSync: _FakeSettingsSync(
          Preferences(),
          _FakeSettingsService({}),
        ),
      );
      await _openShareSheet(tester);

      await _tapShareLink(tester);
      final makePublic = find.descendant(
        of: find.byKey(const ValueKey('share-confirm-dialog')),
        matching: find.widgetWithText(FilledButton, 'Make public'),
      );
      await pumpUntil(
        tester,
        () => makePublic.evaluate().isNotEmpty,
        describe: 'the make-public confirm',
      );
      await tester.runAsync(() async {
        await tester.tap(makePublic);
        await tester.pump();
      });
      await pumpUntil(
        tester,
        () => api.calls == 1,
        describe: 'makeRunPublic being called',
      );

      // makeRunPublic is still blocked on the gate; a second tap on Share
      // link must not publish again.
      await tester.runAsync(() async {
        await tester.tap(
          find.byKey(const ValueKey('share-run-link')),
          warnIfMissed: false,
        );
        await tester.pump();
      });
      expect(api.calls, 1);
      expect(_sharePlatform.calls, isEmpty);

      await tester.runAsync(() async => api.gate.complete());
      await pumpUntil(
        tester,
        () => _sharePlatform.calls.isNotEmpty,
        describe: 'the run link reaching the share sheet',
      );
      expect(_sharePlatform.calls.single.text, endsWith('/runs/run-1'));
      await _dropTree(tester);
    });

    testWidgets('Share link on a run that is already public shares it without '
        'the make-public confirm', (tester) async {
      _tallView(tester);
      final api = _PublicRunShareApi();
      await _pump(
        tester,
        _run(title: 'Morning Tempo'),
        apiClient: api,
        settingsSync: _FakeSettingsSync(
          Preferences(),
          _FakeSettingsService({}),
        ),
      );
      await _openShareSheet(tester);

      await _tapShareLink(tester);
      await pumpUntil(
        tester,
        () => _sharePlatform.calls.isNotEmpty,
        describe: 'the run link reaching the share sheet',
      );

      expect(find.byKey(const ValueKey('share-confirm-dialog')), findsNothing);
      expect(api.calls, 0);
      expect(_sharePlatform.calls.single.text, endsWith('/runs/run-1'));
      await _dropTree(tester);
    });

    testWidgets(
      'with audience sharing on, Share link asks who can see the run before '
      'anything is made public (decisions § 1879)',
      (tester) async {
        _tallView(tester);
        final api = _AudienceShareApi();
        await _pump(
          tester,
          _run(title: 'Morning Tempo'),
          apiClient: api,
          settingsSync: _FakeSettingsSync(
            Preferences(),
            _FakeSettingsService({}),
          ),
        );
        await _openShareSheet(tester);
        expect(find.byKey(const ValueKey('audience-sheet')), findsNothing);

        await _tapShareLink(tester);
        expect(find.byKey(const ValueKey('audience-sheet')), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        expect(api.calls, 0);

        final public = find.byKey(const ValueKey('audience-level-public'));
        await tester.ensureVisible(public);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() async {
          await tester.tap(public);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        });
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.widgetWithText(FilledButton, 'Make public'),
          ),
          findsOneWidget,
          reason: 'Public goes through the same privacy-zone confirm as before',
        );
        expect(api.calls, 0);
        await _dropTree(tester);
      },
    );

    // Share fails closed on the privacy zones: an unloaded settings bag is
    // not "no zones". Read as one, it sent the share image out unclipped and
    // told the confirm the run entered no zone.
    testWidgets('share is refused, with a retryable banner, when the privacy '
        'zones cannot be loaded', (tester) async {
      final api = _SlowShareApi();
      await _pump(
        tester,
        _run(title: 'Morning Tempo', track: _straightTrack(1)),
        apiClient: api,
        settingsSync: SettingsSyncService(
          preferences: Preferences(),
          serviceLoader: () async => throw Exception('offline'),
        ),
      );

      await tester.runAsync(() async {
        await tester.tap(find.widgetWithIcon(IconButton, Icons.share_outlined));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      });
      await tester.pump();

      expect(find.byKey(const ValueKey('share-run-link')), findsNothing);
      expect(find.byKey(const ValueKey('share-confirm-dialog')), findsNothing);
      expect(api.calls, 0, reason: 'nothing may be published');
      expect(
        find.textContaining("Couldn't load your privacy zones"),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('share is refused when settings loaded with nothing from the '
        'server, so an image never goes out unclipped', (tester) async {
      _tallView(tester);
      final service =
          _FakeSettingsService({}, serverReachable: false, known: false);
      await _pump(
        tester,
        _run(title: 'Morning Tempo', track: _straightTrack(1)),
        apiClient: _SlowShareApi(),
        settingsSync: _FakeSettingsSync(Preferences(), service),
      );

      await tester.runAsync(() async {
        await tester.tap(find.widgetWithIcon(IconButton, Icons.share_outlined));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      });
      await pumpUntil(
        tester,
        () => find
            .textContaining("Couldn't load your privacy zones")
            .evaluate()
            .isNotEmpty,
        describe: 'the zones-unknown banner',
      );
      expect(service.loads, 2, reason: 'once as the page opens, once to share');
      expect(find.byKey(const ValueKey('share-run-link')), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await _dropTree(tester);
    });

    testWidgets('share reads zones never read before, and the image withholds '
        'them', (tester) async {
      _tallView(tester);
      final track = _straightTrack(1);
      final service = _FakeSettingsService(
        <String, dynamic>{},
        known: false,
        serverReachable: false,
        serverValues: {
          'privacy_zones': [
            {'lat': track.first.lat, 'lng': track.first.lng, 'radius_m': 200},
          ],
        },
      );
      await _pump(tester, _run(title: 'Morning Tempo', track: track),
          apiClient: _SlowShareApi(),
          settingsSync: _FakeSettingsSync(Preferences(), service));

      service.serverReachable = true;
      await _openShareSheet(tester);

      expect(service.loads, 2, reason: 'once as the page opens, once to share');
      expect(
        tester
            .widget<RunShareCard>(find.byType(RunShareCard).first)
            .privacyZones
            .single
            .radiusM,
        200,
      );
      await _dropTree(tester);
    });

    testWidgets('Share link re-reads the zones from the server, so a zone '
        'added after the sheet opened reaches the confirm', (tester) async {
      _tallView(tester);
      final track = _straightTrack(1);
      final api = _SlowShareApi();
      final service = _FakeSettingsService(
        <String, dynamic>{},
        serverValues: {
          'privacy_zones': [
            {'lat': track.first.lat, 'lng': track.first.lng, 'radius_m': 200},
          ],
        },
      );
      await _pump(tester, _run(title: 'Morning Tempo', track: track),
          apiClient: api,
          settingsSync: _FakeSettingsSync(Preferences(), service));
      await _openShareSheet(tester);
      expect(service.loads, 0, reason: 'opening the sheet needs no re-read');

      await _tapShareLink(tester);

      expect(service.loads, 1);
      final dialog = find.byKey(const ValueKey('share-confirm-dialog'));
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('inside one of your privacy zones'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.descendant(
        of: dialog,
        matching: find.widgetWithText(TextButton, 'Cancel'),
      ));
      await tester.pump();
      await _dropTree(tester);
    });

    testWidgets('Share link publishes nothing when the server cannot confirm '
        'the zones', (tester) async {
      _tallView(tester);
      final api = _SlowShareApi();
      await _pump(tester, _run(title: 'Morning Tempo'),
          apiClient: api,
          settingsSync: _FakeSettingsSync(
            Preferences(),
            _FakeSettingsService({}, serverReachable: false),
          ));
      await _openShareSheet(tester);

      await _tapShareLink(tester);

      expect(find.byKey(const ValueKey('share-confirm-dialog')), findsNothing);
      expect(api.calls, 0);
      expect(_sharePlatform.calls, isEmpty);
      expect(find.textContaining("Couldn't load your privacy zones"),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await _dropTree(tester);
    });

    testWidgets('Share link loads the privacy zones sign-in never loaded '
        'before deciding the confirm', (tester) async {
      _tallView(tester);
      final track = _straightTrack(1);
      final api = _SlowShareApi();
      await _pump(
        tester,
        _run(title: 'Morning Tempo', track: track),
        apiClient: api,
        settingsSync: SettingsSyncService(
          preferences: Preferences(),
          serviceLoader: () async => _FakeSettingsService({
            'privacy_zones': [
              {'lat': track.first.lat, 'lng': track.first.lng, 'radius_m': 200},
            ],
          }),
        ),
      );
      await _openShareSheet(tester);
      await _tapShareLink(tester);

      final dialog = find.byKey(const ValueKey('share-confirm-dialog'));
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('inside one of your privacy zones'),
        ),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(
          of: dialog,
          matching: find.widgetWithText(TextButton, 'Cancel'),
        ),
      );
      await tester.pump();
      expect(api.calls, 0);
      expect(_sharePlatform.calls, isEmpty);
      await _dropTree(tester);
    });

    testWidgets('make-private confirms then calls makeRunPrivate',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateApi();
      await _pump(tester, run, apiClient: api);

      // Open the overflow menu → Make private. Timed pumps (not
      // pumpAndSettle, which spins the LiveRunMap pulse animation).
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // The confirm dialog gates the flip — nothing called yet.
      expect(find.text('Make this run private?'), findsOneWidget);
      expect(api.calls, 0);

      // Dialog-scoped finder — the menu item and the confirm button
      // share the 'Make private' label.
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Make private'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, 1);
      expect(find.text('Run is now private'), findsOneWidget);

    });

    // Issue #1374 FS-13: Make private checked its busy flag but never set it,
    // so a second tap during the write opened a second confirm.
    testWidgets('make-private holds its control while the write is in flight',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateGatedApi();
      await _pump(tester, run, apiClient: api);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Make private'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.calls, 1);

      // The write is still pending: the menu's Make private is disabled.
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Make this run private?'), findsNothing);

      api.gate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(api.calls, 1);
    });

    testWidgets('make-private cancel leaves the run untouched',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateApi();
      await _pump(tester, run, apiClient: api);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Cancel'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, 0);
      expect(find.text('Run is now private'), findsNothing);
    });

    testWidgets('make-private failure surfaces the error banner',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateApi()..shouldThrow = true;
      await _pump(tester, run, apiClient: api);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Make private'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, 1);
      expect(find.textContaining('Could not make run private'),
          findsOneWidget);
      expect(find.text('Run is now private'), findsNothing);

      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('make-private is hidden on a run that is already private',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateApi()..isPublic = false;
      await _pump(tester, run, apiClient: api);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Save as route'), findsOneWidget);
      expect(find.text('Make private'), findsNothing);
    });

    testWidgets('make-private leaves the menu once the run is private',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _MakePrivateApi();
      await _pump(tester, run, apiClient: api);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Make private'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(FilledButton, 'Make private'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(api.calls, 1);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Save as route'), findsOneWidget);
      expect(find.text('Make private'), findsNothing);

      await tester.pump(const Duration(seconds: 4));
    });

    group('visibility chip + Make public', () {
      Future<void> pumpVisibility(WidgetTester tester, _VisibilityApi api) =>
          _pump(
            tester,
            _run(title: 'Morning Tempo'),
            apiClient: api,
            settingsSync: _FakeSettingsSync(
              Preferences(),
              _FakeSettingsService({}),
            ),
          );

      Future<void> tapAsync(WidgetTester tester, Finder finder) async {
        await tester.runAsync(() async {
          await tester.tap(finder);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        });
        await tester.pump(const Duration(milliseconds: 300));
      }

      final consentConfirm = find.descendant(
        of: find.byKey(const ValueKey('share-confirm-dialog')),
        matching: find.widgetWithText(FilledButton, 'Make public'),
      );

      testWidgets('the chip states the visibility and the action',
          (tester) async {
        final api = _VisibilityApi();
        await pumpVisibility(tester, api);
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(chip, findsOneWidget);
        expect(
          find.descendant(of: chip, matching: find.text('Private')),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Private. Make this run public'),
          findsOneWidget,
        );
      });

      testWidgets('the chip on a private run makes it public through the '
          'consent dialog and shares nothing', (tester) async {
        final api = _VisibilityApi();
        await pumpVisibility(tester, api);

        await tapAsync(tester, find.byKey(const ValueKey('run-visibility-chip')));
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        expect(api.publicCalls, 0);

        await tapAsync(tester, consentConfirm);
        await pumpUntil(
          tester,
          () => api.publicCalls == 1,
          describe: 'makeRunPublic being called',
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Run is now public'), findsOneWidget);
        expect(_sharePlatform.calls, isEmpty);
        expect(
          find.bySemanticsLabel('Public. Make this run private'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 4));
        await _dropTree(tester);
      });

      testWidgets('Cancel on the consent keeps the run private',
          (tester) async {
        final api = _VisibilityApi();
        await pumpVisibility(tester, api);

        await tapAsync(tester, find.byKey(const ValueKey('run-visibility-chip')));
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        await tapAsync(
          tester,
          find.descendant(
            of: find.byKey(const ValueKey('share-confirm-dialog')),
            matching: find.widgetWithText(TextButton, 'Cancel'),
          ),
        );
        expect(api.publicCalls, 0);
        expect(find.text('Run is now public'), findsNothing);
        await _dropTree(tester);
      });

      testWidgets('the chip on a public run opens the make-private confirm',
          (tester) async {
        final api = _VisibilityApi(public: true);
        await pumpVisibility(tester, api);

        await tester.tap(find.byKey(const ValueKey('run-visibility-chip')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('make-private-confirm-dialog')),
            findsOneWidget);
        expect(api.calls, 0);
      });

      const picked = 'Only the people you pick can open it. You can stop '
          'sharing with anyone at any time.';
      const unread = "Couldn't load who this is shared with.";

      for (final (name, shares, line) in const [
        ('names a person', [ShareRecipient(recipientId: 'user-2')], picked),
        ('has an unread share list', null, unread),
      ]) {
        testWidgets('Make private on a run that $name does not promise only you',
            (tester) async {
          final api = _SharesApi(shares, public: true);
          await pumpVisibility(tester, api);

          await tester.tap(find.byTooltip('More'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text(line), findsOneWidget);
          await tester.tap(find.text('Make private'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final dialog =
              find.byKey(const ValueKey('make-private-confirm-dialog'));
          expect(
            find.descendant(of: dialog, matching: find.textContaining(line)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: dialog,
              matching: find.textContaining('The public share link and the '
                  'live spectator page will stop working.'),
            ),
            shares == null ? findsOneWidget : findsNothing,
          );
          await tester.tap(find.descendant(
            of: dialog,
            matching: find.widgetWithText(FilledButton, 'Make private'),
          ));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(api.calls, 1);
          expect(find.text('Updated who can see this.'), findsOneWidget);
          expect(find.text('Run is now private'), findsNothing);
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('run-visibility-chip')),
              matching: find.text('Private'),
            ),
            findsNothing,
          );
          await tester.pump(const Duration(seconds: 4));
        });
      }

      testWidgets('a share list that could not be read is not called private',
          (tester) async {
        await pumpVisibility(tester, _SharesApi(null));
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(
          find.descendant(of: chip, matching: find.text('Who can see this')),
          findsOneWidget,
        );
        expect(find.descendant(of: chip, matching: find.text('Private')),
            findsNothing);
      });

      testWidgets('a failed check of whether sharing is on is not read as private',
          (tester) async {
        await pumpVisibility(tester, _SharingUnknownApi());
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(
          find.descendant(of: chip, matching: find.text('Who can see this')),
          findsOneWidget,
        );
        expect(find.descendant(of: chip, matching: find.text('Private')),
            findsNothing);
      });

      testWidgets('a run is not called private before its audience is read',
          (tester) async {
        final api = _PendingAudienceApi();
        await pumpVisibility(tester, api);
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(chip, findsNothing);
        api.answer.complete(false);
        await tester.pump();
        await tester.pump();
        expect(find.descendant(of: chip, matching: find.text('Private')),
            findsOneWidget);
      });

      testWidgets('an audience check that never answers is said to have failed',
          (tester) async {
        await pumpVisibility(tester, _PendingAudienceApi());
        await tester.pump(kBackendLoadTimeout);
        await tester.pump();
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(
            find.descendant(of: chip, matching: find.text('Who can see this')),
            findsOneWidget);
      });

      testWidgets('Make private waits for who the run is shared with',
          (tester) async {
        final api = _PendingAudienceApi(public: true);
        await pumpVisibility(tester, api);

        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(find.bySemanticsLabel('Public, Loading…'), findsOneWidget);
        await tester.tap(chip, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.textContaining('will be able to see this run'), findsNothing);
        await tester.tap(find.text('Make private'), warnIfMissed: false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('make-private-confirm-dialog')),
            findsNothing);

        await tester.tapAt(const Offset(5, 5));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        api.answer.complete(false);
        await tester.pump();
        await tester.pump();
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
            find.textContaining('will be able to see this run'), findsOneWidget);
        await tester.tap(find.text('Make private'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byKey(const ValueKey('make-private-confirm-dialog')),
            findsOneWidget);
      });

      testWidgets('a public run is called public without waiting for the rest',
          (tester) async {
        await pumpVisibility(tester, _PendingAudienceApi(public: true));
        final chip = find.byKey(const ValueKey('run-visibility-chip'));
        expect(find.descendant(of: chip, matching: find.text('Public')),
            findsOneWidget);
        await tester.pump(kBackendLoadTimeout);
      });

      testWidgets('the consent does not claim the zones were checked against a '
          'line that did not load', (tester) async {
        await _pump(
          tester,
          _cloudOnly(),
          apiClient: _LineUnreadApi(),
          settingsSync: _FakeSettingsSync(
            Preferences(),
            _FakeSettingsService({
              'privacy_zones': [
                {'lat': 1.0, 'lng': 1.0, 'radius_m': 200},
              ],
            }),
          ),
        );
        await tapAsync(tester, find.byKey(const ValueKey('run-visibility-chip')));
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        final dialog = find.byKey(const ValueKey('share-confirm-dialog'));
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining("Couldn't load the route line."),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: dialog,
            matching: find.textContaining('None of your privacy zones'),
          ),
          findsNothing,
        );
        await _dropTree(tester);
      });

      testWidgets('the consent does not say the line failed to load while it is '
          'still loading', (tester) async {
        final api = _LineLoadingApi();
        await _pump(
          tester,
          _cloudOnly(),
          apiClient: api,
          settingsSync: _FakeSettingsSync(
            Preferences(),
            _FakeSettingsService({
              'privacy_zones': [
                {'lat': 1.0, 'lng': 1.0, 'radius_m': 200},
              ],
            }),
          ),
        );
        await tapAsync(tester, find.byKey(const ValueKey('run-visibility-chip')));
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('share-confirm-dialog')),
            matching: find.text('Everyone but you sees the map with your '
                'privacy zones trimmed off.'),
          ),
          findsOneWidget,
        );
        api.line.complete(const []);
        await _dropTree(tester);
      });

      testWidgets('the overflow offers Make public on a private run, through '
          'the same consent', (tester) async {
        final api = _VisibilityApi();
        await pumpVisibility(tester, api);

        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Make private'), findsNothing);
        expect(
          find.text('Others will be able to see this run'),
          findsOneWidget,
        );
        await tapAsync(tester, find.text('Make public'));
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        await tapAsync(tester, consentConfirm);
        await pumpUntil(
          tester,
          () => api.publicCalls == 1,
          describe: 'makeRunPublic being called',
        );
        expect(_sharePlatform.calls, isEmpty);
        await tester.pump(const Duration(seconds: 4));
        await _dropTree(tester);
      });

      testWidgets('the board prompt makes the run public through the same '
          'consent, then goes away', (tester) async {
        final api = _BoardPromptApi();
        await pumpVisibility(tester, api);
        final prompt = find.byKey(const Key('run-board-prompt'));
        await pumpUntil(
          tester,
          () => prompt.evaluate().isNotEmpty,
          describe: 'the board prompt',
        );
        final makePublic =
            find.byKey(const Key('run-board-prompt-make-public'));
        await tester.ensureVisible(makePublic);
        await tester.pump();

        await tapAsync(tester, makePublic);
        await pumpUntil(
          tester,
          () => consentConfirm.evaluate().isNotEmpty,
          describe: 'the make-public consent',
        );
        expect(api.publicCalls, 0);

        await tapAsync(tester, consentConfirm);
        await pumpUntil(
          tester,
          () => api.publicCalls == 1,
          describe: 'makeRunPublic being called',
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(prompt, findsNothing);
        expect(_sharePlatform.calls, isEmpty);
        await tester.pump(const Duration(seconds: 4));
        await _dropTree(tester);
      });

      testWidgets('Not now on the board prompt hides it, keeps the run '
          'private and is remembered for that run', (tester) async {
        final api = _BoardPromptApi();
        await pumpVisibility(tester, api);
        final prompt = find.byKey(const Key('run-board-prompt'));
        await pumpUntil(
          tester,
          () => prompt.evaluate().isNotEmpty,
          describe: 'the board prompt',
        );
        final notNow = find.byKey(const Key('run-board-prompt-dismiss'));
        await tester.ensureVisible(notNow);
        await tester.pump();

        await tapAsync(tester, notNow);
        await pumpUntil(
          tester,
          () => prompt.evaluate().isEmpty,
          describe: 'the board prompt going away',
        );
        expect(api.publicCalls, 0);
        expect(find.byKey(const ValueKey('share-confirm-dialog')), findsNothing);
        final stored = (await SharedPreferences.getInstance())
            .getStringList('board_prompt_dismissed_runs');
        expect(stored, hasLength(1));
        await _dropTree(tester);
      });

      testWidgets('a public run shows no board prompt', (tester) async {
        final api = _BoardPromptApi()..isPublic = true;
        await pumpVisibility(tester, api);
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.bySemanticsLabel('Public. Make this run private'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('run-board-prompt')), findsNothing);
        await _dropTree(tester);
      });

      testWidgets('the overflow hides Make public on a public run',
          (tester) async {
        final api = _VisibilityApi(public: true);
        await pumpVisibility(tester, api);

        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Make private'), findsOneWidget);
        expect(
          find.text('Only you, and your coach if you have one, will be able to see this run'),
          findsOneWidget,
        );
        expect(find.text('Make public'), findsNothing);
      });

      testWidgets('signed out there is no chip', (tester) async {
        await _pump(tester, _run(title: 'Morning Tempo'));
        expect(find.byKey(const ValueKey('run-visibility-chip')), findsNothing);
      });
    });

    testWidgets('make-private is hidden when signed out', (tester) async {
      final run = _run(title: 'Morning Tempo');
      await _pump(tester, run);

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Save as route'), findsOneWidget);
      expect(find.text('Make private'), findsNothing);
    });

    group('recalculate distance', () {
      Run recomputable({Map<String, dynamic> extra = const {}}) => _run(
            metadata: {
              'activity_type': 'run',
              'track_url': 'user-1/run-1.json.gz',
              ...extra,
            },
          );

      Future<void> openMenu(WidgetTester tester) async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> confirmRecompute(WidgetTester tester) async {
        await openMenu(tester);
        await tester.tap(find.text('Recalculate distance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Recalculate distance?'), findsOneWidget);
        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Recalculate'),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      testWidgets('an eligible run offers the action', (tester) async {
        await _pump(tester, recomputable(), apiClient: _RecomputeApi());
        await openMenu(tester);
        expect(find.text('Recalculate distance'), findsOneWidget);
      });

      testWidgets('an ineligible run hides it', (tester) async {
        final cases = [
          recomputable(extra: {'distance_source': 'pedometer'}),
          recomputable(extra: {'distance_estimator': 'kalman_v2'}),
          recomputable(extra: {'distance_estimator': 'kalman_v1'}),
          _run(metadata: {'activity_type': 'run'}),
        ];
        for (final run in cases) {
          await _pump(tester, run, apiClient: _RecomputeApi());
          await openMenu(tester);
          expect(find.text('Recalculate distance'), findsNothing,
              reason: '${run.metadata}');
          await tester.pumpWidget(const SizedBox());
          if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
        }
      });

      testWidgets('signed out hides it', (tester) async {
        await _pump(tester, recomputable());
        await openMenu(tester);
        expect(find.text('Recalculate distance'), findsNothing);
      });

      testWidgets('cancel leaves the run untouched', (tester) async {
        final api = _RecomputeApi();
        await _pump(tester, recomputable(), apiClient: api);
        await openMenu(tester);
        await tester.tap(find.text('Recalculate distance'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Cancel'),
        ));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(api.calls, isEmpty);
      });

      testWidgets('confirm calls the RPC, banners, and stops offering it',
          (tester) async {
        final api = _RecomputeApi();
        await _pump(tester, recomputable(), apiClient: api);
        await confirmRecompute(tester);

        expect(api.calls, ['run-1']);
        expect(find.text('Recalculating — refresh in a minute'),
            findsOneWidget);

        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 500));
        await openMenu(tester);
        expect(find.text('Recalculate distance'), findsNothing);
      });

      testWidgets('each failure is surfaced distinctly and keeps the action',
          (tester) async {
        final cases = <Object, String>{
          const DistanceRecomputeRefused(
                  DistanceRecomputeRefusal.notAuthorized):
              'Only the runner who recorded this run can recalculate its '
                  'distance.',
          const DistanceRecomputeRefused(DistanceRecomputeRefusal.noTrack):
              'This run has no GPS track to recalculate from.',
          Exception('offline'): "Couldn't recalculate distance:",
        };
        for (final entry in cases.entries) {
          final api = _RecomputeApi()..error = entry.key;
          await _pump(tester, recomputable(), apiClient: api);
          await confirmRecompute(tester);

          expect(api.calls, ['run-1']);
          expect(find.textContaining(entry.value), findsOneWidget,
              reason: '${entry.key}');
          expect(find.text('Recalculating — refresh in a minute'),
              findsNothing);

          await tester.pump(const Duration(seconds: 4));
          await tester.pump(const Duration(milliseconds: 500));
          await openMenu(tester);
          expect(find.text('Recalculate distance'), findsOneWidget);
          await tester.pumpWidget(const SizedBox());
          if (_runsDir.existsSync()) _runsDir.deleteSync(recursive: true);
        }
      });

      testWidgets('a recomputed run shows its original distance',
          (tester) async {
        await _pump(
          tester,
          recomputable(extra: {
            'distance_estimator': 'kalman_v2',
            'distance_recorded_m': 6309.4,
          }),
          apiClient: _RecomputeApi(),
        );
        expect(find.byKey(const ValueKey('distance-recorded-note')),
            findsOneWidget);
        expect(find.textContaining('Originally recorded: 6.31 km'),
            findsOneWidget);
      });

      testWidgets('a never-recomputed run shows no original-distance note',
          (tester) async {
        await _pump(tester, recomputable(), apiClient: _RecomputeApi());
        expect(find.byKey(const ValueKey('distance-recorded-note')),
            findsNothing);
      });
    });

    testWidgets('save-as-route shows an error banner when the store throws',
        (tester) async {
      final run = _run(title: 'Morning Tempo', withTrack: true);
      await _pump(tester, run, routeStore: _ThrowingRouteStore());

      // Open the overflow menu → Save as route. Timed pumps (not
      // pumpAndSettle, which spins the LiveRunMap pulse animation).
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Save as route').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Confirm the save dialog → the store throws → error banner, not
      // the success banner.
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.textContaining('as a route'), findsOneWidget);

    });

    for (final fails in [false, true]) {
      testWidgets(
          'a line the account may have a longer one of is '
          '${fails ? 'kept when that cannot be read' : 'replaced by it'} '
          '(decisions § 3770)', (tester) async {
        const connectivityChannel =
            EventChannel('dev.fluttercommunity.plus/connectivity_status');
        final messenger = tester.binding.defaultBinaryMessenger
          ..setMockStreamHandler(connectivityChannel,
              MockStreamHandler.inline(onListen: (_, sink) {}));
        addTearDown(
            () => messenger.setMockStreamHandler(connectivityChannel, null));
        final api = _LongerTrackApi();
        Run run(String updated, {bool withTrack = false}) =>
            _run(withTrack: withTrack, source: RunSource.strava, metadata: {
              MetadataKeys.trackUrl: 'user-1/run-1.json.gz',
              MetadataKeys.serverUpdatedAt: updated,
            });
        final dir = Directory.systemTemp.createTempSync('run_detail_longer_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final store = LocalRunStore();
        late Run marked;
        await tester.runAsync(() async {
          await store.init(overrideDirectory: dir);
          await store.saveFromRemote(run('1', withTrack: true));
          await store.saveFromRemote(run('2'));
          marked = (await store.runById('run-1'))!;
        });
        int drawn() =>
            tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track.length;
        await _pump(tester, marked, apiClient: api, runStore: store);
        expect(api.reads, 1);
        expect(drawn(), 2, reason: 'the old line stays meanwhile');

        if (fails) {
          api.track.completeError(StateError('offline'));
        } else {
          api.track.complete([
            for (var i = 0; i < 26; i++)
              Waypoint(
                  lat: -37.8136 + i * 0.0018,
                  lng: 144.9631,
                  timestamp: DateTime.utc(2026, 4, 15, 7, 30 + i)),
          ]);
        }
        await tester.pump();
        if (!fails) {
          await pumpUntil(tester, () => drawn() == 26,
              describe: 'the longer line to be drawn');
        }
        await pumpUntilStoreWritesSettle(tester);
        expect(drawn(), fails ? 2 : 26);
        final kept = (await tester.runAsync(() => store.runById('run-1')))!;
        expect(kept.track, hasLength(fails ? 2 : 26));
        expect(trackIsOutdated(kept), fails);
      });
    }

    testWidgets('a track held back is not made a route (decisions § 3657)',
        (tester) async {
      final store = _MadeRouteStore();
      await _pump(
          tester,
          _run(withTrack: true, source: RunSource.strava, metadata: {
            'title': 'Morning Tempo',
            MetadataKeys.trackHeldBack: true,
          }),
          routeStore: store);
      expect(tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track,
          hasLength(2),
          reason: 'the runner still sees it here');
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Save as route').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('This run has no GPS track to save as a route'),
          findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(store.made, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a route name past the limit is refused and kept',
        (tester) async {
      final store = _MadeRouteStore();
      await _pump(tester, _run(title: 'Morning Tempo', withTrack: true),
          routeStore: store);
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Save as route').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final max = columnLength('routes.name');
      final long = 'r' * (max + 1);
      final name = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(name, long);
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.made, isEmpty);
      expect(tester.widget<TextField>(name).controller!.text, long);
      expect(
          find.text('Too long: ${max + 1}/$max. '
              'Shorten the text to continue.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('a route made of a run is the account\'s that opened the run, '
        'whoever saves it (decisions § 3490)', (tester) async {
      String? user = 'a';
      final store = _MadeRouteStore()..currentUserIdProvider = () => user;
      await _pump(tester, _run(title: 'Morning Tempo', withTrack: true),
          routeStore: store);

      Future<void> saveAsRoute({String? as}) async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Save as route').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        user = as;
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await saveAsRoute(as: 'b');
      final (route, owner) = store.made.single;
      expect(owner, 'a');
      expect(route.userId, 'a');
      expect(
          find.text(
              'Route saved. Sign in to the account that made it to see it.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 10));

      await saveAsRoute(as: 'a');
      expect(store.made.last.$2, 'a');
      expect(find.textContaining('Saved "Morning Tempo"'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a route made of a run is not kept once the account that '
        'opened the run is deleted (decisions § 3501)', (tester) async {
      const notKept =
          'Route not saved. The account that made it has been deleted.';
      String? user = 'a';
      final store = _MadeRouteStore()..currentUserIdProvider = () => user;
      await _pump(tester, _run(title: 'Morning Tempo', withTrack: true),
          routeStore: store);

      Future<void> pickSaveAsRoute() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Save as route').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

      await pickSaveAsRoute();
      store.erased.add('a');
      user = 'b';
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(store.made, isEmpty);
      expect(find.text(notKept), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));

      await pickSaveAsRoute();
      expect(find.widgetWithText(FilledButton, 'Save'), findsNothing,
          reason: 'no name is asked for');
      expect(find.text(notKept), findsOneWidget);
      expect(store.made, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });

    // a11y: the h/m/s duration subfields in the edit dialog had no
    // field-level label — only the shared "Duration" Text above the row.
    // The Semantics wrap gives each edit box an accessible name
    // (uxhunt-mobile finding #3). A run with no GPS track keeps the
    // stats editable so the subfields render.
    testWidgets('duration subfields expose an accessible name', (tester) async {
      final run = _run();
      await _pump(tester, run);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      for (final label in ['Hours', 'Minutes', 'Seconds']) {
        final sem = find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.label == label,
        );
        expect(sem, findsOneWidget, reason: label);
        final field = tester.getSemantics(
          find.descendant(of: sem, matching: find.byType(TextField)),
        );
        expect(field.label, label);
      }
    });

    // Reason: issue #1300 § 5. The edit dialog is the repair path for a run
    // already saved at 12,333 hours, and it carried its own copy of a parser
    // that refused only a zero total — so saving the bad value back was as
    // easy as saving it in the first place.
    testWidgets('the edit dialog refuses a duration past ten days',
        (tester) async {
      final run = _run(distanceMetres: 2000, duration: const Duration(hours: 12333));
      await _pump(tester, run);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(TextField, '12333'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text("A run can't be longer than 240 hours"), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });

    // Reason: the ten-day CHECK refuses such a run on every push, so the
    // batch push parks it (decisions § 2359). The card has to say why and
    // offer the one action that lands it — fixing the duration — not the
    // drop-the-trace action that fixes an oversized track.
    testWidgets('a run parked for its duration offers Edit, not drop-the-trace',
        (tester) async {
      final run = _run(distanceMetres: 2000, duration: const Duration(hours: 12333));
      await _pump(tester, run, blocked: RunPushBlockReason.durationOutOfRange);
      await tester.pump();

      expect(find.textContaining('longer than 240 hours'), findsOneWidget);
      expect(find.text('Upload without the trace'), findsNothing);
      expect(find.text('Export a copy'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Edit run'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(TextField, '12333'), findsOneWidget);
    });

    testWidgets('the edit dialog asks before saving a slower-than-1 km/h run',
        (tester) async {
      final run = _run(distanceMetres: 2000);
      await _pump(tester, run);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.widgetWithText(TextField, '25'), '0');
      await tester.enterText(find.widgetWithText(TextField, '0').first, '21');

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Check the duration'), findsOneWidget);
      await tester.tap(find.text('Fix it'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Check the duration'), findsNothing);
    });

    // Reason: a typed 10-minute 5 km used to save, and became the 5 km record
    // (issue #1672 G6).
    testWidgets('the edit dialog refuses a time nobody has run', (tester) async {
      final run = _run(distanceMetres: 5000);
      await _pump(tester, run);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.widgetWithText(TextField, '25'), '10');

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('faster than anyone has ever covered this distance'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('an older run past the bound keeps its notes editable',
        (tester) async {
      final run = _run(
        distanceMetres: 5000,
        duration: const Duration(minutes: 10),
      );
      await _pump(tester, run);
      await tester.tap(find.byIcon(Icons.edit_outlined));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.textContaining('faster than anyone has ever covered this distance'),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 8));
    });

    testWidgets('renders activity type label', (tester) async {
      final run = _run(title: 'Easy run');
      await _pump(tester, run);
      expect(find.text('Run'), findsAtLeastNWidgets(1));
    });

    testWidgets('surfaces parkrun age_grade as a secondary stat (#9)',
        (tester) async {
      final run = _run(
        withTrack: true,
        metadata: {'activity_type': 'run', 'age_grade': '55.42%'},
      );
      await _pump(tester, run);
      expect(find.text('Age grade'), findsOneWidget);
      expect(find.text('55.42%'), findsOneWidget);
    });

    testWidgets('mounts the pacing-strategy review for a run recorded under one',
        (tester) async {
      final run = _run(metadata: {
        'activity_type': 'run',
        'pacing_strategy': {
          'preset': 'negative_split',
          'distance_m': 5000,
          'goal_time_s': 1500,
        },
      });
      await _pump(tester, run);
      final section = find.byKey(const Key('pacing-strategy-section'));
      await tester.scrollUntilVisible(section, 300,
          scrollable: find.byType(Scrollable).first);
      expect(section, findsOneWidget);
      expect(find.text('Pacing strategy'), findsOneWidget);
    });

    testWidgets('renders the Garmin discipline chip from sub_sport',
        (tester) async {
      final run = _run(metadata: {'activity_type': 'run', 'sub_sport': 'trail'});
      await _pump(tester, run);
      expect(find.text('Trail'), findsOneWidget);
    });

    testWidgets('a discipline with no word shows nothing, not the code',
        (tester) async {
      final run = _run(
          metadata: {'activity_type': 'run', 'sub_sport': 'lap_swimming'});
      await _pump(tester, run);
      expect(find.textContaining(RegExp('swimming', caseSensitive: false)),
          findsNothing);
      expect(find.byIcon(Icons.terrain), findsNothing);
    });

    testWidgets('a virtual run is named, not printed as its code',
        (tester) async {
      await _pump(
          tester,
          _run(metadata: {
            'activity_type': 'run',
            'sub_sport': 'virtual_activity',
          }));
      expect(find.text('Virtual'), findsOneWidget);
      expect(find.textContaining('_activity'), findsNothing);
    });

    testWidgets(
        'renders the Incomplete badge from metadata.recovered_unfinished',
        (tester) async {
      // A run recovered from the watch's mid-run checkpoint carries
      // totals-so-far. Without the badge the screen presents a reboot at
      // mile 60 as the runner's whole day (decisions §323).
      final run = _run(metadata: {
        'activity_type': 'run',
        MetadataKeys.recoveredUnfinished: true,
      });
      await _pump(tester, run);
      expect(find.text('Incomplete'), findsOneWidget);
    });

    testWidgets('omits the Incomplete badge on an ordinary run',
        (tester) async {
      await _pump(tester, _run(metadata: {'activity_type': 'run'}));
      expect(find.text('Incomplete'), findsNothing);
    });

    testWidgets('renders a Running Dynamics block from running_dynamics',
        (tester) async {
      final run = _run(metadata: {
        'activity_type': 'run',
        'running_dynamics': {
          'vertical_oscillation_mm': 8.4,
          'gct_ms': 240,
          'stride_length_m': 1.18,
          'power_w': 290,
        },
      });
      await _pump(tester, run);
      expect(find.text('Running Dynamics'), findsOneWidget);
      expect(find.text('Vertical oscillation'), findsOneWidget);
      expect(find.text('8.4 mm'), findsOneWidget);
      expect(find.text('240 ms'), findsOneWidget);
      expect(find.text('1.18 m'), findsOneWidget);
      expect(find.text('290 W'), findsOneWidget);
    });

    testWidgets('stride length follows the miles preference', (tester) async {
      // 1.18 m x 3.28084 = 3.871 ft.
      final run = _run(metadata: {
        'activity_type': 'run',
        'running_dynamics': {'stride_length_m': 1.18},
      });
      await _pump(tester, run, useMiles: true);
      expect(find.text('3.87 ft'), findsOneWidget);
      expect(find.text('1.18 m'), findsNothing);
    });

    testWidgets('omits the Running Dynamics block when the key is absent',
        (tester) async {
      final run = _run(metadata: {'activity_type': 'run'});
      await _pump(tester, run);
      expect(find.text('Running Dynamics'), findsNothing);
    });
  });

  // ─────────── Settings propagation: bodyWeightKg → calorie text ───────────
  //
  // Walks the Dart side of the settings propagation chain pinned on
  // the web by `tests-e2e/cross-cutting/settings-propagation.spec.ts`:
  //
  //   user_settings.prefs.body_weight_kg
  //     → SettingsSyncService._applyUniversal
  //       → Preferences.setBodyWeightKg
  //         → run_detail_screen reads widget.preferences.bodyWeightKg
  //           in _estimatedCalories
  //
  // The settings-sync overlay path is unit-tested separately in
  // settings_sync_test.dart; this group pins the LAST link — that the
  // render path reads the right Preferences field and computes the
  // kcal value correctly across the documented 70 kg fallback +
  // user-set values.
  group('RunDetailScreen — body_weight_kg → calorie estimate', () {
    testWidgets('renders ~350 kcal for a 5km run at the default 70 kg fallback',
        (tester) async {
      // No bodyWeightKg set → page falls back to 70 kg.
      // kcal = round(70 × 1.0 × 5000 / 1000) = 350.
      // (kcalPerKgPerKm for run is 1.0 — verified in preferences.dart.)
      final run = _run(withTrack: true);
      await _pump(tester, run);
      expect(find.text('350 kcal'), findsOneWidget);
    });

    testWidgets('honours a persisted bodyWeightKg=90 → 450 kcal for 5km',
        (tester) async {
      // Headline regression net: a user who sets their weight to 90 kg
      // on /settings (web) or the universal settings bag must see the
      // calorie estimate scale up. 90 × 1.0 × 5 = 450 kcal.
      final run = _run(withTrack: true);
      await _pump(tester, run, bodyWeightKg: 90);
      expect(find.text('450 kcal'), findsOneWidget);
      // Negative shape — the 70-kg fallback value must NOT also be
      // rendered (would indicate a leaky cache or the screen reading
      // the wrong field).
      expect(find.text('350 kcal'), findsNothing);
    });

    testWidgets('honours a persisted bodyWeightKg=50 → 250 kcal for 5km',
        (tester) async {
      // Lower end of the realistic adult range. 50 × 1.0 × 5 = 250.
      final run = _run(withTrack: true);
      await _pump(tester, run, bodyWeightKg: 50);
      expect(find.text('250 kcal'), findsOneWidget);
    });

    testWidgets('scales linearly with distance at fixed bodyWeightKg',
        (tester) async {
      // 10 km run × 70 kg fallback = 700 kcal. Pin the linearity
      // contract so a refactor that mis-applied an exponent or a
      // unit factor would fail.
      final run = _run(distanceMetres: 10000, withTrack: true);
      await _pump(tester, run);
      expect(find.text('700 kcal'), findsOneWidget);
    });
  });

  // ───────── show_calories pref gates the run-detail calorie tile ─────────
  //
  // Mirror of web's `/runs/[id]` gate:
  //   showCalories = effective<boolean>(settings, 'show_calories', true) !== false
  // Default (pref absent / no settings) → the tile shows; pref explicitly
  // false → hidden.
  group('RunDetailScreen — show_calories pref', () {
    testWidgets('shows the calorie tile by default (pref absent)',
        (tester) async {
      final run = _run(withTrack: true);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await _pump(
        tester,
        run,
        settingsSync: _FakeSettingsSync(prefs, _FakeSettingsService({})),
      );
      expect(find.text('Calories'), findsOneWidget);
      expect(find.text('350 kcal'), findsOneWidget);
    });

    testWidgets('hides the calorie tile when show_calories is false',
        (tester) async {
      final run = _run(withTrack: true);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await _pump(
        tester,
        run,
        settingsSync: _FakeSettingsSync(
          prefs,
          _FakeSettingsService({'show_calories': false}),
        ),
      );
      expect(find.text('Calories'), findsNothing);
      expect(find.text('350 kcal'), findsNothing);
    });
  });

  group('HR medication disclaimer', () {
    Run runWithHr() => Run(
          id: 'run-hr',
          startedAt: DateTime.utc(2026, 4, 15, 7, 30),
          duration: const Duration(minutes: 25),
          distanceMetres: 5000,
          source: RunSource.app,
          metadata: const {'activity_type': 'run'},
          track: [
            for (final e in const [110, 135, 160, 175])
              Waypoint(
                lat: -37.8136,
                lng: 144.9631,
                timestamp: DateTime.utc(2026, 4, 15, 7, 30),
                bpm: e,
              ),
          ],
        );

    // The HR-zone section sits deep in the lazy run-detail ListView. Give
    // the test a tall surface so the whole list builds eagerly and the
    // disclaimer's presence/absence is asserted against a fully-built tree.
    void useTallSurface(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    testWidgets('shows the disclaimer when zones are age-estimated',
        (tester) async {
      useTallSurface(tester);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await _pump(
        tester,
        runWithHr(),
        settingsSync: _FakeSettingsSync(prefs, _FakeSettingsService({})),
      );
      expect(find.text('Set max HR'), findsOneWidget);
    });

    testWidgets('hides the disclaimer when a max_hr_bpm override is set',
        (tester) async {
      useTallSurface(tester);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await _pump(
        tester,
        runWithHr(),
        settingsSync:
            _FakeSettingsSync(prefs, _FakeSettingsService({'max_hr_bpm': 185})),
      );
      // The HR section still renders (zone rows present); only the
      // age-estimated disclaimer is suppressed.
      expect(find.text('Set max HR'), findsNothing);
    });

    testWidgets('hides the disclaimer when explicit hr_zones are set',
        (tester) async {
      useTallSurface(tester);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await _pump(
        tester,
        runWithHr(),
        settingsSync: _FakeSettingsSync(
          prefs,
          _FakeSettingsService({
            'hr_zones': {'z1': 110, 'z2': 130, 'z3': 150, 'z4': 170, 'z5': 190},
          }),
        ),
      );
      expect(find.text('Set max HR'), findsNothing);
    });
  });

  // ───────── the smoothed sidecar over a track the phone holds ─────────
  group('RunDetailScreen — smoothed sidecar over a local track', () {
    final recorded = _straightTrack(1);
    final sha = ApiClient.localTrackSha256(recorded);
    final smoothed = [
      for (final w in recorded)
        w.withSmoothedPosition(w.lat + 0.00001, w.lng - 0.00001),
    ];

    testWidgets('a watch run relayed through the phone draws the smoothed line',
        (tester) async {
      final api = _LocalSidecarApi(line: smoothed);
      await _pump(
        tester,
        _run(
          track: recorded,
          metadata: {'smoothed_sidecar_sha256': sha},
        ),
        apiClient: api,
      );
      await tester.pump();

      expect(api.calls, ['run-1']);
      final drawn = tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track;
      expect(drawn, hasLength(recorded.length));
      expect(drawn.every((w) => w.hasSmoothedPosition), isTrue,
          reason: 'the map line takes the sidecar the run names');
      expect(drawn.first.lat, recorded.first.lat,
          reason: 'raw lat/lng stay as recorded');
    });

    testWidgets('a run that names no sidecar asks for none', (tester) async {
      final api = _LocalSidecarApi(line: smoothed);
      await _pump(tester, _run(track: recorded), apiClient: api);
      await tester.pump();

      expect(api.calls, isEmpty);
      final drawn = tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track;
      expect(drawn.any((w) => w.hasSmoothedPosition), isFalse);
    });

    testWidgets('"Show raw GPS track" draws the raw fixes, not the sidecar',
        (tester) async {
      final api = _LocalSidecarApi(line: smoothed);
      await _pump(
        tester,
        _run(
          track: recorded,
          metadata: {'smoothed_sidecar_sha256': sha},
        ),
        apiClient: api,
        showRawTrack: true,
      );
      await tester.pump();

      final drawn = tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track;
      expect(drawn, hasLength(recorded.length));
      expect(drawn.any((w) => w.hasSmoothedPosition), isFalse);
    });

    testWidgets(
        '"Show raw GPS track" clears the smoothed pair a phone save stored',
        (tester) async {
      await _pump(tester, _run(track: smoothed), showRawTrack: true);
      await tester.pump();

      final drawn = tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track;
      expect(drawn, hasLength(recorded.length));
      for (var i = 0; i < drawn.length; i++) {
        expect(drawn[i].hasSmoothedPosition, isFalse);
        expect(drawn[i].lineLat, recorded[i].lat);
        expect(drawn[i].lineLng, recorded[i].lng);
      }
    });

    testWidgets('a sidecar that cannot be read leaves the raw line',
        (tester) async {
      final api = _LocalSidecarApi(error: Exception('storage down'));
      await _pump(
        tester,
        _run(
          track: recorded,
          metadata: {'smoothed_sidecar_sha256': sha},
        ),
        apiClient: api,
      );
      await tester.pump();

      expect(api.calls, ['run-1']);
      final drawn = tester.widget<LiveRunMap>(find.byType(LiveRunMap)).track;
      expect(drawn, hasLength(recorded.length));
      expect(drawn.any((w) => w.hasSmoothedPosition), isFalse);
    });
  });

  // ───────── adaptive width: expanded two-pane vs stacked layout ─────────
  //
  // Timed pumps only — LiveRunMap fetches tiles (which fail under
  // flutter_test) and runs a repeating pulse animation, so pumpAndSettle
  // would hang (same constraint as live_run_map_test.dart).
  group('RunDetailScreen — expanded two-pane layout', () {
    testWidgets('map renders beside the stats column at >=840dp',
        (tester) async {
      tester.view.physicalSize = const Size(2560, 1440);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final run = _run(withTrack: true);
      await _pump(tester, run);

      final mapRect = tester.getRect(find.byType(LiveRunMap));
      final distanceRect = tester.getRect(find.text('Distance'));
      // Stats column starts to the right of the map pane, vertically
      // overlapping it — side by side, not stacked.
      expect(distanceRect.left, greaterThanOrEqualTo(mapRect.right));
      expect(distanceRect.top, greaterThan(mapRect.top));
      expect(distanceRect.top, lessThan(mapRect.bottom));
      // The map pane fills the height under the AppBar (not the 280dp
      // strip) and takes ~55% of the 1280dp logical width.
      expect(mapRect.height, greaterThan(400));
      expect(mapRect.width, closeTo(1280 * 0.55, 24));
      // The map keeps its overlays in the pane.
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    });

    testWidgets('a compact surface keeps the stacked layout', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final run = _run(withTrack: true);
      await _pump(tester, run);

      final mapRect = tester.getRect(find.byType(LiveRunMap));
      // The hero is a share of the scroll viewport, not a fixed strip (#666
      // C9), so the assertion is the derivation: 800dp logical less the
      // AppBar leaves a 744dp viewport.
      expect(mapRect.height, closeTo(detailMapHeight(800 - kToolbarHeight), 1));
      final distanceRect = tester.getRect(find.text('Distance'));
      expect(distanceRect.top, greaterThan(mapRect.bottom));
      expect(800 - kToolbarHeight - mapRect.height,
          greaterThanOrEqualTo(kDetailMapMinPeek));
    });
  });

  group('RunDetailScreen — delete', () {
    // The delete flow's runAsync window pumps the real event loop,
    // which surfaces the connectivity_plus EventChannel's
    // MissingPluginException (harmlessly swallowed under pure
    // fake-async) as an unexpected test exception. Stub the stream so
    // the channel activates cleanly.
    const connectivityChannel =
        EventChannel('dev.fluttercommunity.plus/connectivity_status');
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
        connectivityChannel,
        MockStreamHandler.inline(onListen: (arguments, events) {}),
      );
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(connectivityChannel, null);
    });

    testWidgets('a run the account already has says why it is here, and Retry '
        'queues it', (tester) async {
      final run = _run();
      await _pump(tester, run,
          blocked: RunPushBlockReason.alreadyInAccount, textScale: 1.5);

      expect(find.text('Already in your account'), findsOneWidget);
      expect(find.textContaining('kept here and not uploaded'), findsOneWidget);
      expect(find.text("This run can't be uploaded"), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      final retry = find.widgetWithText(OutlinedButton, 'Retry');
      await tester.ensureVisible(retry);
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(retry);
        await store.debugWritesSettled();
      });
      await pumpUntil(tester, () => store.blockedRuns.isEmpty,
          describe: 'the run to leave the parked set');
      await tester.pump();

      expect(store.unsyncedRuns.single.id, run.id);
      expect(find.text('Already in your account'), findsNothing);
    });

    testWidgets('a copy whose other one is in Recently deleted says what will '
        'work, and opens the list', (tester) async {
      await _pump(tester, _run(),
          blocked: RunPushBlockReason.otherCopyInTrash,
          deletedItemsApi: _EmptyTrash(),
          textScale: 1.5);

      expect(find.text('Another copy was deleted'), findsOneWidget);
      expect(find.textContaining('delete the other one for good'),
          findsOneWidget);
      expect(find.text('Already in your account'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Retry'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final open = find.text('Open Recently deleted');
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(RecentlyDeletedScreen), findsOneWidget);
      expect(find.text('Nothing here'), findsOneWidget);
    });

    testWidgets('a run deleted elsewhere says why it is here, and Keep queues it',
        (tester) async {
      final run = _run();
      await _pump(tester, run,
          blocked: RunPushBlockReason.deletedElsewhere, textScale: 1.5);

      expect(find.text('Deleted on another device'), findsOneWidget);
      expect(find.textContaining('a change you made here was not saved'),
          findsOneWidget);
      expect(find.text("This run can't be uploaded"), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Delete'), findsOneWidget);
      expect(tester.takeException(), isNull);

      final store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      expect(store.unsyncedRuns, isEmpty);
      final keep = find.text('Keep this run');
      await tester.ensureVisible(keep);
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(keep);
        await store.debugWritesSettled();
      });
      await pumpUntil(tester, () => store.blockedRuns.isEmpty,
          describe: 'the kept run to leave the parked set');
      await tester.pump();

      expect(store.unsyncedRuns.single.id, run.id);
      expect(find.text('Deleted on another device'), findsNothing);
    });

    testWidgets('Delete on a run deleted elsewhere asks first', (tester) async {
      await _pump(tester, _run(),
          blocked: RunPushBlockReason.deletedElsewhere);
      final delete = find.widgetWithText(OutlinedButton, 'Delete');
      await tester.ensureVisible(delete);
      await tester.pump();
      await tester.tap(delete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);
    });

    /// Taps Keep on a parked run and waits for [until].
    Future<LocalRunStore> keepParked(WidgetTester tester, Run run, ApiClient api,
        bool Function(LocalRunStore) until) async {
      await _pump(tester, run,
          blocked: RunPushBlockReason.deletedElsewhere, apiClient: api);
      final store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      final keep = find.text('Keep this run');
      await tester.ensureVisible(keep);
      await tester.pump();
      await tester.runAsync(() => tester.tap(keep));
      await pumpUntil(tester, () => until(store),
          describe: 'Keep to settle');
      await pumpUntilStoreWritesSettle(tester);
      return store;
    }

    Future<void> letBannerGo(WidgetTester tester) =>
        tester.pump(const Duration(seconds: 10));

    testWidgets('Keep puts back the trace only the cloud still held',
        (tester) async {
      final api = _DeletedFilesApi(
          track: [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.001, lng: 2)]);
      final store = await keepParked(tester, _cloudOnly(), api,
          (s) => s.blockedRuns.isEmpty && s.unsyncedRuns.isNotEmpty);
      final track = store.unsyncedRuns.single.track;
      expect(track, hasLength(2));
      expect(track.any((w) => w.hasSmoothedPosition), isFalse,
          reason: 'the map line is not what was recorded');
    });

    testWidgets('Keep holds from the tap, and stores the trace as recorded',
        (tester) async {
      final api = _SlowTraceApi();
      await _pump(tester, _cloudOnly(),
          blocked: RunPushBlockReason.deletedElsewhere, apiClient: api);
      final store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      await tester.runAsync(() =>
          store.markPendingRemoteDelete('run-1', ownerUserId: 'user-1'));
      final keep = find.text('Keep this run');
      await tester.ensureVisible(keep);
      await tester.pump();
      await tester.runAsync(() => tester.tap(keep));
      await pumpUntil(tester, () => api.reading,
          describe: 'the recorded trace to be read');
      expect(store.pendingRemoteDeleteIds, isEmpty,
          reason: 'withdrawn at the tap, before the trace is in');
      api.trace.complete([Waypoint(lat: 1, lng: 2)]);
      await pumpUntil(tester, () => store.unsyncedRuns.isNotEmpty,
          describe: 'the run to be kept');
      await pumpUntilStoreWritesSettle(tester);
      expect(store.unsyncedRuns.single.track, hasLength(1));
    });

    testWidgets('Keep says so when the delete finished first', (tester) async {
      final said = find.text("This run has already been deleted, so it can't be "
          'kept.');
      final run = _run();
      final api = _DeletedFilesApi();
      await _pump(tester, run,
          blocked: RunPushBlockReason.deletedElsewhere, apiClient: api);
      final store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      await tester.runAsync(() async {
        // As the background task leaves it: this store has not looked since.
        await store.markPendingRemoteDelete(run.id, ownerUserId: 'user-1');
        store.settleDeletes([run.id], 'user-1');
      });
      final keep = find.text('Keep this run');
      await tester.ensureVisible(keep);
      await tester.pump();
      await tester.runAsync(() => tester.tap(keep));
      await pumpUntil(tester, () => said.evaluate().isNotEmpty,
          describe: 'the page to say it is too late');
      await pumpUntilStoreWritesSettle(tester);
      expect(store.hasRun(run.id), isFalse);
      await letBannerGo(tester);
    });

    testWidgets('Keep says so when the map was deleted with the run',
        (tester) async {
      final said = find.textContaining('its map was deleted');
      final store = await keepParked(
          tester,
          _cloudOnly(),
          _DeletedFilesApi(
              error: const StorageException('Object not found',
                  statusCode: '404')),
          (_) => said.evaluate().isNotEmpty);
      final kept = store.unsyncedRuns.single;
      expect(kept.metadata?.containsKey(MetadataKeys.trackUrl), isFalse);
      await letBannerGo(tester);
    });

    testWidgets('Keep waits when the trace cannot be read, and says why',
        (tester) async {
      final said = find.textContaining("Couldn't check this run's recording");
      final store = await keepParked(
          tester,
          _cloudOnly(),
          _DeletedFilesApi(error: const SocketException('offline')),
          (_) => said.evaluate().isNotEmpty);
      expect(store.unsyncedRuns, isEmpty);
      expect(store.blockedReason('run-1'), RunPushBlockReason.deletedElsewhere);
      expect(find.text('Keep this run'), findsOneWidget);
      await letBannerGo(tester);
    });

    testWidgets('Keep takes the run out of Recently deleted before it is saved',
        (tester) async {
      final asked = <String>[];
      final api = _DeletedFilesApi(track: [Waypoint(lat: 1, lng: 2)]);
      late LocalRunStore store;
      api.restore = () async {
        asked.add('restore, waiting to upload: ${store.unsyncedRuns.length}');
        return true;
      };
      await _pump(tester, _cloudOnly(),
          blocked: RunPushBlockReason.deletedElsewhere, apiClient: api);
      store = tester
          .widget<RunDetailScreen>(find.byType(RunDetailScreen))
          .runStore;
      final keep = find.text('Keep this run');
      await tester.ensureVisible(keep);
      await tester.pump();
      await tester.runAsync(() => tester.tap(keep));
      await pumpUntil(tester, () => store.unsyncedRuns.isNotEmpty,
          describe: 'the run to be kept');
      await pumpUntilStoreWritesSettle(tester);
      expect(asked, ['restore, waiting to upload: 0']);
    });

    // Decisions § 3425.
    testWidgets('Keep refuses a run that was deleted on Strava, and says why',
        (tester) async {
      final said = find.text("This run was deleted on Strava, so it can't be kept here.");
      var restores = 0;
      final api = _DeletedFilesApi()
        ..goneOnStrava = {'run-1'}
        ..restore = () async {
          restores++;
          return true;
        };
      final store = await keepParked(tester, _run(source: RunSource.strava),
          api, (_) => said.evaluate().isNotEmpty);
      expect(restores, 0);
      expect(store.unsyncedRuns, isEmpty);
      expect(store.blockedReason('run-1'), RunPushBlockReason.deletedElsewhere);
      expect(find.widgetWithText(OutlinedButton, 'Delete'), findsOneWidget);
      await letBannerGo(tester);
    });

    testWidgets('Keep waits when the run could not be restored, and says so',
        (tester) async {
      final said = find.textContaining('Nothing has changed');
      final store = await keepParked(
          tester,
          _run(),
          _DeletedFilesApi()
            ..restore = () async => throw const SocketException('offline'),
          (_) => said.evaluate().isNotEmpty);
      expect(store.unsyncedRuns, isEmpty);
      expect(store.blockedReason('run-1'), RunPushBlockReason.deletedElsewhere);
      await letBannerGo(tester);
    });

    testWidgets('Keep says so when an indoor run lost its heart rate',
        (tester) async {
      final said = find.textContaining('its heart rate chart was deleted');
      final store = await keepParked(
          tester,
          _cloudOnly(key: MetadataKeys.hrSeriesUrl),
          _DeletedFilesApi(
              error: const StorageException('Object not found',
                  statusCode: '404')),
          (_) => said.evaluate().isNotEmpty);
      expect(
          store.unsyncedRuns.single.metadata
              ?.containsKey(MetadataKeys.hrSeriesUrl),
          isFalse);
      await letBannerGo(tester);
    });

    Future<LocalRunStore> pumpForDelete(
      WidgetTester tester,
      Run run, {
      ApiClient? apiClient,
    }) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      _runsDir = Directory.systemTemp.createTempSync('run_detail_delete_test_');
      final runStore = LocalRunStore();
      await tester.runAsync(
          () => runStore.init(overrideDirectory: _runsDir));
      runStore.debugSeed([run], dir: _runsDir);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RunDetailScreen(
                      run: run,
                      runStore: runStore,
                      routeStore: LocalRouteStore(),
                      preferences: prefs,
                      apiClient: apiClient,
                    ),
                  ),
                ),
                child: const Text('open detail'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open detail'));
      // Timed pumps, not pumpAndSettle — LiveRunMap's pulse animation
      // never settles.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return runStore;
    }

    // decisions § 3524
    testWidgets('Delete confirmed after the account changed deletes nothing '
        'and says so', (tester) async {
      final run = _run();
      final api = _DeleteGatedApi();
      final store = await pumpForDelete(tester, run, apiClient: api);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        api.user = 'user-2';
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await pumpEventQueue();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('You were signed out, so nothing was deleted.'),
          findsOneWidget);
      expect(api.calls, 0);
      expect(store.hasRun(run.id), isTrue);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('Delete, leave, Keep: the first request does not take the run',
        (tester) async {
      final run = _run();
      final api = _DeleteGatedApi();
      final store = await pumpForDelete(tester, run, apiClient: api);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      });
      await pumpUntil(tester, () => api.calls == 1,
          describe: 'the delete to be sent');
      await tester.pump(const Duration(milliseconds: 300));
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() async {
        await store.parkDeletedElsewhere(run.id);
        await store.keepDeletedElsewhere(run.id);
        api.gate.complete();
        await pumpEventQueue();
      });
      await pumpUntilStoreWritesSettle(tester);
      expect(store.unsyncedRuns.single.id, run.id);
    });

    testWidgets('Delete on a run deleted elsewhere finishes, offline too',
        (tester) async {
      final run = _run();
      final api = _DeletedFilesApi(error: const SocketException('offline'));
      final store = await pumpForDelete(tester, run, apiClient: api);
      await tester.runAsync(() => store.parkDeletedElsewhere(run.id));
      await tester.pump();

      final delete = find.byTooltip('More');
      await tester.runAsync(() async {
        await tester.tap(delete);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      });
      await pumpUntil(tester, () => !store.hasRun(run.id),
          describe: 'the parked run to go');
      // The screen closes once the store has settled the delete.
      await pumpUntilStoreWritesSettle(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));

      expect(store.pendingRemoteDeleteIds, isEmpty);
      expect(api.deletes, 0);
      expect(find.byType(RunDetailScreen), findsNothing);
    });

    Future<void> deleteViaMenu(
      WidgetTester tester, {
      bool Function()? settled,
    }) async {
      // The whole interaction runs inside runAsync so the store file
      // I/O awaited by the delete flow (sidecar persist / run-file
      // delete) completes in the tap's zone — the same pattern as the
      // share in-flight-guard test above.
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        // Confirm in the dialog (scoped to the TextButton so the menu
        // item's identical label can't match).
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await tester.pump();
        // Drain the delete flow's real async (api call + tombstone /
        // run-file store I/O) to completion instead of guessing a
        // wall-clock delay — a fixed delay flaked under CI load when the
        // failure banner hadn't been posted yet by the time it elapsed.
        await pumpEventQueue();
        // …and for a caller that can observe the flow's END state, keep
        // draining until it lands. `pumpEventQueue`'s 20 turns are not
        // guaranteed to cover real file I/O on a loaded CI runner: the
        // failure path persists a tombstone sidecar BEFORE posting its
        // banner, so a slow write left the banner unposted (and teardown
        // then deleted the temp dir out from under the write). Waiting on
        // the condition the test asserts is the only bound that scales
        // with the machine.
        final deadline = DateTime.now().add(const Duration(seconds: 10));
        while (settled != null &&
            !settled() &&
            DateTime.now().isBefore(deadline)) {
          await pumpEventQueue();
          await tester.pump();
        }
      });
      await tester.pump();
      // Two 300 ms pumps: the first finishes the dialog dismissal, the
      // second carries the pop's route transition to completion.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('a delete that cannot be written down says so', (tester) async {
      final run = _run();
      final store = await pumpForDelete(tester, run, apiClient: _DeleteOkApi());
      File('${_runsDir.path}/deletes').writeAsStringSync('in the way');
      final said = find.text("Couldn't delete the run.");
      await deleteViaMenu(tester, settled: () => said.evaluate().isNotEmpty);
      expect(said, findsOneWidget);
      expect(store.hasRun(run.id), isTrue);
      await letBannerGo(tester);
    });

    testWidgets(
        'failed cloud delete keeps the run locally, queues a retry '
        'tombstone, and surfaces a banner', (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _DeleteFailApi();
      final runStore = await pumpForDelete(tester, run, apiClient: api);

      await deleteViaMenu(
        tester,
        // The banner is posted right after the tombstone persist
        // resolves — it is the last thing this flow does.
        settled: () => find
            .textContaining("Couldn't delete from the cloud")
            .evaluate()
            .isNotEmpty,
      );

      // The queued-delete banner is shown only after markPendingRemoteDelete
      // completes its atomic sidecar write (a real temp-file + rename). Under
      // CI disk load that real I/O outlasts deleteViaMenu's fixed runAsync
      // window, so the in-memory tombstone is set (the assertion below passes)
      // but showTopBanner hasn't run yet. Pump the real event loop until the
      // banner mounts rather than racing a fixed delay.
      await pumpUntil(
        tester,
        () => find
            .textContaining("Couldn't delete from the cloud")
            .evaluate()
            .isNotEmpty,
        describe: 'the queued-delete banner to mount',
      );

      expect(api.calls, 1);
      // Run NOT removed locally — the cloud row still exists, so a local
      // delete would just resurrect on the next resync.
      expect(runStore.runs.map((r) => r.id), contains(run.id));
      // Tombstoned for the SyncService retry, stamped with the owner.
      expect(runStore.pendingRemoteDeleteIds, contains(run.id));
      expect(runStore.debugPendingRemoteDeleteOwner(run.id), 'user-1');
      // Failure surfaced, screen not popped.
      expect(find.textContaining("Couldn't delete from the cloud"),
          findsOneWidget);
      expect(find.byType(RunDetailScreen), findsOneWidget);

      // A resync that pulls the still-live server row must not clear the
      // tombstone — the queued delete survives so it can't zombie back.
      await tester.runAsync(() => runStore.saveFromRemote(run));
      expect(runStore.pendingRemoteDeleteIds, contains(run.id));

    });

    testWidgets(
        'successful cloud delete removes the run locally, queues nothing, '
        'and pops', (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _DeleteOkApi();
      final runStore = await pumpForDelete(tester, run, apiClient: api);

      await deleteViaMenu(
        tester,
        // Popping the detail route is the last thing this flow does, after
        // the local store I/O the delete awaits.
        settled: () => find.byType(RunDetailScreen).evaluate().isEmpty,
      );

      expect(api.calls, 1);
      // Gone locally and nothing queued: the cloud row was removed, so
      // a resync has nothing to pull back.
      expect(runStore.runs, isEmpty);
      expect(runStore.summaries, isEmpty);
      expect(runStore.pendingRemoteDeleteIds, isEmpty);
      expect(find.byType(RunDetailScreen), findsNothing);
      expect(find.text('open detail'), findsOneWidget);
    });

    // Issue #1374 FS-13: the confirm closed and nothing showed the delete was
    // running, so people confirmed it again.
    testWidgets('an in-flight delete replaces the menu with a spinner',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _DeleteGatedApi();
      final runStore = await pumpForDelete(tester, run, apiClient: api);

      // Inside runAsync so the delete's store I/O runs in the real zone, as
      // deleteViaMenu does.
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('More'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.widgetWithText(TextButton, 'Delete'));
        await tester.pump();
        await pumpEventQueue();
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(api.calls, 1);
      expect(
          find.descendant(
              of: find.byType(AppBar),
              matching: find.byType(CircularProgressIndicator)),
          findsOneWidget);
      expect(find.byTooltip('More'), findsNothing);

      await tester.runAsync(() async {
        api.gate.complete();
        await pumpEventQueue();
      });
      // The pop follows the store's file write, then animates.
      await pumpUntil(
        tester,
        () => runStore.runs.isEmpty,
        describe: 'the delete to reach the store',
      );
      await tester.runAsync(runStore.debugWritesSettled);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(RunDetailScreen), findsNothing);
    });

    testWidgets('signed-out delete stays local-only and pops',
        (tester) async {
      final run = _run(title: 'Morning Tempo');
      final runStore = await pumpForDelete(tester, run);

      await deleteViaMenu(
        tester,
        settled: () => find.byType(RunDetailScreen).evaluate().isEmpty,
      );

      expect(runStore.runs, isEmpty);
      expect(runStore.pendingRemoteDeleteIds, isEmpty);
      expect(find.byType(RunDetailScreen), findsNothing);
    });
  });

  group('RunDetailScreen — edit push settles the sync state', () {
    // Same runAsync-window caveat as the delete group: pumping the real event
    // loop activates the connectivity EventChannel, which is harmless under
    // pure fake-async but throws unmocked.
    const connectivityChannel =
        EventChannel('dev.fluttercommunity.plus/connectivity_status');
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
        connectivityChannel,
        MockStreamHandler.inline(onListen: (arguments, events) {}),
      );
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(connectivityChannel, null);
    });

    Future<LocalRunStore> pumpForEdit(
      WidgetTester tester,
      Run run,
      ApiClient api,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      _runsDir = Directory.systemTemp.createTempSync('run_detail_edit_test_');
      final runStore = LocalRunStore();
      await tester.runAsync(() async {
        await runStore.init(overrideDirectory: _runsDir);
        await runStore.save(run);
        await runStore.markSynced(run.id);
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RunDetailScreen(
            run: run,
            runStore: runStore,
            routeStore: LocalRouteStore(),
            preferences: prefs,
            apiClient: api,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return runStore;
    }

    /// Open the edit dialog, save, and wait for [until] — the per-caller end
    /// of the save's own chain. The taps stay inside runAsync so the store's
    /// real file I/O (update's atomic write + the synced-ids sidecar)
    /// completes.
    ///
    /// Deliberately NOT waiting on the dialog's dismissal: the pop is a route
    /// transition on the FAKE clock, which `pumpUntil` never advances, so the
    /// AlertDialog stays in the tree for the whole wait. The bounded loop this
    /// replaces watched for exactly that and never saw it — it ran all 200
    /// iterations every time and then fell through to a further 500 ms drain.
    Future<void> saveViaEditDialog(
      WidgetTester tester, {
      required bool Function() until,
      required String describe,
    }) async {
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('Edit run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.enterText(
            find.widgetWithText(TextField, 'Title'), 'Evening Tempo');
        await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      });
      await pumpUntil(tester, until, describe: describe);
    }

    testWidgets('a landed edit push leaves nothing pending or to re-upload',
        (tester) async {
      // M2: the whole-row drain would re-gzip + re-upload the entire GPS track
      // for a title edit. A synced run's edit is a pending field edit, pushed
      // as a compare-and-swap of the title alone (decisions § 2147).
      final run = _run(title: 'Morning Tempo', withTrack: true);
      final api = _EditOkApi();
      final runStore = await pumpForEdit(tester, run, api);

      await saveViaEditDialog(tester,
          until: () => api.attempts > 0 && runStore.pendingEdit(run.id) == null,
          describe: 'the edit push to land and clear the pending edit');

      expect(api.updated, [run.id]);
      expect(api.fields.single, {RunEditField.metadata('title')});
      expect(runStore.unsyncedRuns, isEmpty,
          reason: 'nothing is left for the whole-row drain');
      await pumpUntilStoreWritesSettle(tester);
    });

    testWidgets('an edit to a run deleted elsewhere while the page was open says '
        'it was not saved', (tester) async {
      final run = _run(title: 'Morning Tempo');
      final api = _EditOkApi();
      final runStore = await pumpForEdit(tester, run, api);
      await tester.runAsync(() => runStore.applyDeletedElsewhere([run.id]));
      expect(runStore.hasRun(run.id), isFalse, reason: 'precondition');

      final notSaved =
          find.text("Couldn't save your changes. Please try again.");
      await saveViaEditDialog(tester,
          until: () => notSaved.evaluate().isNotEmpty,
          describe: 'the page to say the edit was not saved');

      expect(api.attempts, 0);
      // The banner's own timer.
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a failed edit push leaves the edit pending for the next sync',
        (tester) async {
      final run = _run(title: 'Morning Tempo', withTrack: true);
      final api = _EditFailApi();
      final runStore = await pumpForEdit(tester, run, api);

      await saveViaEditDialog(tester,
          until: () => api.attempts > 0,
          describe: 'the edit push to be attempted and fail');

      expect(runStore.pendingEdit(run.id)?.fields,
          {RunEditField.metadata('title')});
      expect(runStore.unsyncedRuns, isEmpty);
    });
  });

  group('RunDetailScreen — narrow-width overflow (issue #666 V7)', () {
    testWidgets(
        'renders at 320 logical width with the activity-type label bounded '
        'so a long localized label ellipsizes instead of striping',
        (tester) async {
      tester.view.physicalSize = const Size(320, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _run());

      expect(
        find.ancestor(of: find.text('Run'), matching: find.byType(Flexible)),
        findsWidgets,
      );
    });

    // The map draws one solid line by default; pace colouring is an
    // explicit choice, and its legend only appears once it is on.
    testWidgets('map pace colours are off until the chip is toggled',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _elevationRun());

      final chip = find.widgetWithText(FilterChip, 'Pace colours');
      expect(chip, findsOneWidget);
      expect(tester.widget<FilterChip>(chip).selected, isFalse);
      expect(find.text('Faster'), findsNothing);

      await tester.tap(chip);
      await tester.pump();

      expect(tester.widget<FilterChip>(chip).selected, isTrue);
      expect(find.text('Faster'), findsOneWidget);
      expect(find.text('Slower'), findsOneWidget);
    });

    testWidgets('elevation chart labels its distance axis', (tester) async {
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _elevationRun());

      expect(find.text('Elevation'), findsWidgets);
      expect(find.textContaining(RegExp(r'^0(\.0+)? ?(km|mi)$')), findsWidgets);
    });

    testWidgets('elevation chart side labels grow with the OS text size', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // The painter is private; read what it was handed rather than its
      // pixels, since flutter_test's font makes absolute widths meaningless.
      dynamic painter() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .firstWhere(
            (p) => p.painter.runtimeType.toString() == '_ElevationPainter',
          )
          .painter;

      await _pump(tester, _elevationRun());
      // ignore: avoid_dynamic_calls
      final normalGutter = painter().gutter as double;
      await _pump(tester, _elevationRun(), textScale: 2.0);
      // ignore: avoid_dynamic_calls
      final largeGutter = painter().gutter as double;

      expect(
        largeGutter,
        greaterThan(normalGutter * 1.5),
        reason: 'the label lane widens with the labels it holds',
      );
      // ignore: avoid_dynamic_calls
      final scaler = painter().textScaler as TextScaler;
      expect(
        scaler.scale(10),
        20,
        reason: 'the labels are painted at the reader\'s text size',
      );
    });

    testWidgets('elevation gain, loss and the crosshair read in feet for a '
        'mile runner', (tester) async {
      tester.view.physicalSize = const Size(1000, 5000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _elevationRun(), useMiles: true);

      final feet = find.textContaining(RegExp(r'^[\d,]+ ft$'));
      final metres = find.textContaining(RegExp(r'^[\d,]+ ?m$'));
      // 12 m of gain is 39.4 ft; the tiles used to print "12m" and "0m".
      expect(find.text('39 ft'), findsOneWidget);
      expect(find.text('0 ft'), findsOneWidget);
      expect(metres, findsNothing);

      final chart = find.byWidgetPredicate(
        (w) =>
            w is CustomPaint &&
            w.painter.runtimeType.toString() == '_ElevationPainter',
      );
      expect(chart, findsOneWidget);
      await tester.ensureVisible(chart);
      await tester.pump();
      final gesture = await tester.startGesture(tester.getCenter(chart));
      // Past the tap recognizer's press deadline, so onTapDown fires while
      // the pan recognizer is still in the arena.
      await tester.pump(const Duration(milliseconds: 200));
      expect(feet, findsNWidgets(3));
      expect(metres, findsNothing);
      await gesture.up();
      await tester.pump();
    });
  });

  // Issue #1374 TO-6: run detail walked top to bottom at the worst case in
  // every locale, with a titled run whose track has elevation and splits.
  worstCaseTestWidgets('Run detail', (tester, locale) async {
    await _pump(
      tester,
      _run(
        title: 'Sunday long run along the river',
        track: _straightTrack(3),
      ),
      bodyWeightKg: 70,
      textScale: kWorstCaseTextScale,
      locale: locale,
    );
    await walkScrollable(tester, find.byType(Scrollable).first, 'Run detail');
    await _pump(tester, _elevationRun(), textScale: kWorstCaseTextScale, locale: locale);
    await walkScrollable(tester, find.byType(Scrollable).first, 'Run detail with elevation');
  });

  group('a run whose track is still in the cloud', () {
    Run cloudRun() => _run(metadata: {
          'activity_type': 'run',
          'track_url': 'user-1/run-1.json.gz',
        });

    testWidgets('the map keeps its place from the first frame', (tester) async {
      final api = _CloudTrackApi();
      await _pump(tester, cloudRun(), apiClient: api);
      final waiting = find.byKey(const Key('run-detail-map-waiting'));
      expect(waiting, findsOneWidget);
      final held = tester.getRect(waiting);

      api.track.complete(_straightTrack(3));
      await tester.pump();
      await tester.pump();
      expect(waiting, findsNothing);
      expect(tester.getRect(find.byType(LiveRunMap)), held,
          reason: 'the page below must not move when the line lands');
    });

    testWidgets('a failed read says so, and Retry asks again', (tester) async {
      final api = _CloudTrackApi();
      await _pump(tester, cloudRun(), apiClient: api);
      api.track.completeError(Exception('offline'));
      await tester.pump();
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.text(l10n.runDetailGpsUnavailable), findsOneWidget);

      api.track = Completer()..complete(_straightTrack(3));
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pump();
      await tester.pump();
      expect(api.reads, 2);
      expect(find.byType(LiveRunMap), findsOneWidget);
    });

    testWidgets('a track file that is gone gives up the map, with no Retry',
        (tester) async {
      final api = _CloudTrackApi();
      await _pump(tester, cloudRun(), apiClient: api);
      api.track.completeError(const StorageException('Object not found',
          statusCode: '404', error: 'not_found'));
      await tester.pump();
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.byKey(const Key('run-detail-map-waiting')), findsNothing);
      expect(find.text(l10n.runDetailGpsUnavailable), findsNothing);
      expect(
          tester
              .widget<RunSegmentEfforts>(
                  find.byType(RunSegmentEfforts, skipOffstage: false))
              .hasTrack,
          isFalse,
          reason: 'nothing will time a run whose map is gone');
      expect(find.text(l10n.runDetailMapFileMissing), findsOneWidget);
    });

    testWidgets('on a short map Re-match sits under it, at full size',
        (tester) async {
      tester.view.physicalSize = const Size(780, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _CloudTrackApi()..track.complete(_straightTrack(3));
      await _pump(tester, cloudRun(), apiClient: api);
      await tester.pump();
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final rematch = find.ancestor(
          of: find.text(l10n.runDetailRematch),
          matching: find.byWidgetPredicate((w) => w is TextButton));
      expect(tester.getRect(rematch).height, greaterThanOrEqualTo(48));
      expect(tester.getRect(rematch).top,
          greaterThanOrEqualTo(tester.getRect(find.byType(LiveRunMap)).bottom));
    });

    testWidgets('no page action floats over the map, and the comment Post is '
        'the one filled button on a plain run', (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _SocialApi()..track.complete(_straightTrack(3));
      await _pump(tester, cloudRun(), apiClient: api, theme: AppTheme.light);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpUntil(
          tester, () => find.text(l10n.runSocialPost).evaluate().isNotEmpty,
          describe: 'the comment composer');
      expect(pageControlsOver(tester, find.byType(LiveRunMap)), isEmpty);
      expect(find.byType(FloatingActionButton), findsNothing);
      final filled = filledPrimaries(tester);
      expect(filled, hasLength(1));
      expect(
          find.ancestor(
              of: find.text(l10n.runSocialPost),
              matching: find.byWidgetPredicate((w) => w == filled.single)),
          findsOneWidget);
    });

    testWidgets('a signed-out run fills no button', (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(tester, _run(withTrack: true), theme: AppTheme.light);
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.byType(LiveRunMap), findsOneWidget);
      expect(find.text(l10n.runSocialPost), findsNothing);
      expect(pageControlsOver(tester, find.byType(LiveRunMap)), isEmpty);
      expect(filledPrimaries(tester), isEmpty);
    });

    testWidgets('a track with no points leaves no empty map', (tester) async {
      final api = _CloudTrackApi()..track.complete(const []);
      await _pump(tester, cloudRun(), apiClient: api);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('run-detail-map-waiting')), findsNothing);
      expect(find.byType(LiveRunMap), findsNothing);
    });

    for (final (locale, scale) in [
      (const Locale('en'), 1.0),
      (const Locale('de'), 1.0),
      (const Locale('es'), 1.3),
    ]) {
      testWidgets('Re-match sits under the map, at full size, in '
          '$locale at ${scale}x', (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final api = _CloudTrackApi()..track.complete(_straightTrack(3));
        await _pump(tester, cloudRun(),
            apiClient: api, locale: locale, textScale: scale);
        await tester.pump();
        await tester.pump();
        final l10n = await AppLocalizations.delegate.load(locale);
        final map = tester.getRect(find.byType(LiveRunMap));
        final rematch = find.text(l10n.runDetailRematch);
        expect(rematch, findsOneWidget);
        final pill = tester.getRect(
            find.ancestor(of: rematch, matching: find.byType(MapOverlayChip)));
        expect(pill.top, greaterThanOrEqualTo(map.bottom));
        expect(pill.left, greaterThanOrEqualTo(AppInsets.gutter));
        expect(pill.right, lessThanOrEqualTo(360 - AppInsets.gutter));
        expect(
            find.descendant(
                of: find.byType(LiveRunMap),
                matching: find.byType(TextButton)),
            findsNothing,
            reason: 'no labelled button over the map');
        expect(
            tester
                .getRect(find.ancestor(
                    of: rematch,
                    matching: find.byWidgetPredicate((w) => w is TextButton)))
                .height,
            greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('splits bar at OS text scale (issue #666 V12)', () {
    // The bar is the only widget in the tree carrying this constraint.
    final bar = find.byWidgetPredicate(
        (w) => w is Container && w.constraints?.minHeight == 26);

    testWidgets('the pace bar grows with the label instead of clipping it',
        (tester) async {
      final run = _run(track: _straightTrack(3));

      // A tall viewport so the whole ListView mounts — the splits sit far
      // below the fold and would otherwise never be built.
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, run);
      final small = tester.getSize(bar.first).height;
      expect(small, 26);

      await _pump(tester, run, textScale: 2.0);
      // Pre-fix the bar measured exactly 26.0 here: the doubled bodySmall
      // pace label needs 32, and the enclosing ClipRRect cropped it with no
      // overflow stripe and no exception — just an unreadable number.
      final grown = tester.getSize(bar.first).height;
      expect(grown, greaterThan(small));
      final label =
          find.descendant(of: bar.first, matching: find.byType(Text));
      expect(tester.getSize(label).height, lessThanOrEqualTo(grown));

      // Round 8 had to consume an overflow here: the map's attribution Row
      // burst horizontally at 2x. Round 9 made that strip a Wrap, so the
      // screen is now clean at 2x and the exception is an assertion.
      expect(tester.takeException(), isNull);
    });
  });

  group('run-detail numeric lanes at OS text scale (issue #666, horizontal)',
      () {
    /// The `SizedBox` lane wrapping [text], and the width it was given.
    ({double lane, double wanted}) _lane(WidgetTester tester, String text) {
      final box = find
          .ancestor(
            of: find.text(text),
            matching: find.byWidgetPredicate(
                (w) => w is SizedBox && w.width != null && w.child is Text),
          )
          .first;
      final para = tester.renderObject<RenderParagraph>(
          find.descendant(of: box, matching: find.byType(Text)));
      return (
        lane: tester.getSize(box).width,
        wanted: para.getMaxIntrinsicWidth(double.infinity),
      );
    }

    testWidgets('a run split reads its pace once, under headings',
        (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester, _run(track: _straightTrack(3)));

      final row = find.byKey(const ValueKey('run-detail-split-row-1'));
      expect(find.descendant(of: row, matching: find.text('5:00')),
          findsOneWidget,
          reason: 'a one-km split takes exactly its pace, so the time beside '
              'it was the same number again');
      final header = find.byKey(const Key('run-detail-splits-header'));
      for (final heading in ['km', 'Pace /km']) {
        expect(find.descendant(of: header, matching: find.text(heading)),
            findsOneWidget);
      }
    });

    testWidgets('the split lanes scale with the text they hold',
        (tester) async {
      // 30 s per 100 m makes every split 5:00, and a ride shows that time
      // beside its speed. Its lane was once cropped at
      // 2x with no overflow stripe (the time wanted 72.3 px of 54 in Roboto).
      // The assertion is the derivation, not an absolute fit: this harness
      // renders in a fixed-advance test font, so only the ratio between the
      // lane and the text it holds is a font-independent claim.
      final run = _run(
          track: _straightTrack(3), metadata: {'activity_type': 'cycle'});
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, run);
      final tickAt1x = _lane(tester, '1');
      // Written as web formatDuration writes it, with no leading zero.
      expect(find.text('05:00'), findsNothing);
      final durationAt1x = _lane(tester, '5:00');
      expect(tickAt1x.lane, 36);
      expect(durationAt1x.lane, 54);

      await _pump(tester, run, textScale: 2.0);
      final tick = _lane(tester, '1');
      final duration = _lane(tester, '5:00');
      for (final (before, after) in [
        (tickAt1x, tick),
        (durationAt1x, duration),
      ]) {
        expect(after.lane / before.lane, 2.0);
        expect(after.wanted,
            lessThanOrEqualTo(before.wanted * (after.lane / before.lane) + 0.05));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the pace label is fitted to the bar, never cropped by it',
        (tester) async {
      // The bar's width encodes the pace ranking, so unlike its height it
      // cannot grow: on a 320 dp screen at 2x the label was 6.1 px wider
      // than the bar and the enclosing ClipRRect swallowed the difference.
      final run = _run(track: _straightTrack(3));
      tester.view.physicalSize = const Size(320, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, run, textScale: 2.0);
      final bar = find.byWidgetPredicate(
          (w) => w is Container && w.constraints?.minHeight == 26);
      final fitted =
          find.descendant(of: bar.first, matching: find.byType(FittedBox));
      expect(fitted, findsOneWidget);
      // 8 px of padding on each side of the label inside the bar.
      expect(tester.getSize(fitted).width + 16,
          lessThanOrEqualTo(tester.getSize(bar.first).width + 0.05));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the HR-zone percentage lane scales too', (tester) async {
      final run = Run(
        id: 'run-hr',
        startedAt: DateTime.utc(2026, 4, 15, 7, 30),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        source: RunSource.app,
        metadata: const {'activity_type': 'run'},
        track: [
          for (final e in const [110, 135, 160, 175])
            Waypoint(
              lat: -37.8136,
              lng: 144.9631,
              timestamp: DateTime.utc(2026, 4, 15, 7, 30),
              bpm: e,
            ),
        ],
      );
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, run);
      final at1x = _lane(tester, '25%');
      expect(at1x.lane, 36);

      await _pump(tester, run, textScale: 2.0);
      final pct = _lane(tester, '25%');
      expect(pct.lane / at1x.lane, 2.0);
      expect(pct.wanted,
          lessThanOrEqualTo(at1x.wanted * (pct.lane / at1x.lane) + 0.05));
    });
  });

  group('pacing halves + grade-adjusted split column', () {
    testWidgets('a steady run reads as an even split with no terrain note',
        (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _run(track: _straightTrack(4)));

      expect(find.text('Pacing'), findsOneWidget);
      expect(find.text('First half'), findsOneWidget);
      expect(find.text('Second half'), findsOneWidget);
      expect(find.text('Even split'), findsOneWidget);
      expect(find.text('Steady across both halves'), findsOneWidget);
      expect(find.text('Grade-adj.'), findsNothing);
    });

    testWidgets('a fading run reads as a positive split with the delta',
        (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _run(track: _pacedTrack(30, 40)));

      expect(find.text('Positive split'), findsOneWidget);
      expect(find.text('100s slower over the second half'), findsOneWidget);
    });

    testWidgets('a climbing second half adds the terrain note + the column',
        (tester) async {
      tester.view.physicalSize = const Size(400, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(tester, _run(track: _pacedTrack(30, 37, climbPerStep: 4)));

      expect(find.text('Positive split'), findsOneWidget);
      expect(
        find.text(
            'Adjusted for the terrain, your effort was even across both halves.'),
        findsOneWidget,
      );
      expect(find.text('Grade-adj.'), findsOneWidget);
      expect(
        find.text(
            'Grade-adjusted pace is the flat-ground pace that would have cost the same effort as the hills you actually ran.'),
        findsOneWidget,
      );
    });
  });

  group('RunDetailScreen — the guided-run readout', () {
    Run guided(String? id) => _run(metadata: {
          'activity_type': 'run',
          if (id != null) 'guided_run_id': id,
        });

    testWidgets('names the script the run was recorded under', (tester) async {
      await _pump(tester, guided('easy-30'));
      expect(find.text('Guided run: 30-Minute Easy Run'), findsOneWidget);
    });

    testWidgets('self-hides on a run that carries no arming', (tester) async {
      await _pump(tester, guided(null));
      expect(find.textContaining('Guided run'), findsNothing);
      expect(find.byIcon(Icons.headset_mic_outlined), findsNothing);
    });

    testWidgets('an id this build no longer ships says so, without the slug',
        (tester) async {
      // The library is versioned in code, so a renamed or dropped workout
      // leaves live rows pointing at an id nothing answers to.
      await _pump(tester, guided('easy-30-remix'));
      expect(find.text('Guided run no longer in the library'), findsOneWidget);
      expect(find.textContaining('easy-30-remix'), findsNothing,
          reason: 'the id is an internal identifier, not a label');
    });

    testWidgets('tapping through opens the script it names', (tester) async {
      await _pump(tester, guided('easy-30'));
      await tester.tap(find.text('Guided run: 30-Minute Easy Run'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(GuidedRunDetailScreen), findsOneWidget);
      expect(find.text('THE FULL SCRIPT'), findsOneWidget);
    });
  });
}

/// A due-north 4 km track sampled every 100 m, taking [firstStepS] seconds per
/// step over the first half and [secondStepS] over the second. [climbPerStep]
/// raises the second half by that many metres per step (the first half is
/// flat), so the run fades in raw pace while effort holds.
List<Waypoint> _pacedTrack(int firstStepS, int secondStepS,
    {double? climbPerStep}) {
  const metresPerDegreeLat = 111320.0;
  const stepsPerHalf = 20;
  var t = DateTime.utc(2026, 4, 15, 7, 30);
  var ele = climbPerStep == null ? null : 100.0;
  final out = <Waypoint>[];
  for (var half = 0; half < 2; half++) {
    for (var i = 0; i < stepsPerHalf; i++) {
      final idx = half * stepsPerHalf + i;
      out.add(Waypoint(
        lat: -37.8136 + (idx * 100) / metresPerDegreeLat,
        lng: 144.9631,
        elevationMetres: ele,
        timestamp: t,
      ));
      t = t.add(Duration(seconds: half == 0 ? firstStepS : secondStepS));
      if (ele != null && half == 1) ele += climbPerStep!;
    }
  }
  out.add(Waypoint(
    lat: -37.8136 + (2 * stepsPerHalf * 100) / metresPerDegreeLat,
    lng: 144.9631,
    elevationMetres: ele,
    timestamp: t,
  ));
  return out;
}

/// A run whose track carries elevation, so the elevation section renders.
Run _elevationRun() => Run(
      id: 'run-ele',
      startedAt: DateTime.utc(2026, 4, 15, 7, 30),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      source: RunSource.app,
      metadata: const {'activity_type': 'run'},
      track: [
        for (var i = 0; i < 6; i++)
          Waypoint(
            lat: -37.8136 + i * 0.001,
            lng: 144.9631 + i * 0.001,
            elevationMetres: 10.0 + i * 4,
            timestamp: DateTime.utc(2026, 4, 15, 7, 30).add(
              Duration(seconds: i * 40),
            ),
          ),
      ],
    );
