import 'dart:math' as math;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../geo.dart' show lonDeltaDeg, wrapLonDeg;
import '../map_heading.dart' show bearingBetween, headingDelta;
import '../run_stats.dart' show haversineMetres;
import 'live_run_map.dart'
    show chevronInk, chevronOutline, mapCourseGuideLine, solidMapLine;
import 'track_decorations.dart' show chevronStepMetresForZoom;

/// How much of the route past the runner is raised over the recorded track.
const double kRouteAheadM = 300;

/// Arrows sit this many times further apart than a finished run's chevrons.
const double _arrowSparsity = 2;

/// The followed route from [fromM] along it to [toM], with a vertex at each
/// end and the line's own between. [cumulativeM] is each vertex's distance
/// from the start. Empty when nothing of the route lies between the two.
List<LatLng> routeStretch(
  List<Waypoint> route,
  List<double> cumulativeM,
  double fromM,
  double toM,
) {
  if (route.length < 2 || !fromM.isFinite || !toM.isFinite) return const [];
  if (!cumulativeM.last.isFinite) return const [];
  final from = math.max(0.0, fromM);
  final to = math.min(cumulativeM.last, toM);
  if (to <= from) return const [];
  LatLng at(double m, int i) {
    final a = route[i - 1], b = route[i];
    final length = cumulativeM[i] - cumulativeM[i - 1];
    final t = length <= 0 ? 0.0 : (m - cumulativeM[i - 1]) / length;
    return LatLng(
      a.lat + (b.lat - a.lat) * t,
      wrapLonDeg(a.lng + lonDeltaDeg(a.lng, b.lng) * t),
    );
  }

  final out = <LatLng>[];
  for (var i = 1; i < route.length; i++) {
    if (cumulativeM[i] <= from) continue;
    if (out.isEmpty) out.add(at(from, i));
    if (cumulativeM[i] >= to) {
      out.add(at(to, i));
      break;
    }
    out.add(LatLng(route[i].lat, route[i].lng));
  }
  return out;
}

/// A direction arrow on the stretch ahead, [bearingDeg] clockwise from north.
typedef RouteAheadArrow = ({LatLng at, double bearingDeg});

/// Arrows every [stepM] along [stretch], the first a step in. None where the
/// stretch comes back over its own ground, past the turn of an out-and-back:
/// two arrows facing each other on one line say nothing, and the nearer way
/// is the one to run next.
List<RouteAheadArrow> routeAheadArrows(
  List<LatLng> stretch, {
  required double stepM,
}) {
  final out = <RouteAheadArrow>[];
  if (stretch.length < 2 || !stepM.isFinite || stepM <= 0) return out;
  final legs = <({LatLng a, LatLng b, double length, double bearing})>[
    for (var i = 1; i < stretch.length; i++)
      (
        a: stretch[i - 1],
        b: stretch[i],
        length: haversineMetres(stretch[i - 1].latitude,
            stretch[i - 1].longitude, stretch[i].latitude, stretch[i].longitude),
        bearing: bearingBetween(stretch[i - 1].latitude,
            stretch[i - 1].longitude, stretch[i].latitude, stretch[i].longitude),
      ),
  ];
  var walked = 0.0;
  var next = stepM;
  for (var i = 0; i < legs.length; i++) {
    final leg = legs[i];
    if (leg.length <= 0) continue;
    while (next <= walked + leg.length) {
      final t = (next - walked) / leg.length;
      final at = LatLng(
        leg.a.latitude + (leg.b.latitude - leg.a.latitude) * t,
        wrapLonDeg(leg.a.longitude +
            lonDeltaDeg(leg.a.longitude, leg.b.longitude) * t),
      );
      final doublesBack = legs.take(i).any((near) =>
          near.length > 0 &&
          headingDelta(near.bearing, leg.bearing).abs() > 120 &&
          _metresToLeg(at, near.a, near.b) < _sameGroundM);
      if (!doublesBack) out.add((at: at, bearingDeg: leg.bearing));
      next += stepM;
    }
    walked += leg.length;
  }
  return out;
}

const double _sameGroundM = 12;

