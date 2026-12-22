// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';

import '../lib/run_delete_log.dart';

/// The app and its background task are two isolates over one directory. These
/// run the log in two real ones at once, over the same runs, and check that one
/// of them wins each: a state change that is not atomic (look, then write) lets
/// both. Bounded by rounds, never by time.
const _rounds = 40;
const _runs = 40;

typedef _Job = ({String dir, String act, SendPort reply});

RunDeleteLog _log(String dir) =>
    RunDeleteLog(Directory(dir), () => DateTime.utc(2026, 12, 22));

List<String> get _ids => [for (var i = 0; i < _runs; i++) 'r$i'];

/// Does each job it is sent, answering with the ids it won and its tokens.
void _worker(SendPort ready) {
  final jobs = ReceivePort();
  ready.send(jobs.sendPort);
  jobs.listen((message) {
    if (message is! _Job) return jobs.close();
    final log = _log(message.dir);
    final won = <String, String>{};
    for (final id in _ids) {
      switch (message.act) {
        case 'send':
          if (log.send(id, null) case final token?) won[id] = token;
        case 'keep':
          if (log.keep(id)) won[id] = '';
        case 'send and finish':
          final token = log.send(id, null);
          if (token == null) break;
          if (!log.renew(id, token)) {
            log.fail(id, token, answered: true);
          } else if (log.finish(id, token)) {
            won[id] = token;
          }
        case 'ask':
          log.ask([id], null);
      }
    }
    message.reply.send(won);
  });
}

void main() {
  late Directory root;
  late List<SendPort> isolates;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('run_delete_log_isolates_');
    isolates = [];
    for (var i = 0; i < 2; i++) {
      final ready = ReceivePort();
      await Isolate.spawn(_worker, ready.sendPort);
      isolates.add(await ready.first as SendPort);
    }
  });
  tearDown(() {
    for (final i in isolates) {
      i.send(null);
    }
    root.deleteSync(recursive: true);
  });

  /// Both at once over one directory; what each won.
  Future<List<Map<String, String>>> race(
      String dir, String one, String two) async {
    final replies = [ReceivePort(), ReceivePort()];
    final acts = [one, two];
    for (var i = 0; i < 2; i++) {
      isolates[i].send((dir: dir, act: acts[i], reply: replies[i].sendPort));
    }
    return [
      for (final r in replies) (await r.first as Map).cast<String, String>(),
    ];
  }

  test('one delete is sent by one of them', () async {
    for (var round = 0; round < _rounds; round++) {
      final dir = '${root.path}/$round';
      _log(dir).ask(_ids, null);
      final [a, b] = await race(dir, 'send', 'send');
      expect(a.keys.toSet().intersection(b.keys.toSet()), isEmpty,
          reason: 'sent by both, round $round');
      expect({...a.keys, ...b.keys}, _ids.toSet());
      final after = _log(dir).read();
      for (final won in [...a.entries, ...b.entries]) {
        expect(after[won.key]!.token, won.value);
      }
    }
  });

  test('a run is kept or deleted, never both, and leaves no second record',
      () async {
    for (var round = 0; round < _rounds; round++) {
      final dir = '${root.path}/$round';
      _log(dir).ask(_ids, null);
      final [kept, deleted] = await race(dir, 'keep', 'send and finish');
      expect(kept.keys.toSet().intersection(deleted.keys.toSet()), isEmpty,
          reason: 'kept and deleted, round $round');
      expect({...kept.keys, ...deleted.keys}, _ids.toSet());
      expect(_log(dir).read().keys.toSet(), deleted.keys.toSet());
      expect(Directory(dir).listSync(), hasLength(deleted.length));
    }
  });

  test('asked for again while it is being sent: still one record', () async {
    for (var round = 0; round < _rounds; round++) {
      final dir = '${root.path}/$round';
      _log(dir).ask(_ids, null);
      await race(dir, 'ask', 'send');
      expect(Directory(dir).listSync(), hasLength(_runs));
    }
  });
}
