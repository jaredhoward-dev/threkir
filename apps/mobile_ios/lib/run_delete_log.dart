import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;

/// Where a run the runner asked to delete has got to. A run with no record is
/// an ordinary run.
enum RunDeleteState {
  /// Wanted, and no request out. The copy here stays until the server has
  /// answered, and the run is not uploaded.
  asked,

  /// A request is out, by the holder of [RunDeleteRecord.token], who is taken
  /// to have died with it at [RunDeleteRecord.until].
  sent,

  /// The runner chose to keep the run while that request was out. The copy
  /// stays, and waits for the request to end, or for [RunDeleteRecord.until],
  /// before it is uploaded: sent first, the late delete would take it.
  kept,

  /// Deleted. A store still holding a copy drops it, and never uploads it.
  done,
}

class RunDeleteRecord {
  const RunDeleteRecord({
    required this.id,
    required this.state,
    this.owner,
    this.until,
    this.token,
  });

  final String id;
  final RunDeleteState state;

  /// Who asked. Null when nobody was signed in: whoever signs in next.
  final String? owner;

  /// When the request is given up on; for [RunDeleteState.done], when it was.
  final DateTime? until;
  final String? token;

  bool get wanted =>
      state == RunDeleteState.asked || state == RunDeleteState.sent;
}

/// The one record of the deletes made on this phone, on disk, for the app and
/// its background task alike: two isolates, each with its own `LocalRunStore`
/// over this directory (decisions § 3160).
///
/// One empty file per run whose NAME is the record, so moving a run to its next
/// state is a rename. A rename fails when the file is no longer there under the
/// name it was read by, so of two isolates that both act on one state exactly
/// one succeeds, and the other reads again. That is why this is not a JSON
/// sidecar: a read, change and write of a shared file has no such answer, and
/// no file lock separates two isolates of one process (§ 829).
///
/// ```text
/// (none) --ask--> asked --send--> sent --finish--> done --(30 days)--> (none)
///                   ^ |             | |
///                   | +--keep-->    | +--keep--> kept --request over--> (none)
///                   |   (none)      |              or its time is up
///                   +-----fail------+
/// ```
///
/// Synchronous throughout: names only, never contents.
class RunDeleteLog {
  RunDeleteLog(this.dir, this._now);

  final Directory dir;
  final DateTime Function() _now;

  /// How long one request may be out before it is taken for dead. Renewed at
  /// each step of a delete ([renew]).
  static const Duration lease = Duration(minutes: 2);

  /// How long a finished delete is remembered, for a store that has been
  /// asleep since before it.
  static const Duration remembered = Duration(days: 30);

  static final Random _random = Random();

  /// Every record, the strongest where a run has two.
  Map<String, RunDeleteRecord> read() {
    final out = <String, RunDeleteRecord>{};
    if (!dir.existsSync()) return out;
    for (final entry in dir.listSync()) {
      if (entry is! File) continue;
      final record = _parse(entry.uri.pathSegments.last);
      if (record == null) continue;
      final other = out[record.id];
      if (other == null || _rank(record) > _rank(other)) {
        out[record.id] = record;
      }
    }
    return out;
  }

  /// The record of [id]. Asked for twice before it is called absent: a listing
  /// can pass over a file the other isolate is renaming at that moment.
  RunDeleteRecord? _find(String id) => read()[id] ?? read()[id];

  /// A run kept outranks everything: when in doubt it stays.
  static int _rank(RunDeleteRecord r) => switch (r.state) {
        RunDeleteState.kept => 3,
        RunDeleteState.sent => 2,
        RunDeleteState.asked => 1,
        RunDeleteState.done => 0,
      };

  /// Whether the request behind [r] may still be out. A time further off than
  /// a lease was written by a clock that has since been put back.
  bool live(RunDeleteRecord r) {
    final until = r.until;
    if (until == null) return false;
    final left = until.difference(_now());
    return left > Duration.zero && left <= lease;
  }

  /// The runner asks for [ids] to be deleted.
  void ask(Iterable<String> ids, String? owner) {
    final all = read();
    for (final id in ids) {
      final next =
          RunDeleteRecord(id: id, state: RunDeleteState.asked, owner: owner);
      final now = all[id];
      if (now == null) {
        dir.createSync(recursive: true);
        File(_path(next)).createSync();
      } else if (now.state != RunDeleteState.sent &&
          !(now.state == RunDeleteState.asked && now.owner == owner)) {
        _move(now, next);
      }
    }
  }

  /// Take the delete of [id] to send. The token to settle it by, or null when
  /// it is not there to take: kept, done, or out from the other isolate.
  String? send(String id) {
    final now = _find(id);
    if (now == null || !now.wanted) return null;
    if (now.state == RunDeleteState.sent && live(now)) return null;
    final token = _random.nextInt(1 << 32).toRadixString(36);
    return _move(now, _sent(now, token)) ? token : null;
  }

