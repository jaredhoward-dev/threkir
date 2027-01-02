// The park courses the phone puts on the Wear OS watch (`/park_courses`):
// the writer held to the fixture the watch's reader is held to
// (`fixtures/wear_park_courses_payload.json`), the courses it picks, and the
// bridge that delivers them on Navigate, at startup and on sign-out.

import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/apple_watch_route_bridge.dart';
import '../lib/preferences.dart';
import '../lib/watch_park_courses.dart';

final Map<String, dynamic> _fixture = jsonDecode(
  File('../../fixtures/wear_park_courses_payload.json').readAsStringSync(),
) as Map<String, dynamic>;

/// Through JSON text, so the comparison is of what reaches the channel.
dynamic _wire(Object? value) => jsonDecode(jsonEncode(value));

Map<String, dynamic> _beaverLake() =>
    ((_fixture['cases'] as List).first['courses_json'] as List).first
        as Map<String, dynamic>;

/// A fixture course as the rows the phone reads it from: the
/// `global_segments` row (lines, length, polyline) and the `park_courses`
/// row (id, route id, laps, checkpoints).
ParkCourseListing _listingFrom(
  Map<String, dynamic> c, {
  String? id,
  String status = 'open',
}) {
  final start = c['start_gate'] as Map<String, dynamic>;
  final end = c['end_gate'] as Map<String, dynamic>;
  return ParkCourseListing(
    course: ParkCourseRow.fromJson({
      'id': id ?? c['id'],
      'park_id': 'park-1',
      'global_segment_id': 'seg-1',
      'route_id': c['route_id'],
      'slug': 'course',
      'course_shape': 'loop',
      'status': status,
      'geometry_source': 'osm',
      'seasonal_closures': const <dynamic>[],
      'checkpoints': c['checkpoints'],
      'created_at': '2026-11-20T00:00:00Z',
      'laps': c['laps'],
    }),
    segment: GlobalSegmentRow.fromJson({
      'id': 'seg-1',
      'name': c['name'],
      'waypoints': c['waypoints'],
      'distance_m': c['distance_m'],
      'surface': 'trail',
      'is_active': true,
      'created_at': '2026-11-20T00:00:00Z',
      'start_gate_lat': start['lat'],
      'start_gate_lng': start['lng'],
      'start_gate_bearing_deg': start['bearing_deg'],
      'start_gate_half_width_m': start['half_width_m'],
      'end_gate_lat': end['lat'],
      'end_gate_lng': end['lng'],
      'end_gate_bearing_deg': end['bearing_deg'],
      'end_gate_half_width_m': end['half_width_m'],
    }),
  );
}

/// `repeat_course` / `repeat` expanded as the fixture's schema says.
List<Object?> _caseCourses(Map<String, dynamic> c) {
  final out = <Object?>[...(c['courses_json'] as List)];
  final repeat = c['repeat_course'] as Map<String, dynamic>?;
  if (repeat != null) {
    final base = repeat['course'] as Map<String, dynamic>;
    for (var i = 0; i < (repeat['count'] as int); i++) {
      out.add({...base, 'id': '${base['id']}$i'});
    }
  }
  return out;
}

