// Live park course timing (#1446): the run screen's "Timing started" and
// "Finished!" come from LiveCourseTracker, which must never say "Finished!"
// for a recording the board would not time. Checked over the two case tables
// the `segments` pair shares with web and the server bundle:
// fixtures/segments_gate_cases.json (small synthetic lines) and
// fixtures/park_course_runs.json (1 Hz runs over the real Pocahontas
// courses), each fed to the tracker one fix at a time as the recorder would.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/gate_crossing.dart';
import '../lib/live_course_timing.dart';
import '../lib/segments.dart';

const _root = '../..';

Map<String, dynamic> _readJson(String path) =>
    jsonDecode(File('$_root/$path').readAsStringSync()) as Map<String, dynamic>;

Gate? _gate(Object? raw) {
  if (raw == null) return null;
  final g = raw as Map<String, dynamic>;
  return Gate(
    lat: (g['lat'] as num).toDouble(),
    lng: (g['lng'] as num).toDouble(),
    bearingDeg: (g['bearing_deg'] as num).toDouble(),
    halfWidthM: (g['half_width_m'] as num).toDouble(),
  );
}

List<Waypoint> _points(Object? raw) => [
      for (final p in (raw as List? ?? const []).cast<Map<String, dynamic>>())
        Waypoint(
          lat: (p['lat'] as num).toDouble(),
          lng: (p['lng'] as num).toDouble(),
        ),
    ];

/// The start and finish events only: what the board's timing says, without
/// the checkpoint and off-course cues in between.
List<LiveCourseEventKind> _timingKinds(List<LiveCourseEvent> events) => [
      for (final e in events)
        if (e.kind == LiveCourseEventKind.started ||
            e.kind == LiveCourseEventKind.finished)
          e.kind,
    ];

/// The checkpoint numbers said as passed, in order.
List<int> _checkpointsSaid(List<LiveCourseEvent> events) => [
      for (final e in events)
        if (e.kind == LiveCourseEventKind.checkpoint) e.checkpoint!,
    ];

/// What the tracker said over [track], fed one fix at a time.
({List<LiveCourseEvent> events, LiveCourseTracker tracker}) _feed(
  LiveCourseTracker tracker,
  List<Waypoint> track,
) {
  final line = <Waypoint>[];
  final events = <LiveCourseEvent>[];
  for (final w in track) {
    line.add(w);
    events.addAll(tracker.offer(line));
  }
  return (events: events, tracker: tracker);
}

List<Waypoint> _decodeRun(Map<String, dynamic> track, DateTime base) {
  final first = (track['first'] as List).cast<num>();
  final d = (track['d'] as List).cast<num>();
  final gaps = {
    for (final g in (track['gaps'] as List).cast<List<dynamic>>())
      (g[0] as num).toInt(): (g[1] as num).toInt(),
  };
  var lat = first[0].toInt();
  var lng = first[1].toInt();
  var t = 0;
  final out = <Waypoint>[
    Waypoint(lat: lat / 1e6, lng: lng / 1e6, timestamp: base),
  ];
  for (var i = 1; i <= d.length ~/ 2; i++) {
    lat += d[2 * i - 2].toInt();
    lng += d[2 * i - 1].toInt();
    t += gaps[i] ?? 1;
    out.add(Waypoint(
      lat: lat / 1e6,
      lng: lng / 1e6,
      timestamp: base.add(Duration(seconds: t)),
    ));
  }
  return out;
}

/// The checks every case answers: the tracker finishes only when the board
/// times the recording at that moment, says its time, is never left waiting
/// on a recording the board times, and settles at the stop one the board
/// times only as it ends.
void _expectAgreesWithMatcher(
  List<Waypoint> track,
  GlobalSegmentGeometry segment, {
  required bool singlePass,
}) {
  final tracker = LiveCourseTracker.forSegment(segment)!;
  final fed = _feed(tracker, track);
  final whole = computeGlobalSegmentEffort(track, segment);
  final finishes =
      fed.events.where((e) => e.kind == LiveCourseEventKind.finished).toList();
  expect(finishes.length, lessThanOrEqualTo(1));
  if (whole == null) {
    expect(finishes, isEmpty,
        reason: 'said "Finished!" on a recording the board does not time');
    expect(tracker.phase, isNot(LiveCoursePhase.finished));
    if (tracker.phase == LiveCoursePhase.timing) {
      expect(tracker.stopsShort(track), isTrue);
    }
    return;
  }
  expect(tracker.phase, isNot(LiveCoursePhase.waiting),
      reason: 'the board times this recording, so it left the start box');
  expect(tracker.stopsShort(track), isFalse);
  if (finishes.isEmpty) {
    // Timed only as it ends: the stop says it, at the board's time.
    expect(tracker.settle(track)?.timeSeconds, whole.timeSeconds);
    return;
  }
  expect(tracker.settle(track), isNull);
  final said = finishes.single.timeSeconds!;
  expect(tracker.finishedSeconds, said);
  if (singlePass) {
    expect((said - whole.timeSeconds).abs() < 0.001, isTrue,
        reason: 'said $said s, the board times ${whole.timeSeconds} s');
  } else {
    // The first lap is said; the board keeps the fastest.
    expect(said, greaterThanOrEqualTo(whole.timeSeconds - 0.001));
  }
}

