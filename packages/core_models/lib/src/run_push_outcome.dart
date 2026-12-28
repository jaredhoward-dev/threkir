/// Why a run's cloud push cannot be retried.
///
/// decisions § 986 refused to build a terminal-error taxonomy while the
/// category had no reachable member; § 1009 measured the first one, and the
/// ten-day `runs_duration_s_max_check` (§ 2359) is the second: a server
/// refusal that no retry of the same payload can pass.
///
/// The reason is persisted by id in `LocalRunStore`'s `blocked_runs.json`
/// sidecar, so its `name` is an on-disk value: renaming a member orphans the
/// runs already parked under the old spelling, which then read as retryable
/// again.
enum RunPushBlockReason {
  /// The run's gzipped GPS trace is larger than the `runs` bucket will hold.
  /// The same waypoints gzip to the same bytes on every attempt, so the drain
  /// re-sends a payload the server has already refused, forever (§ 1009).
  trackTooLarge,

  /// The run lasts longer than the ten-day bound `runs_duration_s_max_check`
  /// holds (`kMaxRunDurationS`). Only an edit of its duration can land it.
  durationOutOfRange,

  /// The run was deleted from the account, on web or another device, while
  /// this phone still held an edit it had not sent (decisions § 3160), or the
  /// whole run (§ 3237). Sending it would bring a deleted run back, so the
  /// runner says whether to keep it or delete it here too.
  deletedElsewhere,

  /// The account has this run from another source, and the copy here holds
  /// something that row does not: a GPS trace, a name, notes, an edit
  /// (decisions § 3211). Sending it would count the run twice and dropping it
  /// would lose that, so the runner says.
  alreadyInAccount,

  /// The account skipped this import because another copy of the same activity
  /// is in Recently deleted. It goes up only once that copy is deleted for
  /// good or its time there runs out (decisions § 3389).
  otherCopyInTrash,
}

/// The per-run verdict of a batch push.
///
/// Two states, because the drain has exactly two behaviours: try again next
/// cycle, or stop trying. A run named by neither landed.
class RunPushOutcome {
  /// Runs whose push failed in a way a later attempt can succeed at — a lost
  /// connection, a 5xx, an expired token, a corrupt local file.
  final Set<String> retryable;

  /// Runs whose push can never succeed as they stand, mapped to why.
  final Map<String, RunPushBlockReason> blocked;

  /// The members of [retryable] the server refused over the row itself (a
  /// check, a key, its owner), mapped to what refused it. Sending the same row
  /// again straight away gets the same answer, so a caller waits longer before
  /// it does (`LocalRunStore.noteRefused`).
  final Map<String, String> refused;

  /// The members of [retryable] whose GPS trace did not upload, so the row was
  /// held back with it.
  final Set<String> trackFailed;

  /// The members of [retryable] a push ended without sending: rows not reached
  /// after `kMaxRefusalProbes`, or one waiting for another run that has the
  /// same external id.
  final Set<String> unsent;

  /// The members of [retryable] that were sent without an error and could not
  /// be found on the account afterwards.
  final Set<String> unconfirmed;

  /// What stopped the push: part-way, when the duplicate check before it had
  /// already found something to report, or because the connection was lost
  /// before any map uploaded. Every run it held is in [retryable].
  final Object? interruptedBy;

  /// The members of [retryable] that were never sent: imports the account could
  /// not be read to compare with (decisions § 3211). Nothing is wrong with the
  /// runs themselves.
  final Set<String> uncompared;

  /// Runs not sent because the server already holds the same activity under
  /// another id, mapped to that id. Only an imported run is ever reported here.
  final Map<String, String> alreadyStored;

  /// The members of [alreadyStored] whose copy here holds something the
  /// account's row does not. Such a copy is never dropped unasked.
  final Set<String> holdsMore;

  /// The members of [alreadyStored] whose trace here has heart rate, against a
  /// row that names no series. For `LocalRunStore.yieldToStored` to hand over.
  final Set<String> addsHeartRate;

  /// The members of [alreadyStored] the runner has deleted and can still
  /// restore: the account refuses them while they are in Recently deleted
  /// (decisions § 3237).
  final Set<String> inTrash;

  const RunPushOutcome({
    this.retryable = const <String>{},
    this.blocked = const <String, RunPushBlockReason>{},
    this.refused = const <String, String>{},
    this.trackFailed = const <String>{},
    this.unsent = const <String>{},
    this.unconfirmed = const <String>{},
    this.interruptedBy,
    this.uncompared = const <String>{},
    this.alreadyStored = const <String, String>{},
    this.holdsMore = const <String>{},
    this.addsHeartRate = const <String>{},
    this.inTrash = const <String>{},
  });

  /// [explained] drops [interruptedBy]: what it stopped is accounted for.
  RunPushOutcome copyWith({
    bool explained = false,
    Set<String>? retryable,
    Map<String, RunPushBlockReason>? blocked,
    Map<String, String>? refused,
    Set<String>? trackFailed,
    Set<String>? unsent,
    Set<String>? unconfirmed,
    Set<String>? uncompared,
    Map<String, String>? alreadyStored,
    Set<String>? holdsMore,
    Set<String>? addsHeartRate,
    Set<String>? inTrash,
  }) =>
      RunPushOutcome(
        retryable: retryable ?? this.retryable,
        blocked: blocked ?? this.blocked,
        refused: refused ?? this.refused,
        trackFailed: trackFailed ?? this.trackFailed,
        unsent: unsent ?? this.unsent,
        unconfirmed: unconfirmed ?? this.unconfirmed,
        interruptedBy: explained ? null : interruptedBy,
        uncompared: uncompared ?? this.uncompared,
        alreadyStored: alreadyStored ?? this.alreadyStored,
        holdsMore: holdsMore ?? this.holdsMore,
        addsHeartRate: addsHeartRate ?? this.addsHeartRate,
        inTrash: inTrash ?? this.inTrash,
      );

  /// Every run that did NOT land, whichever way it failed. The set a caller
  /// subtracts from the batch before marking the rest synced.
  Set<String> get failedIds => <String>{...retryable, ...blocked.keys};

  int get failedCount => retryable.length + blocked.length;

  bool get isEmpty => retryable.isEmpty && blocked.isEmpty;

  @override
  String toString() =>
      'RunPushOutcome(retryable: ${retryable.length}, blocked: $blocked)';
}
