import 'dart:async';
import 'dart:convert';

import 'package:core_models/core_models.dart'
    show ParkCourseListing, ParkCourseSummary;
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'apple_watch_route_bridge.dart' show AppleWatchRouteBridge;
import 'gate_crossing.dart' show Gate;
import 'live_course_timing.dart' show liveCourseGeometry;
import 'park_courses.dart' show courseOffersWayfinding;
import 'preferences.dart' show Preferences, VoiceCue;
import 'route_simplify.dart' show simplifyToBudget;

/// Courses one `/park_courses` push carries. Under the watch's own
/// `PARK_COURSES_MAX` (20) on purpose: the Wearable Data Layer refuses an
/// item past ~100 KB, and eight courses at [kMaxWearParkCourseWaypoints]
/// line points plus 50 checkpoints each come to about 90 KB of JSON, the
/// worst case. [kWearParkCoursesMaxBytes] still guards the total.
const int kMaxWearParkCourses = 8;

/// Line points per course on the push. The line is the map and the
/// "X to go" badge on the wrist, never the timing (that is the two lines and
/// the checkpoints, sent exact), so it is thinned by the same priority
/// Douglas-Peucker pass the Apple Watch's starred list uses, keeping both
/// ends. 200 points on a 10 km course is a vertex every ~50 m.
const int kMaxWearParkCourseWaypoints = 200;

/// The JSON text budget for `courses_json`, under the Data Layer's ~100 KB
/// per-item ceiling with room for the other two keys. The oldest course is
/// dropped until the list fits.
const int kWearParkCoursesMaxBytes = 90 * 1024;

/// The watch's receive rules (`ParkCourseBridge.kt`), restated so the phone
/// never sends a course the wrist would refuse. Held against
/// `fixtures/wear_park_courses_payload.json` by the test, which is the one
/// place both sides are read.
const int _kWatchMaxCheckpoints = 50;
const int _kWatchMaxWaypoints = 1000;
const double _kWatchMaxDistanceM = 1000000;
const double _kWatchMinHalfWidthM = 5;
const double _kWatchMaxHalfWidthM = 100;

double _round6(double v) => (v * 1e6).roundToDouble() / 1e6;

Map<String, Object> _gate(Gate g) => {
      'lat': g.lat,
      'lng': g.lng,
      'bearing_deg': g.bearingDeg,
      'half_width_m': g.halfWidthM,
    };

/// One course of the `/park_courses` push for [listing], or null when the
/// wrist could not time it: the phone's own live rule ([liveCourseGeometry])
/// and then every rule the watch reads by ([wearParkCourseReadable]).
///
/// Everything here is public catalogue data: the `global_segments` row's
/// lines, length and polyline, and the `park_courses` row's id, route id,
/// laps and checkpoints. No privacy-zone clipping applies, and nothing of the
/// runner's travels.
Map<String, Object?>? wearParkCourseFor(ParkCourseListing listing) {
  final geometry = liveCourseGeometry(listing);
  if (geometry == null) return null;
  final line = simplifyToBudget(
    geometry.points,
    maxPoints: kMaxWearParkCourseWaypoints,
  );
  final course = <String, Object?>{
    'id': listing.course.id,
    'route_id': listing.course.routeId,
    'name': listing.segment.name,
    'distance_m': geometry.distanceM,
    'laps': listing.course.laps,
    'start_gate': _gate(geometry.startGate!),
    'end_gate': _gate(geometry.endGate!),
    'checkpoints': [
      for (final c in geometry.checkpoints) {'lat': c.lat, 'lng': c.lng},
    ],
    'waypoints': [
      for (final w in line) {'lat': _round6(w.lat), 'lng': _round6(w.lng)},
    ],
  };
  return wearParkCourseReadable(course) ? course : null;
}

