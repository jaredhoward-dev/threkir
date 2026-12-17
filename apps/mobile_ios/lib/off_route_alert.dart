/// Off-route → auto-notify-contact escalation (docs/features/safety.md,
/// persona-woman). The overdue-escalation net only fires on telemetry
/// *silence*; this is the complementary trigger for a runner who is still
/// moving and still pinging but has left — and stayed off — their planned
/// route. It decides WHEN a sustained off-route condition should escalate to
/// the runner's trusted contacts (the `escalate_run_off_route` RPC →
/// `safety_email` / `safety_sms` jobs), and keeps asking until the server has
/// answered.
///
/// Pure + stateful (no clock, no I/O): the caller feeds it one
/// [OffRouteReading] per recorder snapshot plus a `nowMs`, and tells it how
/// each send ended. TS↔Dart parity pair with
/// `apps/web/src/lib/safety/off_route_alert.ts` — keep in lockstep.
///
/// Recording is mobile-only, so the *trigger surface* lives on the run screen;
/// this is the twinned decision logic (decisions §24 — the pure core is
/// canonical, the wiring is the platform-additive surface).
library;

import 'dart:math' as math;

import 'env_flag.dart';

/// How far off the planned route (metres) the runner must be for the alert
/// clock to run. Deliberately larger than the 40 m off-route *banner*
/// threshold (`kOnRouteM` in the route model): the banner is a gentle "you've
/// drifted" nudge, this is the stronger "genuinely off course" signal that
/// justifies pinging a contact.
const double offRouteAlertDistanceM = 75;

/// How long (ms) the runner must stay continuously beyond the distance
/// threshold before the alert is due. Debounce: a single GPS spike or a brief
/// corner-cut dips back under the threshold and resets the clock, so only a
/// sustained departure escalates.
const int offRouteAlertSustainMs = 90 * 1000;

/// How old (ms) the recording's latest position fix may be and still vouch
/// for where the runner is. Past it the off-route distance is a memory of the
/// last fix, repeated on every tick, and the clock stops rather than count a
/// runner in a tunnel as ninety seconds off course.
const int offRouteAlertFreshMs = 15 * 1000;

/// Waits (ms) before each retry of an alert the server never answered; the
/// last one repeats.
const List<int> offRouteAlertRetryMs = [15000, 30000, 60000, 120000];

/// What the escalation reads about the runner at one snapshot. [joined] and
/// [offRouteM] are the route model's (`RouteProgress` in `route_follow`), so
/// there is one answer to "on the route?" across the app.
class OffRouteReading {
  /// The runner has reached the route line this recording. Until then they
  /// are on the way to it, however far off, and nothing is armed.
  final bool joined;

  /// Distance off the line, from the fixes the recording trusts for
  /// position. Null when it is not known.
  final double? offRouteM;

  /// When the recording last took a position fix, epoch ms. Null before the
  /// first.
  final int? fixAtMs;

  /// The recording is paused: a break, not a departure.
  final bool paused;

  const OffRouteReading({
    required this.joined,
    required this.offRouteM,
    required this.fixAtMs,
    required this.paused,
  });
}

/// Sustained-off-route escalation for one recording.
///
/// [update] returns true each time an alert should be sent NOW: first when
/// the runner, having joined the route, has stayed beyond the threshold for
/// the sustain window on fresh fixes while unpaused, and again after each
/// [sendFailed] once its wait has passed. [sendAnswered] ends it for the run
/// (the server stamps `metadata.safety_escalated_at` and answers every later
/// call false), whatever the answer was. Nothing is spent before then: an
/// alert that never reached the server is still owed.
///
/// A due alert is withdrawn only by a fresh fix back on the route. A pause, a
/// lost signal or an unknown distance stops the clock from running but does
/// not call off an alert already owed, since each is also what trouble looks
/// like.
class OffRouteEscalation {
  final double thresholdM;
  final int sustainMs;
  final int freshMs;
  int? _sinceMs;
  bool _owed = false;
  bool _inFlight = false;
  bool _done = false;
  int _failures = 0;
  int? _nextAttemptMs;

