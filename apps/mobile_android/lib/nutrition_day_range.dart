import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodLogRow, kPostgrestMaxRows;
import 'package:flutter/foundation.dart';

import 'backend_timeout.dart';
import 'diary_day.dart';
import 'exercise_calories.dart';
import 'exercise_day.dart';
import 'local_food_store.dart';
import 'nutrition_targets.dart';
import 'offline_sync_store.dart';

/// Every activity in the half-open range `[from, to)`, newest first, throwing
/// when it could not be read.
typedef ReadActivities = Future<List<ActivityRow>> Function(
  ApiClient api, {
  required DateTime from,
  required DateTime to,
});

typedef _DayExerciseInputs = ({
  List<RunForCalories> runs,
  List<GymSessionForCalories> gym,
});

/// What the diary's day picker needs to know about the days it shows: whose
/// food has been read, and each day's own calorie goal.
///
/// Food goes into [LocalFoodStore]; this holds only which days were answered.
/// Food and exercise are read apart, so either can fail without the other, and
/// each asks once for the span of days it lacks.
class NutritionDayRange extends ChangeNotifier {
  NutritionDayRange({
    required ApiClient? Function() api,
    required LocalFoodStore store,
    required ReadActivities readActivities,
    DateTime Function() now = DateTime.now,
  })  : _api = api,
        _store = store,
        _readActivities = readActivities,
        _now = now {
    _account = _userId;
  }

  final ApiClient? Function() _api;
  final LocalFoodStore _store;
  final ReadActivities _readActivities;
  final DateTime Function() _now;

  String? _account;
  int _generation = 0;
  bool _disposed = false;

  ({String from, String to})? _shown;
  ({String from, String to})? _viewed;
  final Set<String> _known = {};
  final Map<String, _DayExerciseInputs> _exercise = {};
  final Set<String> _foodInFlight = {};
  final Set<String> _exerciseInFlight = {};
  int? _baseCalories;
  double? _weightKg;

  String? get _userId => _api()?.userId;

  /// The days whose food the account has answered for, so one without rows is
  /// empty. Signed out the phone's own rows are the whole diary, and every day
  /// asked for is known.
  Set<String> get knownDays =>
      _account == _userId ? Set.unmodifiable(_known) : const {};

  /// Each day's calorie goal: the base target plus what that day's exercise
  /// burned. A day whose exercise was not read has none.
  Map<String, int> get goals {
    final base = _baseCalories;
    final weightKg = _weightKg;
    if (base == null || weightKg == null || _account != _userId) {
      return const {};
    }
    return {
      for (final MapEntry(key: day, value: done) in _exercise.entries)
        day: base +
            exerciseCaloriesForDay(
              runs: done.runs,
              gymSessions: done.gym,
              weightKg: weightKg,
            ),
    };
  }

  /// The targets the goals are built on, any day's: only the base is used.
  /// [weightKg] is the weight they were worked out with.
  void setTargets(NutritionTargets? targets, {required double? weightKg}) {
    _followAccount();
    if (_baseCalories == targets?.baseCalories && _weightKg == weightKg) return;
    _baseCalories = targets?.baseCalories;
    _weightKg = weightKg;
    _changed();
  }

  /// Whether [day]'s food is being read now.
  bool isLoading(String day) => _foodInFlight.contains(day);

  /// Loads what the inclusive [range] of local days still lacks.
  Future<void> show(({String from, String to}) range) {
    _followAccount();
    _shown = range;
    return _loadShown(again: false);
  }

  /// Loads the days the page itself reads, which need not be the ones the
  /// picker shows, and keeps them loaded beside those. Whether no read of food
  /// failed.
  Future<bool> view(({String from, String to}) range, {bool again = false}) {
    _followAccount();
    _viewed = range;
    return again ? refresh() : _loadShown(again: false);
  }

  /// Loads the food of the 28 days ending today, the history `usualFoods`
  /// counts over. No goals: nothing shows them.
  Future<void> loadUsualFoodDays() {
    _followAccount();
    return _loadFood(trailingDates(isoDateOf(_now()), 28), again: false);
  }

  /// Reads the shown days again, keeping their answers until new ones land,
  /// and forgets the rest so they are read again when next shown.
  Future<bool> refresh() {
    _followAccount();
    final days = {for (final span in _spans) ...span};
    _known.retainAll(days);
    _exercise.removeWhere((day, _) => !days.contains(day));
    _changed();
    return _loadShown(again: true);
  }

