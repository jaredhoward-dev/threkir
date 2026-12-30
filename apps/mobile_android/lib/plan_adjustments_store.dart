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
  /// The plan's adjustments made at or after [since], reverted ones included.
  Future<List<PlanAdjustmentRecord>> recent(String planId, DateTime since);

  /// `apply_plan_adjustment`: the new row's id, or the existing one when the
  /// same occurrence was applied before.
  Future<String?> apply(String planId, AutoAdjustResult result);

  /// `revert_plan_adjustment`.
  Future<void> revert(String adjustmentId);
}

class SupabasePlanAdjustmentsApi implements PlanAdjustmentsApi {
  SupabasePlanAdjustmentsApi([SupabaseClient? client])
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<List<PlanAdjustmentRecord>> recent(
      String planId, DateTime since) async {
    final rows = await _client
        .from(PlanAdjustmentRow.table)
        .select()
        .eq(PlanAdjustmentRow.colPlanId, planId)
        .gte(PlanAdjustmentRow.colCreatedAt, since.toUtc().toIso8601String())
        .order(PlanAdjustmentRow.colCreatedAt, ascending: false)
        .limit(20);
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
  Future<void> revert(String adjustmentId) async {
    await _client.rpc('revert_plan_adjustment', params: {
      'p_adjustment_id': adjustmentId,
    });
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

/// Why `apply_plan_adjustment` wrote nothing, for the answers the client
/// handles without calling it a failure.
enum PlanAdjustmentRefusal { proRequired, coachAssignedPlan, stale }

PlanAdjustmentRefusal? planAdjustmentRefusal(Object error) {
  if (error is! PostgrestException) return null;
  return switch (error.code) {
    'PADJ1' => PlanAdjustmentRefusal.proRequired,
    'PADJ2' => PlanAdjustmentRefusal.coachAssignedPlan,
    'PADJ3' => PlanAdjustmentRefusal.stale,
    _ => null,
  };
}

bool _unreachable(Object e) =>
    e is TimeoutException || classifyAuthError(e) == AuthErrorKind.offline;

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

  /// Whether the runner is Pro (`is_pro`); null when this build cannot ask.
  final Future<bool> Function()? loadPro;

  /// Runs after the plan was written (applied or put back), and after a
  /// `stale` answer, so the host reads the plan again and tells every other
  /// plan surface.
  final VoidCallback onChanged;

  /// An apply that failed for a reason the runner should hear about.
  final void Function(Object error) onApplyFailed;

  /// A stale proposal is rebuilt from the re-read plan and sent once more.
  static const int _maxAttempts = 2;

  PlanAdjustmentRecord? _shown;
  AutoAdjustResult? _proWould;
  bool _busy = false;
  bool _syncing = false;
  bool _disposed = false;
  bool? _pro;
  final Map<String, int> _attempts = {};
  ({
    String planId,
    DateTime now,
    AutoAdjustResult? Function()? propose,
    bool describeToFree,
  })? _queued;

  /// The applied adjustment the card shows, if any.
  PlanAdjustmentRecord? get shown => _shown;

  /// What the engine would change for a runner who is not Pro. Nothing was
  /// written.
  AutoAdjustResult? get proWould => _proWould;

  /// True while "Keep the original week" is in flight.
  bool get busy => _busy;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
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

  /// Reads the plan's adjustments, then acts on [propose]'s result. With
  /// [describeToFree] false a runner who is not Pro is told nothing: the host
  /// cannot say Pro would have adjusted this plan (a coach assigned it).
  /// [propose] is null when the plan must not adjust itself now (not active, a break
  /// offer on screen, the runs not known): the card still shows what was
  /// applied before. Never throws.
  Future<void> sync({
    required String planId,
    required DateTime now,
    required AutoAdjustResult? Function()? propose,
    bool describeToFree = true,
  }) async {
    if (_disposed) return;
    if (_syncing) {
      _queued = (
        planId: planId,
        now: now,
        propose: propose,
        describeToFree: describeToFree,
      );
      return;
    }
    _syncing = true;
    var changed = false;
    try {
      changed = await _sync(planId, now, propose, describeToFree);
    } catch (e, s) {
      debugPrint('plan adjustments: sync failed: $e\n$s');
    } finally {
      _syncing = false;
    }
    if (_disposed) return;
    final queued = _queued;
    _queued = null;
    if (changed) {
      onChanged();
    } else if (queued != null) {
      await sync(
        planId: queued.planId,
        now: queued.now,
        propose: queued.propose,
        describeToFree: queued.describeToFree,
      );
    }
  }

  /// True when the host must read the plan again.
  Future<bool> _sync(String planId, DateTime now,
      AutoAdjustResult? Function()? propose, bool describeToFree) async {
    final List<PlanAdjustmentRecord> rows;
    try {
      rows = await api.recent(planId, planAdjustmentShownSince(now)).timeout(kBackendLoadTimeout);
    } catch (e) {
      // Offline or unreadable: nothing is applied from data that may be old.
      debugPrint('plan adjustments: read failed: $e');
      return false;
    }
    final shown = latestPlanAdjustment(rows, now);
    AutoAdjustResult? result;
    try {
      result = propose?.call();
    } catch (e, s) {
      debugPrint('plan adjustments: engine failed: $e\n$s');
    }
    if (result == null ||
        result.changes.isEmpty ||
        rows.any((r) => r.occurrenceKey == result!.occurrenceKey)) {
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
      _set(shown: shown, proWould: describeToFree ? result : null);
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
      switch (planAdjustmentRefusal(e)) {
        case PlanAdjustmentRefusal.proRequired:
          _pro = false;
          _set(shown: shown, proWould: describeToFree ? result : null);
          return false;
        case PlanAdjustmentRefusal.coachAssignedPlan:
          _attempts[key] = _maxAttempts;
          _set(shown: shown, proWould: null);
          return false;
        case PlanAdjustmentRefusal.stale:
          _set(shown: shown, proWould: null);
          return true;
        case null:
          debugPrint('plan adjustments: apply failed: $e\n$s');
          _set(shown: shown, proWould: null);
          if (_unreachable(e)) {
            _attempts[key] = attempts;
          } else {
            _attempts[key] = _maxAttempts;
            if (!_disposed) onApplyFailed(e);
          }
          return false;
      }
    }
    _attempts[key] = _maxAttempts;
    try {
      final after =
          await api.recent(planId, planAdjustmentShownSince(now)).timeout(kBackendLoadTimeout);
      _set(shown: latestPlanAdjustment(after, now), proWould: null);
    } catch (e) {
      debugPrint('plan adjustments: read after apply failed: $e');
      _set(shown: shown, proWould: null);
    }
    return true;
  }

  /// "Keep the original week": puts the shown adjustment's workouts back.
  /// Throws what the server threw, for the card's banner.
  Future<void> keepOriginalWeek() async {
    final record = _shown;
    if (record == null || _busy || _disposed) return;
    _busy = true;
    notifyListeners();
    try {
      await api.revert(record.id).timeout(kBackendLoadTimeout);
    } catch (_) {
      _busy = false;
      if (!_disposed) notifyListeners();
      rethrow;
    }
    _busy = false;
    if (_disposed) return;
    _shown = null;
    _proWould = null;
    notifyListeners();
    onChanged();
  }
}