/// Whether the watch's `parseParkCourse` keeps [course] (a decoded JSON
/// object). A restatement of its rules, checked against the fixture's kept
/// and refused cases, so a writer change that would ship a refused course
/// fails here rather than on a wrist that silently drops the row.
bool wearParkCourseReadable(Object? course) {
  if (course is! Map) return false;
  String? str(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
  double? numOf(Object? v) =>
      v is num && v.toDouble().isFinite ? v.toDouble() : null;
  bool point(Object? v) {
    if (v is! Map) return false;
    final lat = numOf(v['lat']);
    final lng = numOf(v['lng']);
    return lat != null && lng != null && lat.abs() < 90 && lng.abs() <= 180;
  }

  bool gate(Object? v) {
    if (!point(v)) return false;
    final g = v as Map;
    final halfWidth = numOf(g['half_width_m']);
    return numOf(g['bearing_deg']) != null &&
        halfWidth != null &&
        halfWidth >= _kWatchMinHalfWidthM &&
        halfWidth <= _kWatchMaxHalfWidthM;
  }

  if (str(course['id']) == null || str(course['name']) == null) return false;
  final routeId = course['route_id'];
  if (routeId != null && str(routeId) == null) return false;
  final distance = numOf(course['distance_m']);
  if (distance == null || distance <= 0 || distance > _kWatchMaxDistanceM) {
    return false;
  }
  final laps = course['laps'];
  if (laps != null && (laps is! int || laps < 1 || laps > 1000)) return false;
  if (!gate(course['start_gate']) || !gate(course['end_gate'])) return false;
  final checkpoints = course['checkpoints'];
  if (checkpoints is! List || checkpoints.length > _kWatchMaxCheckpoints) {
    return false;
  }
  if (!checkpoints.every(point)) return false;
  final waypoints = course['waypoints'];
  if (waypoints is! List ||
      waypoints.length < 2 ||
      waypoints.length > _kWatchMaxWaypoints) {
    return false;
  }
  return waypoints.every(point);
}

/// The courses a push carries out of [newestFirst]: readable ones only, the
/// first of a repeated id, at most [kMaxWearParkCourses], and then the
/// oldest dropped until the JSON text fits [kWearParkCoursesMaxBytes].
List<Map<String, Object?>> pickWearParkCourses(
  List<Map<String, Object?>> newestFirst,
) {
  final seen = <String>{};
  final out = <Map<String, Object?>>[];
  for (final c in newestFirst) {
    if (out.length == kMaxWearParkCourses) break;
    if (!wearParkCourseReadable(c)) continue;
    if (!seen.add(c['id'] as String)) continue;
    out.add(c);
  }
  while (out.isNotEmpty &&
      utf8.encode(jsonEncode(out)).length > kWearParkCoursesMaxBytes) {
    out.removeLast();
  }
  return out;
}

/// Keeps both watches holding the park courses the runner is about to run
/// (#1446, decisions § 2595), so the wrist can time them live.
///
/// **Which courses.** The ones the runner pressed "Run this course" on,
/// newest first, up to [kMaxWearParkCourses], kept on the phone across
/// launches. That is the one signal on the phone that a runner means to run a
/// course (park courses cannot be starred: their routes belong to the
/// official club, and `is_starred` is per owner), the course being navigated
/// is always at the top, and it is all public catalogue geometry. Courses go
/// to the Wear OS picker as rows; the Apple Watch holds one armed course, so
/// it gets the one being navigated, with its line as the armed route.
///
/// **When.** On every Run this course, on startup (so a watch paired since, or a
/// list a failed push left behind, catches up), on every full catalogue read
/// ([catalogueRead]: a course pulled or closed since leaves the wrist, one
/// edited since is sent as it now stands), and on sign-out, which empties the
/// list on both wrists: which parks someone runs is theirs.
///
/// **In order.** Every operation runs after the one asked for before it
/// ([_serial]). Each reads the stored list, awaits, then writes it and
/// pushes, so two in flight at once lost a course, and a sign-out landing
/// inside a Navigate was undone by its write: the departing runner's list
/// stayed on the phone, on the Wear OS wrist, and (on an iPhone) as the
/// armed course (decisions § 2715).
///
/// **The voice switch.** Every Wear OS push also carries the phone's
/// effective `voice_cue_types.park_course` (`park_course_voice`), and a
/// change of it re-sends the list: the phone's "Park courses" switch writes
/// the phone's device bag, which the watch never reads, so without it a mute
/// on the phone would not reach the wrist (decisions § 2652). The watch
/// prefers it to its universal-bag read. The master voice switch
/// (`voice_feedback_enabled`, [Preferences.audioCues]) has the same gap and
/// rides the same item the same way (decisions § 2656): the item is the one
/// the phone states on every launch and the watch keeps for a cold start.
/// Each value is sent only once the phone knows it (a server-hydrated sync
/// applied, a settings bag named it, or the runner set it here), never the
/// default a fresh install holds before its first sync.
///
/// Fire-and-forget throughout. Nothing on the phone waits on it, and every
/// failure is logged and left for the next push; recording and the run
/// screen never touch it.
class WatchParkCourses {
  factory WatchParkCourses() => _instance;

  WatchParkCourses._();

  static final WatchParkCourses _instance = WatchParkCourses._();

  @visibleForTesting
  static const String wearChannelName = 'run_app/wear_park_courses';

  @visibleForTesting
  static const String prefsKey = 'watch_park_courses_v1';

  static const _wear = MethodChannel(wearChannelName);

  /// The last `courses_json` and voice values that reached the native side.
  String? _lastPushed;
  bool? _lastVoice;
  bool? _lastMasterVoice;
  String? _lastOwner;

  Preferences? _preferences;

  /// The signed-in account. Every push names it, and the watch lists the
  /// courses only for that account (decisions § 3759).
  String? Function()? currentUserIdProvider;

  /// The last operation asked for; the next one starts when it settles.
  Future<void> _tail = Future<void>.value();

  /// Run [op] once every operation asked for before it has finished. Each
  /// op catches its own failures, and the chain ignores any that escape, so
  /// one failure never stalls the ops behind it.
  Future<void> _serial(Future<void> Function() op) {
    final next = _tail.then((_) => op()).catchError((Object e) {
      debugPrint('watch park courses op failed: $e');
    });
    _tail = next;
    return next;
  }

  @visibleForTesting
  void resetForTest() {
    _preferences?.removeListener(_onPreferences);
    _preferences = null;
    _lastPushed = null;
    _lastVoice = null;
    _lastMasterVoice = null;
    _lastOwner = null;
    currentUserIdProvider = null;
    _tail = Future<void>.value();
  }

  /// State the stored list to the Wear OS watch, and follow [preferences]'s
  /// park course voice switch from now on. Called at startup, and again at a
  /// sign-in so the list names the account that has arrived.
  Future<void> attach({Preferences? preferences}) {
    if (preferences != null && !identical(preferences, _preferences)) {
      _preferences?.removeListener(_onPreferences);
      _preferences = preferences..addListener(_onPreferences);
    }
    return _serial(() async {
      _lastPushed = null;
      _lastVoice = null;
      _lastMasterVoice = null;
      _lastOwner = null;
      await _publishWear(await _load());
    });
  }

  /// The phone's effective park course voice switch: universal then device
  /// bag as `SettingsSyncService` applied them, absent = on. Null with no
  /// [Preferences] attached, or while the phone holds only the default
  /// (no server-hydrated sync applied, no bag named it, not set here), which
  /// leaves the watch on its own bag read (decisions § 2656).
  bool? get _voice {
    final p = _preferences;
    if (p == null || !p.voiceCueKnown(VoiceCue.parkCourse)) return null;
    return p.voiceCueEnabled(VoiceCue.parkCourse);
  }

  /// The phone's effective master voice switch (`voice_feedback_enabled`,
  /// universal then device as applied); null on the same terms as [_voice].
  bool? get _masterVoice {
    final p = _preferences;
    if (p == null || !p.audioCuesKnown) return null;
    return p.audioCues;
  }

  /// Any preference change: re-send only when a voice switch moved.
  void _onPreferences() {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    if (_lastPushed == null ||
        (_voice == _lastVoice && _masterVoice == _lastMasterVoice)) {
      return;
    }
    unawaited(_serial(() async => _publishWear(await _load())));
  }

  /// The runner pressed "Run this course" on [listing].
  Future<void> courseNavigated(ParkCourseListing listing) =>
      _serial(() async {
        try {
          switch (defaultTargetPlatform) {
            case TargetPlatform.android:
              final course = wearParkCourseFor(listing);
              if (course == null) {
                debugPrint('park course ${listing.course.id}: not timeable '
                    'on a watch, not sent');
                return;
              }
              final list = pickWearParkCourses([
                course,
                for (final c in await _load())
                  if (c['id'] != course['id']) c,
              ]);
              await _save(list);
              await _publishWear(list);
            case TargetPlatform.iOS:
              await AppleWatchRouteBridge.armParkCourse(listing);
            default:
              return;
          }
        } catch (e) {
          debugPrint('watch park course push failed: $e');
        }
      });

  /// The phone read the whole catalogue ([all], every listed park course as
  /// the park lists read it: its facts and a preview, never its line;
  /// decisions § 2706). Each stored course is restated from its current
  /// rows: one no longer listed (pulled, or its segment gone) or closed since
  /// leaves the list, and every other is read whole by id through [load] and
  /// sent as it now stands (a moved line, new checkpoints, a rename). A
  /// course whose read fails is kept as stored and logged, never dropped: a
  /// network blip must not take a course off the wrist. Only a full read can
  /// say a course is gone, so a single park's read must not call this.
  /// Nothing is read when no course is stored, and nothing is sent when the
  /// list comes out the same.
  ///
  /// On an iPhone the same rule holds for the Apple Watch's one armed course
  /// ([AppleWatchRouteBridge.armedParkCourse]): pulled or closed, it is
  /// cleared off the wrist; still listed, it is read whole and re-armed only
  /// when what the wrist would be told differs from what it holds; a failed
  /// read keeps it (decisions § 2716).
  Future<void> catalogueRead(
    List<ParkCourseSummary> all, {
    required Future<ParkCourseListing?> Function(String courseId) load,
  }) =>
      _serial(() async {
        final byId = {for (final s in all) s.id: s};
        switch (defaultTargetPlatform) {
          case TargetPlatform.android:
            await _catalogueReadWear(byId, load);
          case TargetPlatform.iOS:
            await _catalogueReadApple(byId, load);
          default:
            return;
        }
      });

  Future<void> _catalogueReadApple(
    Map<String, ParkCourseSummary> byId,
    Future<ParkCourseListing?> Function(String courseId) load,
  ) async {
    final armed = await AppleWatchRouteBridge.armedParkCourse();
    if (armed == null) return;
    final id = armed['course_id'];
    final listed = id is String ? byId[id] : null;
    if (listed == null || !courseOffersWayfinding(listed.status)) {
      await AppleWatchRouteBridge.clearParkCourse();
      return;
    }
    final ParkCourseListing? whole;
    try {
      whole = await load(listed.id);
    } catch (e) {
      debugPrint('Apple Watch park course: reading $id failed, kept: $e');
      return;
    }
    if (whole == null || !courseOffersWayfinding(whole.course.status)) {
      await AppleWatchRouteBridge.clearParkCourse();
      return;
    }
    // No longer timeable on the wrist (a line or checkpoint edited out of
    // reach): clear it rather than leave it timing by the old lines.
    final course = AppleWatchRouteBridge.encodeParkCourseForWatch(whole);
    if (course == null) {
      await AppleWatchRouteBridge.clearParkCourse();
      return;
    }
    if (jsonEncode(course) == jsonEncode(armed)) return;
    await AppleWatchRouteBridge.armParkCourse(whole);
  }

  Future<void> _catalogueReadWear(
    Map<String, ParkCourseSummary> byId,
    Future<ParkCourseListing?> Function(String courseId) load,
  ) async {
    final stored = await _load();
    if (stored.isEmpty) return;
    final next = <Map<String, Object?>>[];
    for (final c in stored) {
      final id = c['id'];
      final listed = id is String ? byId[id] : null;
      if (listed == null || !courseOffersWayfinding(listed.status)) {
        continue;
      }
      final ParkCourseListing? whole;
      try {
        whole = await load(listed.id);
      } catch (e) {
        debugPrint('watch park courses: reading $id failed, kept: $e');
        next.add(c);
        continue;
      }
      if (whole == null || !courseOffersWayfinding(whole.course.status)) {
        continue;
      }
      if (wearParkCourseFor(whole) case final course?) next.add(course);
    }
    final list = pickWearParkCourses(next);
    if (jsonEncode(list) == jsonEncode(stored)) return;
    await _save(list);
    await _publishWear(list);
  }

  /// Sign-out: forget the list and empty it on both wrists.
  Future<void> clear() => _serial(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(prefsKey);
        } catch (e) {
          debugPrint('watch park courses clear failed: $e');
        }
        await _publishWear(const []);
        await AppleWatchRouteBridge.clearParkCourse();
      });

  Future<List<Map<String, Object?>>> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return pickWearParkCourses([
        for (final c in decoded)
          if (c is Map) c.cast<String, Object?>(),
      ]);
    } catch (e) {
      debugPrint('watch park courses read failed: $e');
      return const [];
    }
  }

  Future<void> _save(List<Map<String, Object?>> list) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, jsonEncode(list));
    } catch (e) {
      debugPrint('watch park courses write failed: $e');
    }
  }

  /// An empty list is a value: it clears the watch's course rows.
  Future<void> _publishWear(List<Map<String, Object?>> list) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final json = jsonEncode(list);
    final voice = _voice;
    final master = _masterVoice;
    final viewerId = currentUserIdProvider?.call();
    final owner = viewerId == null || viewerId.isEmpty ? null : viewerId;
    if (json == _lastPushed &&
        voice == _lastVoice &&
        master == _lastMasterVoice &&
        owner == _lastOwner) {
      return;
    }
    try {
      await _wear.invokeMethod<void>('push', {
        'courses_json': json,
        'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
        'park_course_voice': ?voice,
        'voice_feedback_enabled': ?master,
        'user_id': ?owner,
      });
      _lastPushed = json;
      _lastVoice = voice;
      _lastMasterVoice = master;
      _lastOwner = owner;
    } on MissingPluginException catch (e) {
      debugPrint('wear park courses push has no native side: $e');
    } on PlatformException catch (e) {
      // No Play services or no paired watch: the phone is unaffected.
      debugPrint('wear park courses push refused: $e');
    }
  }
}
