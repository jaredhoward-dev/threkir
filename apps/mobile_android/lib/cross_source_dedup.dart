/// Cross-source dedup at import time.
///
/// Persona-hunt Round 2 finding Intermediate #3: exact-match on
/// `external_id` works inside one source (round-1 fix for Strava
/// ZIP re-imports) but doesn't catch the same activity arriving via
/// two sources with different namespace prefixes. A Garmin run that
/// syncs to BOTH Strava AND Health Connect lands as two distinct
/// rows: `strava:<id>` and `healthconnect:<uuid>`. Weekly mileage
/// doubles for any affected day; the PB scanner sees the effort
/// twice; the heatmap shows the day twice as deep.
///
/// This helper is a pure fuzzy-match: a candidate import duplicates
/// an existing run when their start times agree within ±180 seconds
/// AND their distances agree within ±5% AND the two were under way at
/// the same moment ([isStoredCopy]). The window is wide enough
/// to absorb the small clock + GPS-distance variance you get
/// between platforms (Garmin recorded the start at second 0; Strava
/// ingested it 2 seconds later; Health Connect summarised it
/// 1 second after that). Two short laps can start that close, which is
/// what the third condition tells apart.

import 'package:core_models/core_models.dart';

import 'run_stats.dart' show haversineMetres;

/// Returns true when `candidate` looks like a re-import of one of the
/// `existing` runs from a different source, by the rule every importer shares
/// ([isStoredCopy]): about the same start and distance, and under way at the
/// same moment, so a short lap is not taken for the one before it. A run that
/// does not say how long it lasted is judged by start and distance alone.
///
/// Two mobile-specific guards stay on top of it: the
/// comparison is cross-source only (`r.source == candidate.source` is skipped
/// — same-source re-imports are guarded by the per-user `external_id` unique
/// index at the DB, the mobile equivalent of the web importers running their
/// exact `seen`/`composite` dedupe first), and a zero-distance existing run is
/// ignored so a trackless indoor summary can't false-match.
/// Sources that are AGGREGATORS, not providers: Health Connect and HealthKit
/// hold records written by many other apps, so two rows both tagged with one
/// of these can be the same physical run recorded by Garmin Connect and by
/// Samsung Health. They carry different record uuids, so the `external_id`
/// unique index that guards a same-source RE-import does not see them as the
/// same thing — skipping the comparison let both land and doubled the
/// runner's mileage, PRs and heatmap.
const Set<RunSource> kAggregatorSources = {
  RunSource.healthconnect,
  RunSource.healthkit,
};

/// [alsoDistanceMetres] is a second distance the candidate may match on, as
/// `isImportDuplicate` on web takes: an importer whose distance rule changed
/// passes the figure the old rule stored ([positionsMetres]).
bool isCrossSourceDuplicate(
  Run candidate,
  List<Run> existing, {
  double? alsoDistanceMetres,
}) {
  final distances = [
    candidate.distanceMetres,
    ?alsoDistanceMetres,
  ];
  for (final r in existing) {
    // Same-source pairs are normally left to the external_id index — except
    // for an aggregator, where "same source" says nothing about which app
    // actually recorded the run.
    if (r.source == candidate.source &&
        !kAggregatorSources.contains(candidate.source)) {
      continue;
    }
    for (final distance in distances) {
      if (isStoredCopy(
          (
            startedAt: candidate.startedAt,
            distanceMetres: distance,
            duration: candidate.duration,
          ),
          (
            startedAt: r.startedAt,
            distanceMetres: r.distanceMetres,
            duration: r.duration,
          ))) {
        return true;
      }
    }
  }
  return false;
}

/// [runs] with one copy of each run that one read of an aggregator returned
/// more than once, how many copies were left out, and the ids of the kept
/// runs that had one ([hadCopies]), so a result can count the runs that were
/// there twice and were in fact added.
///
/// [isCrossSourceDuplicate] compares a candidate with what the phone already
/// holds, and on a first Health Connect or HealthKit import it holds neither
/// copy: a run Garmin Connect and Strava both wrote there arrived as two
/// candidates and both were saved. The copy with a map is the one kept. When
/// neither has one yet, the copy whose route the store holds and has not
/// released ([routeWithheld]) is kept, since it is the one a later grant can
/// fill; otherwise the first. The kept copy takes the step count and the
/// average heart rate of the one left out when it has none of its own; the
/// caller's health-data consent check runs on what this returns, so a heart
/// rate taken here is dropped with the rest when consent is absent. Runs from any other source pass
/// through untouched, since their own ids already tell two of them apart.
///
/// Two rows are copies only when they are also under way at the same moment.
/// One app writes each repeat of a track session as its own row, and two
/// 400 m repeats start within the window and measure the same; nobody is on
/// two runs at once, so those are kept.
({List<Run> kept, int dropped, Set<String> hadCopies})
    withoutAggregatorCopies(
  List<Run> runs, {
  bool Function(Run run)? routeWithheld,
}) {
  final kept = <Run>[];
  final withCopies = <int>{};
  var dropped = 0;
  for (final run in runs) {
    final at = kept.indexWhere((k) => isAggregatorCopy(run, k));
    if (at < 0) {
      kept.add(run);
      continue;
    }
    dropped++;
    withCopies.add(at);
    final held = kept[at];
    final bool takeNew;
    if (held.track.isNotEmpty) {
      takeNew = false;
    } else if (run.track.isNotEmpty) {
      takeNew = true;
    } else {
      takeNew = routeWithheld != null &&
          routeWithheld(run) &&
          !routeWithheld(held);
    }
    kept[at] =
        takeNew ? _withSummaryFrom(run, held) : _withSummaryFrom(held, run);
  }
  return (
    kept: kept,
    dropped: dropped,
    hadCopies: {for (final at in withCopies) kept[at].id},
  );
}

