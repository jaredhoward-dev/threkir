import 'waypoint.dart';

/// One of the caller's own saved routes whose line passes a recorded track:
/// a row of the `route_link_candidates` RPC (migration `20280216110000`),
/// with the line the route coverage measure scores the run against
/// (`route_coverage.dart`, decisions § 3011).
class RouteLinkCandidate {
  final String id;
  final String name;
  final double distanceM;
  final List<Waypoint> waypoints;

  const RouteLinkCandidate({
    required this.id,
    required this.name,
    required this.distanceM,
    required this.waypoints,
  });

  /// A point that is not a position is dropped; a route left with under two
  /// has no line, and the measure fits no run to it.
  factory RouteLinkCandidate.fromJson(Map<String, dynamic> json) {
    final raw = json['waypoints'];
    return RouteLinkCandidate(
      id: json['id'] as String,
      name: json['name'] as String,
      distanceM: (json['distance_m'] as num).toDouble(),
      waypoints: [
        if (raw is List)
          for (final p in raw)
            if (p is Map && p['lat'] is num && p['lng'] is num)
              Waypoint(
                lat: (p['lat'] as num).toDouble(),
                lng: (p['lng'] as num).toDouble(),
              ),
      ],
    );
  }
}

/// The route coverage measure's verdict on one of the caller's runs linked to
/// a route: a row of the `route_attempts` RPC.
class RouteAttempt {
  final String runId;

  /// The server has scored the run against this route. False while a run
  /// waits for its pass, or has no track to judge.
  final bool scored;

  /// The run covered enough of the route, in order, to be an attempt at it.
  final bool isAttempt;

  const RouteAttempt({
    required this.runId,
    required this.scored,
    required this.isAttempt,
  });

  factory RouteAttempt.fromJson(Map<String, dynamic> json) => RouteAttempt(
        runId: json['run_id'] as String,
        scored: json['scored'] == true,
        isAttempt: json['is_attempt'] == true,
      );
}
