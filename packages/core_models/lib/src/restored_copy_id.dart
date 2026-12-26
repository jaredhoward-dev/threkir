import 'package:uuid/uuid.dart';

/// Fixed namespace for the ids of rows copied from another account's backup.
const _copyNamespace = 'c1f0f7c2-5d0f-5b0e-9a55-3a6f6f2f7d41';

/// The id a row from another account's backup gets in this one.
///
/// Its own id still belongs to that account, and the database refuses a second
/// row under it. Derived from the destination and the original rather than
/// drawn at random, so restoring the same file twice lands on the same copies.
/// The same id web gives (`lib/backup/copy_id.ts`).
String restoredCopyId(String userId, String originalId) =>
    const Uuid().v5(_copyNamespace, '$userId/$originalId');
