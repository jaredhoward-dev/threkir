import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/saved_copy_refresher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late StreamController<List<ConnectivityResult>> connectivity;
  final original = SavedCopyRefresher.connectivity;
  setUp(() {
    connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    SavedCopyRefresher.connectivity = () => connectivity.stream;
  });
  tearDown(() async {
    SavedCopyRefresher.connectivity = original;
    await connectivity.close();
  });

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('reads once per return from no network, not on the baseline', () async {
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 0);
    connectivity.add([ConnectivityResult.none]);
    await flush();
    connectivity.add([ConnectivityResult.mobile]);
    await flush();
    connectivity.add([ConnectivityResult.wifi, ConnectivityResult.mobile]);
    await flush();
    expect(reads, 1);
    r.dispose();
  });

  test('a trigger while a read is out is dropped', () async {
    var reads = 0;
    final gate = Completer<void>();
    final r = SavedCopyRefresher(() async {
      reads++;
      await gate.future;
    })..start();
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 1);
    gate.complete();
    await flush();
    r.dispose();
  });

  test('a failing read or a failing stream leaves it listening', () async {
    var reads = 0;
    final r = SavedCopyRefresher(() async {
      reads++;
      throw StateError('down');
    })..start();
    connectivity.addError(StateError('plugin'));
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 2);
    r.dispose();
  });

  test('a connectivity source that throws does not break start', () {
    SavedCopyRefresher.connectivity = () => throw StateError('no plugin');
    final r = SavedCopyRefresher(() async {});
    expect(r.start, returnsNormally);
    r.dispose();
  });

  test('dispose cancels the subscription and stops reads', () async {
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    expect(connectivity.hasListener, isTrue);
    r.dispose();
    expect(connectivity.hasListener, isFalse);
    r.start();
    expect(connectivity.hasListener, isFalse);
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 0);
  });

  testWidgets('reads when the app returns to the foreground', (tester) async {
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(reads, 1);
    r.dispose();
  });
}
