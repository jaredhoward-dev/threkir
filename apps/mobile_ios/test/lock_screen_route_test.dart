import 'package:core_models/core_models.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/lock_screen_route.dart';
import '../lib/route_progress_text.dart';
import '../lib/turn_cues.dart';
import '../lib/turn_guide.dart';

/// What both lock screens say about the followed route (issue #1636 § 9).
void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  RouteProgress at(RouteState state, {double off = 3}) => RouteProgress(
    joined: state != RouteState.approaching,
    offRouteM: off,
    alongM: 300,
    remainingM: 1200,
    state: state,
    basis: ProgressBasis.matched,
  );

  UpcomingTurn turn(
    double metres, {
    double positionM = 500,
    TurnDirection? then,
  }) => UpcomingTurn(
    positionM: positionM,
    direction: TurnDirection.left,
    distanceM: metres,
    then: then,
    thenDistanceM: then == null ? null : 15,
    returning: false,
    lap: 1,
  );

  LockScreenRoute? line(
    RouteProgress? p, {
    UpcomingTurn? next,
    DistanceUnit unit = DistanceUnit.km,
    AppLocalizations? l10n,
  }) => lockScreenRoute(
    l10n: l10n ?? en,
    unit: unit,
    progress: p,
    chip: routeChipText(l10n ?? en, p, unit)?.label,
    turn: next,
  );

  test('what is left, then the next turn as it is read', () {
    final p = at(RouteState.following);
    expect(line(p)!.text, '1.20 km to go');
    expect(
      line(p, next: turn(120))!.text,
      '1.20 km to go · In 120 m, turn left',
    );
    expect(
      line(p, next: turn(20, then: TurnDirection.right))!.text,
      '1.20 km to go · Turn left, then right',
    );
    expect(
      line(p, next: turn(120), unit: DistanceUnit.mi)!.text,
      '0.75 mi to go · In 131 yd, turn left',
    );
    final de = lookupAppLocalizations(const Locale('de'));
    expect(line(p, next: turn(120), l10n: de)!.text, contains('links'));
  });

  test('off the route it says how far, without a turn', () {
    expect(
      line(at(RouteState.offRoute, off: 120), next: turn(80))!.text,
      'Off route — 120 m away',
    );
    expect(
      line(at(RouteState.approaching, off: 90))!.text,
      '90 m to the route',
    );
    expect(line(at(RouteState.complete))!.text, 'Route complete');
    expect(line(null), isNull);
  });

  test('a new thing to act on is a new stage; a distance counting down is '
      'not', () {
    final p = at(RouteState.following);
    final far = line(p, next: turn(180))!;
    expect(line(p, next: turn(120))!.stage, far.stage);
    expect(line(p, next: turn(20))!.stage, isNot(far.stage));
    expect(line(p, next: turn(120, positionM: 900))!.stage, isNot(far.stage));
    expect(line(at(RouteState.offRoute, off: 60))!.stage, isNot(far.stage));
  });
}
