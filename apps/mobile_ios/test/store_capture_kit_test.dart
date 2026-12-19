import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:permission_handler_platform_interface/permission_handler_platform_interface.dart';

import '../integration_test/store/store_capture_kit.dart';

// The store capture's bounds.json is only as good as the arithmetic that maps
// a widget's box to capture pixels, and the coach panel is only honest if a
// usage banner inside a crop fails the capture. Both run here, without a
// device, against a small screen laid out the way the capture lays out the
// run detail: 320 dp wide, drawn at 3x (assets/store/README.md).

const _fill = Color(0xFF36323F);

Widget _screen(GlobalKey boundary, {bool bannerInside = false}) =>
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark),
      home: captureBoundary(
        boundary,
        Scaffold(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 40),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  key: const Key('card'),
                  height: 100,
                  color: _fill,
                ),
              ),
              if (bannerInside)
                Container(key: const Key('banner'), height: 10, color: Colors.red),
              const SizedBox(key: Key('row'), height: 30),
              if (!bannerInside)
                Container(key: const Key('banner'), height: 10, color: Colors.red),
            ],
          ),
        ),
      ),
    );

void main() {
  setUp(() {
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .implicitView!;
    view.devicePixelRatio = 3;
    view.physicalSize = const Size(kColumnDp * 3, 600 * 3);
  });
  tearDown(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    view.resetDevicePixelRatio();
    view.resetPhysicalSize();
  });

  testWidgets('sections land in capture pixels, with the dpr and the theme',
      (tester) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(_screen(boundary));
    final shot = (await tester.runAsync(() => captureScreen(
          tester,
          name: 'run-splits',
          boundary: boundary,
          pixelRatio: 3,
          sections: {
            'pacing-card': [find.byKey(const Key('card'))],
            'card-and-row': [
              find.byKey(const Key('card')),
              find.byKey(const Key('row')),
            ],
          },
          colourAt: {'pacing-card': ('pacing-card', const Offset(40, 4))},
          forbidden: {'banner': find.byKey(const Key('banner'))},
        )))!;
    expect(shot.size, const Size(960, 1800));
    final bounds = shot.toBounds();
    expect(bounds['theme'], 'dark');
    expect(bounds['dpr'], 3.0);
    expect(bounds['size'], [960, 1800]);
    final sections = bounds['sections']! as Map<String, List<double>>;
    expect(sections['pacing-card'], [60.0, 120.0, 840.0, 300.0]);
    expect(sections['card-and-row'], [0.0, 120.0, 960.0, 390.0]);
    expect(bounds['colours'], {'pacing-card': '#36323F'});
    // The banner sits below every section, so it is recorded, not fatal.
    expect(bounds['forbidden'], {
      'banner': [0.0, 510.0, 960.0, 30.0],
    });
    final report = StoreCaptureSet()..captures.add(shot);
    final data = report.reportData({'schema': 1});
    final png = base64Decode(
        (data['store_files']! as Map<String, String>)['run-splits.png']!);
    expect(png.sublist(1, 4), utf8.encode('PNG'));
  });

  testWidgets('a forbidden widget inside a section fails the capture',
      (tester) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(_screen(boundary, bannerInside: true));
    Object? error;
    await tester.runAsync(() async {
      try {
        await captureScreen(
          tester,
          name: 'coach',
          boundary: boundary,
          pixelRatio: 3,
          sections: {
            'coach-last-exchange': [
              find.byKey(const Key('card')),
              find.byKey(const Key('row')),
            ],
          },
          forbidden: {'coach-limit-banner': find.byKey(const Key('banner'))},
        );
      } on TestFailure catch (e) {
        error = e;
      }
    });
    expect(error.toString(), contains('coach-limit-banner is inside section'));
  });

  testWidgets('a section clipped by its viewport fails the capture',
      (tester) async {
    final boundary = GlobalKey();
    await tester.pumpWidget(_screen(boundary));
    await expectLater(
      captureScreen(
        tester,
        name: 'run-zones',
        boundary: boundary,
        pixelRatio: 3,
        sections: {
          'hr-zones': [find.byKey(const Key('card'))],
        },
        viewports: {'hr-zones': const Rect.fromLTWH(0, 60, 320, 500)},
      ),
      throwsA(isA<TestFailure>()),
    );
  });

  // A lazy list whose centre is a widget that takes vertical drags, as the
  // run detail's map does: a drag-based scroll never moves the list.
  Widget pannedList({required bool withTarget}) => MaterialApp(
        home: Scaffold(
          body: _PannedList(withTarget: withTarget),
        ),
      );

  testWidgets('scrollUntilBuilt reaches a lazy row past a pan-absorbing widget',
      (tester) async {
    await tester.pumpWidget(pannedList(withTarget: true));
    expect(find.byKey(const Key('target')), findsNothing);

    await scrollUntilBuilt(
        tester, verticalListOf(_PannedList), find.byKey(const Key('target')));

    expect(find.byKey(const Key('target')), findsOneWidget);
  });

  testWidgets('scrollUntilBuilt fails at the end of a list without the target',
      (tester) async {
    await tester.pumpWidget(pannedList(withTarget: false));

    TestFailure? failure;
    try {
      await scrollUntilBuilt(
          tester, verticalListOf(_PannedList), find.byKey(const Key('target')));
    } on TestFailure catch (e) {
      failure = e;
    }
    expect(failure?.message, contains('scrolled to the end of the list'));
  });

  testWidgets('verticalListOf takes a NestedScrollView body list, not its outer scroll',
      (tester) async {
    // Today's shape (ui_kit RootPage): a header whose shrink is all the outer
    // scroll can move, over the page's lazy list. Run 46579494143 scrolled
    // the outer one and failed at 0 dp.
    await tester.pumpWidget(const MaterialApp(home: _NestedPage()));
    final list = verticalListOf(_NestedPage);
    expect(find.ancestor(of: list, matching: find.byType(ListView)), findsOneWidget);

    await scrollUntilBuilt(tester, list, find.byKey(const Key('target')));

    expect(find.byKey(const Key('target')), findsOneWidget);
  });

  group('run permissions', () {
    test('capture.sh grants every permission START asks for, on the suite line',
        () {
      final script = File('../../assets/store/capture.sh').readAsStringSync();
      final loop = RegExp(r'for p in ([A-Z_ ]+); do\s+adb[^\n]*pm grant')
          .firstMatch(script);
      expect(loop, isNotNull, reason: 'capture.sh has no pm grant loop');
      expect(loop!.group(1)!.trim().split(RegExp(r'\s+')), kRunPermissions);
      expect(script, contains('*$kGrantRunPermissionsLine*'));
      expect(script, contains('store_grant_ios_permissions "\$DEVICE"'));
      final env = File('../../assets/store/drive_env.sh').readAsStringSync();
      expect(env, contains('for service in location motion; do'));
      expect(env, contains('simctl privacy "\$device" grant "\$service"'));
    });

    test('StoreNotificationsGranted answers notifications, asks for the rest',
        () async {
      final real = _RecordingPermissions();
      final store = StoreNotificationsGranted(real);
      expect(
          await store.requestPermissions(
              [Permission.location, Permission.notification]),
          {
            Permission.location: PermissionStatus.denied,
            Permission.notification: PermissionStatus.granted,
          });
      expect(await store.requestPermissions([Permission.notification]),
          {Permission.notification: PermissionStatus.granted});
      expect(await store.checkPermissionStatus(Permission.notification),
          PermissionStatus.granted);
      expect(await store.checkPermissionStatus(Permission.location),
          PermissionStatus.denied);
      expect(real.asked, [
        [Permission.location],
        [Permission.location],
      ]);
    });

    test('StoreNotificationsGranted.install hands back the real platform', () {
      final real = _RecordingPermissions();
      final before = PermissionHandlerPlatform.instance;
      PermissionHandlerPlatform.instance = real;
      addTearDown(() => PermissionHandlerPlatform.instance = before);
      expect(StoreNotificationsGranted.install(), same(real));
      expect(PermissionHandlerPlatform.instance,
          isA<StoreNotificationsGranted>());
    });

    test('missingPermissions names the ungranted ones in order', () {
      expect(
          missingPermissions({
            'ACCESS_FINE_LOCATION': true,
            'POST_NOTIFICATIONS': false,
            'ACTIVITY_RECOGNITION': false,
          }),
          ['POST_NOTIFICATIONS', 'ACTIVITY_RECOGNITION']);
      expect(missingPermissions({'ACCESS_FINE_LOCATION': true}), isEmpty);
    });
  });

  group('SeedPushRetry', () {
    final t0 = DateTime.utc(2026, 12, 1, 6, 19);

    test('asks at once, never while a push runs, then after the gap', () async {
      final retry = SeedPushRetry(gap: const Duration(seconds: 5));
      expect(retry.due(t0), isTrue);

      final first = Completer<void>();
      var now = t0;
      retry.start(first.future, () => now);
      expect(retry.attempts, 1);
      expect(retry.due(t0.add(const Duration(minutes: 5))), isFalse,
          reason: 'a push still in flight is never doubled');

      now = t0.add(const Duration(seconds: 35));
      first.complete();
      await Future<void>.delayed(Duration.zero);
      expect(retry.due(now.add(const Duration(seconds: 4))), isFalse);
      expect(retry.due(now.add(const Duration(seconds: 5))), isTrue);
    });

    test('keeps the last error for the failure message', () async {
      final retry = SeedPushRetry();
      final attempt = Completer<void>();
      retry.start(attempt.future, () => t0);
      attempt.completeError(StateError('statement timeout'));
      await Future<void>.delayed(Duration.zero);

      expect(retry.lastError, isA<StateError>());
      expect(retry.describe(), contains('1 push asked for'));
      expect(retry.describe(), contains('statement timeout'));
      expect(retry.due(t0.add(const Duration(seconds: 5))), isTrue);
    });
  });
}

