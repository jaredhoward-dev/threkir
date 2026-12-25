// ignore_for_file: avoid_relative_lib_imports
// A message photo's signed URL lives two minutes and is renewed every
// minute. These pin that a renewal does not make the thumbnail download
// again, that the full-screen viewer opens the newest URL, and that a
// thumbnail whose URL lapsed, or an app back from the background, signs
// again without waiting for the timer.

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

  @override
  Future<DmImageView?> fetchDmImage(String imageId) async => DmImageView(
        status: 'ready',
        width: 400,
        height: 300,
        url: 'https://storage.invalid/sign/$imageId.jpg?token=${++reads}',
      );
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

Future<void> _pump(WidgetTester tester, _Api api) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Center(child: DmPhoto(api: api, imageId: 'img-1')),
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

    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(api.reads, 2);
    expect(_thumbnailUrl(tester), endsWith('token=1'));

    await tester.pumpWidget(const SizedBox());
  });
}
