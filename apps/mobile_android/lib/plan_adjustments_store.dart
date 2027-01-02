/// The plan that adjusts itself, on the plan screen (issue #1753): the server
/// calls, and the controller that decides on each open whether to apply the
/// engine's result (Pro), describe it (free), or leave the plan alone.
library;

import 'dart:async';

import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_error.dart';
import 'backend_timeout.dart';
import 'plan_adjustment_view.dart';
import 'plan_auto_adjust.dart';

abstract class PlanAdjustmentsApi {
  /// The plan's adjustments, newest first, reverted ones included: those
  /// made at or after [since], or every one the plan has when it is null.
  Future<List<PlanAdjustmentRecord>> recent(String planId, DateTime? since);

  /// `apply_plan_adjustment`: the new row's id, or the existing one when the
  /// same occurrence was applied before.
  Future<String?> apply(String planId, AutoAdjustResult result);

  /// `plan_return_state`, read from the server because only it has every run
  /// of the account: a phone may hold none yet.
  Future<PlanReturnState> returnState(String planId);

  /// `revert_plan_adjustment`: how many workouts were put back. 0 when none
  /// could be, or it was taken back before; the row is reverted either way.
  Future<int> revert(String adjustmentId);
}

class SupabasePlanAdjustmentsApi implements PlanAdjustmentsApi {
  SupabasePlanAdjustmentsApi([SupabaseClient? client])
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<List<PlanAdjustmentRecord>> recent(
      String planId, DateTime? since) async {
    var query = _client
        .from(PlanAdjustmentRow.table)
        .select()
        .eq(PlanAdjustmentRow.colPlanId, planId);
    if (since != null) {
      query = query.gte(
          PlanAdjustmentRow.colCreatedAt, since.toUtc().toIso8601String());
    }
    // One row per plan, trigger and plan week at most: a plan has few.
    final rows = await query
        .order(PlanAdjustmentRow.colCreatedAt, ascending: false)
        .limit(500);
    final records = <PlanAdjustmentRecord>[];
    for (final r in rows) {
      try {
        records.add(PlanAdjustmentRecord.fromRow(PlanAdjustmentRow.fromJson(r)));
      } catch (e) {
        debugPrint('plan adjustments: unreadable row skipped: $e');
      }
    }
    return records;
  }

  @override
  Future<String?> apply(String planId, AutoAdjustResult result) async {
    final id = await _client.rpc('apply_plan_adjustment', params: {
      'p_plan_id': planId,
      'p_trigger': result.trigger.wire,
      'p_week_index': result.weekIndex,
      'p_occurrence_key': result.occurrenceKey,
      'p_changes': autoAdjustChangesJson(result),
    });
    return id is String ? id : null;
  }

  @override
  Future<PlanReturnState> returnState(String planId) async {
    final row = await _client
        .rpc('plan_return_state', params: {'p_plan_id': planId}, get: true)
        .single();
    return PlanReturnState(
      spent: row['spent'] as bool,
      easedIds: {...(row['eased_workout_ids'] as List).cast<String>()},
    );
  }

  @override
  Future<int> revert(String adjustmentId) async {
    final restored = await _client.rpc('revert_plan_adjustment', params: {
      'p_adjustment_id': adjustmentId,
    });
    return restored is num ? restored.toInt() : 0;
  }
}

/// The adjustment a host other than the plan screen (Home) holds its cards
/// about a miss back for: [latestPlanAdjustment] over the plan's recent rows.
/// Throws what the read threw; the host catches it.
Future<PlanAdjustmentRecord?> readShownPlanAdjustment(
    PlanAdjustmentsApi api, String planId, DateTime now) async {
  final rows = await api
      .recent(planId, planAdjustmentShownSince(now))
      .timeout(kBackendLoadTimeout);
  return latestPlanAdjustment(rows, now);
}

/// What "Keep the original week" did: how many of the adjustment's stored
/// changes went back.
class PlanAdjustmentRevert {
  const PlanAdjustmentRevert({required this.restored, required this.changed});

  final int restored;
  final int changed;

  PlanAdjustmentRevertOutcome get outcome =>
      planAdjustmentRevertOutcome(restored: restored, changed: changed);
}

/// Why `apply_plan_adjustment` wrote nothing, for the answers the client
/// handles without calling it a failure.
enum PlanAdjustmentRefusal { proRequired, stale }

PlanAdjustmentRefusal? planAdjustmentRefusal(Object error) {
  if (error is! PostgrestException) return null;
  return switch (error.code) {
    'PADJ1' => PlanAdjustmentRefusal.proRequired,
    'PADJ3' => PlanAdjustmentRefusal.stale,
    _ => null,
  };
}

