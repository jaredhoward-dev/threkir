import 'dart:math' as math;

/// The exercise demonstration figure: one skeleton, posed by keyframes of
/// absolute segment angles, and the strokes a renderer draws for a pose
/// (docs/features/exercise_demos.md). The Dart half of
/// `apps/web/src/lib/exercise_demos/pose.ts`; both are pinned by
/// `fixtures/exercise_demo_cases.json`.
///
/// Angles are degrees in view-box space: 0 points right (+x), 90 points down
/// (+y). They are interpolated as plain numbers, never wrapped.
const double demoViewWidth = 320;
const double demoViewHeight = 200;
const double demoHeadRadius = 9;

const List<String> demoSegments = [
  'spine_lower',
  'spine_upper',
  'head',
  'upper_arm_l',
  'forearm_l',
  'upper_arm_r',
  'forearm_r',
  'thigh_l',
  'shin_l',
  'foot_l',
  'thigh_r',
  'shin_r',
  'foot_r',
];

const Map<String, double> demoSegmentLengths = {
  'spine_lower': 24,
  'spine_upper': 24,
  'head': 15,
  'upper_arm_l': 26,
  'forearm_l': 24,
  'upper_arm_r': 26,
  'forearm_r': 24,
  'thigh_l': 36,
  'shin_l': 34,
  'foot_l': 11,
  'thigh_r': 36,
  'shin_r': 34,
  'foot_r': 11,
};

const double demoLimbWidth = 7;
const double demoSpineWidth = 8;
const double demoBackdropWidth = 3;
const double demoHeadStrokeWidth = 3;
const double demoFloorInset = 16;

typedef DemoPoint = ({double x, double y});

enum DemoTone { ink, muted, accent }

DemoPoint _point(Object? raw) {
  final pair = raw as List;
  if (pair.length != 2) throw const FormatException('a point is [x, y]');
  return (x: (pair[0] as num).toDouble(), y: (pair[1] as num).toDouble());
}

class DemoKeyframe {
  const DemoKeyframe({
    required this.at,
    required this.ease,
    required this.root,
    required this.angles,
  });

  factory DemoKeyframe.fromJson(Map<String, dynamic> json) {
    final raw = json['angles'] as Map<String, dynamic>;
    return DemoKeyframe(
      at: (json['at'] as num).toDouble(),
      ease: json['ease'] is String ? json['ease'] as String : null,
      root: _point(json['root']),
      angles: {for (final s in demoSegments) s: (raw[s] as num).toDouble()},
    );
  }

  final double at;

  /// How the figure arrives at this keyframe: `linear`, `in`, `out` or
  /// `inout`. Null and any other value are `inout`.
  final String? ease;
  final DemoPoint root;
  final Map<String, double> angles;
}

class DemoRect {
  const DemoRect(this.x, this.y, this.w, this.h);

  final double x;
  final double y;
  final double w;
  final double h;
}

class DemoMovement {
  const DemoMovement({
    required this.id,
    required this.side,
    required this.durationMs,
    required this.stillAt,
    required this.floorY,
    required this.shoulderHalf,
    required this.hipHalf,
    required this.propLines,
    required this.propRects,
    required this.accent,
    required this.keyframes,
  });

  /// Throws on a file that is not a pose file; the bundle reader skips it.
  factory DemoMovement.fromJson(Map<String, dynamic> json) {
    final lines = <({DemoPoint from, DemoPoint to})>[];
    final rects = <DemoRect>[];
    for (final raw in json['props'] as List) {
      final p = raw as Map<String, dynamic>;
      if (p['type'] == 'line') {
        lines.add((from: _point(p['from']), to: _point(p['to'])));
      } else if (p['type'] == 'rect') {
        rects.add(DemoRect(
          (p['x'] as num).toDouble(),
          (p['y'] as num).toDouble(),
          (p['w'] as num).toDouble(),
          (p['h'] as num).toDouble(),
        ));
      } else {
        throw FormatException('unknown prop type ${p['type']}');
      }
    }
    final view = json['view'];
    if (view != 'side' && view != 'front') {
      throw FormatException('unknown view $view');
    }
    final keyframes = [
      for (final k in json['keyframes'] as List)
        DemoKeyframe.fromJson(k as Map<String, dynamic>),
    ];
    if (keyframes.length < 2) {
      throw const FormatException('a movement has at least two keyframes');
    }
    final durationMs = (json['duration_ms'] as num).toInt();
    if (durationMs <= 0) throw const FormatException('duration_ms is positive');
    return DemoMovement(
      id: json['id'] as String,
      side: view == 'side',
      durationMs: durationMs,
      stillAt: (json['still_at'] as num).toDouble(),
      floorY: (json['floor_y'] as num?)?.toDouble(),
      shoulderHalf: (json['shoulder_half'] as num).toDouble(),
      hipHalf: (json['hip_half'] as num).toDouble(),
      propLines: lines,
      propRects: rects,
      accent: {for (final s in json['accent'] as List) s as String},
      keyframes: keyframes,
    );
  }

  final String id;

  /// A side view draws the `_l` limbs muted, behind the body; a front view
  /// draws both sides alike.
  final bool side;
  final int durationMs;
  final double stillAt;
  final double? floorY;
  final double shoulderHalf;
  final double hipHalf;
  final List<({DemoPoint from, DemoPoint to})> propLines;
  final List<DemoRect> propRects;
  final Set<String> accent;
  final List<DemoKeyframe> keyframes;
}

class DemoPose {
  const DemoPose({required this.root, required this.angles});

  final DemoPoint root;
  final Map<String, double> angles;
}

