import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

// One row of the route_link_candidates RPC, and one of route_attempts.
void main() {
  test('reads the RPC row with its line, widening integer metres to doubles', () {
    final c = RouteLinkCandidate.fromJson({
      'id': 'r1',
      'name': 'River loop',
      'distance_m': 5000,
      'waypoints': [
        {'lat': 10, 'lng': 20.5, 'ele': 3},
        {'lat': 10.01, 'lng': 20.5},
      ],
    });
    expect(c.id, 'r1');
    expect(c.name, 'River loop');
    expect(c.distanceM, 5000.0);
    expect(c.distanceM, isA<double>());
    expect(c.waypoints.map((w) => (w.lat, w.lng)), [(10.0, 20.5), (10.01, 20.5)]);
  });

  test('a point that is not a position is dropped, and no line is an empty one', () {
    final c = RouteLinkCandidate.fromJson({
      'id': 'r1',
      'name': 'River loop',
      'distance_m': 5000,
      'waypoints': [
        {'lat': 10, 'lng': 20},
        {'lat': 'north', 'lng': 20},
        7,
      ],
    });
    expect(c.waypoints, hasLength(1));
    final none = RouteLinkCandidate.fromJson(
        {'id': 'r1', 'name': 'River loop', 'distance_m': 5000, 'waypoints': null});
    expect(none.waypoints, isEmpty);
  });

  test('a row missing a required field is refused, not defaulted', () {
    expect(
        () => RouteLinkCandidate.fromJson({'id': 'r1', 'name': 'River loop'}),
        throwsA(isA<TypeError>()));
  });

  test('an attempt row reads only a true flag as true', () {
    final a = RouteAttempt.fromJson(
        {'run_id': 'run-1', 'scored': true, 'is_attempt': true});
    expect((a.runId, a.scored, a.isAttempt), ('run-1', true, true));
    final unscored = RouteAttempt.fromJson(
        {'run_id': 'run-2', 'scored': false, 'is_attempt': null});
    expect((unscored.scored, unscored.isAttempt), (false, false));
  });
}
