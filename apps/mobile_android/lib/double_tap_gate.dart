import 'package:flutter/foundation.dart';

/// A second press sooner than this is the second half of a double tap.
const doubleTapMs = 300;

final Stopwatch _monotonic = Stopwatch()..start();

/// Monotonic, so a wall-clock change cannot refuse or let through a press. A
/// test swaps it for one it can move.
@visibleForTesting
int Function() doubleTapClock = () => _monotonic.elapsedMilliseconds;

/// Tells a double tap from two presses on buttons that move a session to its
/// next step, where the second tap would act on a step nobody has seen. Only a
/// press that counted starts the wait, so quick deliberate presses all count.
/// One per screen, shared by its buttons (decisions § 3447).
class DoubleTapGate {
  int? _last;

  bool accept() {
    final now = doubleTapClock();
    final last = _last;
    if (last != null && now - last < doubleTapMs) return false;
    _last = now;
    return true;
  }
}
