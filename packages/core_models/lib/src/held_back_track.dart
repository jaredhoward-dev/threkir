import 'metadata_keys.dart';
import 'run.dart';

/// [run] as anything outside this phone may have it: without its track when
/// the phone holds that back ([MetadataKeys.trackHeldBack], decisions § 3626),
/// otherwise [run] itself.
///
/// Whatever sends, shares, exports or saves a run's line reads it from here,
/// so a track held back is treated as no track at all. Only what is drawn on
/// this phone for the runner reads [Run.track] directly.
Run runLeavingPhone(Run run) {
  if (run.track.isEmpty ||
      run.metadata?[MetadataKeys.trackHeldBack] != true) {
    return run;
  }
  return Run(
    id: run.id,
    startedAt: run.startedAt,
    duration: run.duration,
    distanceMetres: run.distanceMetres,
    routeId: run.routeId,
    source: run.source,
    externalId: run.externalId,
    metadata: run.metadata,
    createdAt: run.createdAt,
  );
}