/// Whether [a] and [b] are one run that two apps wrote to the same
/// aggregator: the same store, under way at the same moment, and the same
/// effort.
bool isAggregatorCopy(Run a, Run b) =>
    kAggregatorSources.contains(a.source) &&
    a.source == b.source &&
    _underWayTogether(a, b) &&
    isSameEffort(
        a.startedAt, a.distanceMetres, b.startedAt, b.distanceMetres);

/// What the copy kept takes from the one left out when it has none of its
/// own. The importers read both per time window, not per app, and two
/// copies' windows differ by a few seconds, so one can come back with a
/// figure the other lacks (a read that failed, a sample at the window's
/// edge).
const _takenFromCopy = [MetadataKeys.steps, MetadataKeys.avgBpm];

Run _withSummaryFrom(Run kept, Run leftOut) {
  final taken = {
    for (final key in _takenFromCopy)
      if (kept.metadata?[key] == null && leftOut.metadata?[key] != null)
        key: leftOut.metadata![key],
  };
  if (taken.isEmpty) return kept;
  return Run(
    id: kept.id,
    startedAt: kept.startedAt,
    duration: kept.duration,
    distanceMetres: kept.distanceMetres,
    track: kept.track,
    routeId: kept.routeId,
    source: kept.source,
    externalId: kept.externalId,
    metadata: {...?kept.metadata, ...taken},
    createdAt: kept.createdAt,
  );
}

bool _underWayTogether(Run a, Run b) =>
    _overlap(a.startedAt, a.duration, b.startedAt, b.duration);

bool _overlap(DateTime startA, Duration durationA, DateTime startB,
    Duration durationB) {
  final aFirst = startA.isBefore(startB);
  final firstStart = aFirst ? startA : startB;
  final firstDuration = aFirst ? durationA : durationB;
  final secondStart = aFirst ? startB : startA;
  return secondStart.isBefore(firstStart.add(firstDuration));
}

/// Whether [candidate] is [held] uploaded to the same provider a second time:
/// the same effort, under way at the same moment. Web's `isOtherUpload`.
bool isOtherUpload(TimedEffort candidate, TimedEffort held) =>
    _overlap(candidate.startedAt, candidate.duration, held.startedAt,
        held.duration) &&
    isSameEffort(candidate.startedAt, candidate.distanceMetres, held.startedAt,
        held.distanceMetres);

/// The starts, distances and durations already here, for an archive of
/// thousands of rows: [contains] looks only at the runs that start near the candidate.
///
/// Unlike [isCrossSourceDuplicate] it does not ask where a run came from. One
/// archive can hold the same run twice, uploaded by a watch and by a phone.
///
/// The same run has about the same start and distance and was under way at the
/// same moment: each repeat of a track session is its own activity, two 400 m
/// repeats start within the window and measure the same, and nobody is on two
/// runs at once. The two lists differ only when the run that started first has
/// no duration. From another provider ([isStoredCopy]) the start and distance
/// then decide; from the same one ([sameSource], [addFromSameSource]) it is
/// under way with nothing that starts after it.
class KnownEfforts {
  KnownEfforts(
    Iterable<TimedEffort> runs, {
    Iterable<TimedEffort> sameSource = const [],
  }) {
    runs.forEach(add);
    sameSource.forEach(addFromSameSource);
  }

  final _byWindow = <int, List<TimedEffort>>{};
  final _sameSourceByWindow = <int, List<TimedEffort>>{};

  static int _windowOf(DateTime at) =>
      at.millisecondsSinceEpoch ~/ kCrossSourceTimeWindow.inMilliseconds;

  void add(TimedEffort run) =>
      (_byWindow[_windowOf(run.startedAt)] ??= []).add(run);

  void addFromSameSource(TimedEffort run) =>
      (_sameSourceByWindow[_windowOf(run.startedAt)] ??= []).add(run);

  /// [duration] is how long the candidate lasted, zero when it does not say.
  bool contains(DateTime startedAt, double distanceMetres,
      {Duration duration = Duration.zero}) {
    final candidate = (
      startedAt: startedAt,
      distanceMetres: distanceMetres,
      duration: duration,
    );
    final at = _windowOf(startedAt);
    for (var w = at - 1; w <= at + 1; w++) {
      for (final r in _byWindow[w] ?? const <TimedEffort>[]) {
        if (isStoredCopy(candidate, r)) return true;
      }
      for (final r in _sameSourceByWindow[w] ?? const <TimedEffort>[]) {
        if (isOtherUpload(candidate, r)) return true;
      }
    }
    return false;
  }
}

/// The hop-sum of [track]'s raw positions, metres: what the Strava ZIP
/// importer stored as a run's distance before #1387, and what a Garmin TCX
/// import on web stored. An importer passes it to [isCrossSourceDuplicate] as
/// `alsoDistanceMetres`, so a run already stored under the old rule is still
/// the same run: on a city start the old and new figures differ by more than
/// the 5 % the guard allows. Mirrors `isImportDuplicate` in
/// `apps/web/src/lib/integrations/garmin_dedupe.ts`.
double positionsMetres(List<Waypoint> track) {
  var sum = 0.0;
  for (var i = 1; i < track.length; i++) {
    sum += haversineMetres(
        track[i - 1].lat, track[i - 1].lng, track[i].lat, track[i].lng);
  }
  return sum;
}
