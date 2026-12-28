/// What the `strava-import` Edge Function says about a backfill, and how
/// much of it a client may believe.
///
/// The function walks Strava's activity pages until it reaches the end of
/// the lookback window — or until Strava throttles us (429/503), an
/// upstream call fails, the transport drops, a page comes back malformed,
/// or the 20-page safety cap trips. Five of those seven exits leave
/// activities in the window unfetched. [StravaSyncResult.complete]
/// separates them from a finished walk; [StravaSyncResult.rateLimited]
/// names the one cause the runner can act on (wait, for
/// [StravaSyncResult.retryAfterS] when Strava's headers said how long) rather
/// than merely retry.
///
/// This matters more than a missing count. The window is measured from the
/// moment of the call, so the activities a truncated sync skipped stay
/// reachable by a later sync ONLY until they age past `lookbackDays`. A
/// sync that reports "complete" when it is not is therefore a data loss on
/// a fuse as long as the window: it is the report, not the truncation, that
/// stops the runner from syncing again.
///
/// [StravaSyncResult.resumable] is what makes "sync again" an instruction
/// that can succeed. The function stores the window still to walk on
/// `integrations.sync_cursor`, so a re-sync continues from the frontier
/// instead of re-walking the same pages and stopping at the same cap. A
/// truncation that got nowhere — throttled on the first page — records
/// nothing and says so, because "carry on from where we stopped" would be a
/// claim about a point that does not exist.
///
/// Hence the fail-closed direction — anything this parser cannot read as an
/// explicit `true` is reported as partial.
///
/// TS↔Dart parity pair with `apps/web/src/lib/integrations/strava_sync_result.ts`.
/// Lives in the SHARED core_models package rather than under
/// `apps/mobile_android/lib/` because `api_client` consumes it, so it needs
/// no iOS-twin mirror — same placement as `profile_query.dart`.
///
/// The count/text primitives come from `import_completeness.dart` rather
/// than living here: a sync IS an import, and one home for that rule is what
/// stops the two parsers reading the same malformed body differently.
library;

import 'dart:math' show min;

import 'import_completeness.dart';

class StravaSyncResult {
  const StravaSyncResult({
    required this.imported,
    required this.skipped,
    required this.failed,
    required this.rateLimited,
    required this.complete,
    required this.resumable,
    this.trashed = 0,
    this.retryAfterS,
    this.tracksOwed = 0,
    this.athleteId,
    this.error,
  });

  final int imported;

  /// Already here. Never includes [trashed].
  final int skipped;

  /// In Recently deleted, so not added. 0 from a function that predates the
  /// count, which leaves such runs in [skipped].
  final int trashed;
  final int failed;

  /// Strava throttled us mid-walk. Implies [complete] is false.
  final bool rateLimited;

  /// Seconds until Strava takes requests again, or null when the function
  /// could not tell or predates the field.
  final int? retryAfterS;

  /// The lookback window was walked to its end. Only an explicit `true`
  /// from the function earns this.
  final bool complete;

  /// A re-sync continues from where this walk stopped rather than starting
  /// the window again. Never true alongside [complete] — a finished window
  /// leaves nothing to resume.
  final bool resumable;

  /// Runs this walk or an earlier one imported without their GPS track,
  /// because Strava throttled the request for it; a later sync fetches them.
  final int tracksOwed;

  /// Present on the `connect` response only.
  final String? athleteId;

  /// An error the function embedded in an otherwise-2xx body. Forces
  /// [complete] false — a body that reports a failure is not evidence that
  /// a window was walked.
  final String? error;
}

/// Grade the function's response. Never throws: an unrecognised shape — null,
/// a list, a string, a body from a deployment that predates `complete` —
/// yields zeroed counts and `complete: false`, which every caller renders as
/// "sync again to finish".
StravaSyncResult stravaSyncResultFromResponse(Object? data) {
  if (data is! Map) {
    return const StravaSyncResult(
      imported: 0,
      skipped: 0,
      failed: 0,
      rateLimited: false,
      complete: false,
      resumable: false,
    );
  }
  final error = importResponseText(data['error']);
  final complete = error == null && data['complete'] == true;
  final skipped = importResponseCount(data['skipped']);
  final trashed = min(importResponseCount(data['skipped_deleted']), skipped);
  return StravaSyncResult(
    imported: importResponseCount(data['imported']),
    skipped: skipped - trashed,
    trashed: trashed,
    failed: importResponseCount(data['failed']),
    rateLimited: data['rate_limited'] == true,
    retryAfterS: data['rate_limited'] == true
        ? stravaRetryAfterS(data['retry_after_s'])
        : null,
    complete: complete,
    resumable: !complete && data['resumable'] == true,
    tracksOwed: importResponseCount(data['tracks_owed']),
    athleteId: importResponseText(data['athlete_id']),
    error: error,
  );
}