double _metresToLeg(LatLng p, LatLng a, LatLng b) {
  const perDeg = 111195.0;
  final cosLat = math.cos(a.latitude * math.pi / 180);
  final bx = lonDeltaDeg(a.longitude, b.longitude) * cosLat * perDeg;
  final by = (b.latitude - a.latitude) * perDeg;
  final px = lonDeltaDeg(a.longitude, p.longitude) * cosLat * perDeg;
  final py = (p.latitude - a.latitude) * perDeg;
  final length2 = bx * bx + by * by;
  final t =
      length2 <= 0 ? 0.0 : ((px * bx + py * by) / length2).clamp(0.0, 1.0);
  final dx = px - bx * t, dy = py - by * t;
  return math.sqrt(dx * dx + dy * dy);
}

/// The next [kRouteAheadM] of the followed route, raised over the recorded
/// track with direction arrows, so a route that doubles back still shows what
/// is left to run. It wears the planned route's own colour, never the
/// track's. L3: a failure costs this layer and nothing under it.
class RouteAheadLayer extends StatefulWidget {
  const RouteAheadLayer({
    super.key,
    required this.route,
    required this.alongM,
    required this.darkBasemap,
    this.reversed = false,
  });

  final List<Waypoint> route;

  /// The runner is covering the line from its last point to its first: the
  /// way ahead is the stretch before [alongM], and the arrows point down it.
  final bool reversed;

  /// Where the recorder matched the runner, metres from the route's start.
  final double alongM;
  final bool darkBasemap;

  /// A track's casing is 8 px; this is wide enough to leave none of it, or of
  /// the pace colours, at the edges.
  static const double lineWidth = 7;

  /// The stretch is rebuilt once the runner has moved this far along the
  /// route, not on every frame of the position glide.
  static const double stepM = 5;

  @override
  State<RouteAheadLayer> createState() => _RouteAheadLayerState();
}

class _RouteAheadLayerState extends State<RouteAheadLayer> {
  List<Waypoint>? _cumulativeFor;
  List<double> _cumulative = const [];

  int? _stretchStep;
  bool? _stretchDark;
  bool? _stretchReversed;
  List<LatLng> _stretch = const [];
  List<Polyline> _lines = const [];

  double? _arrowStepM;
  List<Marker>? _arrows;

  void _refresh(double zoom) {
    final route = widget.route;
    if (!identical(_cumulativeFor, route)) {
      var m = 0.0;
      _cumulative = [
        0,
        for (var i = 1; i < route.length; i++)
          m += haversineMetres(route[i - 1].lat, route[i - 1].lng,
              route[i].lat, route[i].lng),
      ];
      _cumulativeFor = route;
      _stretchStep = null;
    }
    final step = (widget.alongM / RouteAheadLayer.stepM).round();
    if (_stretchStep != step ||
        _stretchDark != widget.darkBasemap ||
        _stretchReversed != widget.reversed) {
      final from = step * RouteAheadLayer.stepM;
      _stretch = widget.reversed
          ? routeStretch(route, _cumulative, from - kRouteAheadM, from)
              .reversed
              .toList()
          : routeStretch(route, _cumulative, from, from + kRouteAheadM);
      _stretchReversed = widget.reversed;
      _lines = _stretch.length < 2
          ? const []
          : solidMapLine(
              _stretch,
              mapCourseGuideLine(darkBasemap: widget.darkBasemap),
              width: RouteAheadLayer.lineWidth,
            );
      _stretchStep = step;
      _stretchDark = widget.darkBasemap;
      _arrows = null;
    }
    if (_stretch.length < 2) return;
    final arrowStep = _arrowSparsity *
        chevronStepMetresForZoom(zoom, _stretch.first.latitude);
    if (_arrows == null || _arrowStepM != arrowStep) {
      _arrows = [
        for (final a in routeAheadArrows(_stretch, stepM: arrowStep))
          Marker(
            point: a.at,
            width: 18,
            height: 18,
            child: Transform.rotate(
              angle: (a.bearingDeg - 90) * math.pi / 180,
              child: const Icon(
                Icons.play_arrow,
                size: 16,
                color: chevronInk,
                shadows: chevronOutline,
              ),
            ),
          ),
      ];
      _arrowStepM = arrowStep;
    }
  }

  @override
  Widget build(BuildContext context) {
    try {
      _refresh(MapCamera.of(context).zoom);
    } catch (e) {
      debugPrint('live run map: route ahead failed: $e');
      return const SizedBox.shrink();
    }
    if (_stretch.length < 2) return const SizedBox.shrink();
    return Stack(
      children: [
        PolylineLayer(polylines: _lines),
        MarkerLayer(markers: _arrows ?? const []),
      ],
    );
  }
}