  /// Drops everything the departing account answered, its targets included,
  /// and loads the shown days for the one signed in now.
  Future<void> reset() {
    _forget();
    _changed();
    return _loadShown(again: false);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void _forget() {
    _generation++;
    _account = _userId;
    _known.clear();
    _exercise.clear();
    _foodInFlight.clear();
    _exerciseInFlight.clear();
    _baseCalories = null;
    _weightKg = null;
  }

  /// The client changes user before its auth event arrives.
  void _followAccount() {
    if (_account != _userId) _forget();
  }

  /// Nothing is dated past tomorrow (`latestDiaryDate`), so later days are not
  /// asked about.
  List<List<String>> get _spans {
    final now = _now().toLocal();
    final tomorrow = isoDateOf(DateTime(now.year, now.month, now.day + 1));
    return [
      for (final range in [_viewed, _shown])
        if (range != null)
          _daysBetween(range.from,
              range.to.compareTo(tomorrow) > 0 ? tomorrow : range.to),
    ];
  }

  Future<bool> _loadShown({required bool again}) async {
    final spans = _spans;
    final food = Future.wait(
        [for (final days in spans) _loadFood(days, again: again)]);
    await Future.wait(
        [for (final days in spans) _loadExercise(days, again: again)]);
    return (await food).every((ok) => ok);
  }

  Future<bool> _loadFood(List<String> days, {required bool again}) async {
    if (_disposed) return true;
    if (_userId == null) {
      final before = _known.length;
      _known.addAll(days);
      if (_known.length != before) _changed();
      return true;
    }
    // Whether each entry in the window was synced when the read went out.
    var before = const <String, bool>{};
    return _load<FoodLogRow>(
      label: 'food',
      days: [
        for (final day in days)
          if (again || !_known.contains(day)) day,
      ],
      inFlight: _foodInFlight,
      read: (api, from, to) {
        before = {
          for (final entry in _entriesIn(DiaryWindow(from, to)))
            entry.id: entry.syncState == SyncState.synced,
        };
        return api.fetchFoodLog(from: from, to: to);
      },
      startedAt: (row) => row.startedAt,
      apply: (rows, window, stale) async {
        await _store.replaceFromServer(
          _withChangesSince(before, rows, window),
          windowStart: window.start,
          windowEnd: window.end,
        );
        if (stale()) return;
        _known.addAll(_daysOf(window));
        _changed();
      },
    );
  }

  Future<void> _loadExercise(List<String> days, {required bool again}) async {
    if (_disposed || _userId == null) return;
    await _load<ActivityRow>(
      label: 'exercise',
      days: [
        for (final day in days)
          if (again || !_exercise.containsKey(day)) day,
      ],
      inFlight: _exerciseInFlight,
      read: (api, from, to) => _readActivities(api, from: from, to: to),
      startedAt: (row) => row.startedAt,
      apply: (rows, window, stale) async {
        for (final day in _daysOf(window)) {
          final bounds = diaryWindow(day)!;
          final done = exerciseInputsForDay(rows, bounds.start, bounds.end);
          _exercise[day] = (runs: done.runs, gym: done.gym);
        }
        _changed();
      },
    );
  }

  /// One read over the span of [days] not already being read. A failure is
  /// logged, leaves its days as they were, to be asked for again, and answers
  /// false.
  Future<bool> _load<T>({
    required String label,
    required List<String> days,
    required Set<String> inFlight,
    required Future<List<T>> Function(
            ApiClient api, DateTime from, DateTime to)
        read,
    required DateTime Function(T row) startedAt,
    required Future<void> Function(
            List<T> rows, DiaryWindow window, bool Function() stale)
        apply,
  }) async {
    final asked = [
      for (final day in days)
        if (!inFlight.contains(day)) day,
    ];
    final api = _api();
    if (asked.isEmpty || api == null) return true;
    final generation = _generation;
    bool stale() =>
        _disposed || generation != _generation || _userId != _account;
    final from = diaryWindow(asked.first)!.start;
    var to = diaryWindow(asked.last)!.end;
    inFlight.addAll(asked);
    _changed();
    try {
      while (from.isBefore(to)) {
        var rows = await read(api, from, to).timeout(kBackendLoadTimeout);
        if (stale()) return true;
        var start = from;
        // A full page may be cut short, and its oldest day with it. Only the
        // days after that one are answered; the rest is asked for again.
        if (rows.length >= kPostgrestMaxRows) {
          final oldest =
              rows.map(startedAt).reduce((a, b) => b.isBefore(a) ? b : a);
          start = diaryWindow(isoDateOf(oldest))!.end;
          if (!start.isBefore(to)) {
            throw StateError('one day holds more rows than a read returns');
          }
          rows = [
            for (final row in rows)
              if (!startedAt(row).isBefore(start)) row,
          ];
        }
        await apply(rows, DiaryWindow(start, to), stale);
        if (stale()) return true;
        to = start;
      }
      return true;
    } catch (e) {
      debugPrint(
          'nutrition_day_range: $label read failed: ${safeErrorLabel(e)}');
      return false;
    } finally {
      if (generation == _generation) {
        inFlight.removeAll(asked);
        _changed();
      }
    }
  }

  Iterable<StoredFood> _entriesIn(DiaryWindow window) => _store.rowsById.values
      .where((e) => isWithinWindow(e.row['started_at'] as String?, window));

  /// [rows] brought up to what the phone did while they were being read. The
  /// store drops a synced entry the server left out, so one pushed since the
  /// read went out would vanish, and one deleted since would come back.
  List<Map<String, dynamic>> _withChangesSince(
    Map<String, bool> before,
    List<FoodLogRow> rows,
    DiaryWindow window,
  ) {
    final answered = {for (final row in rows) row.id};
    return [
      for (final row in rows)
        if (!before.containsKey(row.id) || _store.rowsById.containsKey(row.id))
          row.toJson(),
      for (final entry in _entriesIn(window))
        if (entry.syncState == SyncState.synced &&
            before[entry.id] != true &&
            !answered.contains(entry.id))
          entry.row,
    ];
  }
}

List<String> _daysBetween(String from, String to) {
  final first = parseIsoDate(from);
  final last = parseIsoDate(to);
  if (first == null || last == null) return const [];
  // UTC midnights, so a clock change inside the span cannot lose a day.
  final days = DateTime.utc(last.y, last.m, last.d)
      .difference(DateTime.utc(first.y, first.m, first.d))
      .inDays;
  return trailingDates(to, days + 1);
}

List<String> _daysOf(DiaryWindow window) {
  final end = window.end;
  return _daysBetween(isoDateOf(window.start),
      isoDateOf(DateTime(end.year, end.month, end.day - 1)));
}