/// The `retry_after_s` a throttled Strava answer carries. Strava's longest
/// limit resets at midnight UTC, so more than a day is not a wait it can mean.
int? stravaRetryAfterS(Object? value) {
  final s = importResponseCount(value);
  return s > 0 && s <= 86400 ? s : null;
}

enum StravaRetryUnit { minutes, hours, unknown }

/// The wait as a sentence says it: whole minutes up to an hour, then whole
/// hours, rounded up so nobody is sent back early.
/// [StravaRetryUnit.unknown] names no figure and carries an [n] of 0.
({StravaRetryUnit unit, int n}) stravaRetryWait(int? retryAfterS) {
  if (retryAfterS == null) return (unit: StravaRetryUnit.unknown, n: 0);
  return retryAfterS <= 3600
      ? (unit: StravaRetryUnit.minutes, n: (retryAfterS / 60).ceil())
      : (unit: StravaRetryUnit.hours, n: (retryAfterS / 3600).ceil());
}

/// How far back a sync may ask the function to walk, in days. The function
/// refuses anything above [kStravaLookbackMaxDays] outright (400
/// `invalid_lookback_days`), so this list and that bound are one contract
/// across three rails — the two clients and the Edge Function.
///
/// The default stays at 90 deliberately. Strava's per-user budget is 100
/// requests / 15 minutes and the walk spends one per 50 activities, so
/// raising the default would make every routine sync several times heavier
/// for the sake of history the runner already has. Widening is an explicit
/// act, taken once, to recover from a truncation left too long.
const int kStravaLookbackDefaultDays = 90;
const int kStravaLookbackMaxDays = 365;
const List<int> kStravaLookbackOptions = [90, 180, 365];

/// Whether a widened window can still reach the runs they are after. Older
/// than the maximum and no sync can fetch them — the Strava bulk export is
/// the only path, which is why both surfaces say so rather than offering a
/// window that will come back empty.
bool isStravaLookbackReachable(int days) =>
    days > 0 && days <= kStravaLookbackMaxDays;

/// Why a `strava-import` call failed, in the terms the Settings screen words
/// differently. The function answers a stable code (`connect` from
/// `strava-import/connect_errors.ts`; `sync` adds `refresh_failed`, Strava
/// refusing the stored grant, which only connecting again repairs, and
/// `strava_unavailable`, Strava not answering for now, which waiting does) and a
/// client never renders it: an unknown or absent code is
/// [StravaConnectError.generic], which the screen reads through
/// `friendlyError` so a dropped connection still says "you're offline". TS
/// twin: `stravaConnectError` in `strava_sync_result.ts`.
enum StravaConnectError {
  notConfigured,
  missingScope,
  alreadyLinked,
  codeRejected,
  signedOut,
  reconnect,
  unavailable,
  generic,
}

StravaConnectError stravaConnectError(String? code) {
  switch (code) {
    case 'strava_not_configured':
    case 'invalid_redirect_uri':
      return StravaConnectError.notConfigured;
    case 'missing_scope':
      return StravaConnectError.missingScope;
    case 'strava_already_linked':
      return StravaConnectError.alreadyLinked;
    case 'strava_token_exchange_failed':
    case 'invalid_code':
      return StravaConnectError.codeRejected;
    case 'unauthorized':
      return StravaConnectError.signedOut;
    case 'refresh_failed':
      return StravaConnectError.reconnect;
    case 'strava_unavailable':
      return StravaConnectError.unavailable;
    default:
      return StravaConnectError.generic;
  }
}

/// A `connect` the function refused with a code. [cause] is the transport's
/// exception, kept for the log.
class StravaConnectFailure implements Exception {
  const StravaConnectFailure(this.reason, {this.code, this.cause});

  final StravaConnectError reason;
  final String? code;
  final Object? cause;

  @override
  String toString() => 'StravaConnectFailure(${reason.name}, $code, $cause)';
}