  OffRouteEscalation({
    this.thresholdM = offRouteAlertDistanceM,
    this.sustainMs = offRouteAlertSustainMs,
    this.freshMs = offRouteAlertFreshMs,
  });

  /// The server has answered; nothing more is sent this run.
  bool get answered => _done;

  /// An alert is owed and has not been answered yet.
  bool get due => _owed && !_done;

  bool update(OffRouteReading? reading, int nowMs) {
    if (_done) return false;
    _observe(reading, nowMs);
    if (!_owed || _inFlight) return false;
    final next = _nextAttemptMs;
    // A wait is measured forwards; a clock stepped back past the failure it
    // was counted from would otherwise hold the retry for the whole step.
    if (next != null && nowMs < next && nowMs >= next - _lastWaitMs()) {
      return false;
    }
    _inFlight = true;
    return true;
  }

  /// The send reached the server and it answered, yes or no.
  void sendAnswered() {
    _inFlight = false;
    _done = true;
  }

  /// The send never got an answer (no network, a timeout, a 5xx).
  void sendFailed(int nowMs) {
    _inFlight = false;
    _failures += 1;
    _nextAttemptMs = nowMs + _lastWaitMs();
  }

  /// Stop the sustain clock without a reading, while an alert could not be
  /// delivered anyway (no live share for the contact to open).
  void interrupt() {
    _sinceMs = null;
  }

  void reset() {
    _sinceMs = null;
    _owed = false;
    _inFlight = false;
    _done = false;
    _failures = 0;
    _nextAttemptMs = null;
  }

  int _lastWaitMs() {
    final i =
        math.min(math.max(_failures, 1), offRouteAlertRetryMs.length) - 1;
    return offRouteAlertRetryMs[i];
  }

  void _observe(OffRouteReading? reading, int nowMs) {
    if (reading == null || !reading.joined || reading.paused) {
      _sinceMs = null;
      return;
    }
    final fixAtMs = reading.fixAtMs;
    // A missing fix time is never fresh. Nor is one stamped after `nowMs`:
    // the clock stepped back.
    final ageMs = fixAtMs == null ? null : nowMs - fixAtMs;
    if (ageMs == null || ageMs < 0 || ageMs > freshMs) {
      _sinceMs = null;
      return;
    }
    final offM = reading.offRouteM;
    // A non-finite distance is the SAME epistemic state as null — we do not
    // know how far off route the runner is — and must be read that way rather
    // than fall through the `<=` comparison, which every non-finite value
    // fails.
    if (offM == null || !offM.isFinite) {
      _sinceMs = null;
      return;
    }
    if (offM <= thresholdM) {
      _sinceMs = null;
      _owed = false;
      _failures = 0;
      _nextAttemptMs = null;
      return;
    }
    // Beyond the threshold. Start the clock on the first such reading, and
    // re-anchor it whenever the wall clock steps BACKWARDS (an NTP
    // correction, a manual clock change): across a clock jump we cannot say
    // how long the departure has lasted.
    final since = _sinceMs;
    if (since == null || nowMs < since) {
      _sinceMs = nowMs;
      return;
    }
    if (nowMs - since >= sustainMs) _owed = true;
  }
}

/// Pure parse of the off-route-escalation deploy flag, delegating to the one
/// canonical [isTruthyFlagValue] so the accepted-affirmative set is a single
/// contract across every gate on both platforms (decisions § 709).
/// Fail-closed: the whole off-route auto-notify path stays unreachable until
/// owner + CISO + counsel sign-off flips the flag at deploy time. The run
/// screen passes `dotenv.env['OFF_ROUTE_ESCALATION_ENABLED']`; the web
/// binding lives in `off_route_flag.ts`.
bool offRouteEscalationEnabled(String? raw) => isTruthyFlagValue(raw);
