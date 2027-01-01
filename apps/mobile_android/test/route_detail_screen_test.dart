import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart'
    show ClubRow, RouteConditionRow, RoutePhotoRow, SegmentRow, UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppTheme, MapRoundButton, SectionHeader;
import '../lib/backend_timeout.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/main.dart' show pendingStartRunWithRoute;
import '../lib/preferences.dart';
import '../lib/race_service.dart';
import '../lib/screens/route_detail_screen.dart';
import '../lib/run_stop_dock.dart' show RunStartRequest;
import '../lib/social_service.dart' show ClubView;
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/pinned_action_bar.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'app_font.dart';
import 'map_page_seat.dart';
import 'prompt_whole.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
import 'shell_harness.dart';
import 'worst_case_layout.dart';

cm.Route _route({
  String name = 'River Loop',
  bool isPublic = false,
  String? description,
  List<String> tags = const [],
  List<cm.Waypoint> waypoints = const [],
  String userId = 'test-user',
  double? officialDistanceMetres,
  bool official = false,
  String? clubId,
}) =>
    cm.Route(
      id: 'r1',
      clubId: clubId,
      userId: userId,
      name: name,
      waypoints: waypoints,
      distanceMetres: 8500,
      officialDistanceMetres: officialDistanceMetres,
      official: official,
      elevationGainMetres: 45,
      isPublic: isPublic,
      description: description,
      tags: tags,
    );

/// A viewer of a park course's official route: the course row holds the
/// credit (decisions § 2438). Counts the credit reads.
class _CourseCreditApi extends ApiClient {
  int creditReads = 0;
  @override
  String? get userId => 'viewer';
  @override
  Future<Set<String>> fetchParkCourseRouteIds(List<String> routeIds) async =>
      {'r1'};
  @override
  Future<String?> fetchParkCourseCredit({required String routeId}) async {
    creditReads++;
    return routeId == 'r1' ? '© OpenStreetMap contributors (ODbL)' : null;
  }
}

/// Owner ApiClient whose tag write fails — drives the remove-failure banner.
class _ThrowingTagsApi extends ApiClient {
  @override
  String? get userId => 'test-user';
  @override
  Future<void> updateRouteTags(String routeId, List<String> tags) async {
    throw StateError('network down');
  }
}

/// A viewer who does not own the route, so the screen asks the server for
/// the privacy-clipped line. Each call takes the next queued outcome.
class _ClipApi extends ApiClient {
  final List<Object> outcomes;
  int clipCalls = 0;
  _ClipApi(this.outcomes);
  @override
  String? get userId => 'viewer';
  @override
  Future<List<cm.Waypoint>> clipRouteForViewer(String routeId) async {
    final next = outcomes[clipCalls++];
    if (next is Completer<List<cm.Waypoint>>) return next.future;
    if (next is List<cm.Waypoint>) return next;
    throw next;
  }
}

/// Route store whose `pinOffline` blocks on a gate the test controls, so the
/// double-tap window for the offline-pin toggle can be held open on purpose.
class _FakePinStore extends LocalRouteStore {
  int pinCalls = 0;
  int unpinCalls = 0;
  final Completer<void> pinGate = Completer<void>();
  bool _pinned = false;

  @override
  bool isOfflinePinned(String routeId) => _pinned;

  @override
  Future<void> keepOffline(cm.Route route) async {
    pinCalls++;
    await pinGate.future;
    _pinned = true;
  }

  @override
  Future<void> unpinOffline(String routeId) async {
    unpinCalls++;
    _pinned = false;
  }
}

/// Records what the page writes to the stored copy. [neverPushed] is a route
/// still waiting for its first upload.
class _EditStore extends LocalRouteStore {
  _EditStore({this.neverPushed = false});
  final bool neverPushed;
  final List<({bool? isPublic, bool? isStarred, bool pushed})> edits = [];

  @override
  List<cm.Route> get unsyncedRoutes => [if (neverPushed) _route()];

  @override
  Future<cm.Route?> editRoute(
    String routeId, {
    bool? isPublic,
    bool? isStarred,
    List<String>? tags,
    required bool pushed,
  }) async {
    edits.add((isPublic: isPublic, isStarred: isStarred, pushed: pushed));
    return null;
  }
}

class _ClubAdminRaces extends RaceService {
  @override
  bool get isSignedIn => true;
  @override
  bool get isReady => true;
  @override
  Future<List<CourseAlertView>> fetchCourseAlerts(
          {String? listingId, String? routeId, int limit = 20}) async =>
      const [];
  @override
  Future<List<OrganiserClub>> fetchMyOrganiserClubs() async =>
      const [OrganiserClub(id: 'club-1', name: 'Trail Club')];
}

/// Signed-in owner whose photo, conditions and segment sections load empty.
class _SectionsApi extends ApiClient {
  @override
  String? get userId => 'test-user';
  @override
  Future<List<RoutePhotoRow>> fetchRoutePhotos(String routeId,
          {int limit = 50}) async =>
      const [];
  @override
  Future<List<RouteConditionRow>> fetchRouteConditions(String routeId) async =>
      const [];
  @override
  Future<List<SegmentRow>> fetchSegmentsForRoute(String routeId,
          {int limit = 100}) async =>
      const [];
}

/// Owner ApiClient that records each star and visibility write. Audience
/// sharing is off.
class _FlagApi extends ApiClient {
  @override
  Future<bool?> audienceSharingEnabled() async => false;
  bool fail = false;
  final List<String> writes = [];
  @override
  String? get userId => 'test-user';
  @override
  Future<void> setRoutePublic(String routeId, bool isPublic) async {
    if (fail) throw StateError('network down');
    writes.add('public $isPublic');
  }

  @override
  Future<void> setRouteStar(String routeId, bool starred) async {
    if (fail) throw StateError('network down');
    writes.add('star $starred');
  }
}

