import 'dart:math';

/// The server's clock as this app knows it, so that a settings change can be
/// dated on one clock whatever this phone's own says (decisions
/// § NUM-SETTINGS). Mirrors `SettingsClock` in
/// `apps/web/src/lib/settings/settings_clock.ts`.
///
/// A reading lies between the moment it was asked for and the moment it came
/// back, which bounds the difference between the two clocks from both sides.
/// The lower bound is the one used: a change is never dated later than it was
/// made, so nothing it loses to was made before it by more than one answer's
/// travel time. The best lower bound is kept until a reading contradicts it,
/// which means this phone's clock was moved. All times are microseconds.
class SettingsClock {
  int? _ahead;

  /// The server answered [clockUs] to a request that left at [sentUs] and
  /// whose answer arrived at [receivedUs] on this phone's clock.
  void heard(Object? clockUs, int sentUs, int receivedUs) {
    if (clockUs is! num || !clockUs.isFinite || receivedUs < sentUs) return;
    final atLeast = clockUs.floor() - receivedUs;
    final atMost = clockUs - sentUs;
    final ahead = _ahead;
    _ahead = ahead == null || atMost < ahead ? atLeast : max(ahead, atLeast);
  }

  /// The server's time when this phone's clock read [us], or null before the
  /// server has answered once.
  int? at(int us) {
    final ahead = _ahead;
    return ahead == null ? null : max(0, us + ahead);
  }
}
