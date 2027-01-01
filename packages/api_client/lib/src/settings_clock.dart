import 'dart:math';

/// The server's clock as this app knows it, so that a settings change can be
/// dated on one clock whatever this phone's own says (decisions § 3695).
/// Mirrors `SettingsClock` in `apps/web/src/lib/settings/settings_clock.ts`.
///
/// A reading lies between the moment it was asked for and the moment it came
/// back, which bounds the difference between the two clocks from both sides.
/// Every reading narrows the bounds, and one that contradicts them means this
/// phone's clock was moved, so it replaces them. The middle is the one used.
/// All times are microseconds.
class SettingsClock {
  ({int least, int most, int heard})? _known;

  /// Bounds further apart than this are worth another reading.
  static const int wideUs = 2000000;

  /// How far two differences may be apart and still say nobody moved the
  /// clock.
  static const int sameUs = 30000000;

  /// The server answered [clockUs] to a request that left at [sentUs] and
  /// whose answer arrived at [receivedUs] on this phone's clock.
  void hear(Object? clockUs, int sentUs, int receivedUs) {
    if (clockUs is! num || !clockUs.isFinite || receivedUs < sentUs) return;
    final heard = clockUs.floor();
    var least = heard - receivedUs;
    var most = heard - sentUs;
    final known = _known;
    if (known != null && least <= known.most && most >= known.least) {
      least = max(least, known.least);
      most = min(most, known.most);
    }
    _known = (least: least, most: most, heard: heard);
  }

  /// What to keep for the next start of the app.
  Map<String, int>? get state {
    final k = _known;
    return k == null ? null : {'least': k.least, 'most': k.most, 'heard': k.heard};
  }

  /// What an earlier start of the app kept, until this one has heard for
  /// itself.
  void restore(Map<String, dynamic>? kept) {
    if (_known != null || kept == null) return;
    final (least, most, heard) = (kept['least'], kept['most'], kept['heard']);
    if (least is! int || most is! int || heard is! int) return;
    _known = (least: least, most: most, heard: heard);
  }

  /// How far the server's clock is ahead of this phone's.
  int? get ahead {
    final k = _known;
    return k == null ? null : ((k.least + k.most) / 2).floor();
  }

  /// The last server time heard.
  int? get heard => _known?.heard;

  bool get wide {
    final k = _known;
    return k == null || k.most - k.least > wideUs;
  }

  /// The server's time when this phone's clock read [us], or null before the
  /// server has answered once.
  int? at(int us) {
    final a = ahead;
    return a == null ? null : max(0, us + a);
  }
}
