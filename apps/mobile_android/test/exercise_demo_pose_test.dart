// The Dart half of the exercise demonstration figure gives the numbers the
// TypeScript half gives: the shared case table, and cases worked by hand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/exercise_demo_pose.dart';
import 'exercise_demo_fixture.dart';

const _tolerance = 1e-6;

void _expectPoint(DemoPoint actual, Object? expected, String reason) {
  final pair = expected as List;
  expect(actual.x, closeTo(pair[0] as num, _tolerance), reason: '$reason x');
  expect(actual.y, closeTo(pair[1] as num, _tolerance), reason: '$reason y');
}

void _expectStrokes(List<DemoStroke> actual, Object? expected, String reason) {
  final list = expected as List;
  expect(actual.length, list.length, reason: '$reason count');
  for (var i = 0; i < list.length; i++) {
    final want = list[i] as Map<String, dynamic>;
    final got = actual[i];
    final at = '$reason[$i] ${want['segment']}';
    expect(got.segment, want['segment'], reason: at);
    expect(got.tone.name, want['tone'], reason: at);
    expect(got.width, closeTo(want['width'] as num, _tolerance), reason: at);
    _expectPoint(got.from, want['from'], '$at from');
    _expectPoint(got.to, want['to'], '$at to');
  }
}

void main() {
  test('the constants are the TypeScript half\'s', () {
    final ts = File('../web/src/lib/exercise_demos/pose.ts').readAsStringSync();
    num constant(String name) => num.parse(
        RegExp('export const $name = ([0-9.]+);').firstMatch(ts)!.group(1)!);
    expect(demoViewWidth, constant('DEMO_VIEW_WIDTH'));
    expect(demoViewHeight, constant('DEMO_VIEW_HEIGHT'));
    expect(demoHeadRadius, constant('DEMO_HEAD_RADIUS'));
    expect(demoLimbWidth, constant('DEMO_LIMB_WIDTH'));
    expect(demoSpineWidth, constant('DEMO_SPINE_WIDTH'));
    expect(demoBackdropWidth, constant('DEMO_BACKDROP_WIDTH'));
    expect(demoHeadStrokeWidth, constant('DEMO_HEAD_STROKE_WIDTH'));
    expect(demoFloorInset, constant('DEMO_FLOOR_INSET'));
    final lengths = RegExp(r'DEMO_SEGMENT_LENGTHS[^{]*\{([^}]*)\}')
        .firstMatch(ts)!
        .group(1)!;
    final parsed = {
      for (final m in RegExp(r'(\w+): (\d+)').allMatches(lengths))
        m.group(1)!: double.parse(m.group(2)!),
    };
    expect(parsed, demoSegmentLengths);
    expect(parsed.keys.toList(), demoSegments);
  });

  final table = jsonDecode(
          File('../../fixtures/exercise_demo_cases.json').readAsStringSync())
      as Map<String, dynamic>;

  test('every ease in the shared table', () {
    final eases = table['eases'] as List;
    expect(eases.map((e) => (e as Map<String, dynamic>)['ease']).toSet(),
        {'linear', 'inout', 'in', 'out', 'bounce', null});
    for (final raw in eases) {
      final e = raw as Map<String, dynamic>;
      final u = (e['u'] as num).toDouble();
      final got = demoEased(u, e['ease'] as String?);
      final reason = '${e['ease']} at $u';
      expect(got, closeTo(e['value'] as num, _tolerance), reason: reason);
      if (u == 0 || u == 1) expect(got, u, reason: reason);
    }
  });

  test('ease in and ease out never go backwards, and mirror each other', () {
    for (final ease in ['in', 'out']) {
      var last = 0.0;
      for (var i = 1; i <= 10000; i++) {
        final value = demoEased(i / 10000, ease);
        expect(value, greaterThan(last), reason: '$ease at ${i / 10000}');
        last = value;
      }
    }
    const h = 1e-6;
    expect((demoEased(1, 'in') - demoEased(1 - h, 'in')) / h,
        closeTo(1.5, 1e-5));
    expect(demoEased(h, 'in') / h, closeTo(0, 1e-5));
    for (var i = 0; i <= 100; i++) {
      final u = i / 100;
      expect(demoEased(u, 'out'), closeTo(1 - demoEased(1 - u, 'in'), 1e-12));
    }
  });

  test('every case in the shared table', () {
    final cases = table['cases'] as List;
    expect(cases, isNotEmpty);
    expect(
        cases
            .expand((c) => ((c as Map<String, dynamic>)['movement']
                as Map<String, dynamic>)['keyframes'] as List)
            .map((k) => (k as Map<String, dynamic>)['ease'])
            .toSet(),
        {null, 'linear', 'inout', 'in', 'out'});
    for (final raw in cases) {
      final c = raw as Map<String, dynamic>;
      final name = c['name'] as String;
      final movement =
          DemoMovement.fromJson(c['movement'] as Map<String, dynamic>);
      final pose = demoPoseAt(movement, (c['t'] as num).toDouble());
      final wantPose = c['pose'] as Map<String, dynamic>;
      _expectPoint(pose.root, wantPose['root'], '$name root');
      final wantAngles = wantPose['angles'] as Map<String, dynamic>;
      for (final s in demoSegments) {
        expect(pose.angles[s], closeTo(wantAngles[s] as num, _tolerance),
            reason: '$name $s');
      }
      final drawing = demoDrawing(movement, pose);
      final want = c['drawing'] as Map<String, dynamic>;
      _expectStrokes(drawing.backdrop, want['backdrop'], '$name backdrop');
      _expectStrokes(drawing.behind, want['behind'], '$name behind');
      _expectStrokes(drawing.body, want['body'], '$name body');
      final rects = want['backdropRects'] as List;
      expect(drawing.backdropRects.length, rects.length, reason: name);
      for (var i = 0; i < rects.length; i++) {
        final r = rects[i] as Map<String, dynamic>;
        final got = drawing.backdropRects[i];
        expect([got.x, got.y, got.w, got.h], [r['x'], r['y'], r['w'], r['h']],
            reason: '$name rect $i');
      }
      final head = want['head'] as Map<String, dynamic>;
      _expectPoint(drawing.headCentre, head['centre'], '$name head');
      expect(drawing.headRadius, head['radius'], reason: name);
      expect(drawing.headWidth, head['width'], reason: name);
    }
  });

  group('by hand', () {
    final eased = DemoMovement.fromJson(poseFile('squat'));
    final linear = DemoMovement.fromJson(poseFile('squat', midEase: 'linear'));

    test('a pose eases in and out between keyframes unless told linear', () {
      final quarter = demoPoseAt(eased, 0.25);
      _expectPoint(quarter.root, [141, 117], 'halfway eased');
      expect(quarter.angles['thigh_r'], closeTo(45, _tolerance));
      expect(quarter.angles['spine_lower'], closeTo(-90, _tolerance));

      final eighth = demoPoseAt(eased, 0.125);
      _expectPoint(eighth.root, [147.1875, 104.625], 'a quarter in, eased');
      expect(eighth.angles['thigh_r'], closeTo(75.9375, _tolerance));

      _expectPoint(
          demoPoseAt(linear, 0.125).root, [145.5, 108], 'a quarter in, linear');
      _expectPoint(demoPoseAt(linear, 0.625).root, [134.8125, 129.375],
          'leaving the linear keyframe eases');
    });

    test('a position outside 0 to 1 wraps, and a keyframe is itself', () {
      _expectPoint(demoPoseAt(eased, 1.25).root, [141, 117], '1.25');
      _expectPoint(demoPoseAt(eased, -0.75).root, [141, 117], '-0.75');
      _expectPoint(demoPoseAt(eased, 0).root, [150, 99], '0');
      _expectPoint(demoPoseAt(eased, 1).root, [150, 99], '1');
      _expectPoint(demoPoseAt(eased, 0.5).root, [132, 135], '0.5');
      expect(demoPoseAt(eased, 0.5).angles['thigh_r'], closeTo(0, _tolerance));
    });

    test('a side view: far limbs muted behind, spine first, head last', () {
      final movement = DemoMovement.fromJson(poseFile('squat', props: [
        {'type': 'line', 'from': [230, 40], 'to': [230, 180]},
        {'type': 'rect', 'x': 60, 'y': 140, 'w': 30, 'h': 40},
      ]));
      final d = demoDrawing(movement, demoPoseAt(movement, 0));

      expect(d.backdrop.map((s) => s.segment), ['floor', 'prop']);
      _expectPoint(d.backdrop[0].from, [16, 180], 'floor from');
      _expectPoint(d.backdrop[0].to, [304, 180], 'floor to');
      expect(d.backdrop.every((s) => s.tone == DemoTone.muted && s.width == 3),
          isTrue);
      expect(d.backdropRects.single.w, 30);

      expect(d.behind.map((s) => s.segment),
          ['thigh_l', 'shin_l', 'foot_l', 'upper_arm_l', 'forearm_l']);
      expect(d.behind.every((s) => s.tone == DemoTone.muted), isTrue);
      expect(d.body.map((s) => s.segment), [
        'spine_lower',
        'spine_upper',
        'thigh_r',
        'shin_r',
        'foot_r',
        'upper_arm_r',
        'forearm_r',
      ]);
      expect(d.body.map((s) => s.tone.name),
          ['ink', 'ink', 'accent', 'ink', 'ink', 'ink', 'ink']);
      expect(d.body.map((s) => s.width), [8, 8, 7, 7, 7, 7, 7]);

      _expectPoint(d.body[1].to, [150, 51], 'neck');
      _expectPoint(d.body[2].to, [150, 135], 'knee');
      _expectPoint(d.body[3].to, [150, 169], 'ankle');
      _expectPoint(d.body[4].to, [161, 169], 'toe');
      _expectPoint(d.body[6].to, [150, 101], 'hand');
      _expectPoint(d.headCentre, [150, 36], 'head');
      expect(d.headRadius, 9);
      expect(d.headWidth, 3);
    });

    test('a front view: both sides alike, spread by the half widths', () {
      final movement = DemoMovement.fromJson(poseFile('jack',
          view: 'front',
          floorY: null,
          shoulderHalf: 14,
          hipHalf: 8,
          accent: ['thigh_l']));
      final d = demoDrawing(movement, demoPoseAt(movement, 0));

      expect(d.backdrop, isEmpty);
      expect(d.behind, isEmpty);
      expect(d.body.map((s) => s.segment), [
        'thigh_l',
        'shin_l',
        'foot_l',
        'thigh_r',
        'shin_r',
        'foot_r',
        'spine_lower',
        'spine_upper',
        'upper_arm_l',
        'forearm_l',
        'upper_arm_r',
        'forearm_r',
      ]);
      expect(d.body.first.tone, DemoTone.accent);
      expect(d.body.skip(1).every((s) => s.tone == DemoTone.ink), isTrue);
      _expectPoint(d.body[0].from, [142, 99], 'left hip');
      _expectPoint(d.body[3].from, [158, 99], 'right hip');
      _expectPoint(d.body[8].from, [136, 51], 'left shoulder');
      _expectPoint(d.body[10].from, [164, 51], 'right shoulder');
    });
  });
}
