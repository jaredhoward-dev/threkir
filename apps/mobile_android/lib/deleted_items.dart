/// The runner's recently deleted items, kept for 28 days: the list, putting
/// one back and deleting one for good (issue #1684 P3.8, decisions § 3214).
///
/// Three functions behind the `recently_deleted` switch (decisions § 3202).
/// None of them returns what an item held, only its name and dates.
library;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_timeout.dart';

enum DeletedItemKind {
  food('food'),
  gymWorkout('gym_workout'),
  gymRoutine('gym_routine'),
  sessionPlan('session_plan'),
  run('run'),
  savedMeal('saved_meal'),
  recipe('recipe');

  const DeletedItemKind(this.wire);
  final String wire;

  static DeletedItemKind? parse(Object? wire) {
    for (final kind in values) {
      if (kind.wire == wire) return kind;
    }
    return null;
  }
}

class DeletedItem {
  const DeletedItem({
    required this.kind,
    required this.id,
    required this.name,
    required this.itemDate,
    required this.deletedAt,
    required this.expiresAt,
    this.goneOnStrava = false,
  });

  final DeletedItemKind kind;
  final String id;

  /// Null for an item that had no name.
  final String? name;

  /// When it was eaten or trained. Null for a routine or a session plan.
  final DateTime? itemDate;
  final DateTime deletedAt;
  final DateTime expiresAt;

  /// The activity was deleted on Strava, so the run is erased at [expiresAt]
  /// even when it is restored (decisions § 3412).
  final bool goneOnStrava;

  String get key => '${kind.wire}:$id';

  /// Whole days left, rounded up as the 28 days are said; 0 in the last 24
  /// hours.
  int daysLeft(DateTime now) {
    final left = expiresAt.difference(now);
    if (left < const Duration(days: 1)) return 0;
    return (left.inMicroseconds / Duration.microsecondsPerDay).ceil();
  }
}

/// One page of the list. [next] is where the next one starts, null on the last.
class DeletedItemsPage {
  const DeletedItemsPage({required this.items, this.next});

  final List<DeletedItem> items;
  final DateTime? next;
}

/// A row this build cannot show (a kind added since) is left out, but still
/// counts toward a full page, so what lies past it can be reached.
DeletedItemsPage parseDeletedItems(Object? body, {required int limit}) {
  if (body is! List) {
    throw const FormatException('list_deleted_items: not a list');
  }
  final items = <DeletedItem>[];
  DateTime? last;
  for (final row in body) {
    if (row is! Map) continue;
    final deletedAt = parseIsoStrictValue(row['deleted_at'])?.toUtc();
    final expiresAt = parseIsoStrictValue(row['expires_at'])?.toUtc();
    if (deletedAt != null) last = deletedAt;
    final kind = DeletedItemKind.parse(row['item_kind']);
    final id = row['item_id'];
    if (kind == null || id is! String || deletedAt == null) continue;
    if (expiresAt == null) continue;
    final name = row['name'];
    items.add(
      DeletedItem(
        kind: kind,
        id: id,
        name: name is String && name.trim().isNotEmpty ? name.trim() : null,
        itemDate: parseIsoStrictValue(row['item_date'])?.toUtc(),
        deletedAt: deletedAt,
        expiresAt: expiresAt,
        goneOnStrava: row['gone_on_strava'] == true,
      ),
    );
  }
  return DeletedItemsPage(items: items, next: body.length < limit ? null : last);
}

enum RestoreResult {
  restored('restored'),

  /// It was back already: restored from another device, or by a request whose
  /// answer was lost.
  alreadyRestored('already_restored'),

  /// Expired, deleted for good, or erased with health-data consent.
  notFound('not_found'),

  /// Something saved since uses its place. It stays in the list.
  conflict('conflict');

  const RestoreResult(this.wire);
  final String wire;

  static RestoreResult parse(Object? wire) {
    for (final result in values) {
      if (result.wire == wire) return result;
    }
    throw FormatException('restore_deleted_item: unknown answer $wire');
  }
}

/// The `recently_deleted` switch is off for this account.
class DeletedItemsOff implements Exception {
  const DeletedItemsOff();
  @override
  String toString() => 'DeletedItemsOff';
}

/// What the runner was told when they deleted an item, kept with the queued
/// delete because the switch can change before it is sent (decisions § 3226).
/// Web's `DeleteChoice`.
enum DeletePromise {
  /// Neither: the item goes to the trash when there is one.
  none(null),

  /// That they can restore it, so it may only go to the trash.
  restorable('restorable'),

  /// That nothing brings it back.
  forGood('for_good');

  const DeletePromise(this.wire);
  final String? wire;

  static DeletePromise fromWire(Object? wire) => values
      .firstWhere((p) => p.wire != null && p.wire == wire, orElse: () => none);
}

/// The runner was told the item can be restored, and there is no trash to keep
/// it in, so it was not deleted.
class DeleteNotKept implements Exception {
  const DeleteNotKept(this.kind);
  final DeletedItemKind kind;

  @override
  String toString() => 'DeleteNotKept(${kind.wire})';
}

