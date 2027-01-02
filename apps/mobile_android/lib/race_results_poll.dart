import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

/// Results come in late and few, and the read is the whole list, so it is
/// asked for every two minutes, as web does (decisions § 3459).
const kRaceResultsPoll = Duration(minutes: 2);
const kRaceResultsPollCap = Duration(minutes: 10);

/// How long a finished race is still read; then the page says it has stopped.
const kRaceResultsPollFor = Duration(hours: 2);

/// How many more times the last ask of that time is made while it fails, as on
/// web (decisions § 3654).
const kRaceResultsLastTries = 3;

/// The race row alone, while the race could be armed or started (decisions
/// § 3474).
const kRaceRowPoll = Duration(seconds: 30);
const kRaceRowPollCap = Duration(minutes: 2);

/// When a race that has not begun is asked for.
typedef RaceStartWindow = ({DateTime from, DateTime until});

/// Why the results on screen may be missing some. [endedFailed] is both: the
/// last check failed and there will be no more.
enum RaceResultsNote { failed, ended, endedFailed }

/// The order of the reads that bring a date's results: the page's loads, the
/// poll's asks and the read behind a realtime change each take a turn as they
/// begin. Rows are never drawn over rows from a read that began later, and a
/// failure the poll has told is taken back only by a read that began after the
/// ask that failed.
class ResultsTurns {
  int _begun = 0;
  int _drawn = 0;
  int _failed = 0;

  /// The turn of a read that begins now.
  int begin() => ++_begun;

  /// The results on the page are to be another date's.
  void newDate() => _drawn = _failed = 0;

  /// Whether the rows of the read at [turn] are drawn.
  bool draws(int turn) {
    if (turn < _drawn) return false;
    _drawn = turn;
    return true;
  }

  /// Whether the read at [turn], which was answered, began after the ask
  /// whose failure is told.
  bool clears(int turn) {
    if (turn < _failed) return false;
    _failed = 0;
    return true;
  }

  /// Whether the failure of the ask at [turn] is told: not once a read that
  /// began after it has been drawn.
  bool fails(int turn) {
    if (turn < _drawn) return false;
    if (turn > _failed) _failed = turn;
    return true;
  }
}

/// Reads a race and its results behind realtime: one question at a time, only
/// while the app is in front and nothing covers the page, less often while the
/// answers fail. The event pages ask whether their event is still there with
/// one of these too (decisions § 3770).
class RaceResultsPoll with WidgetsBindingObserver {
  RaceResultsPoll({required this.ask, required this.onNote, Random? random})
      : _random = random ?? Random() {
    WidgetsBinding.instance.addObserver(this);
  }

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// True when the answer was read. Must not throw or hang.
  final Future<bool> Function() ask;

  /// [note] changed while the poll ran by itself.
  final VoidCallback onNote;
  final Random _random;

  RaceResultsNote? get note => _over && _finished
      ? (_failed ? RaceResultsNote.endedFailed : RaceResultsNote.ended)
      : _failed && _startWindow == null
          ? RaceResultsNote.failed
          : null;

  String? _race;
  bool _finished = false;
  RaceStartWindow? _startWindow;
  Timer? _timer;
  bool _asking = false;
  bool _over = false;
  bool _failed = false;
  bool _covered = false;
  int _failures = 0;
  int _triesLeft = kRaceResultsLastTries;
  int _turn = 0;
  DateTime _startedAt = clock();
  DateTime _dueAt = clock();
  DateTime? _askedAt;

  /// Reads [race], or nothing for null. With a [startWindow] the race has not
  /// begun, and is asked for only inside it. The same answer again changes
  /// nothing, so it can be called from a build.
  void follow(String? race,
      {required bool finished, RaceStartWindow? startWindow}) {
    if (race == _race && finished == _finished && startWindow == _startWindow) {
      return;
    }
    _race = race;
    _finished = finished;
    _startWindow = startWindow;
    restart();
  }

  /// Starts the poll and its time over, with nothing said about it.
  void restart() {
    _turn++;
    _timer?.cancel();
    _timer = null;
    _asking = _over = _failed = false;
    _failures = 0;
    _triesLeft = kRaceResultsLastTries;
    _startedAt = clock();
    if (_race != null) _next();
  }

  /// The page read the results by another path.
  void readElsewhere() => _failed = false;

  /// The same question goes out by another path, so the poll's own waits a
  /// whole period from here.
  void askedElsewhere() => _askedAt = clock();

  /// Another screen is open over the page. A read that fell due meanwhile is
  /// asked for once when it closes.
  set covered(bool value) {
    if (value == _covered) return;
    _covered = value;
    _visibilityChanged();
  }

  void _next() {
    final window = _startWindow;
    final period = window == null ? kRaceResultsPoll : kRaceRowPoll;
    final cap = window == null ? kRaceResultsPollCap : kRaceRowPollCap;
    final wait = period * pow(2, min(_failures, 4));
    final jitter = _random.nextDouble() / 4;
    _dueAt = clock().add((wait > cap ? cap : wait) * (1 + jitter));
    if (window != null) {
      if (_dueAt.isBefore(window.from)) {
        _dueAt = window.from.add(period * jitter);
      }
      if (!_dueAt.isBefore(window.until)) {
        _over = true;
        return;
      }
    }
    _arm();
  }

  bool get _visible {
    final s = WidgetsBinding.instance.lifecycleState;
    return !_covered &&
        (s == null ||
            s == AppLifecycleState.resumed ||
            s == AppLifecycleState.inactive);
  }

  void _arm() {
    _timer?.cancel();
    _timer = null;
    if (!_visible) return;
    final wait = _dueAt.difference(clock());
    _timer = Timer(wait.isNegative ? Duration.zero : wait, _beat);
  }

  Future<void> _beat() async {
    _timer = null;
    final now = clock();
    final asked = _askedAt;
    if (asked != null && !asked.isAfter(now)) {
      final due =
          asked.add(_startWindow == null ? kRaceResultsPoll : kRaceRowPoll);
      if (due.isAfter(now)) {
        _dueAt = due;
        _arm();
        return;
      }
    }
    final turn = _turn;
    _asking = true;
    final read = await ask();
    if (turn != _turn) return;
    _asking = false;
    final said = note;
    _failures = read ? 0 : _failures + 1;
    _failed = !read;
    _over = _finished &&
        clock().difference(_startedAt) >= kRaceResultsPollFor &&
        (read || _triesLeft-- <= 0);
    if (!_over) _next();
    if (note != said) onNote();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _visibilityChanged();

  void _visibilityChanged() {
    if (!_visible) {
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
