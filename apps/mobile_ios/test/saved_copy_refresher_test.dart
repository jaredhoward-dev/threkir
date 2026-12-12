import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/saved_copy_refresher.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Like the plugin's channel once `SyncService` holds it: a later listener
  // gets no event for the current state, only changes.
  late StreamController<List<ConnectivityResult>> connectivity;
  late List<ConnectivityResult> atStart;
  final original = SavedCopyRefresher.connectivity;
  final originalCheck = SavedCopyRefresher.checkConnectivity;
  setUp(() {
    connectivity = StreamController<List<ConnectivityResult>>.broadcast();
    atStart = [ConnectivityResult.wifi];
    SavedCopyRefresher.connectivity = () => connectivity.stream;
    SavedCopyRefresher.checkConnectivity = () async => atStart;
  });
  tearDown(() async {
    SavedCopyRefresher.connectivity = original;
    SavedCopyRefresher.checkConnectivity = originalCheck;
    await connectivity.close();
  });

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test('offline at start, the first event with signal re-reads', () async {
    atStart = [ConnectivityResult.none];
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    await flush();
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 1);
    r.dispose();
  });

  test('online at start, a change between networks reads nothing', () async {
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    await flush();
    connectivity.add([ConnectivityResult.mobile]);
    await flush();
    expect(reads, 0);
    r.dispose();
  });

  test('an event while the check is out wins over the check', () async {
    final check = Completer<List<ConnectivityResult>>();
    SavedCopyRefresher.checkConnectivity = () => check.future;
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    connectivity.add([ConnectivityResult.none]);
    await flush();
    check.complete([ConnectivityResult.wifi]);
    await flush();
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 1);
    r.dispose();
  });

  test('a failing check makes the first event the baseline', () async {
    SavedCopyRefresher.checkConnectivity =
        () async => throw StateError('no plugin');
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    await flush();
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 0);
    connectivity.add([ConnectivityResult.none]);
    connectivity.add([ConnectivityResult.wifi]);
    await flush();
    expect(reads, 1);
    r.dispose();
  });

  test('reads once per return from no network, not on the current state',
      () async {
    var reads = 0;
    final r = SavedCopyRefresher(() async => reads++)..start();
    await flush();
    // The first listener's event for the current state is no return.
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
    SavedCopyRefresher.checkConnectivity = () => throw StateError('no plugin');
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
