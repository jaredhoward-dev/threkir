import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/widgets/park_course_lines_thumb.dart';
import '../lib/widgets/track_preview.dart' show kMaxPreviewPoints;

Waypoint _w(double lat, double lng) => Waypoint(lat: lat, lng: lng);

void main() {
  ParkCourseLinesPainter painter(List<List<Waypoint>> lines) =>
      ParkCourseLinesPainter(
        lines: lines,
        casing: Colors.white,
        line: Colors.blue,
      );

  test('projects every line into one shared frame, north up', () {
    // Two parallel east-west lines, the second 0.01 deg south of the first.
    final north = [_w(37.01, -77.0), _w(37.01, -76.99)];
    final south = [_w(37.0, -77.0), _w(37.0, -76.99)];
    final out = painter([north, south]).project(const Size(200, 100));
    expect(out, hasLength(2));
    expect(out[0], hasLength(2));
    expect(out[1], hasLength(2));
    // The same longitudes land on the same x in both lines.
    expect(out[0][0].dx, closeTo(out[1][0].dx, 1e-9));
    expect(out[0][1].dx, closeTo(out[1][1].dx, 1e-9));
    // North is up, and the frame spans the 6-unit inset of the short axis.
    expect(out[0][0].dy, lessThan(out[1][0].dy));
    expect(out[0][0].dy, closeTo(6, 1e-6));
    expect(out[1][0].dy, closeTo(94, 1e-6));
  });

  test('a lone line fills the frame as it would alone', () {
    final line = [_w(37.0, -77.0), _w(37.01, -77.0)];
    final out = painter([line]).project(const Size(200, 100));
    expect(out.single.first.dy, closeTo(94, 1e-6));
    expect(out.single.last.dy, closeTo(6, 1e-6));
    expect(out.single.first.dx, closeTo(100, 0.01));
  });

  test('scales with the canvas, short axis 100 units', () {
    final line = [_w(37.0, -77.0), _w(37.01, -77.0)];
    final out = painter([line]).project(const Size(400, 200));
    expect(out.single.first.dy, closeTo(188, 1e-6));
    expect(out.single.last.dy, closeTo(12, 1e-6));
  });

  test('nothing to project on an empty canvas or with no lines', () {
    final line = [_w(37.0, -77.0), _w(37.01, -77.0)];
    expect(painter([line]).project(Size.zero), isEmpty);
    expect(painter(const []).project(const Size(200, 100)), isEmpty);
  });

  test('paints each long course with at most kMaxPreviewPoints points', () {
    // Two 5 km courses stored at about one fix per metre: painting them as
    // stored drew 5,000 segments each, and again for the casing.
    List<Waypoint> course(double lng0) => [
          for (var i = 0; i < 5000; i++)
            _w(
              37.0 + 0.004 * math.sin(2 * math.pi * i / 4999),
              lng0 + 0.005 * math.cos(2 * math.pi * i / 4999),
            ),
        ];
    final out =
        painter([course(-77.02), course(-77.0)]).project(const Size(200, 100));
    expect(out, hasLength(2));
    for (final line in out) {
      expect(line.length, greaterThanOrEqualTo(2));
      expect(line.length, lessThanOrEqualTo(kMaxPreviewPoints),
          reason: 'painted ${line.length} points');
    }
    // Still one shared frame: the western course stays west.
    expect(out[0].map((o) => o.dx).reduce(math.max),
        lessThan(out[1].map((o) => o.dx).reduce(math.min)));
  });
}
