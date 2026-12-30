import 'package:core_models/core_models.dart' show parseIsoStrictValue;

/// What a connected app asked to change, or changed, in the runner's own data
/// (issue #1684 P3.4).
///
/// Everything here fails soft: a kind, action or field this build does not
/// know is kept as the server named it, so the screen shows it in general
/// words instead of dropping a request the runner is owed.
class ChangeRequest {
  const ChangeRequest({
    required this.id,
    required this.itemKind,
    required this.itemId,
    required this.action,
    required this.status,
    this.appName,
    this.itemName,
    this.itemDate,
    this.before = const {},
    this.after,
    this.createdAt,
    this.expiresAt,
    this.answeredIn,
  });

  final String id;

  /// Null once the app has been removed.
  final String? appName;

  /// `gym_workout`, `water_day`, `saved_meal`, `recipe`, `training_plan`, or a
  /// kind added since.
  final String itemKind;
  final String? itemId;
  final String? itemName;
  final DateTime? itemDate;

  /// `edit`, `delete`, or `end` for a training plan ended for good.
  final String action;

  /// The fields an edit changes, or a summary of the item a delete removes.
  final Map<String, dynamic> before;

  /// Null for a delete.
  final Map<String, dynamic>? after;

  /// `waiting`, or `applied` while it can still be undone.
  final String status;
  final DateTime? createdAt;

  /// When a waiting request runs out, or an applied one can no longer be
  /// undone.
  final DateTime? expiresAt;

  /// `app` or `chat`: where the runner answered. Null while waiting, and for
  /// an answer from before the server kept it.
  final String? answeredIn;

  bool get isWaiting => status == 'waiting';
  bool get isApplied => status == 'applied';
  bool get isDelete => action == 'delete';

  /// A training plan ended for good. Nothing undoes it, so an applied one is
  /// never listed.
  bool get isEnd => action == 'end';

  /// As the server will list it once approved. Its new deadline is not known.
  ChangeRequest asApplied() => ChangeRequest(
        id: id,
        appName: appName,
        itemKind: itemKind,
        itemId: itemId,
        itemName: itemName,
        itemDate: itemDate,
        action: action,
        before: before,
        after: after,
        status: 'applied',
        createdAt: createdAt,
        answeredIn: 'app',
      );
}

/// Only a row with no id is left out, since nothing could answer it.
List<ChangeRequest> parseChangeRequests(Object? body) {
  if (body is! List) {
    throw const FormatException('list_change_requests: not a list');
  }
  String? text(Object? v) =>
      v is String && v.trim().isNotEmpty ? v.trim() : null;
  Map<String, dynamic>? fields(Object? v) =>
      v is Map ? {for (final e in v.entries) '${e.key}': e.value} : null;
  return [
    for (final row in body)
      if (row is Map)
        if (text(row['id']) case final id?)
          ChangeRequest(
            id: id,
            appName: text(row['app_name']),
            itemKind: text(row['item_kind']) ?? '',
            itemId: text(row['item_id']),
            itemName: text(row['item_name']),
            itemDate: parseIsoStrictValue(row['item_date'])?.toUtc(),
            action: text(row['action']) ?? '',
            before: fields(row['before']) ?? const {},
            after: fields(row['after']),
            status: text(row['status']) ?? '',
            createdAt: parseIsoStrictValue(row['created_at'])?.toUtc(),
            expiresAt: parseIsoStrictValue(row['expires_at'])?.toUtc(),
            answeredIn: text(row['answered_in']),
          ),
  ];
}

enum ChangeAnswer {
  applied('applied'),
  refused('refused'),

  /// The item changed after the app asked. Nothing was done.
  stale('stale'),
  expired('expired'),

  /// Also a request that was answered already.
  notFound('not_found');

  const ChangeAnswer(this.wire);
  final String wire;

  /// Throws on an answer this build does not know: what happened is then not
  /// known either, and must not be reported as any of these.
  static ChangeAnswer parse(Object? wire) => values.firstWhere(
        (v) => v.wire == wire,
        orElse: () =>
            throw FormatException('answer_change_request: unknown $wire'),
      );
}

enum ChangeUndo {
  undone('undone'),

  /// The item was edited since. Nothing was done.
  stale('stale'),
  expired('expired'),
  notFound('not_found');

  const ChangeUndo(this.wire);
  final String wire;

  /// Throws on an unknown answer, as [ChangeAnswer.parse] does.
  static ChangeUndo parse(Object? wire) => values.firstWhere(
        (v) => v.wire == wire,
        orElse: () =>
            throw FormatException('undo_change_request: unknown $wire'),
      );
}

/// A switch behind the call is off: the feature's own, or for a delete's answer
/// or undo, Recently deleted's.
class ChangeRequestsOff implements Exception {
  const ChangeRequestsOff();

  @override
  String toString() => 'ChangeRequestsOff';
}