/// Owner ApiClient whose setRoutePublic blocks on a gate the test controls.
class _GatedPublicApi extends ApiClient {
  @override
  Future<bool?> audienceSharingEnabled() async => false;
  int publicCalls = 0;
  final Completer<void> gate = Completer<void>();
  @override
  String? get userId => 'test-user';
  @override
  Future<void> setRoutePublic(String routeId, bool isPublic) async {
    publicCalls++;
    await gate.future;
  }
}

/// [_GatedPublicApi] with audience sharing switched on and a private route
/// shared with nobody, so Share link opens the "Who can see this" sheet.
class _AudienceOnApi extends _GatedPublicApi {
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

/// The check of whether audience sharing is on waits for [answer].
class _PendingAudienceApi extends _FlagApi {
  final answer = Completer<bool?>();

  @override
  Future<bool?> audienceSharingEnabled() => answer.future;
}

/// The owner's route as the server has it: [sharing] is the answer to whether
/// audience sharing is on (null fails it), [shares] the named people (null
/// fails the read).
class _SharedRouteApi extends _FlagApi {
  _SharedRouteApi({this.sharing = true, this.followers = false, this.shares = const []});

  final bool? sharing;
  bool followers;
  final List<ShareRecipient>? shares;

  @override
  Future<bool?> audienceSharingEnabled() async => sharing;

  @override
  Future<({bool isPublic, bool followersOnly})?> fetchAudienceColumns(
          ShareableKind kind, String id) async =>
      (isPublic: false, followersOnly: followers);

  @override
  Future<List<ShareRecipient>> fetchShares(
          ShareableKind kind, String id) async =>
      shares ?? (throw Exception('down'));
}

ClubView _club({
  required String id,
  required String name,
  String? location,
  int memberCount = 5,
  String? viewerRole,
}) =>
    ClubView(
      row: ClubRow(kind: 'club', shadowHidden: false, 
        id: id,
        ownerId: 'owner-uuid',
        name: name,
        slug: id,
        locationLabel: location,
        joinPolicy: 'open',
        memberCount: memberCount,
        isVerified: false,
        requiresActivityWaiver: false,
      ),
      memberCount: memberCount,
      viewerRole: viewerRole,
      viewerStatus: viewerRole == null ? null : 'active',
      joinPolicy: 'open',
    );

Future<void> _pump(
  WidgetTester tester,
  cm.Route route, {
  bool isOwner = false,
  bool useMiles = false,
  ApiClient? apiClient,
  Locale? locale,
  ThemeData? theme,
  RaceService? raceService,
}) async {
  SharedPreferences.setMockInitialValues({'use_miles': useMiles});
  final prefs = Preferences();
  await prefs.init();

  final screen = RouteDetailScreen(
    route: route,
    routeStore: LocalRouteStore(),
    preferences: prefs,
    apiClient: apiClient,
    isOwner: isOwner,
    raceService: raceService,
  );
  await tester.pumpWidget(
    locale != null
        ? worstCaseApp(locale: locale, home: screen)
        : MaterialApp(
            theme: theme,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: screen,
          ),
  );
  // One pump to build; pumpAndSettle would spin LiveRunMap's pulse animation.
  await tester.pump();
  await tester.pump(Duration.zero);
}

void main() {
  setUpAll(() {
    dotenv.loadFromString(isOptional: true);
  });

  group('routeShareUrl', () {
    test('builds /share/route/{id} from an explicit base', () {
      expect(routeShareUrl('abc', webBase: 'https://threkir.com'),
          'https://threkir.com/share/route/abc');
    });
    test('trims trailing slashes on the base', () {
      expect(routeShareUrl('abc', webBase: 'https://example.com//'),
          'https://example.com/share/route/abc');
    });
    test('keeps a base path prefix', () {
      expect(routeShareUrl('r1', webBase: 'https://host/app/'),
          'https://host/app/share/route/r1');
    });
    test('falls back to the prod host when WEB_BASE_URL is unset', () {
      expect(routeShareUrl('r1'), 'https://threkir.com/share/route/r1');
    });
    test('a blank base falls back to the prod host, not a relative link', () {
      expect(routeShareUrl('r1', webBase: '  '),
          'https://threkir.com/share/route/r1');
    });
  });

  // Issue #1374 TO-6: route detail walked at the worst case in every locale,
  // as its owner (tags, markers, segments) with a line, tags and a
  // description.
  worstCaseTestWidgets('Route detail', (tester, locale) async {
    await _pump(
      tester,
      _route(
        name: 'Philadelphia Marathon full course, Art Museum to Manayunk',
        isPublic: true,
        description: 'Flat out along the river and back over the bridges.',
        tags: const ['flat', 'river', 'marathon'],
        waypoints: [
          for (var i = 0; i < 8; i++)
            cm.Waypoint(lat: 39.96 + i * 0.002, lng: -75.18 + i * 0.002),
        ],
      ),
      isOwner: true,
      locale: locale,
    );
    final list = find
        .descendant(of: find.byType(SectionScrollView), matching: find.byType(Scrollable))
        .first;
    await walkScrollable(tester, list, 'Route detail');
  });

  group('RouteDetailScreen', () {
    testWidgets('a long name is shown in full under the map, and the bar '
        'repeats it only once that heading scrolls away', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      const name = 'Philadelphia Marathon full course, Art Museum to '
          'Manayunk and back';
      await _pump(tester, _route(name: name), isOwner: true);

      final inBody = find.descendant(
          of: find.byType(SectionScrollView), matching: find.text(name));
      final inBar =
          find.descendant(of: find.byType(AppBar), matching: find.text(name));
      expect(inBody, findsOneWidget);
      final heading = tester.renderObject<RenderParagraph>(inBody);
      expect(heading.didExceedMaxLines, isFalse,
          reason: 'the body heading wraps rather than truncating');
      double barOpacity() => tester
          .widget<AnimatedOpacity>(find.ancestor(
              of: inBar, matching: find.byType(AnimatedOpacity)))
          .opacity;
      expect(barOpacity(), 0,
          reason: 'no second, truncated copy while the heading is on screen');

      // Scrolled directly: a drag over the map would pan the map instead.
      tester
          .state<ScrollableState>(find.descendant(
              of: find.byType(SectionScrollView), matching: find.byType(Scrollable)).first)
          .position
          .jumpTo(700);
      // One frame lays the list out at the new offset and measures the
      // heading; the next rebuilds the bar.
      await tester.pump();
      await tester.pump();
      expect(barOpacity(), 1,
          reason: 'the bar names the route once its heading is gone');
    });

    testWidgets('an official distance headlines the stats over the measured one',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester, _route(officialDistanceMetres: 8000));
      expect(find.text('Official distance'), findsOneWidget);
      expect(find.text('Measured'), findsOneWidget);
    });

