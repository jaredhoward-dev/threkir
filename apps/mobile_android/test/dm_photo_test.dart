// ignore_for_file: avoid_relative_lib_imports
// A message photo's signed URL lives two minutes and is renewed every
// minute while the app is in front. These pin that a renewal does not make
// the thumbnail download again, that the full-screen viewer opens the newest
// URL, that a thumbnail whose URL failed signs again at once and then on the
// recheck cadence, and that a hidden app stops signing until it is back.

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/dm_image.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/display_sized_image.dart';
import '../lib/widgets/dm_photo.dart';
import '../lib/widgets/photo_lightbox.dart';

class _Api extends ApiClient {
  int reads = 0;

  /// The token of each read in turn; past its end, the read's number.
  List<String> tokens = const [];

  /// A read of this image waits here.
  final Map<String, Completer<void>> hold = {};

  @override
  Future<DmImageView?> fetchDmImage(String imageId) async {
    final n = ++reads;
    final token = n <= tokens.length ? tokens[n - 1] : '$n';
    await hold[imageId]?.future;
    return DmImageView(
      status: 'ready',
      width: 400,
      height: 300,
      url: 'https://storage.invalid/sign/$imageId.jpg?token=$token',
    );
  }
}

/// Refuses the URLs ending in [failing] at once and leaves every other
/// request unanswered until [fail] refuses it.
class _ScriptedHttpClient implements HttpClient {
  _ScriptedHttpClient(this.failing);

  final Set<String> failing;
  final Map<String, Completer<HttpClientRequest>> _open = {};

  void fail(String suffix) {
    for (final e in _open.entries) {
      if (e.key.endsWith(suffix) && !e.value.isCompleted) {
        e.value.completeError(const SocketException('dropped'));
      }
    }
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) {
    if (failing.any(url.toString().endsWith)) {
      return Future.error(const SocketException('refused'));
    }
    return (_open[url.toString()] = Completer<HttpClientRequest>()).future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A request that never answers, so the thumbnail neither paints nor fails.
class _SilentHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      Completer<HttpClientRequest>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _renew = Duration(
  seconds: kDmImageSignedUrlSeconds - kDmImageSignedUrlRefreshLeadSeconds,
);

const _away = [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

const _back = [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
];

void _lifecycle(WidgetTester tester, Iterable<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}

Future<void> _pump(
  WidgetTester tester,
  _Api api, {
  String imageId = 'img-1',
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(child: DmPhoto(api: api, imageId: imageId)),
    ),
  ));
  await tester.pump();
}

String _thumbnailUrl(WidgetTester tester) =>
    tester.widget<DisplaySizedNetworkImage>(
      find.byType(DisplaySizedNetworkImage),
    ).url;

void main() {
  // A request left unanswered by one test would otherwise be handed to the
  // next from the image cache.
  setUp(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  testWidgets('a renewal leaves the thumbnail on the URL it has, and the '
      'viewer opens the newest', (tester) async {
    debugNetworkImageHttpClientProvider = _SilentHttpClient.new;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api();
    await _pump(tester, api);
    expect(api.reads, 1);
    expect(_thumbnailUrl(tester), endsWith('token=1'));

    await tester.pump(_renew - const Duration(seconds: 1));
    expect(api.reads, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=1'));

    await tester.tap(find.byKey(const ValueKey('dm-photo')));
    await tester.pump();
    expect(
      tester.widget<PhotoLightbox>(find.byType(PhotoLightbox)).url,
      endsWith('token=2'),
    );

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a thumbnail that cannot be read is signed again at once, then '
      'on the recheck cadence', (tester) async {
    // The test binding answers every request 400.
    final api = _Api();
    await _pump(tester, api);
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=2'));
    expect(
      find.byKey(const ValueKey('dm-photo-unavailable')),
      findsOneWidget,
    );

    await tester.pump(kDmImageFastRecheck - const Duration(seconds: 1));
    expect(api.reads, 2, reason: 'a second failure waits for the cadence');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(api.reads, 3);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('coming back to the app signs a shown photo again',
      (tester) async {
    debugNetworkImageHttpClientProvider = _SilentHttpClient.new;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api();
    await _pump(tester, api);
    expect(api.reads, 1);

    _lifecycle(tester, _away);
    _lifecycle(tester, _back);
    await tester.pump();
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=1'));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a hidden app signs nothing more until it is back',
      (tester) async {
    debugNetworkImageHttpClientProvider = _SilentHttpClient.new;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api();
    await _pump(tester, api);
    expect(api.reads, 1);

    _lifecycle(tester, _away);
    await tester.pump(_renew * 5);
    await tester.pump();
    expect(api.reads, 1);

    _lifecycle(tester, _back);
    await tester.pump();
    expect(api.reads, 2);
    await tester.pump(_renew);
    await tester.pump();
    expect(api.reads, 3, reason: 'back in front, the renewal runs again');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a read that lands while the app is hidden starts no timer',
      (tester) async {
    debugNetworkImageHttpClientProvider = _SilentHttpClient.new;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api()..hold['img-1'] = Completer<void>();
    await _pump(tester, api);
    _lifecycle(tester, _away);
    addTearDown(() => _lifecycle(tester, _back));
    api.hold.remove('img-1')!.complete();
    await tester.pump();
    await tester.pump();

    await tester.pump(_renew * 5);
    await tester.pump();
    expect(api.reads, 1);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a fresh URL equal to the one that failed is checked again on '
      'the cadence, not left for the renewal', (tester) async {
    // The test binding answers every request 400.
    final api = _Api()..tokens = const ['same', 'same'];
    await _pump(tester, api);
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=same'));

    await tester.pump(kDmImageFastRecheck - const Duration(seconds: 1));
    expect(api.reads, 2);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(api.reads, 3);
    expect(_thumbnailUrl(tester), endsWith('token=3'));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a photo that failed, held for a renewal and fails again is '
      'signed again at once', (tester) async {
    final http = _ScriptedHttpClient({'token=1'});
    debugNetworkImageHttpClientProvider = () => http;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api();
    await _pump(tester, api);
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=2'));

    await tester.pump(_renew);
    await tester.pump();
    expect(api.reads, 3);
    expect(_thumbnailUrl(tester), endsWith('token=2'));

    http.fail('token=2');
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(api.reads, 4, reason: 'not left for the recheck cadence');
    expect(_thumbnailUrl(tester), endsWith('token=4'));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a widget given another photo does not draw the first one\'s '
      'URL', (tester) async {
    debugNetworkImageHttpClientProvider = _SilentHttpClient.new;
    addTearDown(() => debugNetworkImageHttpClientProvider = null);
    final api = _Api();
    await _pump(tester, api);
    expect(_thumbnailUrl(tester), contains('img-1'));

    api.hold['img-2'] = Completer<void>();
    await _pump(tester, api, imageId: 'img-2');
    expect(find.byType(DisplaySizedNetworkImage), findsNothing);
    expect(find.byKey(const ValueKey('dm-photo-pending')), findsOneWidget);

    api.hold.remove('img-2')!.complete();
    await tester.pump();
    await tester.pump();
    expect(_thumbnailUrl(tester), contains('img-2'));

    await tester.pumpWidget(const SizedBox());
  });
}
