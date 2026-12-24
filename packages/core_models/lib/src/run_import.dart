import 'metadata_keys.dart';
import 'run.dart';
import 'run_source.dart';

const Set<RunSource> _importSources = {
  RunSource.strava,
  RunSource.garmin,
  RunSource.healthkit,
  RunSource.healthconnect,
  RunSource.parkrun,
  RunSource.race,
};

/// Whether [run] was brought in from somewhere else rather than recorded here:
/// another service's, one read from a file, or one a backup brought back. The
/// same rule as the database's `private.run_is_import`.
bool runIsImport(Run run) =>
    _importSources.contains(run.source) ||
    (run.metadata?.containsKey(MetadataKeys.importedFrom) ?? false) ||
    (run.metadata?.containsKey(MetadataKeys.restoredAt) ?? false);