/// Sends one delete of an item the trash can take, and says what became of it
/// (decisions § 3226).
///
/// Only the switch being off leads from the trash to [permanently], and not
/// for an item promised as restorable: that throws [DeleteNotKept]. Any other
/// failure throws with the item untouched, so the queued delete is sent again.
/// An item no longer there counts as deleted: another device got to it first,
/// or the answer to this one was lost. A run that moved on while it was being
/// sent is asked for again, while [stillWanted], three times at most.
Future<TrashMove> sendDelete(
  ApiClient api,
  DeletedItemKind kind,
  String id, {
  required DeletePromise promise,
  required Future<void> Function() permanently,
  bool Function()? stillWanted,
}) async {
  if (promise == DeletePromise.forGood) {
    // An older copy may be there from another device's delete.
    await api.deleteFromTrash(kind.wire, id);
  } else {
    var answer = await api.moveToTrash(kind.wire, id);
    for (var tries = 1; answer == TrashMove.changed; tries++) {
      if (tries == 3) throw RunDeleteRefusedException(id);
      if (!(stillWanted?.call() ?? true)) {
        throw const RunDeleteWithdrawnException();
      }
      answer = await api.moveToTrash(kind.wire, id);
    }
    if (answer != TrashMove.off) return answer;
    recentlyDeletedSwitchOf(kind).sawOff();
    if (promise == DeletePromise.restorable) throw DeleteNotKept(kind);
  }
  await permanently();
  return TrashMove.off;
}

/// What this phone last heard about one of the Recently deleted switches, so a
/// delete can say what will happen to the item without waiting for the server.
class RecentlyDeletedSwitch {
  RecentlyDeletedSwitch(this._isOn);

  final Future<bool?> Function(ApiClient api) _isOn;
  String? _runner;
  bool? _on;
  DateTime? _heardAt;

  static const _freshFor = Duration(minutes: 5);

  /// Null when it is not known: never asked, no signal, or another account.
  bool? onFor(String? runner) =>
      runner != null && runner == _runner ? _on : null;

  /// Asks unless there is a recent answer. Never throws; with no answer the
  /// last one stands.
  Future<void> ask(ApiClient? api) async {
    try {
      final runner = api?.userId;
      if (api == null || runner == null) return;
      final heardAt = _heardAt;
      if (onFor(runner) != null &&
          heardAt != null &&
          DateTime.now().difference(heardAt).abs() < _freshFor) {
        return;
      }
      final on = await _isOn(api).timeout(kBackendLoadTimeout);
      if (on == null || api.userId != runner) return;
      _runner = runner;
      _on = on;
      _heardAt = DateTime.now();
    } catch (e) {
      debugPrint('recently deleted: asking for the switch failed: $e');
    }
  }

  void sawOff() {
    if (_runner != null) _on = false;
  }

  @visibleForTesting
  void debugSet(String? runner, bool? on) {
    _runner = runner;
    _on = on;
    _heardAt = on == null ? null : DateTime.now();
  }
}

final RecentlyDeletedSwitch recentlyDeletedSwitch =
    RecentlyDeletedSwitch((api) => api.recentlyDeletedOn());

/// Runs have their own, `recently_deleted_runs` (decisions § 3237).
final RecentlyDeletedSwitch recentlyDeletedRunsSwitch =
    RecentlyDeletedSwitch((api) => api.recentlyDeletedRunsOn());

RecentlyDeletedSwitch recentlyDeletedSwitchOf(DeletedItemKind kind) =>
    kind == DeletedItemKind.run
        ? recentlyDeletedRunsSwitch
        : recentlyDeletedSwitch;

const int kDeletedItemsPageSize = 50;

/// Every call throws [DeletedItemsOff] while the switch is off.
abstract class DeletedItemsApi {
  Future<DeletedItemsPage> list({
    DateTime? before,
    int limit = kDeletedItemsPageSize,
  });
  Future<RestoreResult> restore(DeletedItem item);

  /// False when it was already gone from the list.
  Future<bool> deleteForGood(DeletedItem item);
}

/// Whether to offer the list at all. There is no separate question to ask the
/// server: the list itself is refused while the switch is off. Any other
/// failure hides it too, and the next visit asks again.
Future<bool> deletedItemsOffered(DeletedItemsApi api) async {
  try {
    await api.list(limit: 1);
    return true;
  } catch (_) {
    return false;
  }
}

class SupabaseDeletedItemsApi implements DeletedItemsApi {
  SupabaseDeletedItemsApi({
    SupabaseClient? client,
    this.timeout = kBackendLoadTimeout,
  }) : _given = client;

  final SupabaseClient? _given;
  late final SupabaseClient _client = _given ?? Supabase.instance.client;
  final Duration timeout;

  /// `feature_not_supported`, which only the switch raises here.
  static const _offCode = '0A000';

  Future<T> _call<T>(Future<T> Function() send) async {
    try {
      return await send().timeout(timeout);
    } on PostgrestException catch (e) {
      if (e.code == _offCode) throw const DeletedItemsOff();
      rethrow;
    }
  }

  @override
  Future<DeletedItemsPage> list({
    DateTime? before,
    int limit = kDeletedItemsPageSize,
  }) =>
      _call(() async {
        final rows = await _client.rpc(
          'list_deleted_items',
          params: {
            'p_before': ?before?.toUtc().toIso8601String(),
            'p_limit': limit,
          },
          get: true,
        );
        return parseDeletedItems(rows, limit: limit);
      });

  @override
  Future<RestoreResult> restore(DeletedItem item) => _call(() async {
        final answer = await _client.rpc(
          'restore_deleted_item',
          params: {'p_kind': item.kind.wire, 'p_id': item.id},
        );
        return RestoreResult.parse(answer);
      });

  @override
  Future<bool> deleteForGood(DeletedItem item) => _call(() async {
        final answer = await _client.rpc(
          'delete_for_good',
          params: {'p_kind': item.kind.wire, 'p_id': item.id},
        );
        if (answer is! bool) {
          throw FormatException('delete_for_good: unknown answer $answer');
        }
        return answer;
      });
}
