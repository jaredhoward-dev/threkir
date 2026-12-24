import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;

import 'deleted_items.dart' show DeletePromise;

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
    this.promise = DeletePromise.none,
  });

  final String id;
  final RunDeleteState state;

  /// Who asked. Null when nobody was signed in: whoever signs in next.
  final String? owner;

  /// When the request is given up on; for [RunDeleteState.done], when it was.
  final DateTime? until;
  final String? token;

  /// What the runner was told would happen to the run. Written down because
  /// the delete can go out long after they were asked.
  final DeletePromise promise;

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
  Map<String, RunDeleteRecord> read() =>
      {for (final e in _list().entries) e.key: _strongest(e.value)!};

  Map<String, List<RunDeleteRecord>> _list() {
    final out = <String, List<RunDeleteRecord>>{};
    if (!dir.existsSync()) return out;
    for (final entry in dir.listSync()) {
      if (entry is! File) continue;
      final record = _parse(entry.uri.pathSegments.last);
      if (record != null) (out[record.id] ??= []).add(record);
    }
    return out;
  }

  /// The records of [id]: one, unless a delete was asked for in the instant the
  /// other isolate was moving its record. Listed twice before there are said to
  /// be none, since a listing can pass over a file being renamed.
  List<RunDeleteRecord> _of(String id) => _list()[id] ?? _list()[id] ?? const [];

  static RunDeleteRecord? _strongest(List<RunDeleteRecord> records) {
    RunDeleteRecord? out;
    for (final r in records) {
      if (out == null || _rank(r) > _rank(out)) out = r;
    }
    return out;
  }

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

  /// The runner asks for [ids] to be deleted. A delete another account asked
  /// for, and that is still wanted, stays theirs: only they can have it done.
  ///
  /// Throws when it cannot be written down, with none of [ids] added.
  void ask(Iterable<String> ids, String? owner,
      {DeletePromise promise = DeletePromise.none}) {
    var found = _list();
    final missing = [for (final id in ids) if (found[id] == null) id];
    if (missing.isNotEmpty) found = {...found, ..._list()};
    final added = <RunDeleteRecord>[];
    try {
      for (final id in ids) {
        final next = RunDeleteRecord(
            id: id,
            state: RunDeleteState.asked,
            owner: owner,
            promise: promise);
        final now = _strongest(found[id] ?? const []);
        if (now == null) {
          dir.createSync(recursive: true);
          File(_path(next)).createSync();
          added.add(next);
        } else if (!now.wanted ||
            (now.state == RunDeleteState.asked &&
                (now.owner == null || now.owner == owner))) {
          _move(now, next);
        }
      }
    } on FileSystemException {
      added.forEach(_remove);
      rethrow;
    }
    if (added.isEmpty) return;
    // One that did have a record, missed by both listings: that one stands.
    final after = _list();
    for (final mine in added) {
      final others = [
        for (final r in after[mine.id] ?? const <RunDeleteRecord>[])
          if (_path(r) != _path(mine)) r,
      ];
      if (others.isEmpty) continue;
      _remove(mine);
      final other = _strongest(others)!;
      if (!other.wanted) _move(other, mine);
    }
  }

  /// [ids] have just reached the server, whatever their delete had done by
  /// then: one finished, or still on its way, is asked for again, and whoever
  /// was sending it no longer settles it.
  bool askAgain(Iterable<String> ids, String? owner) {
    final found = read();
    var any = false;
    for (final id in ids) {
      // Again for a request that ends between the read and the move.
      for (var now = found[id], i = 0;
          i < 3 &&
              (now?.state == RunDeleteState.done ||
                  now?.state == RunDeleteState.sent);
          now = _strongest(_of(id)), i++) {
        any = true;
        final next = RunDeleteRecord(
            id: id,
            state: RunDeleteState.asked,
            owner: now!.owner ?? owner,
            promise: now.promise);
        if (_move(now, next)) break;
      }
    }
    return any;
  }

  /// Take the delete of [id] to send as [user]. The token to settle it by, or
  /// null when it is not there to take: kept, done, out from the other isolate,
  /// or another account's.
  String? send(String id, String? user) {
    final now = _strongest(_of(id));
    if (now == null || !now.wanted) return null;
    if (now.owner != null && now.owner != user) return null;
    if (now.state == RunDeleteState.sent && live(now)) return null;
    final token = _random.nextInt(1 << 32).toRadixString(36);
    return _move(now, _sent(now, token)) ? token : null;
  }

  /// Before each step of a delete: whether it is still wanted, and if so a
  /// fresh [lease].
  bool renew(String id, String token) {
    final now = _strongest(_of(id));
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
    // Again when the runner taps Keep between the read and the move: the kept
    // run must hear that the request is over.
    for (var i = 0; i < 3; i++) {
      final all = _of(id);
      final now = _strongest(all);
      if (now == null || now.token != token) return false;
      if (now.state == RunDeleteState.kept) {
        if (release) all.forEach(_remove);
        return false;
      }
      if (now.state != RunDeleteState.sent) return false;
      if (!_move(now, _to(now, next))) continue;
      _removeOthers(all, now);
      return true;
    }
    return false;
  }

  void _removeOthers(List<RunDeleteRecord> all, RunDeleteRecord but) {
    for (final r in all) {
      if (_path(r) != _path(but)) _remove(r);
    }
  }

  /// [ids] turned out to be gone from the account already, or never to have
  /// had one, so their deletes are done. Those that were, for [owner]: a delete
  /// another account asked for is not this one's to call done, signed out
  /// included. The ids settled.
  Set<String> settle(Iterable<String> ids, String? owner) {
    final found = read();
    final out = <String>{};
    for (final id in ids) {
      final now = found[id] ?? _strongest(_of(id));
      if (now == null || !now.wanted) continue;
      if (now.owner != null && now.owner != owner) continue;
      if (_move(now, _to(now, RunDeleteState.done))) out.add(id);
    }
    return out;
  }

  /// [id] is deleted, whoever by, and must not come back from a file that is
  /// still here.
  void bury(String id) {
    final now = _strongest(_of(id));
    const done = RunDeleteState.done;
    if (now == null) {
      dir.createSync(recursive: true);
      File(_path(_to(RunDeleteRecord(id: id, state: done), done)))
          .createSync();
    } else if (now.state != RunDeleteState.kept) {
      _move(now, _to(now, done));
    }
  }

  /// [bury] for a whole account that is gone, in one listing: over a Keep as
  /// well, and naming no owner.
  void buryAll(Set<String> ids) {
    if (ids.isEmpty) return;
    dir.createSync(recursive: true);
    final found = _list();
    for (final id in ids) {
      const state = RunDeleteState.done;
      final done = _to(RunDeleteRecord(id: id, state: state), state);
      File(_path(done)).createSync();
      _removeOthers(found[id] ?? const [], done);
    }
  }

  /// The runner keeps [id]. False when it is deleted already.
  bool keep(String id) {
    // Until nothing but the Keep is left, for a request that starts or ends
    // between the read and the move.
    for (var i = 0; i < 5; i++) {
      final all = _of(id);
      final now = _strongest(all);
      if (now == null) return true;
      if (now.state == RunDeleteState.done) return false;
      if (now.state == RunDeleteState.kept) {
        if (all.length == 1) return true;
        _removeOthers(all, now);
      } else if (live(now)) {
        _move(
            now,
            RunDeleteRecord(
                id: id,
                state: RunDeleteState.kept,
                owner: now.owner,
                until: now.until,
                token: now.token));
      } else {
        all.forEach(_remove);
      }
    }
    return _strongest(_of(id))?.state == RunDeleteState.kept;
  }

  /// Drop every record of [id], whatever it says.
  void forget(String id) => _of(id).forEach(_remove);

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
      if (over) forget(r.id);
    }
  }

  RunDeleteRecord _sent(RunDeleteRecord from, String token) => RunDeleteRecord(
      id: from.id,
      state: RunDeleteState.sent,
      owner: from.owner,
      until: _now().add(lease),
      token: token,
      promise: from.promise);

  RunDeleteRecord _to(RunDeleteRecord from, RunDeleteState state) =>
      RunDeleteRecord(
          id: from.id,
          state: state,
          owner: from.owner,
          until: state == RunDeleteState.done ? _now() : null,
          promise: from.promise);

  bool _move(RunDeleteRecord from, RunDeleteRecord to) {
    if (_path(from) == _path(to)) return File(_path(from)).existsSync();
    try {
      File(_path(from)).renameSync(_path(to));
      return true;
    } on PathNotFoundException {
      return false;
    } on FileSystemException catch (e) {
      debugPrint('run delete log: ${from.state.name} not moved: $e');
      return false;
    }
  }

  bool _remove(RunDeleteRecord r) {
    try {
      File(_path(r)).deleteSync();
      return true;
    } on PathNotFoundException {
      return false;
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
        ?r.promise.wire,
      ].join('~')}';

  static String _escape(String s) =>
      Uri.encodeComponent(s).replaceAll('~', '%7E');

  static RunDeleteRecord? _parse(String name) {
    try {
      final parts = name.split('~');
      if (parts.length != 5 && parts.length != 6) return null;
      final promise = parts.length == 6
          ? DeletePromise.fromWire(parts[5])
          : DeletePromise.none;
      if (parts.length == 6 && promise == DeletePromise.none) return null;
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
        promise: promise,
      );
    } on FormatException {
      return null;
    }
  }
}
