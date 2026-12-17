import 'package:flutter/foundation.dart';

/// The run's spoken cues, one at a time and in the order that matters.
///
/// Handing every cue straight to the speech engine left three faults (issue
/// #1636 § 9): a turn waited behind a split and was heard after the corner,
/// with the distance worked out when it was queued; nothing could be dropped
/// once it no longer applied; and nothing knew when the last of them had been
/// said, so the runner's music came back up between two. Here a cue is held as the function that
/// words it: it is worded when its turn comes, a cue marked [first] goes ahead
/// of the rest, and one that answers null, or has waited past [keepFor], is
/// never spoken. The engine is handed one utterance at a time, the next the
/// moment it reports the last one done, and [onIdle] says when none is left.
class SpeechQueue {
  SpeechQueue({required this.speak, this.onIdle, DateTime Function()? now})
      : _now = now ?? DateTime.now;

  /// Starts [text] and returns once the engine has accepted it, not when it
  /// has finished: [done] reports that.
  final Future<void> Function(String text) speak;

  /// Nothing is being spoken and nothing is waiting.
  final void Function()? onIdle;
  final DateTime Function() _now;

  final List<_Waiting> _waiting = [];
  DateTime? _busyUntil;

  /// A cue nobody could act on after this long is not worth saying.
  static const Duration defaultKeepFor = Duration(seconds: 45);

  bool get isEmpty => _waiting.isEmpty && _busyUntil == null;

  /// [compose] words the cue when it is about to be spoken; null drops it.
  void add(
    String? Function() compose, {
    bool first = false,
    Duration keepFor = defaultKeepFor,
  }) {
    final cue = _Waiting(compose, _now().add(keepFor));
    if (first) {
      final at = _waiting.indexWhere((w) => !w.first);
      cue.first = true;
      _waiting.insert(at < 0 ? _waiting.length : at, cue);
    } else {
      _waiting.add(cue);
    }
    _pump();
  }

  /// The engine finished, cancelled or failed the utterance in flight.
  void done() {
    _busyUntil = null;
    _pump();
  }

  /// Drops everything waiting. The utterance in flight is the caller's to
  /// stop.
  void clear() {
    _waiting.clear();
    _busyUntil = null;
    onIdle?.call();
  }

  /// How long an utterance is given before the engine is taken to be free
  /// again. A lost completion callback must not silence the rest of the run,
  /// and it is checked when the next cue arrives, not on a timer.
  static Duration budgetFor(String text) =>
      Duration(milliseconds: 4000 + 150 * text.length);

  void _pump() {
    final now = _now();
    final busyUntil = _busyUntil;
    if (busyUntil != null && now.isBefore(busyUntil)) return;
    _busyUntil = null;
    while (_waiting.isNotEmpty) {
      final cue = _waiting.removeAt(0);
      if (now.isAfter(cue.expires)) continue;
      final String? text;
      try {
        text = cue.compose();
      } catch (e) {
        debugPrint('speech cue could not be worded: $e');
        continue;
      }
      if (text == null || text.isEmpty) continue;
      _busyUntil = now.add(budgetFor(text));
      speak(text).catchError((Object e) {
        debugPrint('speech cue failed: $e');
        done();
      });
      return;
    }
    onIdle?.call();
  }
}

class _Waiting {
  _Waiting(this.compose, this.expires);
  final String? Function() compose;
  final DateTime expires;
  bool first = false;
}
