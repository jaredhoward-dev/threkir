import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Results come in late and few, and the read is the whole list, so it is
/// asked for every two minutes, as web does (decisions § 3459).
const kRaceResultsPoll = Duration(minutes: 2);
const kRaceResultsPollCap = Duration(minutes: 10);

/// How long a finished race is still read; then the page says it has stopped.
const kRaceResultsPollFor = Duration(hours: 2);

/// Why the results on screen may be missing some.
enum RaceResultsNote { failed, ended }

/// Reads a race's results behind realtime: one question at a time, only while
/// the app is in front, less often while the answers fail.
class RaceResultsPoll with WidgetsBindingObserver {
  RaceResultsPoll({required this.ask, required this.onNote, Random? random})
      : _random = random ?? Random() {
    WidgetsBinding.instance.addObserver(this);
  }

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// True when the results were read. Must not throw or hang.
  final Future<bool> Function() ask;

  /// [note] changed while the poll ran by itself.
  final VoidCallback onNote;
  final Random _random;

  RaceResultsNote? get note => _note;
  RaceResultsNote? _note;

  String? _race;
  bool _finished = false;
  Timer? _timer;
  bool _asking = false;
  bool _over = false;
  int _failures = 0;
  int _turn = 0;
  DateTime _startedAt = clock();
  DateTime _dueAt = clock();

  /// Reads the results of [race], or none for null. The same answer again
  /// changes nothing, so it can be called from a build.
  void follow(String? race, {required bool finished}) {
    if (race == _race && finished == _finished) return;
    _race = race;
    _finished = finished;
    restart();
  }

  /// Starts the poll and its time over, with nothing said about it.
  void restart() {
    _turn++;
    _timer?.cancel();
    _timer = null;
    _asking = _over = false;
    _failures = 0;
    _note = null;
    _startedAt = clock();
    if (_race != null) _next();
  }

  /// The page read the results by another path.
  void readElsewhere() {
    if (_note == RaceResultsNote.failed) _note = null;
  }

  void _next() {
    final wait = kRaceResultsPoll * pow(2, min(_failures, 4));
    final capped = wait > kRaceResultsPollCap ? kRaceResultsPollCap : wait;
    _dueAt = clock().add(capped * (1 + _random.nextDouble() / 4));
    _arm();
  }

  bool get _inFront {
    final s = WidgetsBinding.instance.lifecycleState;
    return s == null ||
        s == AppLifecycleState.resumed ||
        s == AppLifecycleState.inactive;
  }

  void _arm() {
    _timer?.cancel();
    _timer = null;
    if (!_inFront) return;
    final wait = _dueAt.difference(clock());
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _beat);
  }

  Future<void> _beat() async {
    _timer = null;
    final turn = _turn;
    _asking = true;
    final read = await ask();
    if (turn != _turn) return;
    _asking = false;
    _failures = read ? 0 : _failures + 1;
    _over =
        _finished && clock().difference(_startedAt) >= kRaceResultsPollFor;
    final said = _note;
    _note = _over
        ? RaceResultsNote.ended
        : read
            ? null
            : RaceResultsNote.failed;
    if (!_over) _next();
    if (_note != said) onNote();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_inFront) {
      _timer?.cancel();
      _timer = null;
    } else if (_race != null && !_over && !_asking && _timer == null) {
      _arm();
    }
  }

  void dispose() {
    _turn++;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }
}