bool _offline(Object e) =>
    e is! TimeoutException && classifyAuthError(e) == AuthErrorKind.offline;

/// Pro from the two places that know (as the Pro screen reads them): the
/// store's entitlement, true the moment a purchase or trial starts, and the
/// server tier, which follows once the store's webhook lands and is the only
/// one that knows Pro bought elsewhere. Either makes the runner Pro. Throws
/// when neither could say, or when the only answer is the store's "no",
/// which cannot rule out Pro bought on the web.
Future<bool> proFromEitherSource({
  required Future<bool> Function()? server,
  required Future<bool> Function()? store,
}) async {
  Future<bool?> ask(Future<bool> Function()? f, String name) async {
    if (f == null) return null;
    try {
      return await f();
    } catch (e) {
      debugPrint('plan adjustments: Pro check ($name) failed: $e');
      return null;
    }
  }

  final answers =
      await Future.wait([ask(store, 'store'), ask(server, 'server')]);
  if (answers[0] == true || answers[1] == true) return true;
  if (answers[1] == false) return false;
  throw StateError('Pro is not known');
}

/// One plan screen's view of its adjustments. [sync] runs after every plan
/// read; the host listens and rebuilds.
class PlanAdjustmentsController extends ChangeNotifier {
  PlanAdjustmentsController({
    required this.api,
    required this.loadPro,
    required this.onChanged,
    required this.onApplyFailed,
  });

  final PlanAdjustmentsApi api;

  /// Whether the runner is Pro; null when this build cannot ask.
  final Future<bool> Function()? loadPro;

  /// Runs after the plan was written or may have been (applied, put back, a
  /// write that timed out) and after a `stale` answer, so the host reads the
  /// plan again and tells every other plan surface. It runs even after
  /// [dispose]: the server changed whether or not this screen is still open,
  /// and Home, the home-screen widget and the watches must hear of it.
  final VoidCallback onChanged;

  /// An apply that failed for a reason the runner should hear about.
  final void Function(Object error) onApplyFailed;

  /// A stale proposal is rebuilt from the re-read plan and sent once more.
  static const int _maxAttempts = 2;

  PlanAdjustmentRecord? _shown;
  AutoAdjustResult? _proWould;
  Set<String> _stretched = const {};
  Set<String> _standingStretched = const {};
  bool _busy = false;
  bool _syncing = false;
  bool _checkedOnce = false;
  bool _disposed = false;
  bool? _pro;
  final Map<String, int> _attempts = {};
  ({
    String planId,
    DateTime now,
    AutoAdjustResult? Function(Set<String> handledKeys)? propose,
  })? _queued;

  /// The applied adjustment the card shows, if any.
  PlanAdjustmentRecord? get shown => _shown;

  /// What the engine would change for a runner who is not Pro. Nothing was
  /// written.
  AutoAdjustResult? get proWould => _proWould;

  /// The long runs the plan's adjustments ever made longer, as last read and
  /// before the engine is asked: no adjustment stretches one again.
  Set<String> get stretchedIds => _stretched;

  /// Those nobody put back: the runner's own re-plan stretches none of them
  /// again, and one that was put back is theirs to ask for by hand.
  Set<String> get standingStretchedIds => _standingStretched;

  /// True while "Keep the original week" is in flight.
  bool get busy => _busy;

  /// True until the first check has answered, and again while a later one
  /// runs for a runner not known to be free: the plan may be about to change
  /// under whatever else the host would offer about a miss.
  bool get checking => !_checkedOnce || (_syncing && _pro != false);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _set({
    required PlanAdjustmentRecord? shown,
    required AutoAdjustResult? proWould,
  }) {
    if (_disposed) return;
    if (identical(shown, _shown) && identical(proWould, _proWould)) return;
    _shown = shown;
    _proWould = proWould;
    notifyListeners();
  }

  /// Reads the plan's adjustments, then acts on [propose]'s result; [propose]
  /// is given the occurrence keys the plan already holds.
  /// [propose] is null when the plan must not adjust itself now (not active,
  /// a break offer on screen, the runs not known): the card still shows what
  /// was applied before. Never throws.
  Future<void> sync({
    required String planId,
    required DateTime now,
    required AutoAdjustResult? Function(Set<String> handledKeys)? propose,
  }) async {
    if (_disposed) return;
    if (_syncing) {
      _queued = (
        planId: planId,
        now: now,
        propose: propose,
      );
      return;
    }
    _syncing = true;
    _notify();
    var changed = false;
    try {
      changed = await _sync(planId, now, propose);
    } catch (e, s) {
      debugPrint('plan adjustments: sync failed: $e\n$s');
    } finally {
      _syncing = false;
      _checkedOnce = true;
    }
    final queued = _queued;
    _queued = null;
    if (changed) {
      onChanged();
      _notify();
      return;
    }
    _notify();
    if (queued != null && !_disposed) {
      await sync(
        planId: queued.planId,
        now: queued.now,
        propose: queued.propose,
      );
    }
  }

