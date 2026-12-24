/// The server calls behind the plan screens' record of what a connected app
/// did (issue #1672 J4, decisions § 3117): saved changes and open drafts on a
/// plan, the app's own Undo and Discard, and whole plans a connected app
/// drafted with Start plan. Every read is the owner's own rows under RLS; the
/// writes are the app's functions, which work with the connector switched off.
library;

import 'package:supabase_flutter/supabase_flutter.dart';

import 'client_name.dart';
import 'plan_app_change.dart';
import 'plan_draft_start.dart';

/// How many saved changes the plan screen lists, newest first (as web).
const int kPlanAppChangesShown = 5;

/// How many whole-plan drafts the plans list shows, newest first (as web).
const int kWholePlanDraftsShown = 5;

class PlanAppChangeRow {
  const PlanAppChangeRow({
    required this.id,
    required this.appName,
    required this.createdAt,
    required this.undoneAt,
    required this.lines,
  });

  final String id;
  final String? appName;
  final DateTime createdAt;
  final DateTime? undoneAt;
  final PlanAppChangeLines lines;
}

class PlanAppDraftRow {
  const PlanAppDraftRow({
    required this.id,
    required this.appName,
    required this.createdAt,
    required this.lines,
  });

  final String id;
  final String? appName;
  final DateTime createdAt;
  final PlanAppChangeLines lines;
}

class WholePlanDraftRow {
  const WholePlanDraftRow({
    required this.id,
    required this.appName,
    required this.verdict,
    required this.summary,
    required this.reasons,
    this.status = 'open',
  });

  final String id;
  final String? appName;

  /// `open`, or `sent_to_coach`: it would replace a coach's plan, went to the
  /// coach, and the runner can still start it themselves.
  final String status;

  bool get sentToCoach => status == 'sent_to_coach';

  /// `ok`, `confirm` or `unknown`: the last two need the runner's yes.
  final String verdict;
  final PlanDraftSummary summary;

  /// The grade's reasons. Each plan starting it would end has its own, which
  /// also makes the verdict `confirm` (`private.grade_whole_plan`).
  final List<PlanDraftReason> reasons;

  bool get needsYes => verdict != 'ok' || reasons.isNotEmpty;
}

String? _str(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  return t.isEmpty ? null : t;
}

DateTime? _time(Object? v) => v is String ? DateTime.tryParse(v) : null;

abstract class PlanAppChangeApi {
  Future<List<PlanAppChangeRow>> changes(String planId);
  Future<List<PlanAppDraftRow>> openDrafts(String planId, DateTime now);
  Future<void> undo(String changeId);
  Future<void> discardDraft(String draftId);
  Future<List<WholePlanDraftRow>> wholePlanDrafts(DateTime now);
  Future<PlanDraftStartResult?> startWholePlan(
    String draftId, {
    required bool confirmed,
    bool applyWithoutCoach = false,
  });
  Future<void> discardWholePlan(String draftId);
}

class SupabasePlanAppChangeApi implements PlanAppChangeApi {
  SupabasePlanAppChangeApi([SupabaseClient? client])
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  @override
  Future<List<PlanAppChangeRow>> changes(String planId) async {
    final rows = await _client
        .from('plan_changes')
        .select('id, client_name, changes, goal, created_at, undone_at')
        .eq('plan_id', planId)
        .order('created_at', ascending: false)
        .limit(kPlanAppChangesShown);
    return [
      for (final r in rows)
        if ((_str(r['id']), _time(r['created_at'])) case (final id?, final at?))
          PlanAppChangeRow(
            id: id,
            appName: clientDisplayName(r['client_name']),
            createdAt: at,
            undoneAt: _time(r['undone_at']),
            lines: planAppChangeLines(r['changes'], r['goal']),
          ),
    ];
  }

  /// A draft has no name column: the name another change from the same app
  /// recorded stands in (web's `appNameFor`).
  Future<Map<String, String>> _knownNames(Iterable<String> clientIds) async {
    final ids = clientIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final rows = await _client
        .from('plan_changes')
        .select('client_id, client_name')
        .inFilter('client_id', ids)
        .not('client_name', 'is', null)
        .order('created_at', ascending: false);
    final out = <String, String>{};
    for (final r in rows) {
      final id = _str(r['client_id']);
      final name = clientDisplayName(r['client_name']);
      if (id != null && name != null) out.putIfAbsent(id, () => name);
    }
    return out;
  }

  @override
  Future<List<PlanAppDraftRow>> openDrafts(String planId, DateTime now) async {
    final rows = await _client
        .from('plan_change_drafts')
        .select('id, client_id, changes, goal, created_at')
        .eq('plan_id', planId)
        .eq('status', 'open')
        .gt('expires_at', now.toUtc().toIso8601String())
        .order('created_at', ascending: false);
    final names = await _knownNames([
      for (final r in rows)
        if (_str(r['client_id']) case final id?) id,
    ]);
    return [
      for (final r in rows)
        if ((_str(r['id']), _time(r['created_at'])) case (final id?, final at?))
          PlanAppDraftRow(
            id: id,
            appName: appNameFor(_str(r['client_id']), null, names),
            createdAt: at,
            lines: planAppChangeLines(r['changes'], r['goal']),
          ),
    ];
  }

  @override
  Future<void> undo(String changeId) => _client
      .rpc<dynamic>('undo_plan_change', params: {'p_change_id': changeId});

  @override
  Future<void> discardDraft(String draftId) => _client.rpc<dynamic>(
        'discard_plan_change_draft',
        params: {'p_draft_id': draftId},
      );

  @override
  Future<List<WholePlanDraftRow>> wholePlanDrafts(DateTime now) async {
    final rows = await _client
        .from('training_plan_drafts')
        .select('id, client_name, plan, weeks, verdict, reasons, status, created_at')
        .inFilter('status', ['open', 'sent_to_coach'])
        .gt('expires_at', now.toUtc().toIso8601String())
        .order('created_at', ascending: false)
        .limit(kWholePlanDraftsShown);
    return [
      for (final r in rows)
        if (_str(r['id']) case final id?)
          WholePlanDraftRow(
            id: id,
            appName: clientDisplayName(r['client_name']),
            verdict: _str(r['verdict']) ?? 'unknown',
            summary: planDraftSummary(r['plan'], r['weeks']),
            reasons: planDraftReasons(r['reasons']),
            status: _str(r['status']) ?? 'open',
          ),
    ];
  }

  @override
  Future<PlanDraftStartResult?> startWholePlan(
    String draftId, {
    required bool confirmed,
    bool applyWithoutCoach = false,
  }) async =>
      parsePlanDraftStart(await _client.rpc<dynamic>(
        'start_drafted_plan',
        params: {
          'p_draft_id': draftId,
          'p_confirmed': confirmed,
          'p_apply_without_coach': applyWithoutCoach,
        },
      ));

  @override
  Future<void> discardWholePlan(String draftId) => _client.rpc<dynamic>(
        'discard_training_plan_draft',
        params: {'p_draft_id': draftId},
      );
}
