import 'package:core_models/core_models.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _byId = KeysetKey('id', ascending: true, nullsFirst: false);

/// Every row [query] selects, newest-modified first, or a throw when any page
/// fails: PostgREST cuts an unpaged read at its row cap without saying so. The
/// select has to name `id` and `last_modified_at`.
///
/// Walked by `id`, which never changes: a row edited while a walk by
/// `last_modified_at` runs moves ahead of the cursor and is missed (decisions
/// § NUM-PAGES). The stamps are compared as the server's strings, whose order
/// is theirs. Mirrors web's `readWholeListNewestFirst`.
Future<List<Map<String, dynamic>>> readWholeListNewestFirst(
  PostgrestFilterBuilder<PostgrestList> Function() query, {
  int pageSize = kKeysetWalkPageSize,
}) async {
  final rows = await walkKeyset(const [_byId], (after, limit) async {
    var q = query();
    if (after != null) q = q.or(after);
    return await q
        .order(_byId.column,
            ascending: _byId.ascending, nullsFirst: _byId.nullsFirst)
        .limit(limit)
        .timeout(const Duration(seconds: 15));
  }, pageSize: pageSize);
  String changed(Map<String, dynamic> row) => row['last_modified_at'] as String;
  return rows..sort((a, b) => changed(b).compareTo(changed(a)));
}