  /// Before each step of a delete: whether it is still wanted, and if so a
  /// fresh [lease].
  bool renew(String id, String token) {
    final now = _find(id);
    return now != null &&
        now.state == RunDeleteState.sent &&
        now.token == token &&
        _move(now, _sent(now, token));
  }

  /// The server has deleted [id]. False when the runner kept it meanwhile.
  bool finish(String id, String token) => _over(id, token, RunDeleteState.done);

  /// The request for [id] did not delete it. [answered] says the server
  /// refused; without an answer it may still be on its way, so a kept run
  /// waits out the lease.
  void fail(String id, String token, {required bool answered}) =>
      _over(id, token, RunDeleteState.asked, release: answered);

  bool _over(String id, String token, RunDeleteState next,
      {bool release = true}) {
    final now = _find(id);
    if (now == null || now.token != token) return false;
    if (now.state == RunDeleteState.kept) {
      if (release) _remove(now);
      return false;
    }
    return now.state == RunDeleteState.sent && _move(now, _to(now, next));
  }

  /// [id] turned out to be gone from the account already, so its delete is
  /// done. False when nobody was asking any more.
  bool settle(String id) {
    final now = _find(id);
    return now != null &&
        now.wanted &&
        _move(now, _to(now, RunDeleteState.done));
  }

  /// [id] is deleted, whoever by, and must not come back from a file that is
  /// still here.
  void bury(String id) {
    final now = _find(id);
    const done = RunDeleteState.done;
    if (now == null) {
      dir.createSync(recursive: true);
      File(_path(_to(RunDeleteRecord(id: id, state: done), done)))
          .createSync();
    } else if (now.state != RunDeleteState.kept) {
      _move(now, _to(now, done));
    }
  }

  /// The runner keeps [id]. False when it is deleted already.
  bool keep(String id) {
    // Twice, for a request that starts or ends between the read and the move.
    for (var i = 0; i < 3; i++) {
      final now = _find(id);
      if (now == null || now.state == RunDeleteState.kept) return true;
      if (now.state == RunDeleteState.done) return false;
      final moved = live(now)
          ? _move(
              now,
              RunDeleteRecord(
                  id: id,
                  state: RunDeleteState.kept,
                  owner: now.owner,
                  until: now.until,
                  token: now.token))
          : _remove(now);
      if (moved) return true;
    }
    return false;
  }

  /// Drop the record of [id], whatever it says.
  void forget(String id) {
    final now = _find(id);
    if (now != null) _remove(now);
  }

  /// Drop what has served its time: a kept run whose request is over, a
  /// finished delete past [remembered] that [hasFile] has no file for.
  void sweep(bool Function(String id) hasFile) {
    for (final r in read().values) {
      final over = switch (r.state) {
        RunDeleteState.kept => !live(r),
        RunDeleteState.done => !hasFile(r.id) &&
            _now().difference(r.until ?? _now()) > remembered,
        _ => false,
      };
      if (over) _remove(r);
    }
  }

  RunDeleteRecord _sent(RunDeleteRecord from, String token) => RunDeleteRecord(
      id: from.id,
      state: RunDeleteState.sent,
      owner: from.owner,
      until: _now().add(lease),
      token: token);

  RunDeleteRecord _to(RunDeleteRecord from, RunDeleteState state) =>
      RunDeleteRecord(
          id: from.id,
          state: state,
          owner: from.owner,
          until: state == RunDeleteState.done ? _now() : null);

  bool _move(RunDeleteRecord from, RunDeleteRecord to) {
    if (_path(from) == _path(to)) return File(_path(from)).existsSync();
    try {
      File(_path(from)).renameSync(_path(to));
      return true;
    } on FileSystemException catch (e) {
      debugPrint('run delete log: ${from.state.name} not moved: $e');
      return false;
    }
  }

  bool _remove(RunDeleteRecord r) {
    try {
      File(_path(r)).deleteSync();
      return true;
    } on FileSystemException catch (e) {
      debugPrint('run delete log: ${r.state.name} not removed: $e');
      return false;
    }
  }

  String _path(RunDeleteRecord r) => '${dir.path}/${[
        _escape(r.id),
        r.state.name,
        _escape(r.owner ?? ''),
        '${r.until?.millisecondsSinceEpoch ?? ''}',
        r.token ?? '',
      ].join('~')}';

  static String _escape(String s) =>
      Uri.encodeComponent(s).replaceAll('~', '%7E');

  static RunDeleteRecord? _parse(String name) {
    try {
      final parts = name.split('~');
      if (parts.length != 5) return null;
      final state = RunDeleteState.values.asNameMap()[parts[1]];
      if (state == null) return null;
      final until = int.tryParse(parts[3]);
      return RunDeleteRecord(
        id: Uri.decodeComponent(parts[0]),
        state: state,
        owner: parts[2].isEmpty ? null : Uri.decodeComponent(parts[2]),
        until: until == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
        token: parts[4].isEmpty ? null : parts[4],
      );
    } on FormatException {
      return null;
    }
  }
}
