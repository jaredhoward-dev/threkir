import 'package:uuid/uuid.dart';

/// Fixed UUID namespace for deriving an imported run's local `id` from its
/// stable `external_id`.
///
/// A re-import of an activity that already carries an `external_id` MUST map
/// to the same local id. `LocalRunStore.save` dedupes only by `id`, so a fresh
/// random id per import saved a re-import as a NEW local run (double-counting
/// locally) and then pushed the new id into the `(user_id, external_id)`
/// upsert — Postgres ran `UPDATE runs SET id = <new> WHERE (user_id,
/// external_id) = …`, rewriting the server row's primary key: orphaning the
/// original row, or throwing an uncaught FK violation that aborts the whole
/// batch and permanently wedges the sync queue (#361). Deriving the id
/// deterministically from `external_id` closes both: the local dedupe finds
/// the prior copy, and the upsert leaves the primary key untouched.
const _importedRunIdNamespace = '7b9c4d1e-2f3a-4b5c-8d6e-9f0a1b2c3d4e';

/// Deterministic v5 UUID from a run's stable `external_id`. Two imports of the
/// same activity produce identical ids, so both the local id-dedupe and the
/// server `(user_id, external_id)` upsert stay idempotent.
String stableRunIdFromExternalId(String externalId) =>
    const Uuid().v5(_importedRunIdNamespace, externalId);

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