void main() {
  group('the shared gate cases', () {
    final fixture = _readJson('fixtures/segments_gate_cases.json');
    final base = DateTime.parse(fixture['base_time'] as String);
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    for (final c in cases) {
      final seg = c['segment'] as Map<String, dynamic>;
      final segment = GlobalSegmentGeometry(
        points: _points(seg['points']),
        distanceM: (seg['distance_m'] as num).toDouble(),
        checkpoints: _points(seg['checkpoints']),
        startGate: _gate(seg['start_gate']),
        endGate: _gate(seg['end_gate']),
      );
      final track = [
        for (final p in (c['track'] as List).cast<Map<String, dynamic>>())
          Waypoint(
            lat: (p['lat'] as num).toDouble(),
            lng: (p['lng'] as num).toDouble(),
            timestamp: base.add(
                Duration(milliseconds: ((p['t'] as num) * 1000).round())),
            offTrack: p['off_track'] == true,
          ),
      ];
      test('${c['name']}', () {
        if (LiveCourseTracker.forSegment(segment) == null) {
          // Matched by the circles: nothing is followed live.
          expect(segment.startGate == null || segment.endGate == null, isTrue);
          return;
        }
        final name = c['name'] as String;
        _expectAgreesWithMatcher(
          trackLine(track),
          segment,
          singlePass: !name.contains('two passes') && !name.contains('three'),
        );
      });
    }
  });

  group('runs over the real park courses', () {
    final fixture = _readJson('fixtures/park_course_runs.json');
    final base = DateTime.parse(fixture['base_time'] as String);
    final courses = (fixture['courses'] as List).cast<Map<String, dynamic>>();
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    final bySlug = {
      for (final c in courses)
        c['slug'] as String: () {
          final gj = _readJson(c['geojson'] as String);
          final line = (gj['features'] as List)
              .cast<Map<String, dynamic>>()
              .firstWhere(
                  (f) => (f['geometry'] as Map)['type'] == 'LineString');
          final coords = ((line['geometry'] as Map)['coordinates'] as List)
              .cast<List<dynamic>>();
          return GlobalSegmentGeometry(
            points: [
              for (final p in coords)
                Waypoint(
                  lat: (p[1] as num).toDouble(),
                  lng: (p[0] as num).toDouble(),
                ),
            ],
            distanceM: (c['distance_m'] as num).toDouble(),
            checkpoints: _points(c['checkpoints']),
            startGate: _gate(c['start_gate']),
            endGate: _gate(c['end_gate']),
          );
        }(),
    };
    for (final c in cases) {
      test('${c['name']}', () {
        final key = c['key'] as String;
        _expectAgreesWithMatcher(
          _decodeRun(c['track'] as Map<String, dynamic>, base),
          bySlug[c['course'] as String]!,
          singlePass: !key.contains('laps') && !key.contains('passes'),
        );
      });
    }

    test('a clean run says both, in order, and the finish is its course time',
        () {
      final c = cases.firstWhere((c) => c['key'] == 'beaver_clean');
      final segment = bySlug['beaver-lake-trail']!;
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          _decodeRun(c['track'] as Map<String, dynamic>, base));
      expect(_timingKinds(fed.events),
          [LiveCourseEventKind.started, LiveCourseEventKind.finished]);
      final truth = (c['want'] as Map)['truth_s'] as num;
      expect((fed.events.last.timeSeconds! - truth).abs() < 6, isTrue);
    });

    test('stopping short of the finish leaves the course started, not timed',
        () {
      final c = cases.firstWhere((c) => c['key'] == 'beaver_short');
      final track = _decodeRun(c['track'] as Map<String, dynamic>, base);
      final fed =
          _feed(LiveCourseTracker.forSegment(bySlug['beaver-lake-trail']!)!,
              track);
      expect(_timingKinds(fed.events), [LiveCourseEventKind.started]);
      expect(fed.tracker.stopsShort(track), isTrue);
    });

    // #1438: the checkpoint cues, over the same fixture runs the matcher is
    // tested on.
    for (final c in cases.where((c) => (c['key'] as String).endsWith('_clean'))) {
      test('${c['name']}: each checkpoint is said once, in order',
          () {
        final segment = bySlug[c['course'] as String]!;
        final fed = _feed(LiveCourseTracker.forSegment(segment)!,
            _decodeRun(c['track'] as Map<String, dynamic>, base));
        final said = _checkpointsSaid(fed.events);
        expect(said, isNotEmpty);
        for (var k = 1; k < said.length; k++) {
          expect(said[k], greaterThan(said[k - 1]));
        }
        expect(said.last, lessThanOrEqualTo(segment.checkpoints.length));
        for (final e in fed.events
            .where((e) => e.kind == LiveCourseEventKind.checkpoint)) {
          expect(e.checkpointCount, segment.checkpoints.length);
        }
        // Every checkpoint cue falls between the start and the finish.
        final kinds = [for (final e in fed.events) e.kind];
        final start = kinds.indexOf(LiveCourseEventKind.started);
        final finish = kinds.indexOf(LiveCourseEventKind.finished);
        for (var i = 0; i < kinds.length; i++) {
          if (kinds[i] != LiveCourseEventKind.checkpoint) continue;
          expect(i, greaterThan(start));
          expect(i, lessThan(finish));
        }
      });
    }

    // #1438: the missed-checkpoint warning agrees with the run's attempt
    // card. A recording the board times is never warned (a lapped loop, two
    // passes and an out-and-back included, where position alone would warn
    // falsely), and a warning names the checkpoint the card names.
    for (final c in cases) {
      test('${c['name']}: the missed-checkpoint warning agrees with the card',
          () {
        final segment = bySlug[c['course'] as String]!;
        final track = _decodeRun(c['track'] as Map<String, dynamic>, base);
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
        final missed = [
          for (final e in fed.events)
            if (e.kind == LiveCourseEventKind.missedCheckpoint) e.checkpoint!,
        ];
        final attempt = diagnoseGlobalSegmentAttempt(track, segment);
        expect(
            missed,
            attempt?.outcome == ParkCourseAttemptOutcome.skippedCheckpoint
                ? [attempt!.missedCheckpoint]
                : isEmpty);
        if (computeGlobalSegmentEffort(track, segment) != null) {
          expect(missed, isEmpty,
              reason: 'warned on a recording the board times');
        }
      });
    }

    test('a shortcut is started and never finished', () {
      final c = cases.firstWhere((c) => c['key'] == 'beaver_shortcut');
      final track = _decodeRun(c['track'] as Map<String, dynamic>, base);
      final fed =
          _feed(LiveCourseTracker.forSegment(bySlug['beaver-lake-trail']!)!,
              track);
      expect(
          fed.events.any((e) => e.kind == LiveCourseEventKind.finished), isFalse);
      expect(fed.tracker.stopsShort(track), isTrue);
    });
  });

  group('a straight course north', () {
    const lat0 = 37.5;
    const lng0 = -77.5;
    Waypoint at(double northM, int s, {double eastM = 0}) => Waypoint(
          lat: lat0 + northM / 111195,
          lng: lng0 + eastM / (111195 * 0.7933533402912352),
          timestamp: DateTime.utc(2026, 11, 20, 8).add(Duration(seconds: s)),
        );
    final segment = GlobalSegmentGeometry(
      points: [at(0, 0), at(400, 0)],
      distanceM: 400,
      startGate: const Gate(
          lat: lat0, lng: lng0, bearingDeg: 0, halfWidthM: 15),
      endGate: Gate(
          lat: lat0 + 400 / 111195, lng: lng0, bearingDeg: 0, halfWidthM: 15),
    );
    List<Waypoint> run(double fromM, double toM, {int startS = 0}) => [
          for (var m = fromM, s = startS; m <= toM; m += 4, s++) at(m, s),
        ];

    test('leaving the start box forward says "started" once', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, run(-10, 100));
      expect(_timingKinds(fed.events),
          [LiveCourseEventKind.started]);
      expect(fed.tracker.phase, LiveCoursePhase.timing);
    });

    // The start box lies behind the start line and the finish box ahead of
    // the finish line, so the start line is the box's exit edge and the
    // finish line its entry edge.
    group('progress', () {
      test('is nothing before the first fix', () {
        expect(LiveCourseTracker.forSegment(segment)!.progress, isNull);
      });

      test('counts down to the start line from the car park', () {
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, run(-300, -40));
        final p = fed.tracker.progress;
        expect(p, isA<CourseToStart>());
        expect((p! as CourseToStart).metres, closeTo(40, 1));
      });

      test('says the runner is in the start box', () {
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, run(-40, -4));
        expect(fed.tracker.progress, isA<CourseInStartBox>());
      });

      test('beside the box is not in it', () {
        final fed = _feed(LiveCourseTracker.forSegment(segment)!,
            [at(-40, 0, eastM: 30), at(-4, 1, eastM: 30)]);
        expect(fed.tracker.progress, isA<CourseToStart>());
      });

      test('counts the course down from the start, not from the walk-in', () {
        final fed =
            _feed(LiveCourseTracker.forSegment(segment)!, run(-300, 100));
        final p = fed.tracker.progress;
        expect(p, isA<CourseToFinish>());
        expect((p! as CourseToFinish).metres, closeTo(300, 6),
            reason: '400 m course, about 100 m run since the start line');
      });

      test('is nothing once finished', () {
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, run(-10, 430));
        expect(fed.tracker.phase, LiveCoursePhase.finished);
        expect(fed.tracker.progress, isNull);
      });

      test('starts the count again from a restart in the start box', () {
        final track = [
          ...run(-10, 30),
          for (var m = 26.0, s = 11; m >= -10; m -= 4, s++) at(m, s),
          ...run(-6, 60, startS: 30),
        ];
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
        expect((fed.tracker.progress! as CourseToFinish).metres,
            closeTo(340, 6));
      });
    });

    test('nothing before the start box is left', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, run(-40, -2));
      expect(fed.events, isEmpty);
      expect(fed.tracker.phase, LiveCoursePhase.waiting);
      expect(fed.tracker.stopsShort(run(-40, -2)), isFalse);
    });

    test('running it the wrong way never starts', () {
      final track = [
        for (var m = 420.0, s = 0; m >= -20; m -= 4, s++) at(m, s),
      ];
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(fed.events, isEmpty);
    });

    test('the finish says the time the board gives', () {
      final track = run(-10, 430);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(_timingKinds(fed.events),
          [LiveCourseEventKind.started, LiveCourseEventKind.finished]);
      expect(fed.events.last.timeSeconds,
          computeGlobalSegmentEffort(track, segment)!.timeSeconds);
      expect(fed.tracker.stopsShort(track), isFalse);
    });

    test('nothing more is said after the finish', () {
      final track = [...run(-10, 430), ...run(-10, 430, startS: 200)];
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(fed.events.length, 2);
    });

    test('back into the start box, the next exit starts it again', () {
      final track = [
        ...run(-10, 60),
        for (var m = 56.0, s = 18; m >= -10; m -= 4, s++) at(m, s),
        ...run(-6, 100, startS: 40),
      ];
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(_timingKinds(fed.events),
          [LiveCourseEventKind.started, LiveCourseEventKind.started]);
    });

    test(
        'GPS jitter across the start line while standing says "started" '
        'once, and the board times the last exit', () {
      final track = [
        ...run(-20, -4),
        at(2, 5),
        at(-3, 6),
        at(3, 7),
        at(-2, 8),
        at(4, 9),
        at(-1, 10),
        ...run(6, 430, startS: 11),
      ];
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(_timingKinds(fed.events),
          [LiveCourseEventKind.started, LiveCourseEventKind.finished]);
      expect(fed.events.last.timeSeconds,
          computeGlobalSegmentEffort(track, segment)!.timeSeconds);
    });

    test('a stride out and back short of the tolerance restarts silently',
        () {
      final track = [
        ...run(-10, 20),
        for (var m = 16.0, s = 8; m >= -10; m -= 4, s++) at(m, s),
        ...run(-6, 60, startS: 20),
      ];
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(_timingKinds(fed.events), [LiveCourseEventKind.started]);
      expect((fed.tracker.progress! as CourseToFinish).metres,
          closeTo(340, 6),
          reason: 'timed from the second exit, as the board reads it');
    });

    group('the physics check segment-match applies', () {
      // 400 m at 20 m/s: over the 11 m/s on-foot ceiling, under the 25 m/s
      // ride ceiling.
      final fast = [
        for (var m = -20.0, s = 0; m <= 440; m += 20, s++) at(m, s),
      ];

      test('a time the board refuses is not "Finished!"', () {
        expect(computeGlobalSegmentEffort(fast, segment), isNotNull);
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, fast);
        expect(_timingKinds(fed.events), [LiveCourseEventKind.started]);
        expect(fed.tracker.phase, LiveCoursePhase.timing);
        expect(fed.tracker.settle(fast), isNull);
        expect(fed.tracker.stopsShort(fast), isTrue);
      });

      test('a ride is held to the ride ceiling', () {
        final fed = _feed(
            LiveCourseTracker.forSegment(segment, activityType: 'cycle')!,
            fast);
        expect(_timingKinds(fed.events),
            [LiveCourseEventKind.started, LiveCourseEventKind.finished]);
      });

      test('a mocked fix inside the effort is not "Finished!"', () {
        final track = [
          for (final w in run(-10, 430))
            w.timestamp == DateTime.utc(2026, 11, 20, 8, 0, 50)
                ? Waypoint(
                    lat: w.lat,
                    lng: w.lng,
                    timestamp: w.timestamp,
                    mocked: true)
                : w,
        ];
        expect(computeGlobalSegmentEffort(track, segment), isNotNull);
        final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
        expect(_timingKinds(fed.events), [LiveCourseEventKind.started]);
        expect(fed.tracker.stopsShort(track), isTrue);
      });
    });

    test('a recording that ends in the finish box is not stopped short', () {
      // 2 m short of the finish line, inside the slack: the board's tail rule.
      final track = run(-10, 398);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(fed.tracker.phase, LiveCoursePhase.timing);
      expect(computeGlobalSegmentEffort(track, segment), isNotNull);
      expect(fed.tracker.stopsShort(track), isFalse);
    });

    // The matcher times a recording that ends up to kGlobalSegmentBoxSlackM
    // short of the finish box without entering it (its tail rule). No live
    // fix can say so, since the runner may yet cross the line and be timed
    // at the crossing; the stop settles it, either side of the slack.
    test(
        'stopping within the slack short of the finish box settles to the '
        "board's time; beyond it, stopped short", () {
      final within = [
        ...run(-10, 390),
        at(400 - (kGlobalSegmentBoxSlackM - 1), 101),
      ];
      final tracker = _feed(LiveCourseTracker.forSegment(segment)!, within)
          .tracker;
      expect(tracker.phase, LiveCoursePhase.timing,
          reason: 'not finished live: the line may still be crossed');
      final settled = tracker.settle(within);
      expect(settled?.kind, LiveCourseEventKind.finished);
      expect(settled!.timeSeconds,
          computeGlobalSegmentEffort(within, segment)!.timeSeconds);
      expect(tracker.phase, LiveCoursePhase.finished);
      expect(tracker.finishedSeconds, settled.timeSeconds);
      expect(tracker.stopsShort(within), isFalse);
      expect(tracker.settle(within), isNull, reason: 'settled once');

      final beyond = [
        ...run(-10, 390),
        at(400 - (kGlobalSegmentBoxSlackM + 2), 101),
      ];
      final short = _feed(LiveCourseTracker.forSegment(segment)!, beyond)
          .tracker;
      expect(computeGlobalSegmentEffort(beyond, segment), isNull);
      expect(short.settle(beyond), isNull);
      expect(short.phase, LiveCoursePhase.timing);
      expect(short.stopsShort(beyond), isTrue);
    });

    test('a run finished live has nothing to settle', () {
      final track = run(-10, 430);
      final tracker = _feed(LiveCourseTracker.forSegment(segment)!, track)
          .tracker;
      expect(tracker.phase, LiveCoursePhase.finished);
      expect(tracker.settle(track), isNull);
    });

    test('a new, shorter line starts the tracker over', () {
      final tracker = LiveCourseTracker.forSegment(segment)!;
      _feed(tracker, run(-10, 430));
      expect(tracker.phase, LiveCoursePhase.finished);
      final again = _feed(tracker, run(-10, 40));
      expect(again.tracker.phase, LiveCoursePhase.timing);
      expect(tracker.finishedSeconds, isNull);
    });

    test('a course without both lines is not followed live', () {
      expect(
        LiveCourseTracker.forSegment(GlobalSegmentGeometry(
            points: segment.points,
            distanceM: 400,
            startGate: segment.startGate)),
        isNull,
      );
    });
  });

  group('liveCourseGeometry', () {
    ParkCourseListing listing({
      Object? checkpoints = const [],
      double? endBearing = 0,
    }) =>
        ParkCourseListing(
          course: ParkCourseRow.fromJson({
            'id': 'c1',
            'park_id': 'p1',
            'global_segment_id': 's1',
            'slug': 'loop',
            'course_shape': 'loop',
            'status': 'open',
            'geometry_source': 'osm',
            'seasonal_closures': const <dynamic>[],
            'checkpoints': checkpoints,
            'created_at': '2026-11-20T00:00:00Z',
          }),
          segment: GlobalSegmentRow.fromJson({
            'id': 's1',
            'name': 'Loop',
            'waypoints': [
              {'lat': 37.5, 'lng': -77.5},
              {'lat': 37.504, 'lng': -77.5},
            ],
            'distance_m': 444,
            'surface': 'trail',
            'is_active': true,
            'created_at': '2026-11-20T00:00:00Z',
            'start_gate_lat': 37.5,
            'start_gate_lng': -77.5,
            'start_gate_bearing_deg': 0,
            'start_gate_half_width_m': 15,
            'end_gate_lat': 37.504,
            'end_gate_lng': -77.5,
            'end_gate_bearing_deg': endBearing,
            'end_gate_half_width_m': 15,
          }),
        );

    test('reads the lines, length and checkpoints the server scores by', () {
      final g = liveCourseGeometry(listing(checkpoints: [
        {'lat': 37.502, 'lng': -77.5},
      ]))!;
      expect(g.distanceM, 444);
      expect(g.points.length, 2);
      expect(g.checkpoints.single.lat, 37.502);
      expect(g.startGate!.bearingDeg, 0);
      expect(g.endGate!.lat, 37.504);
    });

    test('no finish line, nothing to follow', () {
      expect(liveCourseGeometry(listing(endBearing: null)), isNull);
    });

    test('checkpoints the parser refuses, nothing to follow', () {
      expect(liveCourseGeometry(listing(checkpoints: 'oops')), isNull);
    });
  });

  group('checkpoints and the off-course warning', () {
    const lat0 = 37.5;
    const lng0 = -77.5;
    const mPerDegLng = 111195 * 0.7933533402912352;
    Waypoint at(double northM, int s, {double eastM = 0}) => Waypoint(
          lat: lat0 + northM / 111195,
          lng: lng0 + eastM / mPerDegLng,
          timestamp: DateTime.utc(2026, 11, 20, 8).add(Duration(seconds: s)),
        );
    // 600 m north, checkpoints at 200 m and 400 m.
    final segment = GlobalSegmentGeometry(
      points: [at(0, 0), at(600, 0)],
      distanceM: 600,
      checkpoints: [at(200, 0), at(400, 0)],
      startGate:
          const Gate(lat: lat0, lng: lng0, bearingDeg: 0, halfWidthM: 15),
      endGate: Gate(
          lat: lat0 + 600 / 111195, lng: lng0, bearingDeg: 0, halfWidthM: 15),
    );
    // One fix a second, 4 m apart, along [points] (north, east) metres.
    List<Waypoint> path(List<(double, double)> points) {
      final out = <Waypoint>[];
      var s = 0;
      for (var k = 0; k + 1 < points.length; k++) {
        final (n0, e0) = points[k];
        final (n1, e1) = points[k + 1];
        final d = math.sqrt((n1 - n0) * (n1 - n0) + (e1 - e0) * (e1 - e0));
        final steps = math.max(1, (d / 4).ceil());
        for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
          final f = j / steps;
          out.add(at(n0 + (n1 - n0) * f, s++, eastM: e0 + (e1 - e0) * f));
        }
      }
      return out;
    }

    List<LiveCourseEventKind> kinds(List<LiveCourseEvent> events) =>
        [for (final e in events) e.kind];

    test('passing each checkpoint ticks it, by the matcher\'s own walk', () {
      final tracker = LiveCourseTracker.forSegment(segment)!;
      _feed(tracker, path([(-10, 0), (150, 0)]));
      expect(tracker.checkpointsPassed, 0);
      expect(tracker.nextCheckpoint, 1);
      final t2 = _feed(LiveCourseTracker.forSegment(segment)!,
              path([(-10, 0), (250, 0)]))
          .tracker;
      expect(t2.checkpointsPassed, 1);
      expect(t2.nextCheckpoint, 2);
      final t3 = _feed(LiveCourseTracker.forSegment(segment)!,
              path([(-10, 0), (450, 0)]))
          .tracker;
      expect(t3.checkpointsPassed, 2);
      expect(t3.nextCheckpoint, isNull);
    });

    test('each checkpoint passed is said once, as n of the count', () {
      final fed = _feed(
          LiveCourseTracker.forSegment(segment)!, path([(-10, 0), (620, 0)]));
      final cps = [
        for (final e in fed.events)
          if (e.kind == LiveCourseEventKind.checkpoint)
            (e.checkpoint, e.checkpointCount),
      ];
      expect(cps, [(1, 2), (2, 2)]);
    });

    test('a finished course has every checkpoint ticked', () {
      final fed = _feed(
          LiveCourseTracker.forSegment(segment)!, path([(-10, 0), (620, 0)]));
      expect(fed.tracker.phase, LiveCoursePhase.finished);
      expect(fed.tracker.checkpointsPassed, 2);
      expect(fed.tracker.offCourse, isFalse);
    });

    test(
        'straying past the tolerance names the next checkpoint, once, and '
        'clears back on the line', () {
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([(-10, 0), (250, 0), (270, 60), (290, 60), (300, 0), (350, 0)]),
      );
      expect(
          kinds(fed.events),
          [
            LiveCourseEventKind.started,
            LiveCourseEventKind.checkpoint,
            LiveCourseEventKind.offCourse,
            LiveCourseEventKind.backOnCourse,
          ]);
      expect(fed.tracker.offCourse, isFalse);
      expect(fed.tracker.nextCheckpoint, 2);
    });

    test('while off, the warning holds and names checkpoint 2', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          path([(-10, 0), (250, 0), (270, 60), (300, 60)]));
      expect(fed.tracker.offCourse, isTrue);
      expect(fed.tracker.nextCheckpoint, 2);
      expect(fed.tracker.offsetFromLineM, greaterThan(kLiveCourseOffCourseM));
    });

    test('jitter at the edge of the tolerance does not say it again', () {
      // In and out between 30 m and 40 m off the line: above 35 m once, and
      // never back under 25 m, so one warning and no clear.
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([
          (-10, 0),
          (100, 0),
          (110, 40),
          for (var k = 0; k < 8; k++) ...[(120.0 + 8 * k, 30), (124.0 + 8 * k, 40)],
        ]),
      );
      expect(
          kinds(fed.events)
              .where((k) => k == LiveCourseEventKind.offCourse)
              .length,
          1);
      expect(kinds(fed.events), isNot(contains(LiveCourseEventKind.backOnCourse)));
    });

    group('where the survey measured a wide spread (#1588)', () {
      CourseLineSpread stations(int from, int to, double iqrM) =>
          CourseLineSpread([
            for (var s = from; s <= to; s += 10) (stationM: s, iqrM: iqrM),
          ]);
      final wander = [(-10.0, 0.0), (100.0, 0.0), (110.0, 40.0), (150.0, 40.0),
        (160.0, 0.0), (350.0, 0.0)];

      test('40 m off warns where nothing was surveyed', () {
        final tracker = LiveCourseTracker.forSegment(segment)!
          ..lineSpread = stations(400, 450, 10);
        final fed = _feed(tracker, path(wander));
        expect(kinds(fed.events), contains(LiveCourseEventKind.offCourse));
      });

      test('40 m off is quiet where the spread is 10 m', () {
        final tracker = LiveCourseTracker.forSegment(segment)!
          ..lineSpread = stations(90, 170, 10);
        final fed = _feed(tracker, path(wander));
        expect(kinds(fed.events), isNot(contains(LiveCourseEventKind.offCourse)));
        expect(fed.tracker.offsetFromLineM, lessThan(kLiveCourseBackOnCourseM));
      });

      test('a steady offset over alternating spreads warns once', () {
        // 38 m off: over 35 + 2 where the spread is 2 m, under 25 + 14 where
        // it is 14 m. Read fresh at each station, that flips off and on every
        // 10 m and says each flip.
        final tracker = LiveCourseTracker.forSegment(segment)!
          ..lineSpread = CourseLineSpread([
            for (var s = 90; s <= 310; s += 10)
              (stationM: s, iqrM: (s ~/ 10).isEven ? 2.0 : 14.0),
          ]);
        final fed = _feed(
            tracker, path([(-10, 0), (100, 0), (104, 38), (300, 38)]));
        expect(
            kinds(fed.events)
                .where((k) => k == LiveCourseEventKind.offCourse)
                .length,
            1);
        expect(kinds(fed.events),
            isNot(contains(LiveCourseEventKind.backOnCourse)));
        expect(fed.tracker.offCourse, isTrue);
      });

      test('a huge spread widens it by the cap only', () {
        final tracker = LiveCourseTracker.forSegment(segment)!
          ..lineSpread = stations(90, 170, 200);
        final fed = _feed(
            tracker,
            path([(-10, 0), (100, 0), (110, 60), (150, 60), (160, 0),
              (350, 0)]));
        expect(
            kinds(fed.events),
            containsAllInOrder([
              LiveCourseEventKind.offCourse,
              LiveCourseEventKind.backOnCourse,
            ]));
      });
    });

    test('after the last checkpoint, it points back to the course line', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          path([(-10, 0), (450, 0), (470, 80)]));
      expect(fed.tracker.offCourse, isTrue);
      expect(fed.tracker.nextCheckpoint, isNull);
    });

    test('nothing is said off the line before the start', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          path([(-200, 80), (-60, 80)]));
      expect(fed.events, isEmpty);
      expect(fed.tracker.offCourse, isFalse);
      expect(fed.tracker.offsetFromLineM, isNull);
    });

    test('back into the start box clears the warning and the ticks', () {
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          path([(-10, 0), (220, 0), (220, 60), (30, 60), (30, 0), (-10, 0)]));
      expect(fed.tracker.phase, LiveCoursePhase.waiting);
      expect(fed.tracker.offCourse, isFalse);
      expect(fed.tracker.checkpointsPassed, 0);
    });

    List<(int, int)> missedSaid(List<LiveCourseEvent> events) => [
          for (final e in events)
            if (e.kind == LiveCourseEventKind.missedCheckpoint)
              (e.checkpoint!, e.checkpointCount!),
        ];

    test(
        'getting past a checkpoint without passing it warns once, naming it '
        '(#1438)', () {
      // Round checkpoint 1 at 200 m, 60 m to the east, then on up the line.
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([(-10, 0), (150, 0), (170, 60), (230, 60), (250, 0), (350, 0)]),
      );
      expect(missedSaid(fed.events), [(1, 2)]);
      expect(fed.tracker.missedCheckpoint, 1);
      expect(_checkpointsSaid(fed.events), isEmpty,
          reason: 'the walk is in order, so checkpoint 2 is not passed');
      expect(fed.tracker.phase, LiveCoursePhase.timing);
    });

    test('the warning waits until the runner is past the checkpoint', () {
      // Off to the side level with checkpoint 1, not yet past it along the
      // line: no warning, since they may still step across to it.
      final fed = _feed(LiveCourseTracker.forSegment(segment)!,
          path([(-10, 0), (150, 0), (170, 60), (215, 60)]));
      expect(missedSaid(fed.events), isEmpty);
    });

    test('entering the finish box without the last checkpoint warns', () {
      // Round checkpoint 2 at 400 m, rejoining only inside the finish box.
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([(-10, 0), (350, 0), (370, 60), (590, 60), (605, 0)]),
      );
      expect(missedSaid(fed.events), [(2, 2)]);
      expect(fed.events.map((e) => e.kind),
          isNot(contains(LiveCourseEventKind.finished)));
    });

    test('jitter past the checkpoint does not say it again', () {
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([
          (-10, 0),
          (150, 0),
          (170, 60),
          (250, 60),
          for (var k = 0; k < 10; k++) ...[(260.0 + 6 * k, 2), (263.0 + 6 * k, -2)],
        ]),
      );
      expect(missedSaid(fed.events), [(1, 2)]);
    });

    test('going back for it clears the warning and ticks on in order', () {
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([
          (-10, 0),
          (150, 0),
          (170, 60),
          (250, 60),
          (260, 0),
          (200, 0),
          (620, 0),
        ]),
      );
      expect(missedSaid(fed.events), [(1, 2)]);
      // (The detour and the way back take the run past the 25 % length
      // guard, so this one is not timed; the warning is what it tests.)
      expect(_checkpointsSaid(fed.events), [1, 2]);
      expect(fed.tracker.missedCheckpoint, isNull);
    });

    test('a clean run says no warning', () {
      final fed = _feed(
          LiveCourseTracker.forSegment(segment)!, path([(-10, 0), (620, 0)]));
      expect(missedSaid(fed.events), isEmpty);
    });

    test('back into the start box starts the warning over', () {
      final fed = _feed(
        LiveCourseTracker.forSegment(segment)!,
        path([
          (-10, 0),
          (150, 0),
          (170, 60),
          (250, 60),
          (250, 0),
          (-10, 0),
          (-30, 0),
          (150, 0),
          (170, 60),
          (250, 60),
          (260, 0),
        ]),
      );
      expect(missedSaid(fed.events), [(1, 2), (1, 2)]);
    });

    test('the resumable walk agrees with one walk over the whole line', () {
      final line = path([(-10, 0), (220, 0), (250, 50), (420, 0)]);
      var state = (passed: 0, nextIdx: 0);
      for (var i = 0; i < line.length; i++) {
        state = advanceCheckpointWalk(line, segment.checkpoints,
            passed: state.passed,
            fromIdx: state.nextIdx,
            toIdx: i,
            toleranceM: kGlobalSegmentToleranceM);
      }
      final once = advanceCheckpointWalk(line, segment.checkpoints,
          passed: 0,
          fromIdx: 0,
          toIdx: line.length - 1,
          toleranceM: kGlobalSegmentToleranceM);
      expect(state.passed, once.passed);
      expect(once.passed, 2);
    });
  });

  // #1438 review: the warning measures exactly as the attempt card does.
  // Each track here is one the tracker used to judge differently from
  // diagnoseGlobalSegmentAttempt (distance from the fix after the start
  // rather than the interpolated crossing, fixes the timer skips left out
  // of the distance, any entry into the finish box counted as the finish).
  group('the missed-checkpoint warning measures as the card does', () {
    const lat0 = 37.5;
    const lng0 = -77.5;
    const mPerDegLng = 111195 * 0.7933533402912352;
    final t0 = DateTime.utc(2026, 11, 20, 8);
    Waypoint at(double northM, double eastM, int s) => Waypoint(
          lat: lat0 + northM / 111195,
          lng: lng0 + eastM / mPerDegLng,
          timestamp: t0.add(Duration(seconds: s)),
        );
    // 600 m north; checkpoint 2 within the tolerance of the finish along
    // the line, so going round it is caught only by the finish entered.
    GlobalSegmentGeometry course(double distanceM) => GlobalSegmentGeometry(
          points: [at(0, 0, 0), at(600, 0, 0)],
          distanceM: distanceM,
          checkpoints: [at(200, 0, 0), at(566, 0, 0)],
          startGate:
              const Gate(lat: lat0, lng: lng0, bearingDeg: 0, halfWidthM: 15),
          endGate: Gate(
              lat: lat0 + 600 / 111195,
              lng: lng0,
              bearingDeg: 0,
              halfWidthM: 15),
        );
    // (north, east) metres, one fix a second.
    List<Waypoint> fixes(List<(double, double)> points) => [
          for (var k = 0; k < points.length; k++)
            at(points[k].$1, points[k].$2, k),
        ];

    List<int> warned(List<LiveCourseEvent> events) => [
          for (final e in events)
            if (e.kind == LiveCourseEventKind.missedCheckpoint) e.checkpoint!,
        ];

    List<int> card(List<Waypoint> track, GlobalSegmentGeometry segment) {
      final a = diagnoseGlobalSegmentAttempt(track, segment);
      return a?.outcome == ParkCourseAttemptOutcome.skippedCheckpoint
          ? [a!.missedCheckpoint!]
          : const [];
    }

    test('the finish distance runs from the interpolated start crossing', () {
      // Crossing the start 1 m past the fix before it and 19 m before the
      // fix after; entering the finish 1 m before the fix inside. Crossing to
      // crossing covers about 653 m, fix to fix about 643 m: the length
      // guard's lower bound (0.75 x 864 = 648 m) falls between them.
      final segment = course(864);
      final track = fixes([
        (-1, 0),
        for (var n = 19.0; n <= 519; n += 20) (n, 0),
        (560, 60),
        (599, 14),
        (609, 14),
      ]);
      expect(card(track, segment), [2]);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(warned(fed.events), [2]);
    });

    test('a fix the timer skips still counts towards the distance', () {
      // A glitch 25 m to the side on a repeated timestamp: the timer skips
      // it, the diagnosis's distance (about 50 m more) does not.
      // Crossing to crossing covers about 654 m without the glitch and 704 m
      // with it; the lower bound is 0.75 x 900 = 675 m.
      final segment = course(900);
      final clean = fixes([
        (-2, 0),
        for (var n = 2.0; n <= 522; n += 20) (n, 0),
        (560, 60),
        (599, 14),
        (601, 14),
      ]);
      final glitch = Waypoint(
          lat: clean[10].lat,
          lng: clean[10].lng + 25 / mPerDegLng,
          timestamp: clean[10].timestamp);
      final track = [...clean.sublist(0, 11), glitch, ...clean.sublist(11)];
      expect(card(clean, segment), isEmpty,
          reason: 'without the glitch the run is short of the bound');
      expect(card(track, segment), [2]);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(warned(fed.events), [2]);
    });

    test('a fix off the recorder\'s line is left out of it, as the card '
        'leaves it out', () {
      final segment = course(900);
      final clean = fixes([
        (-2, 0),
        for (var n = 2.0; n <= 522; n += 20) (n, 0),
        (560, 60),
        (599, 14),
        (601, 14),
      ]);
      final off = Waypoint(
          lat: clean[10].lat,
          lng: clean[10].lng + 25 / mPerDegLng,
          timestamp: clean[10].timestamp,
          offTrack: true);
      final track = [...clean.sublist(0, 11), off, ...clean.sublist(11)];
      expect(card(track, segment), isEmpty);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(warned(fed.events), isEmpty);
    });

    test('stepping into the finish box from the side is not the finish', () {
      // Round checkpoint 2, into the box across its side and out again: the
      // card reads no finish entered and the runner placed short of the
      // checkpoint's reach, so it reports no missed checkpoint.
      final segment = course(600);
      final track = fixes([
        (-1, 0),
        for (var n = 19.0; n <= 519; n += 20) (n, 0),
        (560, 60),
        (605, 60),
        (605, 0),
        (605, -60),
      ]);
      expect(card(track, segment), isEmpty);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(warned(fed.events), isEmpty);
    });

    test('the line position is the smoothed fix, as the card reads it', () {
      // Raw fixes straight up the line, through checkpoint 2; the smoother's
      // fixes round it to the east and into the finish box. Both read the
      // smoothed line, so both say checkpoint 2 was missed.
      final segment = course(600);
      final smoothed = fixes([
        (-1, 0),
        for (var n = 19.0; n <= 519; n += 20) (n, 0),
        (560, 60),
        (599, 14),
        (609, 14),
      ]);
      final raw = fixes([
        (-1, 0),
        for (var n = 19.0; n <= 519; n += 20) (n, 0),
        (560, 0),
        (599, 0),
        (609, 0),
      ]);
      final track = [
        for (var k = 0; k < raw.length; k++)
          raw[k].withSmoothedPosition(smoothed[k].lat, smoothed[k].lng),
      ];
      expect(card(raw, segment), isEmpty);
      expect(card(track, segment), [2]);
      final fed = _feed(LiveCourseTracker.forSegment(segment)!, track);
      expect(warned(fed.events), [2]);
    });
  });

  group('finding a course the runner did not pick', () {
    const lat0 = 37.5;
    const lng0 = -77.5;
    const mPerDegLng = 111195 * 0.7933533402912352;
    Waypoint at(double northM, double eastM, [int s = 0]) => Waypoint(
          lat: lat0 + northM / 111195,
          lng: lng0 + eastM / mPerDegLng,
          timestamp: DateTime.utc(2026, 11, 20, 8).add(Duration(seconds: s)),
        );
    // A course from ([n0], [e0]) heading [bearing] for 400 m.
    LiveCourseCandidate course(String name, double n0, double e0,
        {double bearing = 0, List<Waypoint> via = const []}) {
      final rad = bearing * math.pi / 180;
      final start = at(n0, e0);
      final end = at(n0 + 400 * math.cos(rad), e0 + 400 * math.sin(rad));
      return LiveCourseCandidate(
        name: name,
        segment: GlobalSegmentGeometry(
          points: [start, ...via, end],
          distanceM: 400,
          startGate: Gate(
              lat: start.lat,
              lng: start.lng,
              bearingDeg: bearing,
              halfWidthM: 15),
          endGate: Gate(
              lat: end.lat, lng: end.lng, bearingDeg: bearing, halfWidthM: 15),
        ),
      );
    }

    List<Waypoint> walk(List<(double, double)> points) {
      final out = <Waypoint>[];
      var s = 0;
      for (var k = 0; k + 1 < points.length; k++) {
        final (n0, e0) = points[k];
        final (n1, e1) = points[k + 1];
        final d = math.sqrt((n1 - n0) * (n1 - n0) + (e1 - e0) * (e1 - e0));
        final steps = math.max(1, (d / 4).ceil());
        for (var j = k == 0 ? 0 : 1; j <= steps; j++) {
          final f = j / steps;
          out.add(at(n0 + (n1 - n0) * f, e0 + (e1 - e0) * f, s++));
        }
      }
      return out;
    }

    // Fed fix by fix, as the run screen feeds it. [LiveCourseDetector.offer]
    // returns nothing: there is no event for a caller to show or say.
    void feed(LiveCourseDetector d, List<Waypoint> track) {
      final line = <Waypoint>[];
      for (final w in track) {
        line.add(w);
        d.offer(line);
      }
    }

    test('no candidates, nothing to follow', () {
      final d = LiveCourseDetector(const []);
      expect(d.isEmpty, isTrue);
      feed(d, walk([(-20, 0), (100, 0)]));
      expect(d.times, isEmpty);
    });

    test('a whole course run without choosing it leaves its time and no '
        'event', () {
      final lake = course('Lake loop', 0, 0);
      final d = LiveCourseDetector([lake]);
      final line = walk([(-20, 0), (440, 0)]);
      feed(d, line);
      expect(d.times, hasLength(1));
      expect(d.times.single.candidate.name, 'Lake loop');
      final board = computeGlobalSegmentEffort(line, lake.segment)!;
      expect(d.times.single.timeSeconds, closeTo(board.timeSeconds, 2),
          reason: "the board's own time");
      expect(d.times.single.startedAt, board.startedAt);
    });

    test('a course started and not finished leaves no time', () {
      final d = LiveCourseDetector([course('Lake loop', 0, 0)]);
      feed(d, walk([(-20, 0), (200, 0)]));
      expect(d.times, isEmpty);
    });

    test('standing near a course without leaving its start box leaves no '
        'time', () {
      final d = LiveCourseDetector([course('Lake loop', 0, 0)]);
      feed(d, walk([(-30, 0), (-8, 0), (-30, 0)]));
      expect(d.times, isEmpty);
    });

    test('of two courses, only the one run is timed', () {
      final d = LiveCourseDetector([
        course('North path', 0, 0),
        course('East path', 0, 150, bearing: 90),
      ]);
      feed(d, walk([(0, 120), (0, 600)]));
      expect([for (final t in d.times) t.candidate.name], ['East path']);
    });

    test('stopping short settles no time, and a finished course keeps '
        'its time through the stop', () {
      final lake = course('Lake loop', 0, 0);
      final short = walk([(-20, 0), (200, 0)]);
      final d = LiveCourseDetector([lake]);
      feed(d, short);
      d.settle(short);
      expect(d.times, isEmpty);

      final line = walk([(-20, 0), (440, 0)]);
      final whole = LiveCourseDetector([lake]);
      feed(whole, line);
      final before = whole.times.single.timeSeconds;
      whole.settle(line);
      expect(whole.times.single.timeSeconds, before);
    });

    test('nearbyCourseCandidates keeps open courses whose start is in reach',
        () {
      ParkCourseListing listing(String id, double startLat, String status,
              {String? shortName, String? routeId}) =>
          ParkCourseListing(
            course: ParkCourseRow.fromJson({
              'id': id,
              'park_id': 'p1',
              'global_segment_id': 's$id',
              'slug': id,
              'course_shape': 'point_to_point',
              'status': status,
              'geometry_source': 'osm',
              'seasonal_closures': const <dynamic>[],
              'checkpoints': const [],
              'created_at': '2026-11-20T00:00:00Z',
              'short_name': ?shortName,
              'route_id': ?routeId,
            }),
            segment: GlobalSegmentRow.fromJson({
              'id': 's$id',
              'name': 'Course $id',
              'waypoints': [
                {'lat': startLat, 'lng': lng0},
                {'lat': startLat + 0.004, 'lng': lng0},
              ],
              'distance_m': 444,
              'surface': 'trail',
              'is_active': true,
              'created_at': '2026-11-20T00:00:00Z',
              'start_gate_lat': startLat,
              'start_gate_lng': lng0,
              'start_gate_bearing_deg': 0,
              'start_gate_half_width_m': 15,
              'end_gate_lat': startLat + 0.004,
              'end_gate_lng': lng0,
              'end_gate_bearing_deg': 0,
              'end_gate_half_width_m': 15,
            }),
          );
      final got = nearbyCourseCandidates([
        listing('near', lat0 + 100 / 111195, 'open'),
        listing('far', lat0 + 2000 / 111195, 'open'),
        listing('shut', lat0, 'closed'),
      ], lat0, lng0);
      expect([for (final c in got) c.name], ['Course near']);

      final named = nearbyCourseCandidates([
        listing('near', lat0, 'open', shortName: 'Near 5K', routeId: 'r1'),
      ], lat0, lng0).single;
      expect(named.name, 'Near 5K',
          reason: 'the summary line names the course as the chip does');
      expect(named.segmentId, 'snear');
      expect(named.routeId, 'r1');
    });

    test('the search box spans the radius around the runner', () {
      final b = courseSearchBox(lat0, lng0);
      expect(b.minLat, lessThan(lat0));
      expect(b.maxLat, greaterThan(lat0));
      expect((b.maxLat - b.minLat) * 111195,
          closeTo(2 * kLiveCourseDetectRadiusM, 1));
      expect((b.maxLng - b.minLng) * mPerDegLng,
          closeTo(2 * kLiveCourseDetectRadiusM, 1));
    });
  });

  group('CourseLineSpread (#1588)', () {
    final spread = CourseLineSpread([
      (stationM: 20, iqrM: 8),
      (stationM: 0, iqrM: 2),
      (stationM: 10, iqrM: 4),
      (stationM: 30, iqrM: 40),
      (stationM: 60, iqrM: 6),
      (stationM: 70, iqrM: double.nan),
      (stationM: -10, iqrM: 9),
    ]);

    test('reads the nearest station, in any order given', () {
      expect(spread.extraAt(0), 2);
      expect(spread.extraAt(11), 4);
      expect(spread.extraAt(16), 8);
      expect(spread.extraAt(61), 6);
    });

    test('caps a wide spread', () {
      expect(spread.extraAt(30), kLiveCourseSpreadCapM);
    });

    test('adds nothing more than half a station from any station', () {
      expect(spread.extraAt(45), 0);
      expect(spread.extraAt(500), 0);
      expect(spread.extraAt(-6), 0);
      expect(spread.extraAt(double.nan), 0);
    });

    test('drops a station it cannot read', () {
      expect(spread.extraAt(70), 0);
      expect(spread.extraAt(-9), 0);
    });

    test('an empty survey changes nothing', () {
      final none = CourseLineSpread(const []);
      expect(none.isEmpty, isTrue);
      expect(none.extraAt(0), 0);
    });
  });
}