  void _readStretched(List<PlanAdjustmentRecord> rows) {
    _stretched = stretchedLongIds(rows);
    _standingStretched =
        stretchedLongIds(rows.where((r) => r.revertedAt == null));
  }

  /// True when the host must read the plan again.
  Future<bool> _sync(
      String planId,
      DateTime now,
      AutoAdjustResult? Function(Set<String> handledKeys)? propose) async {
    final List<PlanAdjustmentRecord> rows;
    try {
      rows = await api.recent(planId, null).timeout(kBackendLoadTimeout);
    } catch (e) {
      // Offline or unreadable: nothing is applied from data that may be old.
      debugPrint('plan adjustments: read failed: $e');
      return false;
    }
    final shown = latestPlanAdjustment(rows, now);
    final handled = handledOccurrenceKeys(rows);
    _readStretched(rows);
    AutoAdjustResult? result;
    try {
      result = propose?.call(handled);
    } catch (e, s) {
      debugPrint('plan adjustments: engine failed: $e\n$s');
    }
    if (result == null ||
        result.changes.isEmpty ||
        handled.contains(result.occurrenceKey)) {
      _set(shown: shown, proWould: null);
      return false;
    }
    final key = result.occurrenceKey;
    if (_pro != true) {
      final ask = loadPro;
      if (ask == null) {
        _set(shown: shown, proWould: null);
        return false;
      }
      try {
        _pro = await ask().timeout(kBackendLoadTimeout);
      } catch (e) {
        debugPrint('plan adjustments: Pro check failed: $e');
        _set(shown: shown, proWould: null);
        return false;
      }
    }
    if (_pro != true) {
      _set(shown: shown, proWould: result);
      return false;
    }
    final attempts = _attempts[key] ?? 0;
    if (attempts >= _maxAttempts) {
      _set(shown: shown, proWould: null);
      return false;
    }
    _attempts[key] = attempts + 1;
    try {
      await api.apply(planId, result).timeout(kBackendLoadTimeout);
    } catch (e, s) {
      _set(shown: shown, proWould: null);
      switch (planAdjustmentRefusal(e)) {
        case PlanAdjustmentRefusal.proRequired:
          // Only a runner this client believes is Pro is sent, so this is
          // the store ahead of the server (a trial minutes old): they are
          // not told "With Pro", and the next open asks again.
          debugPrint('plan adjustments: the server does not see Pro yet');
          _attempts[key] = _maxAttempts;
          return false;
        case PlanAdjustmentRefusal.stale:
          return true;
        case null:
          debugPrint('plan adjustments: apply failed: $e\n$s');
          if (e is TimeoutException) {
            // The server may have written it: read again, as after a write.
            return true;
          }
          if (_offline(e)) {
            _attempts[key] = attempts;
            return false;
          }
          _attempts[key] = _maxAttempts;
          final ruleRefusal = e is PostgrestException &&
              planAdjustmentRuleRefusal(e.code);
          if (!ruleRefusal && !_disposed) onApplyFailed(e);
          return false;
      }
    }
    _attempts[key] = _maxAttempts;
    if (_disposed) return true;
    try {
      final after = await api.recent(planId, null).timeout(kBackendLoadTimeout);
      _readStretched(after);
      _set(shown: latestPlanAdjustment(after, now), proWould: null);
    } catch (e) {
      debugPrint('plan adjustments: read after apply failed: $e');
      _set(shown: shown, proWould: null);
    }
    return true;
  }

  /// "Keep the original week": puts the shown adjustment's workouts back and
  /// says how that went. Null when there was nothing to do. Throws what the
  /// server threw, for the card's banner; a timeout still reloads, since the
  /// server may have put the week back.
  Future<PlanAdjustmentRevert?> keepOriginalWeek() async {
    final record = _shown;
    if (record == null || _busy || _disposed) return null;
    _busy = true;
    notifyListeners();
    final int restored;
    try {
      restored = await api.revert(record.id).timeout(kBackendLoadTimeout);
    } catch (e) {
      _busy = false;
      _notify();
      if (e is TimeoutException) onChanged();
      rethrow;
    }
    _busy = false;
    if (!_disposed) {
      _shown = null;
      _proWould = null;
      notifyListeners();
    }
    onChanged();
    return PlanAdjustmentRevert(
        restored: restored, changed: record.changeCount);
  }
}
