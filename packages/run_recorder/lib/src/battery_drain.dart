/// One reading of the phone's battery. [charging] is true for anything but
/// running on the battery alone: charging, full, or plugged in and holding.
/// [powerSave] is the platform's battery-saver / Low Power Mode switch, null
/// where it could not be read.
class BatteryReading {
  const BatteryReading({
    required this.levelPct,
    required this.charging,
    this.powerSave,
  });

  final int levelPct;
  final bool charging;
  final bool? powerSave;
}

/// Reads the battery once. Null when the platform has no answer.
typedef BatteryReader = Future<BatteryReading?> Function();

/// Summarises one recording's battery use into `metadata.battery`
/// (docs/backend/metadata.md): the level at the first and last reading, the
/// time between them, and how much of that time the satellite receiver was
/// on a sparse interval and the app was in the foreground.
///
/// Times are readings of one monotonic clock. Only the time between the
/// first and the last reading is counted, so `sparse_s` and `foreground_s`
/// are always shares of `wall_s`: [tick] before the first reading credits
/// nothing, and time after the last reading is left out of [toMetadata].
class BatteryDrainAccumulator {
  int? _startPct;
  bool? _startPowerSave;
  Duration? _startAt;
  int _lastPct = 0;
  Duration _lastAt = Duration.zero;
  int _readings = 0;
  bool _charged = false;

  // The clock position time has been credited up to, and the state it is
  // credited under until the next [tick] says otherwise.
  Duration? _creditedTo;
  bool _sparse = false;
  bool _foreground = true;
  Duration _sparseTime = Duration.zero;
  Duration _foregroundTime = Duration.zero;
  Duration _sparseAtLast = Duration.zero;
  Duration _foregroundAtLast = Duration.zero;

  int get readings => _readings;

  /// The time since the last tick or reading was spent with the receiver
  /// [sparse] (asked for an interval longer than 1 s) and the app in the
  /// [foreground]; the same state holds until the next tick.
  void tick(Duration at, {required bool sparse, required bool foreground}) {
    _sparse = sparse;
    _foreground = foreground;
    _creditTo(at);
  }

  /// A reading taken at [at]. One with a level outside 0..100, or older than
  /// the reading before it, is dropped.
  void addReading(BatteryReading reading, Duration at) {
    final pct = reading.levelPct;
    if (pct < 0 || pct > 100) return;
    if (_readings > 0 && at < _lastAt) return;
    if (_readings == 0) {
      _startPct = pct;
      _startPowerSave = reading.powerSave;
      _startAt = at;
      _creditedTo = at;
    } else {
      _creditTo(at);
      if (pct > _lastPct) _charged = true;
    }
    if (reading.charging) _charged = true;
    _lastPct = pct;
    _lastAt = at;
    _sparseAtLast = _sparseTime;
    _foregroundAtLast = _foregroundTime;
    _readings++;
  }

  void _creditTo(Duration at) {
    final from = _creditedTo;
    if (from == null || at <= from) return;
    final span = at - from;
    if (_sparse) _sparseTime += span;
    if (_foreground) _foregroundTime += span;
    _creditedTo = at;
  }

  /// The `metadata.battery` object, or null without two readings: a start
  /// and an end are what make a drain.
  Map<String, dynamic>? toMetadata() {
    final startPct = _startPct;
    final startAt = _startAt;
    if (startPct == null || startAt == null || _readings < 2) return null;
    return <String, dynamic>{
      'start_pct': startPct,
      'end_pct': _lastPct,
      'wall_s': _seconds(_lastAt - startAt),
      'sparse_s': _seconds(_sparseAtLast),
      'foreground_s': _seconds(_foregroundAtLast),
      'charged': _charged,
      'power_save': ?_startPowerSave,
    };
  }

  static int _seconds(Duration d) => (d.inMilliseconds / 1000).round();
}
