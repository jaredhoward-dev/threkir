import 'dart:math' as math;

class _WaterDay {
  int? saved;
  bool failed = false;
  final List<int> pending = [];
  Future<void> last = Future.value();
}

/// The water counts the diary shows, one per day, so a reply that lands after
/// the runner stepped to another day can only change the day it was sent for.
/// Reads and taps on one day run one after another: a read cannot return a
/// total from before a tap it raced, and each tap's reply is the day's whole
/// total with the taps still waiting counted on top.
///
/// Web's `nutrition/water_days.ts` does the same job; here a failed read keeps
/// the count last known, and a tap made during the first read waits for it.
class WaterDays {
  WaterDays({
    required this.read,
    required this.adjust,
    required this.onChange,
  });

  final Future<int> Function(String day) read;

  /// Adds the change and answers the day's new total.
  final Future<int> Function(String day, int deltaMl) adjust;
  final void Function() onChange;

  final Map<String, _WaterDay> _days = {};

  _WaterDay _of(String day) => _days.putIfAbsent(day, _WaterDay.new);

  /// Null until the day's count is known.
  int? mlOf(String day) {
    final d = _days[day];
    final saved = d?.saved;
    if (d == null || saved == null) return null;
    return d.pending.fold<int>(saved, (sum, x) => math.max(0, sum + x));
  }

  /// The day's count could not be read and no earlier one is known.
  bool failedOf(String day) => _days[day]?.failed ?? false;

  Future<int> _queue(_WaterDay d, Future<int> Function() op) {
    final run = d.last.then((_) => op());
    d.last = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// Rejects when the count cannot be read.
  Future<void> load(String day) async {
    final d = _of(day);
    try {
      d.saved = await _queue(d, () => read(day));
      d.failed = false;
    } catch (_) {
      d.failed = d.saved == null;
      rethrow;
    } finally {
      onChange();
    }
  }

  /// Shows the change at once and saves it. Rejects, with the change taken
  /// back, when it was not saved.
  Future<void> change(String day, int deltaMl) async {
    final d = _of(day);
    d.pending.add(deltaMl);
    onChange();
    try {
      d.saved = await _queue(d, () => adjust(day, deltaMl));
      d.failed = false;
    } finally {
      d.pending.removeAt(0);
      onChange();
    }
  }
}
