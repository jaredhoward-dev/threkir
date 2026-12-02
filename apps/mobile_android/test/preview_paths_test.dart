// A drawn track thumbnail sits in a list that grows with the runner's runs or
// a catalogue, and painting the stored track as-is drew one segment per GPS
// fix (decisions § 2697). Mirrors apps/web/src/lib/routes/preview_paths.test.ts
// test for test, then pins that mobile's painter and list wrappers draw and
// cache the simplified line.

import 'dart:io';
import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/track_preview.dart';

/// A loop of [radiusM] sampled at [n] fixes with ~2 m of GPS jitter: an hour
/// of 1 Hz recording is 3,600 of these.
List<Waypoint> _loop(
  int n, {
  double lat0 = 38.9,
  double lng0 = -77.05,
  double radiusM = 2000,
}) {
  final dLat = radiusM / 111320;
  final dLng = radiusM / (111320 * math.cos(lat0 * math.pi / 180));
  return [
    for (var i = 0; i < n; i++)
      Waypoint(
        lat: lat0 +
            dLat * math.sin(2 * math.pi * i / (n - 1)) +
            math.sin(i * 12.9898) * 2 / 111320,
        lng: lng0 + dLng * math.cos(2 * math.pi * i / (n - 1)),
      ),
  ];
}

void main() {
  test('a long track is drawn with at most kMaxPreviewPoints points', () {
    final track = _loop(20000);
    expect(projectTrack(track, 240, 100, pad: 4), hasLength(20000));
    final line = previewPaths([track], 240, 100, pad: 4).single;
    expect(line.length, greaterThanOrEqualTo(2));
    expect(line.length, lessThanOrEqualTo(kMaxPreviewPoints),
        reason: 'drew ${line.length} points');
  });

  test('a short line is drawn exactly as projectTrack draws it', () {
    final track = _loop(30);
    expect(previewPaths([track], 100, 100, pad: 4),
        [projectTrack(track, 100, 100, pad: 4)]);
  });

  test('several lines share one frame and keep their relative places', () {
    final west = _loop(5000, lng0: -77.1, radiusM: 500);
    final east = _loop(5000, lng0: -77.0, radiusM: 500);
    final paths = previewPaths([west, east], 200, 100, pad: 6);
    final w = paths[0], e = paths[1];
    expect(w.length, lessThanOrEqualTo(kMaxPreviewPoints));
    expect(e.length, lessThanOrEqualTo(kMaxPreviewPoints));
    final maxX = w.map((p) => p.dx).reduce(math.max);
    final minX = e.map((p) => p.dx).reduce(math.min);
    expect(maxX, lessThan(minX),
        reason: 'the western course stays west of the eastern one');
  });

  test('lines under two points are dropped; none left draws nothing', () {
    const one = [Waypoint(lat: 1, lng: 1)];
    expect(previewPaths([], 100, 100, pad: 4), isEmpty);
    expect(previewPaths([one], 100, 100, pad: 4), isEmpty);
    expect(previewPaths([one, _loop(10)], 100, 100, pad: 4), hasLength(1));
  });

  String read(String path) => File(path).readAsStringSync();

  test('the drawn thumbnail paints through previewPaths, never the raw track',
      () {
    final src = read('lib/widgets/track_preview.dart');
    final painter = src.substring(
      src.indexOf('class _TrackPreviewPainter'),
      src.indexOf('List<Waypoint> previewPolyline('),
    );
    expect(painter, contains('previewPaths(['));
    expect(painter, isNot(contains('projectTrack(')));
  });

  test('the park course thumbnail paints through previewPaths too', () {
    final src = read('lib/widgets/park_course_lines_thumb.dart');
    expect(src, contains('previewPaths(lines, vbW, vbH, pad: _pad)'));
    expect(src, isNot(contains('projectTrack(')));
  });

  test('list thumbnails keep the simplified line, not the downloaded track',
      () {
    expect(read('lib/widgets/run_track_preview.dart'),
        contains('isTrackRenderable(track) ? previewPolyline(track)'));
    final route = read('lib/widgets/route_track_preview.dart');
    expect(route, contains('_points = previewPolyline(widget.waypoints)'));
    expect(route, contains('final line = previewPolyline(clipped)'));
  });
}