Object? _rejected(Map<String, dynamic> c) {
  final course = Map<String, dynamic>.from(c['course'] as Map);
  final repeat = c['repeat'] as Map<String, dynamic>?;
  if (repeat != null) {
    course[repeat['field'] as String] = [
      for (var i = 0; i < (repeat['count'] as int); i++) repeat['point'],
    ];
  }
  return course;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the fixture the watch reads by', () {
    test('every case keeps the ids the watch keeps', () {
      for (final c in (_fixture['cases'] as List).cast<Map<String, dynamic>>()) {
        // The watch's own walk: readable courses, first of an id, at most
        // its 20. The phone's cap is lower, so it is not applied here.
        final seen = <String>{};
        final kept = [
          for (final course in _caseCourses(c))
            if (wearParkCourseReadable(course) &&
                seen.add((course as Map)['id'] as String))
              course['id'] as String,
        ].take(20).toList();
        expect(kept, c['expected'], reason: c['name'] as String);
      }
    });

    test('every course the watch refuses, the phone refuses too', () {
      final rejected =
          (_fixture['rejected_courses'] as List).cast<Map<String, dynamic>>();
      expect(rejected, isNotEmpty);
      for (final c in rejected) {
        expect(wearParkCourseReadable(_rejected(c)), isFalse,
            reason: c['name'] as String);
      }
    });

    test('the writer builds the fixture course from the rows, key for key',
        () {
      final fixtureCourse = _beaverLake();
      expect(
        _wire(wearParkCourseFor(_listingFrom(fixtureCourse))),
        fixtureCourse,
      );
    });

    test('a course with no laps or route sends both as null, as the watch '
        'reads them', () {
      final minimal = ((_fixture['cases'] as List).first['courses_json']
          as List)[1] as Map<String, dynamic>;
      expect(_wire(wearParkCourseFor(_listingFrom(minimal))), minimal);
    });
  });

  group('wearParkCourseFor', () {
    test('a course the wrist cannot box-time is not sent', () {
      final noEnd = {
        ..._beaverLake(),
        'end_gate': <String, dynamic>{
          ...(_beaverLake()['end_gate'] as Map<String, dynamic>),
          'bearing_deg': null,
        },
      };
      expect(wearParkCourseFor(_listingFrom(noEnd)), isNull);
      final narrow = {
        ..._beaverLake(),
        'start_gate': <String, dynamic>{
          ...(_beaverLake()['start_gate'] as Map<String, dynamic>),
          'half_width_m': 4,
        },
      };
      expect(wearParkCourseFor(_listingFrom(narrow)), isNull);
    });

    test('a dense line is thinned to the budget, both ends kept', () {
      final dense = [
        for (var i = 0; i < 1500; i++)
          {'lat': 37.0 + i * 1e-5, 'lng': -77.0 + (i % 9) * 1e-6},
      ];
      final course =
          wearParkCourseFor(_listingFrom({..._beaverLake(), 'waypoints': dense}))!;
      final line = course['waypoints'] as List;
      expect(line.length, lessThanOrEqualTo(kMaxWearParkCourseWaypoints));
      expect(_wire(line.first), {'lat': 37.0, 'lng': -77.0});
      expect((line.last as Map)['lat'], closeTo(37.01499, 1e-6));
    });
  });

  group('pickWearParkCourses', () {
    Map<String, Object?> course(String id) =>
        (_wire(_beaverLake()) as Map<String, dynamic>)..['id'] = id;

    test('newest first, first of an id, at most the phone cap', () {
      final picked = pickWearParkCourses([
        course('a'),
        course('a'),
        for (var i = 0; i < 12; i++) course('c$i'),
      ]);
      expect(picked.length, kMaxWearParkCourses);
      expect(picked.map((c) => c['id']).take(3), ['a', 'c0', 'c1']);
    });

    test('drops the oldest until the list fits the Data Layer budget', () {
      final heavy = {
        ...course('x'),
        'waypoints': [
          for (var i = 0; i < 1000; i++)
            {'lat': 37.123456789012 + i * 1e-5, 'lng': -77.123456789012},
        ],
      };
      final picked = pickWearParkCourses([
        for (var i = 0; i < kMaxWearParkCourses; i++) {...heavy, 'id': 'h$i'},
      ]);
      expect(picked, isNotEmpty);
      expect(picked.length, lessThan(kMaxWearParkCourses));
      expect(utf8.encode(jsonEncode(picked)).length,
          lessThanOrEqualTo(kWearParkCoursesMaxBytes));
      expect(picked.first['id'], 'h0');
    });

    test('leaves out anything the watch would refuse', () {
      expect(pickWearParkCourses([{...course('a'), 'name': ' '}]), isEmpty);
    });
  });

  group('WatchParkCourses', () {
    const wear = MethodChannel(WatchParkCourses.wearChannelName);
    const apple = MethodChannel(AppleWatchRouteBridge.channelName);
    late List<MethodCall> wearCalls;
    late List<MethodCall> appleCalls;
    Object? wearThrows;

    List<String> pushedIds(MethodCall call) => [
          for (final c in jsonDecode(
              (call.arguments as Map)['courses_json'] as String) as List)
            (c as Map)['id'] as String,
        ];

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      WatchParkCourses().resetForTest();
      wearCalls = [];
      appleCalls = [];
      wearThrows = null;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(wear, (call) async {
        wearCalls.add(call);
        if (wearThrows != null) throw wearThrows!;
        return null;
      });
      messenger.setMockMethodCallHandler(apple, (call) async {
        appleCalls.add(call);
        return call.method == 'available' ? true : null;
      });
    });

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(wear, null);
      messenger.setMockMethodCallHandler(apple, null);
      debugDefaultTargetPlatformOverride = null;
    });

    test('Navigate puts the course at the top of the list on Wear OS',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final bridge = WatchParkCourses();
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'b'));
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(wearCalls.map(pushedIds).toList(), [
        ['a'],
        ['b', 'a'],
        ['a', 'b'],
      ]);
      final args = wearCalls.last.arguments as Map;
      expect(args.keys.toSet(), {'courses_json', 'updated_at_ms'});
      expect(appleCalls, isEmpty);
    });

    test('startup restates the stored list once, and not again unchanged',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      wearCalls.clear();
      await WatchParkCourses().attach();
      expect(wearCalls.map(pushedIds).toList(), [
        ['a'],
      ]);
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(wearCalls, hasLength(1));
    });

    test('the list names its account, and is sent again for another',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final bridge = WatchParkCourses();
      String? viewer;
      bridge.currentUserIdProvider = () => viewer;
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect((wearCalls.single.arguments as Map).containsKey('user_id'),
          isFalse);

      viewer = 'u1';
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(wearCalls, hasLength(2));
      expect((wearCalls.last.arguments as Map)['user_id'], 'u1');

      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(wearCalls, hasLength(2));
    });

    test('sign-out empties the list on the watch and on the phone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      await WatchParkCourses().clear();
      expect(pushedIds(wearCalls.last), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(WatchParkCourses.prefsKey), isNull);
    });

    // Every operation runs in the order it was asked for. Navigate reads the
    // stored list, then writes it back; a sign-out landing between the two
    // used to be undone by the write, so the departing runner's courses
    // stayed on the phone and went back to the wrist at the next launch.
    test('a sign-out asked for during a Navigate still empties both sides',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final bridge = WatchParkCourses();
      await bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      await Future.wait([
        bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'b')),
        bridge.clear(),
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(WatchParkCourses.prefsKey), isNull);
      expect(pushedIds(wearCalls.last), isEmpty);
    });

    test('two Navigates in flight at once keep both courses', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final bridge = WatchParkCourses();
      await Future.wait([
        bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a')),
        bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'b')),
      ]);
      expect(pushedIds(wearCalls.last), ['b', 'a']);
      await bridge.attach();
      expect(pushedIds(wearCalls.last), ['b', 'a']);
    });

    test('on an iPhone, a sign-out asked for during an arm clears the course '
        'last', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      // The reachability check is a real round trip to the native side.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(apple, (call) async {
        appleCalls.add(call);
        if (call.method != 'available') return null;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return true;
      });
      final bridge = WatchParkCourses();
      await Future.wait([
        bridge.courseNavigated(_listingFrom(_beaverLake(), id: 'a')),
        bridge.clear(),
      ]);
      final courses = [
        for (final c in appleCalls)
          if (c.method == 'push_park_course')
            (c.arguments as Map)['park_course'] as Map,
      ];
      expect(courses, hasLength(2));
      expect(courses.last, isEmpty);
    });

    ParkCourseListing listing(String id,
            {String status = 'open', String? name}) =>
        _listingFrom({..._beaverLake(), if (name != null) 'name': name},
            id: id, status: status);

    // The park lists' row for a course: its facts, never its line
    // (decisions § 2706).
    ParkCourseSummary summary(ParkCourseListing l) => ParkCourseSummary(
          id: l.course.id,
          parkId: l.course.parkId,
          slug: l.course.slug,
          status: l.course.status,
          courseShape: l.course.courseShape,
          segmentId: l.segment.id,
          name: l.segment.name,
          distanceM: l.segment.distanceM,
        );

    // The catalogue as listed, and the loader that reads each course whole
    // by id, recording what it was asked for.
    Future<List<String>> read(List<ParkCourseListing> catalogue,
        {Set<String> failing = const {}}) async {
      final asked = <String>[];
      await WatchParkCourses().catalogueRead(
        [for (final l in catalogue) summary(l)],
        load: (id) async {
          asked.add(id);
          if (failing.contains(id)) throw StateError('network down');
          for (final l in catalogue) {
            if (l.course.id == id) return l;
          }
          return null;
        },
      );
      return asked;
    }

    group('a catalogue read', () {
      setUp(() async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final bridge = WatchParkCourses();
        await bridge.courseNavigated(listing('a'));
        await bridge.courseNavigated(listing('b'));
        await bridge.courseNavigated(listing('c'));
        wearCalls.clear();
      });

      test('drops a course pulled from the catalogue or closed since',
          () async {
        final asked = await read([
          listing('a'),
          listing('b', status: 'closed'),
        ]);
        expect(asked, ['a'], reason: 'a gone or closed course is not read');
        expect(pushedIds(wearCalls.single), ['a']);
        final prefs = await SharedPreferences.getInstance();
        final stored =
            jsonDecode(prefs.getString(WatchParkCourses.prefsKey)!) as List;
        expect([for (final c in stored) (c as Map)['id']], ['a']);
      });

      test('keeps a seasonal course, and sends each course read whole as it '
          'now stands', () async {
        await read([
          listing('a', name: 'Renamed loop'),
          listing('b', status: 'seasonal'),
          listing('c'),
        ]);
        final pushed =
            jsonDecode((wearCalls.single.arguments as Map)['courses_json']
                as String) as List;
        expect([for (final c in pushed) (c as Map)['id']], ['c', 'b', 'a']);
        expect((pushed.last as Map)['name'], 'Renamed loop');
      });

      test('an unchanged catalogue sends nothing', () async {
        await read([listing('a'), listing('b'), listing('c')]);
        expect(wearCalls, isEmpty);
      });

      test('a course whose read fails stays on the wrist as it was', () async {
        final asked = await read(
          [listing('a', name: 'Renamed loop'), listing('b'), listing('c')],
          failing: {'a'},
        );
        expect(asked, ['c', 'b', 'a']);
        expect(wearCalls, isEmpty, reason: 'the list came out the same');
        final prefs = await SharedPreferences.getInstance();
        final stored =
            jsonDecode(prefs.getString(WatchParkCourses.prefsKey)!) as List;
        expect([for (final c in stored) (c as Map)['id']], ['c', 'b', 'a']);
        expect((stored.last as Map)['name'], isNot('Renamed loop'));
      });

      test('with no course stored it reads none', () async {
        await WatchParkCourses().clear();
        wearCalls.clear();
        expect(await read([listing('a'), listing('b')]), isEmpty);
        expect(wearCalls, isEmpty);
      });
    });

    // The Apple Watch holds one armed course. The phone used to keep no
    // record of it, so a course pulled or closed after it was armed stayed
    // on the wrist until the next arm or sign-out (decisions § 2716).
    group('on an iPhone, a catalogue read', () {
      List<Map<dynamic, dynamic>> courses() => [
            for (final c in appleCalls)
              if (c.method == 'push_park_course')
                (c.arguments as Map)['park_course'] as Map,
          ];

      Future<Object?> armedId() async =>
          (await AppleWatchRouteBridge.armedParkCourse())?['course_id'];

      setUp(() async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await WatchParkCourses().courseNavigated(listing('a'));
        expect(await armedId(), 'a');
        appleCalls.clear();
      });

      test('clears a course pulled from the catalogue', () async {
        expect(await read([listing('b')]), isEmpty);
        expect(courses(), [isEmpty]);
        expect(await AppleWatchRouteBridge.armedParkCourse(), isNull);
      });

      test('clears a course closed since', () async {
        expect(await read([listing('a', status: 'closed')]), isEmpty);
        expect(courses(), [isEmpty]);
        expect(await AppleWatchRouteBridge.armedParkCourse(), isNull);
      });

      test('clears a course the by-id read finds closed', () async {
        final closed = listing('a', status: 'closed');
        await WatchParkCourses().catalogueRead(
          [summary(listing('a'))],
          load: (_) async => closed,
        );
        expect(courses(), [isEmpty]);
      });

      test('an unchanged course sends nothing', () async {
        expect(await read([listing('a'), listing('b')]), ['a']);
        expect(appleCalls, isEmpty);
        expect(await armedId(), 'a');
      });

      test('re-arms a course edited since, as it now stands', () async {
        await read([listing('a', name: 'Renamed loop')]);
        expect(courses().single['course_name'], 'Renamed loop');
        expect(appleCalls.map((c) => c.method),
            containsAllInOrder(['push_park_course', 'push']));
        final armed = await AppleWatchRouteBridge.armedParkCourse();
        expect(armed?['course_name'], 'Renamed loop');
        appleCalls.clear();
        await read([listing('a', name: 'Renamed loop')]);
        expect(appleCalls, isEmpty, reason: 'now the wrist holds it');
      });

      test('a course whose read fails stays armed as it was', () async {
        expect(
          await read([listing('a', name: 'Renamed loop')], failing: {'a'}),
          ['a'],
        );
        expect(appleCalls, isEmpty);
        expect(await armedId(), 'a');
      });

      test('a plain route armed since leaves nothing to refresh', () async {
        await AppleWatchRouteBridge.push(
          id: 'route-1',
          name: 'Canal loop',
          distanceMetres: 1000,
          points: const [
            Waypoint(lat: 51.5, lng: -0.12),
            Waypoint(lat: 51.51, lng: -0.12),
          ],
        );
        expect(await AppleWatchRouteBridge.armedParkCourse(), isNull);
        appleCalls.clear();
        expect(await read([listing('a', name: 'Renamed loop')]), isEmpty);
        expect(appleCalls, isEmpty,
            reason: "re-arming the course would replace the runner's route");
      });

      test('sign-out forgets the armed course even when the watch refuses '
          'the clear', () async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(apple, (call) async {
          appleCalls.add(call);
          throw PlatformException(code: 'watch_unavailable');
        });
        await WatchParkCourses().clear();
        expect(await AppleWatchRouteBridge.armedParkCourse(), isNull);
        appleCalls.clear();
        expect(await read([listing('a', name: 'Renamed loop')]), isEmpty);
        expect(appleCalls, isEmpty);
      });
    });

    test('a refused push is logged and tried again on the next one',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      wearThrows = PlatformException(code: 'put_failed');
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      wearThrows = null;
      await WatchParkCourses().attach();
      expect(wearCalls, hasLength(2));
    });

    test('a course the wrist cannot time leaves the list alone', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchParkCourses().courseNavigated(_listingFrom({
        ..._beaverLake(),
        'distance_m': 0,
      }));
      expect(wearCalls, isEmpty);
    });

    // Decisions § 2652: the phone's "Park courses" voice switch writes the
    // phone's device bag, which the watch never reads, so the push carries
    // the phone's effective value under the fixture's key.
    test('the push carries the phone\'s park course voice switch', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final voice = _fixture['voice'] as Map<String, dynamic>;
      expect(voice['key'], 'park_course_voice');
      final prefs = Preferences();
      await prefs.init();
      await prefs.setVoiceCueEnabled(VoiceCue.parkCourse, false);
      await WatchParkCourses().attach(preferences: prefs);
      final args = wearCalls.single.arguments as Map;
      expect(args.keys.toSet(),
          {'courses_json', 'updated_at_ms', voice['key']},
          reason: 'the master switch is not known yet, so it is left out');
      expect(args[voice['key']], isFalse);
    });

    test('turning the switch re-sends the list; another cue does not',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final prefs = Preferences();
      await prefs.init();
      await prefs.markVoiceSettingsSynced();
      await WatchParkCourses().attach(preferences: prefs);
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect((wearCalls.last.arguments as Map)['park_course_voice'], isTrue);
      wearCalls.clear();

      await prefs.setVoiceCueEnabled(VoiceCue.splits, false);
      await pumpEventQueue();
      expect(wearCalls, isEmpty, reason: 'not the park course switch');

      await prefs.setVoiceCueEnabled(VoiceCue.parkCourse, false);
      await pumpEventQueue();
      expect(wearCalls, hasLength(1));
      final args = wearCalls.single.arguments as Map;
      expect(args['park_course_voice'], isFalse);
      expect(pushedIds(wearCalls.single), ['a'], reason: 'the same list');

      await prefs.setVoiceCueEnabled(VoiceCue.parkCourse, false);
      await pumpEventQueue();
      expect(wearCalls, hasLength(1), reason: 'unchanged, not re-sent');
    });

    // Decisions § 2656: the master voice switch has the same device-bag gap
    // and rides the same item under the fixture's `master_voice.key`.
    test('the push carries the phone\'s master voice switch', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final master = _fixture['master_voice'] as Map<String, dynamic>;
      expect(master['key'], 'voice_feedback_enabled');
      final prefs = Preferences();
      await prefs.init();
      await prefs.setAudioCues(false);
      await WatchParkCourses().attach(preferences: prefs);
      final args = wearCalls.single.arguments as Map;
      expect(args[master['key']], isFalse);
      expect(args.containsKey('park_course_voice'), isFalse,
          reason: 'the cue switch is its own value, not known yet');
    });

    test('turning the master switch re-sends the list', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final prefs = Preferences();
      await prefs.init();
      await prefs.markVoiceSettingsSynced();
      await WatchParkCourses().attach(preferences: prefs);
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(
          (wearCalls.last.arguments as Map)['voice_feedback_enabled'], isTrue);
      wearCalls.clear();

      await prefs.setAudioCues(false);
      await pumpEventQueue();
      expect(wearCalls, hasLength(1));
      final args = wearCalls.single.arguments as Map;
      expect(args['voice_feedback_enabled'], isFalse);
      expect(pushedIds(wearCalls.single), ['a'], reason: 'the same list');

      await prefs.setAudioCues(false);
      await pumpEventQueue();
      expect(wearCalls, hasLength(1), reason: 'unchanged, not re-sent');
    });

    // Decisions § 2656: a fresh install holds the launch defaults (on)
    // until its first sync; sending those would override a mute the runner
    // set elsewhere, so each key waits until the phone knows its value.
    test('each voice key is sent only once the phone knows it', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final keys = [
        (_fixture['voice'] as Map<String, dynamic>)['key'] as String,
        (_fixture['master_voice'] as Map<String, dynamic>)['key'] as String,
      ];
      final cases =
          (_fixture['phone_known'] as List).cast<Map<String, dynamic>>();
      expect(cases, isNotEmpty);
      for (final c in cases) {
        SharedPreferences.setMockInitialValues({});
        WatchParkCourses().resetForTest();
        wearCalls.clear();
        final prefs = Preferences();
        await prefs.init();
        if (c['server_synced'] == true) await prefs.markVoiceSettingsSynced();
        if (c['set_on_phone'] == true) {
          await prefs.setAudioCues(false);
          await prefs.setVoiceCueEnabled(VoiceCue.parkCourse, false);
        }
        await WatchParkCourses().attach(preferences: prefs);
        final args = wearCalls.single.arguments as Map;
        for (final k in keys) {
          expect(args.containsKey(k), c['sent'], reason: '${c['name']}: $k');
        }
      }
    });

    test('a sync landing after launch sends the values it made known',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final prefs = Preferences();
      await prefs.init();
      await WatchParkCourses().attach(preferences: prefs);
      expect(wearCalls.single.arguments as Map,
          isNot(contains('voice_feedback_enabled')));
      wearCalls.clear();

      await prefs.markVoiceSettingsSynced();
      await pumpEventQueue();
      final args = wearCalls.single.arguments as Map;
      expect(args['voice_feedback_enabled'], isTrue);
      expect(args['park_course_voice'], isTrue);
    });

    test('sign-out forgets what the phone knew', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final prefs = Preferences();
      await prefs.init();
      await prefs.markVoiceSettingsSynced();
      await prefs.setAudioCues(false);
      expect(prefs.audioCuesKnown, isTrue);
      await prefs.resetAccountScopedPrefs();
      expect(prefs.audioCuesKnown, isFalse);
      expect(prefs.voiceCueKnown(VoiceCue.parkCourse), isFalse);
      final reloaded = Preferences();
      await reloaded.init();
      expect(reloaded.audioCuesKnown, isFalse, reason: 'persisted too');
    });

    test('with no preferences attached the push names no voice value',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await WatchParkCourses().attach();
      final args = wearCalls.single.arguments as Map;
      expect(args.keys.toSet(), {'courses_json', 'updated_at_ms'});
    });

    test('on an iPhone, Navigate arms the course on the Apple Watch',
        () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await WatchParkCourses()
          .courseNavigated(_listingFrom(_beaverLake(), id: 'a'));
      expect(appleCalls.map((c) => c.method),
          ['available', 'push_park_course', 'push']);
      expect(wearCalls, isEmpty);
    });
  });
}