class _NestedPage extends StatelessWidget {
  const _NestedPage();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, _) =>
              [const SliverToBoxAdapter(child: SizedBox(height: 56))],
          body: ListView(
            children: [
              for (var i = 0; i < 60; i++)
                SizedBox(height: 100, child: Text('row $i')),
              const SizedBox(key: Key('target'), height: 50),
            ],
          ),
        ),
      );
}

class _PannedList extends StatelessWidget {
  const _PannedList({required this.withTarget});

  final bool withTarget;

  @override
  Widget build(BuildContext context) => ListView(
        children: [
          SizedBox(
            height: 140,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: const [SizedBox(width: 2000)],
            ),
          ),
          GestureDetector(
            onVerticalDragUpdate: (_) {},
            child: const SizedBox(height: 2000),
          ),
          for (var i = 0; i < 40; i++) SizedBox(height: 100, child: Text('row $i')),
          if (withTarget) const SizedBox(key: Key('target'), height: 50),
        ],
      );
}

/// Denies everything it is asked, and records what it was asked.
class _RecordingPermissions extends PermissionHandlerPlatform {
  final asked = <List<Permission>>[];

  @override
  Future<PermissionStatus> checkPermissionStatus(Permission permission) async {
    asked.add([permission]);
    return PermissionStatus.denied;
  }

  @override
  Future<Map<Permission, PermissionStatus>> requestPermissions(
      List<Permission> permissions) async {
    asked.add(permissions);
    return {for (final p in permissions) p: PermissionStatus.denied};
  }
}
