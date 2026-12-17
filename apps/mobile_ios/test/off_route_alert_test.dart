import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_android/off_route_alert.dart';

const int now = 1700000000000;
const double over = offRouteAlertDistanceM + 10;
const int sustain = offRouteAlertSustainMs;

/// A reading taken at [atMs] from a fix of that same instant, joined and
/// unpaused unless said otherwise.
OffRouteReading at(
  int atMs,
  double? offRouteM, {
  bool joined = true,
  bool paused = false,
  int? fixAtMs,
  bool noFix = false,
}) =>
    OffRouteReading(
      joined: joined,
      offRouteM: offRouteM,
      fixAtMs: noFix ? null : (fixAtMs ?? atMs),
      paused: paused,
    );

/// Feed one fresh reading a second from [fromMs] to [toMs] inclusive, and
/// report whether any of them asked for a send.
bool run(
  OffRouteEscalation e,
  int fromMs,
  int toMs,
  double? offRouteM, {
  bool joined = true,
  bool paused = false,
}) {
  var asked = false;
  for (var t = fromMs; t <= toMs; t += 1000) {
    if (e.update(at(t, offRouteM, joined: joined, paused: paused), t)) {
      asked = true;
    }
  }
  return asked;
}

void main() {
  test('on-route never asks for an alert', () {
    final e = OffRouteEscalation();
    expect(run(e, now, now + sustain * 3, 10), false);
    expect(e.due, false);
  });

  test('a sustained departure asks once the window is reached, not before',
      () {
    final e = OffRouteEscalation();
    expect(e.update(at(now, over), now), false);
    expect(e.update(at(now + sustain - 1, over), now + sustain - 1), false);
    expect(e.update(at(now + sustain, over), now + sustain), true);
    expect(e.due, true);
  });

  test('at exactly the threshold distance the clock does not run', () {
    final e = OffRouteEscalation();
    expect(run(e, now, now + sustain * 2, offRouteAlertDistanceM), false);
  });

  test('a dip back on-route resets the sustain clock (debounce)', () {
    final e = OffRouteEscalation();
    expect(e.update(at(now, over), now), false);
    expect(e.update(at(now + sustain - 1, 0), now + sustain - 1), false);
    expect(e.update(at(now + sustain, over), now + sustain), false);
    expect(e.update(at(now + sustain * 2, over), now + sustain * 2), true);
  });

  test('nothing is armed until the route has been joined', () {
    // On the way to the start the runner is further off the line than any
    // departure, for as long as the walk takes.
    final e = OffRouteEscalation();
    expect(run(e, now, now + sustain * 4, 600, joined: false), false);
    expect(e.due, false);
    // Joined, then gone: the window is counted from after the join.
    const joinedAt = now + sustain * 4 + 1000;
    expect(e.update(at(joinedAt, 5), joinedAt), false);
    expect(run(e, joinedAt + 1000, joinedAt + sustain, over), false);
    expect(
        e.update(at(joinedAt + 1000 + sustain, over), joinedAt + 1000 + sustain),
        true);
  });

  test('an old fix repeated on every tick does not count', () {
    // The signal drops with the runner 85 m off; the recorder re-emits that
    // fix each second. Ninety seconds of it is not ninety seconds off course.
    final e = OffRouteEscalation();
    expect(e.update(at(now, over), now), false);
    var asked = false;
    for (var t = now + 1000; t <= now + sustain * 3; t += 1000) {
      if (e.update(at(t, over, fixAtMs: now), t)) asked = true;
    }
    expect(asked, false);
    expect(e.due, false);
    // The fix is still fresh for a few seconds, then the clock stops; when
    // fixes return the window starts again from there.
    const back = now + sustain * 3 + 1000;
    expect(run(e, back, back + sustain - 1000, over), false);
    expect(e.update(at(back + sustain, over), back + sustain), true);
  });

  test('a fix is fresh up to the limit and not a millisecond past it', () {
    final e = OffRouteEscalation(sustainMs: 10000);
    expect(e.update(at(now, over), now), false);
    const edge = now + offRouteAlertFreshMs;
    expect(e.update(at(edge, over, fixAtMs: now), edge), true);
    final f = OffRouteEscalation(sustainMs: 10000);
    expect(f.update(at(now, over), now), false);
    expect(f.update(at(edge + 1, over, fixAtMs: now), edge + 1), false);
    expect(f.update(at(now + 1000, over, noFix: true), now + 1000), false);
  });

  test('a break does not count, and does not carry the clock across it', () {
    final e = OffRouteEscalation();
    expect(run(e, now, now + sustain - 2000, over), false);
    // Paused at a café 85 m off the route for ten minutes.
    expect(
        run(e, now + sustain, now + sustain + 600000, over, paused: true),
        false);
    expect(e.due, false);
    const resumed = now + sustain + 601000;
    expect(run(e, resumed, resumed + sustain - 1000, over), false);
    expect(e.update(at(resumed + sustain, over), resumed + sustain), true);
  });

  test('an unknown or non-finite distance stops the clock and spends nothing',
      () {
    for (final bogus in <double?>[
      null,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      final e = OffRouteEscalation();
      expect(run(e, now, now + sustain * 5, bogus), false,
          reason: '$bogus must never ask');
      expect(e.due, false);
      const later = now + sustain * 6;
      expect(run(e, later, later + sustain - 1000, 500), false);
      expect(e.update(at(later + sustain, 500), later + sustain), true,
          reason: 'a real departure still asks');
    }
  });

  test('no reading at all resets the clock the way an unknown distance does',
      () {
    final e = OffRouteEscalation();
    expect(e.update(at(now, over), now), false);
    expect(e.update(null, now + 1000), false);
    expect(e.update(at(now + sustain, over), now + sustain), false);
  });

  test('a backwards clock step re-anchors instead of wedging the window', () {
    final e = OffRouteEscalation();
    expect(e.update(at(now, 500), now), false);
    // NTP corrects the device clock back an hour mid-run.
    const back = now - 3600000;
    expect(e.update(at(back, 500), back), false);
    expect(e.update(at(back + sustain - 1, 500), back + sustain - 1), false);
    expect(e.update(at(back + sustain, 500), back + sustain), true);
  });

  test('the alert is not spent until the server answers', () {
    final e = OffRouteEscalation();
    run(e, now, now + sustain - 1000, over);
    const due = now + sustain;
    expect(e.update(at(due, over), due), true);
    // While that send is in the air nothing else is asked for.
    expect(run(e, due + 1000, due + 5000, over), false);
    expect(e.answered, false);
    e.sendFailed(due + 5000);
    expect(e.due, true, reason: 'no answer: still owed');
    e.update(at(due + 5000, over), due + 5000);
    e.sendAnswered();
    expect(e.answered, true);
    expect(run(e, due + 6000, due + sustain * 4, over), false);
  });

  test('a failed send is retried after each wait, the last wait repeating',
      () {
    final e = OffRouteEscalation();
    run(e, now, now + sustain - 1000, over);
    var t = now + sustain;
    expect(e.update(at(t, over), t), true);
    final waits = [...offRouteAlertRetryMs, offRouteAlertRetryMs.last];
    for (final wait in waits) {
      e.sendFailed(t);
      expect(e.update(at(t + wait - 1, over), t + wait - 1), false,
          reason: 'inside the $wait ms wait');
      t += wait;
      expect(e.update(at(t, over), t), true, reason: 'retry after $wait ms');
    }
  });

  test('an owed alert survives a pause, a lost signal and an unknown distance',
      () {
    // Each is also what trouble looks like, so none calls the alert off.
    final e = OffRouteEscalation();
    run(e, now, now + sustain - 1000, over);
    const due = now + sustain;
    expect(e.update(at(due, over), due), true);
    e.sendFailed(due);
    final retry = due + offRouteAlertRetryMs[0];
    expect(
        e.update(at(retry - 2000, over, fixAtMs: due, paused: true),
            retry - 2000),
        false);
    expect(e.update(at(retry - 1000, null, fixAtMs: due), retry - 1000), false);
    expect(e.due, true);
    expect(e.update(at(retry, over, fixAtMs: due), retry), true);
  });

  test(
      'a fresh fix back on the route withdraws an alert that never got through',
      () {
    final e = OffRouteEscalation();
    run(e, now, now + sustain - 1000, over);
    const due = now + sustain;
    expect(e.update(at(due, over), due), true);
    e.sendFailed(due);
    expect(e.update(at(due + 5000, 10), due + 5000), false);
    expect(e.due, false);
    final retry = due + offRouteAlertRetryMs[0];
    expect(e.update(at(retry, 10), retry), false);
    // A later departure has to be sustained again.
    expect(run(e, retry + 1000, retry + sustain, over), false);
    expect(
        e.update(at(retry + 1000 + sustain, over), retry + 1000 + sustain),
        true);
  });

  test('interrupt stops the clock without calling off an owed alert', () {
    final e = OffRouteEscalation();
    run(e, now, now + sustain - 1000, over);
    e.interrupt();
    expect(e.update(at(now + sustain, over), now + sustain), false);
    expect(e.update(at(now + sustain * 2, over), now + sustain * 2), true);
    e.sendFailed(now + sustain * 2);
    e.interrupt();
    expect(e.due, true);
  });

  test('reset() re-arms an answered escalation', () {
    final e = OffRouteEscalation();
    run(e, now, now + sustain, over);
    e.sendAnswered();
    e.reset();
    expect(e.answered, false);
    expect(run(e, now, now + sustain - 1000, over), false);
    expect(e.update(at(now + sustain, over), now + sustain), true);
  });

  test('custom threshold + sustain are honoured', () {
    final e = OffRouteEscalation(thresholdM: 200, sustainMs: 30000);
    expect(e.update(at(now, 150), now), false);
    expect(e.update(at(now, 250), now), false);
    expect(run(e, now + 1000, now + 29000, 250), false);
    expect(e.update(at(now + 30000, 250), now + 30000), true);
  });

  test('offRouteEscalationEnabled: truthy only for explicit affirmatives', () {
    for (final v in ['1', 'true', 'TRUE', 'yes', 'on', ' On ']) {
      expect(offRouteEscalationEnabled(v), true, reason: '$v should enable');
    }
  });

  test('offRouteEscalationEnabled: fail-closed for unset / falsy', () {
    for (final v in [null, '', '0', 'false', 'off', 'no', 'maybe']) {
      expect(offRouteEscalationEnabled(v), false, reason: '$v should stay off');
    }
  });

  group('run-screen wiring', () {
    // Reaching the send in a widget test needs the deploy flag, the opt-in,
    // a live share and ninety seconds of fixes, so the order of the gates is
    // pinned at the source, the same way the run-screen hot-path invariants
    // are.
    late String source;
    late String feed;
    late String send;
    setUpAll(() {
      source = File('lib/screens/run_screen.dart').readAsStringSync();
      final feedStart =
          source.indexOf('final escalation = _offRouteEscalation;');
      expect(feedStart, greaterThan(0),
          reason: 'could not find where _onSnapshot feeds the escalation');
      feed = source.substring(feedStart, source.indexOf('} catch', feedStart));
      final body = RegExp(
        r'void _escalateOffRoute\(OffRouteEscalation escalation\)\s*\{[\s\S]*?\n  \}',
      ).firstMatch(source);
      expect(body, isNotNull);
      send = body!.group(0)!;
    });

    test('an undeliverable alert stops the clock instead of being counted',
        () {
      final gate = feed.indexOf('if (!_offRouteEscalationDeliverable)');
      final update = feed.indexOf('escalation.update(');
      expect(gate, greaterThan(0));
      expect(update, greaterThan(gate),
          reason: 'the sustain clock must only run while an escalation can '
              'actually reach the contact');
      expect(feed.substring(gate, update), contains('escalation.interrupt()'));
    });

    test('the send ends the run only on an answer, and fails back otherwise',
        () {
      final answered = send.indexOf('escalation.sendAnswered()');
      final then = send.indexOf('.then(');
      final caught = send.indexOf('.catchError(');
      expect(then, greaterThan(0));
      expect(answered, greaterThan(then),
          reason: 'spending the alert before the server answers is the bug');
      expect(caught, greaterThan(answered));
      expect(send.substring(caught), contains('escalation.sendFailed('));
      expect(send, contains('.timeout(kBackendLoadTimeout)'),
          reason: 'a request that never returns would hold the retry forever');
    });

    test('the reading is the route model\'s, with a fix time and the pause',
        () {
      final reading = RegExp(
        r'OffRouteReading\? _offRouteReading\(RunSnapshot snapshot\) \{([\s\S]*?)\n  \}',
      ).firstMatch(source);
      expect(reading, isNotNull);
      final body = reading!.group(1)!;
      expect(body, contains('snapshot.routeProgress'),
          reason: 'one model says whether the runner is on the route');
      expect(body, contains('joined: progress.joined'));
      expect(body, contains('offRouteM: progress.offRouteM'));
      expect(body, contains('RouteState.complete'),
          reason: 'the way home after finishing the route is not a departure');
      expect(body, contains('snapshot.positionFixedAt'));
      expect(body, contains('_manualPaused'));
    });
  });
}