class DemoStroke {
  const DemoStroke({
    required this.segment,
    required this.from,
    required this.to,
    required this.tone,
    required this.width,
  });

  final String segment;
  final DemoPoint from;
  final DemoPoint to;
  final DemoTone tone;
  final double width;
}

class DemoDrawing {
  const DemoDrawing({
    required this.backdrop,
    required this.backdropRects,
    required this.behind,
    required this.body,
    required this.headCentre,
    required this.headRadius,
    required this.headWidth,
  });

  /// Floor and props, drawn first, all muted.
  final List<DemoStroke> backdrop;
  final List<DemoRect> backdropRects;

  /// The far-side limbs of a side view; empty in a front view.
  final List<DemoStroke> behind;

  /// Spine and the remaining limbs, in paint order.
  final List<DemoStroke> body;

  /// Drawn last: a circle filled with the surface colour and stroked in ink.
  final DemoPoint headCentre;
  final double headRadius;
  final double headWidth;
}

/// Progress along a span for [u] from 0 to 1. `in` and `out` are the two
/// halves of `inout`: `in` ends and `out` starts at 1.5 times the span's mean
/// speed, with no acceleration there. Any other value is `inout`.
double demoEased(double u, String? ease) {
  if (ease == 'linear') return u;
  if (ease == 'in') return (u * u * (3 - u)) / 2;
  if (ease == 'out') return (u * (3 - u * u)) / 2;
  return u * u * (3 - 2 * u);
}

double _lerp(double a, double b, double u) => a + (b - a) * u;

/// The pose at loop position [t]. A [t] outside 0 to 1 wraps, so a caller can
/// pass elapsed / duration.
DemoPose demoPoseAt(DemoMovement movement, double t) {
  final frames = movement.keyframes;
  final wrapped = t - t.floorToDouble();
  var next = frames.indexWhere((k) => k.at > wrapped);
  if (next <= 0) next = frames.length - 1;
  final a = frames[next - 1];
  final b = frames[next];
  final span = b.at - a.at;
  final raw = span > 0 ? (wrapped - a.at) / span : 0.0;
  final u = demoEased(raw, b.ease);
  return DemoPose(
    root: (x: _lerp(a.root.x, b.root.x, u), y: _lerp(a.root.y, b.root.y, u)),
    angles: {
      for (final s in demoSegments) s: _lerp(a.angles[s]!, b.angles[s]!, u),
    },
  );
}

DemoPoint _end(DemoPoint from, String segment, Map<String, double> angles) {
  final rad = angles[segment]! * math.pi / 180;
  final len = demoSegmentLengths[segment]!;
  return (x: from.x + math.cos(rad) * len, y: from.y + math.sin(rad) * len);
}

/// What to draw for one pose, in paint order, in the 320 x 200 view box.
DemoDrawing demoDrawing(DemoMovement movement, DemoPose pose) {
  final root = pose.root;
  final angles = pose.angles;
  DemoTone tone(String s, bool far) => movement.accent.contains(s)
      ? DemoTone.accent
      : far
          ? DemoTone.muted
          : DemoTone.ink;

  final backdrop = <DemoStroke>[];
  final floorY = movement.floorY;
  if (floorY != null) {
    backdrop.add(DemoStroke(
      segment: 'floor',
      from: (x: demoFloorInset, y: floorY),
      to: (x: demoViewWidth - demoFloorInset, y: floorY),
      tone: DemoTone.muted,
      width: demoBackdropWidth,
    ));
  }
  for (final p in movement.propLines) {
    backdrop.add(DemoStroke(
      segment: 'prop',
      from: p.from,
      to: p.to,
      tone: DemoTone.muted,
      width: demoBackdropWidth,
    ));
  }

  final mid = _end(root, 'spine_lower', angles);
  final neck = _end(mid, 'spine_upper', angles);
  final headCentre = _end(neck, 'head', angles);

  List<DemoStroke> chain(DemoPoint from, List<String> segments, bool far) {
    final out = <DemoStroke>[];
    var at = from;
    for (final s in segments) {
      final to = _end(at, s, angles);
      out.add(DemoStroke(
        segment: s,
        from: at,
        to: to,
        tone: tone(s, far),
        width: demoLimbWidth,
      ));
      at = to;
    }
    return out;
  }

  final side = movement.side;
  final legL = chain((x: root.x - movement.hipHalf, y: root.y),
      const ['thigh_l', 'shin_l', 'foot_l'], side);
  final armL = chain((x: neck.x - movement.shoulderHalf, y: neck.y),
      const ['upper_arm_l', 'forearm_l'], side);
  final legR = chain((x: root.x + movement.hipHalf, y: root.y),
      const ['thigh_r', 'shin_r', 'foot_r'], false);
  final armR = chain((x: neck.x + movement.shoulderHalf, y: neck.y),
      const ['upper_arm_r', 'forearm_r'], false);
  final spine = [
    DemoStroke(
      segment: 'spine_lower',
      from: root,
      to: mid,
      tone: tone('spine_lower', false),
      width: demoSpineWidth,
    ),
    DemoStroke(
      segment: 'spine_upper',
      from: mid,
      to: neck,
      tone: tone('spine_upper', false),
      width: demoSpineWidth,
    ),
  ];

  return DemoDrawing(
    backdrop: backdrop,
    backdropRects: movement.propRects,
    behind: side ? [...legL, ...armL] : const [],
    body: side
        ? [...spine, ...legR, ...armR]
        : [...legL, ...legR, ...spine, ...armL, ...armR],
    headCentre: headCentre,
    headRadius: demoHeadRadius,
    headWidth: demoHeadStrokeWidth,
  );
}
