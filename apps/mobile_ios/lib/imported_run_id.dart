import 'package:core_models/core_models.dart';
import 'package:uuid/uuid.dart';

export 'package:core_models/core_models.dart' show restoredCopyId;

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
///
/// The same for every account, and the database takes an id only once, so it is
/// only for a run read signed out; see [importedRunId].
String stableRunIdFromExternalId(String externalId) =>
    const Uuid().v5(_importedRunIdNamespace, externalId);

/// The id an activity imported by [userId] is saved under: the account's own,
/// so two accounts can each hold the activity. Signed out it is the shared one
/// until an account takes the run up (`takeUpImports`, decisions § 3398).
String importedRunId(String? userId, String externalId) =>
    userId == null || userId.isEmpty
        ? stableRunIdFromExternalId(externalId)
        : restoredCopyId(userId, externalId);

/// The account changed while an import was being read, whose runs carry the
/// first one's ids. Saved for the second they would take those ids, and the
/// first could never import them (decisions § 3415).
class ImportAccountChanged implements Exception {
  const ImportAccountChanged();

  @override
  String toString() => 'the account changed during the import';
}

/// Whether [run] is an import still under the id every account would give it.
bool hasSharedImportId(Run run) {
  final externalId = run.externalId;
  return externalId != null &&
      externalId.isNotEmpty &&
      runIsImport(run) &&
      run.id == stableRunIdFromExternalId(externalId);
}