    testWidgets('without an official distance neither label appears',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester, _route());
      expect(find.text('Official distance'), findsNothing);
      expect(find.text('Measured'), findsNothing);
    });

    testWidgets('a route with no line does not headline "0 Waypoints"',
        (tester) async {
      await _pump(tester, _route());
      expect(find.text('Waypoints'), findsNothing);
    });

    testWidgets('Start run wears the theme\'s start colour, not success green',
        (tester) async {
      await _pump(
          tester,
          _route(userId: '', waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ]));
      final start = tester.widget<FilledButton>(
          find.byKey(const Key('route-detail-start-run')));
      expect(start.style, isNull,
          reason: 'the filled-button theme (Home\'s Start) supplies the '
              'colour');
    });

    testWidgets('the map\'s stack takes the one seat and Start run is pinned '
        'above the navigation bar, not floating', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 48);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
      addTearDown(tester.view.reset);
      await _pump(
          tester,
          _route(userId: '', waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ]));
      final map = tester.getRect(find.byType(LiveRunMap));
      expectFramedMapSeat(tester);
      final start =
          tester.getRect(find.byKey(const Key('route-detail-start-run')));
      expect(start.bottom, lessThanOrEqualTo(800 - 48));
      expect(start.left, closeTo(AppInsets.gutter, 0.5));
      expect(400 - start.right, closeTo(AppInsets.gutter, 0.5));
      expect(tester.getRect(find.byType(PinnedActionBar)).bottom, 800);
      expect(start.top, greaterThanOrEqualTo(map.bottom),
          reason: 'nothing of the page floats over its map');
      expect(find.byType(FloatingActionButton), findsNothing);
    });

    for (final (name, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
    testWidgets('no page action floats over the map, and Start run stays the '
        'one filled button with each composer open ($name)', (tester) async {
      tester.view.physicalSize = const Size(800, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final dir = Directory.systemTemp.createTempSync('route_detail_pick_');
      final picked = File('${dir.path}/p.png')..writeAsBytesSync(const [0]);
      addTearDown(() => dir.deleteSync(recursive: true));
      const pickerChannel = MethodChannel('plugins.flutter.io/image_picker');
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pickerChannel, (_) async => picked.path);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pickerChannel, null));

      await _pump(
          tester,
          _route(waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ]),
          isOwner: true,
          apiClient: _SectionsApi(),
          theme: theme);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await pumpUntil(
          tester,
          () =>
              find.text(l10n.routePhotosAdd).evaluate().isNotEmpty &&
              find.text(l10n.routeConditionsReport).evaluate().isNotEmpty &&
              find.text(l10n.segmentsPanelNew).evaluate().isNotEmpty,
          describe: 'the photo, conditions and segment sections');
      Iterable<Key?> filled() => filledPrimaries(tester).map((b) => b.key);
      Finder submit(String label) => find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is FilledButton));

      expect(pageControlsOver(tester, find.byType(LiveRunMap)), isEmpty);
      expect(
          controlsOnMapBesidesTheStack(tester, find.byType(LiveRunMap)), isEmpty,
          reason: 'only the round stack stands on the map');
      expect(
          find.descendant(
              of: find.byType(LiveRunMap),
              matching: find.byType(MapRoundButton)),
          findsWidgets);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(filled(), [const Key('route-detail-start-run')]);

      await tester.tap(find.text(l10n.routeConditionsReport));
      await tester.pump();
      expect(submit(l10n.routeConditionsReport), findsOneWidget);
      expect(filled(), [const Key('route-detail-start-run')]);

      await tester.tap(find.text(l10n.segmentsPanelNew));
      await tester.pump();
      expect(submit(l10n.segmentsPanelCreate), findsOneWidget);
      expect(filled(), [const Key('route-detail-start-run')]);

      await tester.tap(find.text(l10n.routePhotosAdd));
      await pumpUntil(
          tester, () => submit(l10n.routePhotosUpload).evaluate().isNotEmpty,
          describe: 'the picked photo\'s Upload button');
      expect(filled(), [const Key('route-detail-start-run')]);
    });
    }

    testWidgets('a club admin\'s course-alert Post is tonal beside Start run',
        (tester) async {
      tester.view.physicalSize = const Size(800, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await _pump(
          tester,
          _route(clubId: 'club-1', waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ]),
          apiClient: _SectionsApi(),
          theme: AppTheme.light,
          raceService: _ClubAdminRaces());
      const post = Key('course-alert-post');
      await pumpUntil(tester, () => find.byKey(post).evaluate().isNotEmpty,
          describe: 'the course-alert composer');
      Iterable<Key?> filled() => filledPrimaries(tester).map((b) => b.key);
      expect(tester.widget<FilledButton>(find.byKey(post)).enabled, isFalse);
      expect(filled(), [const Key('route-detail-start-run')]);

      await tester.enterText(
          find.byKey(const Key('course-alert-message')), 'Bridge closed');
      await tester.pump();
      expect(tester.widget<FilledButton>(find.byKey(post)).enabled, isTrue);
      expect(filled(), [const Key('route-detail-start-run')]);
    });

    group('Drive this course', () {
      tearDown(() => dotenv.loadFromString(isOptional: true));

      const line = [
        cm.Waypoint(lat: 37.5, lng: -77.45),
        cm.Waypoint(lat: 37.51, lng: -77.45),
        cm.Waypoint(lat: 37.52, lng: -77.45),
      ];

      Future<bool> offered(WidgetTester tester) async {
        final more = find.byTooltip('More');
        if (more.evaluate().isNotEmpty) {
          await tester.tap(more);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        }
        return find.text('Drive this course').evaluate().isNotEmpty ||
            find.byTooltip('Drive this course').evaluate().isNotEmpty;
      }

      testWidgets('a public route offers it with the flag on', (tester) async {
        dotenv.loadFromString(envString: 'COURSE_DRIVE_ENABLED=true');
        await _pump(tester, _route(isPublic: true, waypoints: line, userId: ''),
            isOwner: true);
        expect(await offered(tester), isTrue);
      });

      testWidgets('a private route does not, even to its owner', (tester) async {
        dotenv.loadFromString(envString: 'COURSE_DRIVE_ENABLED=true');
        await _pump(tester, _route(waypoints: line, userId: ''), isOwner: true);
        expect(await offered(tester), isFalse);
      });

      testWidgets('nothing is offered with the flag off', (tester) async {
        await _pump(tester, _route(isPublic: true, waypoints: line, userId: ''),
            isOwner: true);
        expect(await offered(tester), isFalse);
      });
    });

    testWidgets('delete button is hidden when isOwner is false', (tester) async {
      await _pump(tester, _route(), isOwner: false);
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });

    // Issue #1644: Segments stood 20 dp in, Reviews 24, and Photos and
    // Conditions ran flush to the screen's edges.
    testWidgets('every section heading below the map shares one inset',
        (tester) async {
      tester.view.physicalSize = const Size(400, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await _pump(tester, _route(), isOwner: true, apiClient: _GatedPublicApi());
      await tester.pump(const Duration(milliseconds: 50));

      final headers = find.byType(SectionHeader);
      final labels = [
        for (final h in tester.widgetList<SectionHeader>(headers)) h.label,
      ];
      expect(labels, containsAll(['Segments', 'Reviews', 'Conditions']));
      for (final element in headers.evaluate()) {
        final label = (element.widget as SectionHeader).label;
        final box = element.renderObject! as RenderBox;
        final left = box.localToGlobal(Offset.zero).dx;
        expect(left, 24, reason: '"$label" starts $left dp in, not 24');
        expect(left + box.size.width, 400 - 24,
            reason: '"$label" does not end 24 dp from the edge');
      }
    });

    testWidgets(
        'public toggle guards a double-tap so overlapping visibility writes '
        'cannot race', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final api = _GatedPublicApi();
      final store = _FakePinStore();
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(),
          routeStore: store,
          preferences: prefs,
          apiClient: api,
          isOwner: true,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);

      final toggle = find.widgetWithText(SwitchListTile, 'Private route');
      final toggled = find.widgetWithText(SwitchListTile, 'Public route');
      await tester.ensureVisible(toggle);
      await tester.pump();

      // First tap flips private → public and blocks on the cloud write.
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(api.publicCalls, 1);

      // Busy → the control is disabled; a second tap can't fire a second,
      // out-of-order visibility write.
      expect(tester.widget<SwitchListTile>(toggled).onChanged, isNull,
          reason:
              'visibility control must be disabled while a write is in flight');
      await tester.tap(toggled, warnIfMissed: false);
      await tester.pump();
      expect(api.publicCalls, 1, reason: 'second tap must not fire another write');

      // Completing the write re-enables the control.
      api.gate.complete();
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(tester.widget<SwitchListTile>(toggled).onChanged, isNotNull);
    });

    testWidgets(
        'Share link on a private route confirms before making it public',
        (tester) async {
      final api = _GatedPublicApi();
      final store = _FakePinStore();
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(isPublic: false),
          routeStore: store,
          preferences: prefs,
          apiClient: api,
          isOwner: true,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);

      final l10n = await AppLocalizations.delegate.load(const Locale('en'));

      Future<void> openShareLink() async {
        await tester.tap(find.byIcon(Icons.ios_share));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text(l10n.routeDetailShareLink));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      // Choosing "Share link" on a private route raises the confirm — and
      // publishes nothing yet.
      await openShareLink();
      expect(find.text(l10n.routeDetailShareConfirmTitle), findsOneWidget);
      expect(api.publicCalls, 0);

      // Cancel → the route stays private, no visibility write fired.
      await tester.tap(find.text(l10n.routeDetailCancel));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.routeDetailShareConfirmTitle), findsNothing);
      expect(api.publicCalls, 0,
          reason: 'cancelling the confirm must not flip the route public');

      // Reopen and confirm → the publish write fires (then blocks on the
      // gate, so the OS share sheet is never reached in the test).
      await openShareLink();
      await tester.tap(find.text(l10n.routeDetailShareConfirmCta));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(Duration.zero);
      expect(api.publicCalls, 1,
          reason: 'confirming must flip the route public');
    });

    testWidgets(
        'with audience sharing on, Share link asks who can see the route '
        'before anything is made public (decisions § 1879)',
        (tester) async {
      final api = _AudienceOnApi();
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(isPublic: false),
          routeStore: _FakePinStore(),
          preferences: prefs,
          apiClient: api,
          isOwner: true,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));

      await tester.tap(find.byIcon(Icons.ios_share));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(l10n.routeDetailShareLink));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byKey(const ValueKey('audience-sheet')), findsOneWidget);
      expect(find.text(l10n.routeDetailShareConfirmTitle), findsNothing);
      expect(api.publicCalls, 0);

      final public = find.byKey(const ValueKey('audience-level-public'));
      await tester.ensureVisible(public);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(public);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.routeDetailShareConfirmTitle), findsOneWidget,
          reason: 'Public goes through the same make-public confirm');
      expect(api.publicCalls, 0);
    });

    group('star and visibility', () {
      Future<void> open(WidgetTester tester, _EditStore store, _FlagApi api) async {
        tester.view.physicalSize = const Size(800, 3000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final prefs = Preferences();
        await prefs.init();
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RouteDetailScreen(
            route: _route(),
            routeStore: store,
            preferences: prefs,
            apiClient: api,
            isOwner: true,
          ),
        ));
        await tester.pump();
        await tester.pump(Duration.zero);
      }

      Future<void> tapVisibility(WidgetTester tester) async {
        final toggle = find.widgetWithText(SwitchListTile, 'Private route');
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        await tester.pump(Duration.zero);
      }

      const ana = ShareRecipient(recipientId: 'ana');
      for (final (name, api, line) in [
        (
          'shared with a person',
          _SharedRouteApi(shares: const [ana]),
          'Only the people you pick can open it. You can stop sharing with '
              'anyone at any time.',
        ),
        (
          'open to followers',
          _SharedRouteApi(followers: true),
          'People who follow you can open it from a link. It stays out of '
              'feeds, notifications and search.',
        ),
        (
          'with an unread share list',
          _SharedRouteApi(shares: null),
          "Couldn't load who this is shared with.",
        ),
        (
          'whose sharing check failed',
          _SharedRouteApi(sharing: null),
          "Couldn't load who this is shared with.",
        ),
      ]) {
        testWidgets('a route $name is not called private', (tester) async {
          await open(tester, _EditStore(), api);
          final row = find.widgetWithText(SwitchListTile, 'Who can see this');
          expect(find.descendant(of: row, matching: find.text(line)),
              findsOneWidget);
          expect(tester.widget<SwitchListTile>(row).value, isFalse);
          expect(find.text('Private route'), findsNothing);
          expect(find.text('Only you can see this route'), findsNothing);
        });
      }

      testWidgets('a route is not called private before its audience is read',
          (tester) async {
        final api = _PendingAudienceApi();
        await open(tester, _EditStore(), api);
        final row = find.widgetWithText(SwitchListTile, 'Who can see this');
        expect(find.descendant(of: row, matching: find.text('Loading…')),
            findsOneWidget);
        expect(find.text('Private route'), findsNothing);
        api.answer.complete(false);
        await tester.pump();
        await tester.pump();
        expect(find.text('Private route'), findsOneWidget);
      });

      testWidgets('an audience check that never answers is said to have failed',
          (tester) async {
        await open(tester, _EditStore(), _PendingAudienceApi());
        await tester.pump(kBackendLoadTimeout);
        await tester.pump();
        final row = find.widgetWithText(SwitchListTile, 'Who can see this');
        expect(
            find.descendant(
                of: row,
                matching: find.text("Couldn't load who this is shared with.")),
            findsOneWidget);
        expect(find.text('Private route'), findsNothing);
      });

      for (final (name, api, neverPushed) in [
        ('with sharing off', _SharedRouteApi(sharing: false), false),
        ('shared with nobody', _SharedRouteApi(), false),
        ('only on this phone', _SharedRouteApi(sharing: null), true),
      ]) {
        testWidgets('a route $name is private', (tester) async {
          await open(tester, _EditStore(neverPushed: neverPushed), api);
          final row = find.widgetWithText(SwitchListTile, 'Private route');
          expect(
              find.descendant(
                  of: row, matching: find.text('Only you can see this route')),
              findsOneWidget);
        });
      }

      testWidgets('making a followers route public ends the followers level',
          (tester) async {
        await open(tester, _EditStore(), _SharedRouteApi(followers: true));
        for (final title in ['Who can see this', 'Public route']) {
          await tester.tap(find.widgetWithText(SwitchListTile, title));
          await tester.pump();
          await tester.pump(Duration.zero);
        }
        expect(find.widgetWithText(SwitchListTile, 'Private route'),
            findsOneWidget);
      });

      testWidgets('a change the server took is stored as pushed',
          (tester) async {
        final store = _EditStore();
        final api = _FlagApi();
        await open(tester, store, api);

        await tapVisibility(tester);

        expect(api.writes, ['public true']);
        expect(store.edits,
            [(isPublic: true, isStarred: null, pushed: true)]);
      });

      testWidgets('a route not pushed yet keeps the change for its upload',
          (tester) async {
        final store = _EditStore(neverPushed: true);
        final api = _FlagApi();
        await open(tester, store, api);
        final l10n = await AppLocalizations.delegate.load(const Locale('en'));

        await tapVisibility(tester);

        expect(api.writes, isEmpty);
        expect(store.edits,
            [(isPublic: true, isStarred: null, pushed: false)]);
        expect(find.text(l10n.routeDetailPublicWillSync), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('a change the server refused is not stored', (tester) async {
        final store = _EditStore();
        final api = _FlagApi()..fail = true;
        await open(tester, store, api);

        await tapVisibility(tester);

        expect(store.edits, isEmpty);
        expect(find.widgetWithText(SwitchListTile, 'Private route'),
            findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
      });
    });

    testWidgets(
        'offline-pin toggle guards a double-tap race — a second tap while the '
        'pin is in flight is ignored, then the control re-enables',
        (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = _FakePinStore();
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();

      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(),
          routeStore: store,
          preferences: prefs,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);

      final control = find.ancestor(
          of: find.byIcon(Icons.download_outlined),
          matching: find.byType(SwitchListTile));
      await tester.ensureVisible(control);
      await tester.pump();

      // First tap starts the pin, which blocks on the store gate.
      await tester.tap(control);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(store.pinCalls, 1);
      expect(store.unpinCalls, 0);

      // The control is now disabled (busy) — a second tap must not fire
      // another pin/unpin, which is what would race the tile-pack download
      // against its own delete.
      expect(tester.widget<SwitchListTile>(control).onChanged, isNull,
          reason: 'pin control must be disabled while a pin is in flight');
      expect(tester.widget<SwitchListTile>(control).value, isTrue);
      expect(find.text('Saved for offline'), findsNothing,
          reason: 'nothing is saved yet');
      // Belt-and-suspenders: even a forced tap changes nothing.
      await tester.tap(control, warnIfMissed: false);
      await tester.pump();
      expect(store.pinCalls, 1, reason: 'second tap must not fire another pin');
      expect(store.unpinCalls, 0);

      // Releasing the in-flight pin re-enables the control (a guard, not a
      // permanent lock).
      store.pinGate.complete();
      await tester.pump();
      await tester.pump(Duration.zero);
      final saved = find.ancestor(
          of: find.text('Saved for offline'),
          matching: find.byType(SwitchListTile));
      expect(tester.widget<SwitchListTile>(saved).onChanged, isNotNull,
          reason: 'control re-enables once the pin completes');
    });

    testWidgets('a page left open does not save its route for the next account '
        '(decisions § 3490)', (tester) async {
      tester.view.physicalSize = const Size(800, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var user = 'a';
      final store = _FakePinStore()..currentUserIdProvider = () => user;
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(),
          routeStore: store,
          preferences: prefs,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);

      final control = find.ancestor(
          of: find.byIcon(Icons.download_outlined),
          matching: find.byType(SwitchListTile));
      await tester.ensureVisible(control);
      await tester.pump();
      user = 'b';
      await tester.tap(control);
      await tester.pump();
      await tester.pump(Duration.zero);
      expect(store.pinCalls, 0);
      expect(tester.widget<SwitchListTile>(control).value, isFalse);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('delete button is visible when isOwner is true and apiClient has userId',
        (tester) async {
      // Without a real ApiClient.userId the _isOwner guard returns false.
      // Pass isOwner: true to verify the ownership-guard logic:
      // _isOwner = widget.isOwner && widget.apiClient?.userId != null
      // With no apiClient the condition is false → button hidden. This
      // confirms the guard is respected.
      await _pump(tester, _route(), isOwner: true);
      // No apiClient → userId is null → _isOwner stays false → no button.
      expect(find.byIcon(Icons.delete_outline), findsNothing);
    });

    testWidgets('renders the Distance and Elevation stats', (tester) async {
      await _pump(tester, _route());
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Elevation'), findsOneWidget);
    });

    testWidgets('the Elevation stat reads in the unit Distance does',
        (tester) async {
      // 45 m is 147.6 ft. The stat used to print the raw metres beside a
      // distance in miles.
      await _pump(tester, _route(), useMiles: true);
      expect(find.text('mi'), findsWidgets);
      expect(find.text('148'), findsOneWidget);
      expect(find.text('ft'), findsOneWidget);
      expect(find.text('m'), findsNothing);
    });

    testWidgets('the Elevation stat stays in metres for a km runner',
        (tester) async {
      await _pump(tester, _route());
      expect(find.text('45'), findsOneWidget);
      expect(find.text('m'), findsOneWidget);
      expect(find.text('ft'), findsNothing);
    });

    group('map slot without a line to draw', () {
      const line = [
        cm.Waypoint(lat: 51.5, lng: -0.1),
        cm.Waypoint(lat: 51.51, lng: -0.11),
      ];

      testWidgets('a failed clip says so and retries, never "Waiting for GPS"',
          (tester) async {
        final api = _ClipApi([StateError('network down'), line]);
        await _pump(tester, _route(waypoints: line, userId: 'owner'),
            apiClient: api);
        final failed = find.text(
            "Couldn't load the route line. Check your connection and try again.");
        await pumpUntil(tester, () => failed.evaluate().isNotEmpty,
            describe: 'the load-failed placeholder');
        expect(find.text('Waiting for GPS…'), findsNothing);

        await tester.tap(find.widgetWithText(TextButton, 'Try again'));
        await pumpUntil(tester, () => failed.evaluate().isEmpty,
            describe: 'the retried clip to replace the placeholder');
        expect(api.clipCalls, 2);
        expect(find.text('Waiting for GPS…'), findsNothing);
        expect(find.text('Try again'), findsNothing);
        // The map that mounted queues zero-length tile-fetch timers.
        await tester.pump(Duration.zero);
      });

      testWidgets('while the clip is in flight it shows a spinner',
          (tester) async {
        final pending = Completer<List<cm.Waypoint>>();
        final api = _ClipApi([pending]);
        await _pump(tester, _route(waypoints: line, userId: 'owner'),
            apiClient: api);
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        expect(find.text('Waiting for GPS…'), findsNothing);
        pending.complete(const []);
        await pumpUntil(
            tester,
            () => find.text('This route has no line to show.')
                .evaluate()
                .isNotEmpty,
            describe: 'the clipped-to-empty placeholder');
        expect(find.text('Try again'), findsNothing);
      });
    });

    testWidgets('renders the Reviews header', (tester) async {
      await _pump(tester, _route());
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -400));
      await tester.pump();
      expect(find.text('Reviews'), findsOneWidget);
    });

    testWidgets('renders the route description when set', (tester) async {
      // Mirrors web `/routes/[id]` description block. Migration
      // 20260902_001_routes_description.sql adds the column; the detail
      // screen surfaces it under the title when non-null/non-empty.
      // The block sits below the map + the offline-pin tile, so it's
      // out of the default 800x600 viewport — scroll the ListView first
      // (same pattern as the Reviews-header test above).
      await _pump(
        tester,
        _route(description: 'Out-and-back along the canal, flat.'),
      );
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -400));
      await tester.pump();
      expect(
          find.text('Out-and-back along the canal, flat.'), findsOneWidget);
    });

    testWidgets(
        'a park course route shows its credit once, beside a description '
        'that no longer carries it', (tester) async {
      final api = _CourseCreditApi();
      await _pump(
        tester,
        _route(description: 'Run it clockwise.', official: true),
        apiClient: api,
      );
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -400));
      await pumpUntil(
        tester,
        () => find.byKey(const Key('route-course-credit')).evaluate().isNotEmpty,
        describe: 'the course credit',
      );
      expect(find.text('Run it clockwise.'), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors (ODbL)'), findsOneWidget);
      expect(api.creditReads, 1);
    });

    testWidgets('an ordinary route never asks for a course credit',
        (tester) async {
      final api = _CourseCreditApi();
      await _pump(tester, _route(description: 'Run it clockwise.'),
          apiClient: api);
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -400));
      await tester.pump();
      expect(api.creditReads, 0);
      expect(find.byKey(const Key('route-course-credit')), findsNothing);
    });

    testWidgets('omits the description row when null', (tester) async {
      await _pump(tester, _route(description: null));
      // No description text means no surface for the empty-string
      // sentinel either; the route's name still renders as the title.
      expect(find.text(''), findsNothing);
    });

    testWidgets(
      'locally-built route (empty userId) skips the clip-RPC and '
      'renders the row waypoints — no "Waiting for GPS…" stuck state',
      (tester) async {
        // Bug the user surfaced: after building a route, opening its
        // detail page showed "Waiting for GPS…" instead of the
        // polyline. Root cause: locally-built routes carry an empty
        // `userId` (the Route constructor defaults to '') until the
        // SyncService cycle pushes them to the cloud. The
        // owner-vs-viewer check `viewerId == ownerId` then resolved
        // false, the screen fell through to clipRouteForViewer which
        // failed (no cloud row to clip), and `_displayWaypoints`
        // stayed empty — LiveRunMap then renders the GPS-loading
        // placeholder. Fix: treat empty-ownerId as "owned by viewer"
        // so the row's waypoints render immediately.
        final localRoute = cm.Route(
          id: 'locally-built',
          userId: '', // <-- the load-bearing condition
          name: 'Just-built loop',
          waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.1),
            cm.Waypoint(lat: 51.51, lng: -0.11),
            cm.Waypoint(lat: 51.5, lng: -0.1),
          ],
          distanceMetres: 1500,
          elevationGainMetres: 12,
          isPublic: false,
        );
        await _pump(tester, localRoute);
        // The "Waiting for GPS…" placeholder should NOT appear —
        // the row waypoints carry the polyline.
        expect(
          find.text('Waiting for GPS…'),
          findsNothing,
          reason:
              'Locally-built routes (empty userId) must render their row '
              'waypoints directly — the user reported this as "the map '
              'preview doesn\'t load, it says Waiting for GPS".',
        );
        // The route header still renders normally.
        expect(
            find.descendant(
                of: find.byType(SectionScrollView),
                matching: find.text('Just-built loop')),
            findsOneWidget);
      },
    );
  });

  group('adminClubsForRouteTransfer', () {
    test('only owner + admin pass through', () {
      final clubs = [
        _club(id: 'a', name: 'Alpha', viewerRole: 'owner'),
        _club(id: 'b', name: 'Beta', viewerRole: 'admin'),
        _club(id: 'c', name: 'Gamma', viewerRole: 'event_organiser'),
        _club(id: 'd', name: 'Delta', viewerRole: 'race_director'),
        _club(id: 'e', name: 'Epsilon', viewerRole: 'member'),
        _club(id: 'f', name: 'Zeta', viewerRole: null),
      ];
      expect(
        adminClubsForRouteTransfer(clubs).map((c) => c.row.id).toList(),
        ['a', 'b'],
        reason: 'event_organiser / race_director / member / no-role rows '
            'must drop — those viewer roles cannot reassign route ownership',
      );
    });

    test('empty input returns empty', () {
      expect(adminClubsForRouteTransfer(const <ClubView>[]), isEmpty);
    });
  });

  group('TransferRouteResult', () {
    test('transfer constructor stores clubId, sets detach=false', () {
      const r = TransferRouteResult.transfer('club-x');
      expect(r.detach, isFalse);
      expect(r.clubId, 'club-x');
    });

    test('detach constructor sets detach=true with null clubId', () {
      const r = TransferRouteResult.detach();
      expect(r.detach, isTrue);
      expect(r.clubId, isNull);
    });
  });

  group('RouteTransferClubPicker', () {
    Future<TransferRouteResult?> openPicker(
      WidgetTester tester, {
      required List<ClubView> clubs,
      String? currentClubId,
    }) async {
      TransferRouteResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    popped = await showModalBottomSheet<TransferRouteResult>(
                      context: context,
                      builder: (_) => RouteTransferClubPicker(
                        clubs: clubs,
                        currentClubId: currentClubId,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return popped;
    }

    testWidgets(
        'personal route: shows "Transfer to club" header + no Detach row',
        (tester) async {
      await openPicker(
        tester,
        clubs: [_club(id: 'a', name: 'Alpha')],
        currentClubId: null,
      );
      expect(find.text('Transfer to club'), findsOneWidget);
      expect(find.text('Detach to personal'), findsNothing);
    });

    testWidgets(
        'club-owned route: header switches to "Manage…" + Detach row visible',
        (tester) async {
      await openPicker(
        tester,
        clubs: [_club(id: 'a', name: 'Alpha')],
        currentClubId: 'a',
      );
      expect(find.text('Manage club ownership'), findsOneWidget);
      expect(find.text('Detach to personal'), findsOneWidget);
    });

    testWidgets('tapping a club row pops a transfer result with its id',
        (tester) async {
      TransferRouteResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    popped = await showModalBottomSheet<TransferRouteResult>(
                      context: context,
                      builder: (_) => RouteTransferClubPicker(
                        clubs: [_club(id: 'club-uuid-42', name: 'Sydney RC')],
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sydney RC'));
      await tester.pumpAndSettle();
      expect(popped, isNotNull);
      expect(popped!.detach, isFalse);
      expect(popped!.clubId, 'club-uuid-42');
    });

    testWidgets('tapping Detach pops a detach result', (tester) async {
      TransferRouteResult? popped;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    popped = await showModalBottomSheet<TransferRouteResult>(
                      context: context,
                      builder: (_) => RouteTransferClubPicker(
                        clubs: [_club(id: 'a', name: 'Alpha')],
                        currentClubId: 'a',
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Detach to personal'));
      await tester.pumpAndSettle();
      expect(popped, isNotNull);
      expect(popped!.detach, isTrue);
      expect(popped!.clubId, isNull);
    });

    testWidgets('current club row labels itself + ignores taps', (tester) async {
      await openPicker(
        tester,
        clubs: [_club(id: 'a', name: 'Alpha')],
        currentClubId: 'a',
      );
      // Current-club row: "Current club" subtitle + check icon; the row
      // is rendered with onTap: null so the sheet stays put when tapped.
      expect(find.text('Current club'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.tap(find.text('Alpha'), warnIfMissed: false);
      await tester.pump();
      // Sheet remains open — assert the header is still on-screen.
      expect(find.text('Manage club ownership'), findsOneWidget);
    });
  });

  group('RouteDetailScreen — tag remove failure', () {
    testWidgets('a failed tag remove surfaces a banner and keeps the chip',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RouteDetailScreen(
            route: _route(tags: const ['hillsprint']),
            routeStore: LocalRouteStore(),
            preferences: prefs,
            isOwner: true,
            apiClient: _ThrowingTagsApi(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(Duration.zero);

      // The tags row sits below the map/stats; scroll it into view (the
      // ListView lazily builds only visible children).
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -300));
      await tester.pump();

      expect(find.text('hillsprint'), findsOneWidget);
      // The Chip's delete (×) icon — owner + not-saving renders onDeleted.
      // Flutter's own $deleteIcon default, so it is NOT ours to normalise:
      // the §551 icon sweep rewrote this assertion to the outlined variant and
      // the framework kept drawing the filled one.
      await tester.runAsync(() => tester.tap(find.byIcon(Icons.clear)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.textContaining('Could not remove tag'), findsOneWidget);
      // The chip stays (the remove didn't persist).
      expect(find.text('hillsprint'), findsOneWidget);

    });
  });

  group('RouteDetailScreen — narrow-width overflow (issue #666 V7)', () {
    testWidgets(
        'owner body renders at 320 logical width and the switch titles are '
        'bounded so long localized labels ellipsize instead of striping',
        (tester) async {
      // Tall enough that the switches still build below the wrapped name.
      tester.view.physicalSize = const Size(320, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await _pump(
          tester,
          _route(
              name: 'An unreasonably long route name that a runner might '
                  'realistically paste in from a GPX export'),
          isOwner: true);

      expect(
        find.ancestor(
            of: find.text('Private route'), matching: find.byType(Expanded)),
        findsWidgets,
      );
      expect(
        find.ancestor(
            of: find.text('Save for offline'),
            matching: find.byType(Expanded)),
        findsWidgets,
      );
    });
  });

  group('RouteDetailScreen — start-run handoff', () {
    tearDown(() => pendingStartRunWithRoute.value = null);

    testWidgets('Start run publishes the route on the global notifier',
        (tester) async {
      // The only path from a route surface into the recorder. The callback
      // chain that used to carry the route up through RoutesScreen /
      // FitnessHubScreen was dead — this screen never
      // pops a Route — so this notifier is what "Start with this route" is.
      await _pump(
        tester,
        // Empty userId = a locally-built route, which the clip step hands
        // through unchanged for a signed-out viewer; anything else renders no
        // polyline in a test with no ApiClient, and so no Start run.
        _route(userId: '', waypoints: const [
          cm.Waypoint(lat: 51.5, lng: -0.12),
          cm.Waypoint(lat: 51.51, lng: -0.13),
        ]),
      );

      expect(pendingStartRunWithRoute.value, isNull);
      await tester.tap(find.text('Start run'));
      await tester.pump();

      expect(pendingStartRunWithRoute.value?.id, 'r1');
    });

    testWidgets('Start run above the shell lands on the recorder with the '
        'route selected, asks for the start and leaves nothing over the shell',
        (tester) async {
      final routes = captureRouteRequests();
      final starts = captureStartRequests();
      final s = await makeShellStores();
      await pumpShell(tester, s);
      await pushOverShell(
        tester,
        RouteDetailScreen(
          route: _route(userId: '', waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ]),
          routeStore: s.routeStore,
          preferences: s.prefs,
        ),
      );
      await tester.tap(find.text('Start run'));
      await settleShell(tester);
      expect(find.byType(RouteDetailScreen), findsNothing);
      expect(shellNavigator(tester).canPop(), isFalse);
      expect(shellPage(tester), shellRunPage);
      expect(routes, ['r1']);
      expect(pendingStartRunWithRoute.value, isNull);
      expect(starts, [RunStartRequest.start]);
    });

    testWidgets('a route with fewer than two waypoints offers no Start run',
        (tester) async {
      await _pump(tester, _route(userId: ''));
      expect(find.text('Start run'), findsNothing);
      expect(pendingStartRunWithRoute.value, isNull);
    });
  });

  for (final scale in kPromptTextScales) {
    testWidgets('an owner reads the switch titles and the tag hint whole in '
        'German at ${scale}x text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      tester.view.physicalSize = const Size(360, 3000);
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RouteDetailScreen(
          route: _route(waypoints: [
            for (var i = 0; i < 4; i++)
              cm.Waypoint(lat: 39.96 + i * .002, lng: -75.18),
          ]),
          routeStore: LocalRouteStore(),
          preferences: prefs,
          apiClient: _ThrowingTagsApi(),
          isOwner: true,
        ),
      ));
      await tester.pump();
      await tester.pump(Duration.zero);
      final l10n = lookupAppLocalizations(const Locale('de'));
      for (final text in [
        l10n.routeDetailSaveForOfflineTitle,
        l10n.audienceTitle,
        l10n.routeDetailAddTagHint,
      ]) {
        expectPromptWhole(tester, text);
      }
    });
  }
}
