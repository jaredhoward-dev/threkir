import 'dart:async' show TimeoutException;
import 'dart:io' show HttpException, SocketException;

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// Hard cap on `await`s that hit Supabase / an Edge Function. When the
/// backend is unreachable, supabase-dart's HTTP calls don't resolve on
/// their own for minutes — the timeout converts that into a visible
/// error state the user can retry.
const kBackendLoadTimeout = Duration(seconds: 15);

/// How long a page's list waits for a count or a viewer's answer that only
/// decorates its rows. It has to be shorter than [kBackendLoadTimeout], or
/// the page's own timer fires first and the rows that did arrive are lost
/// with the one that stalled (decisions § 3625).
const kBackendSideReadTimeout = Duration(seconds: 8);

/// Whether a write that failed with [error] may still have reached the server:
/// no answer in time, or a connection lost part-way. One that was never made
/// (no network, no such host) sent nothing. An answer from the database, a
/// refusal included, is not a doubt; one from a gateway that gave up on it is
/// (decisions § 3456).
bool writeMayHaveLanded(Object error) {
  if (error is TimeoutException) return true;
  if (error is PostgrestException) {
    return const {'502', '503', '504'}.contains(error.code);
  }
  final text = error.toString().toLowerCase();
  if (error is! SocketException &&
      error is! HttpException &&
      !text.startsWith('clientexception')) {
    return false;
  }
  return !const [
    'failed host lookup',
    'no address associated with hostname',
    'network is unreachable',
    'no route to host',
    'connection refused',
    'handshake',
  ].any(text.contains);
}

/// How long sharing, exporting or saving a run's line waits to hear whether
/// the account's copy of the run has changed. No answer is not a change, so
/// past it the runner's own line goes ahead, as it does offline.
const kRunRecheckWait = Duration(seconds: 3);

/// How long a save that has already landed on the phone waits for its sync
/// before confirming. Past it the confirmation says the save is on the phone
/// and will sync, and the drain carries on behind it.
const kLocalSaveSyncWait = Duration(seconds: 5);

/// How long Start session waits to hear whether the routine has an unfinished
/// session this phone has not fetched. A working connection answers in well
/// under a second. Past two the tap reads as ignored, and what a missed answer
/// costs is a second unfinished session, not a set, so the start goes ahead
/// (decisions § 3390).
const kUnfinishedSessionWait = Duration(seconds: 2);
