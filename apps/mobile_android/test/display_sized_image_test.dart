// A gallery tile or message photo is a couple of hundred dp on screen, and
// the file behind it can be a full upload of up to 2048 px. These pin that
// the photo is decoded at the box it fills, in device pixels, and never
// below it: a decode short of the box is stretched back up and blurs.

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/display_sized_image.dart';
import '../lib/widgets/dm_photo.dart';

Future<Uint8List> _png(int w, int h) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = const Color(0xFF3366CC),
  );
  final image = await recorder.endRecording().toImage(w, h);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Future<ui.Image> _resolve(ImageProvider provider) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final done = Completer<ImageInfo>();
  final listener = ImageStreamListener(
    (info, _) {
      if (!done.isCompleted) done.complete(info);
    },
    onError: (e, s) {
      if (!done.isCompleted) done.completeError(e, s);
    },
  );
  stream.addListener(listener);
  final info = await done.future;
  stream.removeListener(listener);
  return info.image;
}

class _DmApi extends ApiClient {
  @override
  Future<DmImageView?> fetchDmImage(String imageId) async => const DmImageView(
        status: 'ready',
        width: 2048,
        height: 1536,
        url: 'https://example.test/dm/photo.jpg',
      );
}

void main() {
  group('coverTargetSize', () {
    test('a landscape photo keeps its short side at the box', () {
      final t = coverTargetSize(2048, 1536, 300, 300);
      expect(t.width, 400);
      expect(t.height, 300);
    });

    test('a portrait photo keeps its short side at the box', () {
      final t = coverTargetSize(1536, 2048, 300, 300);
      expect(t.width, 300);
      expect(t.height, 400);
    });

    test('a wide box is covered across its width', () {
      final t = coverTargetSize(2048, 2048, 600, 200);
      expect(t.width, 600);
      expect(t.height, 600);
    });

    test('a photo no larger than the box is never upscaled', () {
      final t = coverTargetSize(512, 384, 540, 540);
      expect(t.width, 512);
      expect(t.height, 384);
    });
  });

  testWidgets('decodes a full upload at the box, not the file', (tester) async {
    await tester.runAsync(() async {
      final bytes = await _png(2048, 1536);
      final image = await _resolve(
        CoverResizeImage(MemoryImage(bytes), width: 300, height: 300),
      );
      expect(image.width, 400);
      expect(image.height, 300);
      image.dispose();
    });
  });

  testWidgets('sizes the decode to the laid-out box times the pixel ratio',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 120,
          height: 90,
          child: DisplaySizedNetworkImage(
            'https://example.test/p.jpg',
            // The test binding answers every request 400.
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    ));

    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(image, isA<CoverResizeImage>());
    final cover = image as CoverResizeImage;
    expect(cover.width, 360);
    expect(cover.height, 270);
    expect(cover.imageProvider, const NetworkImage('https://example.test/p.jpg'));
  });

  testWidgets('a message photo decodes at its bubble, not the upload',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(child: DmPhoto(api: _DmApi(), imageId: 'img-1')),
      ),
    ));
    await tester.pump();

    final image = tester.widget<Image>(find.byType(Image)).image;
    expect(image, isA<CoverResizeImage>());
    final cover = image as CoverResizeImage;
    // The bubble is capped at 240 dp wide, a 4:3 photo is 180 dp high.
    expect(cover.width, 720);
    expect(cover.height, 540);

    // Unmount so the photo's re-sign timer is cancelled.
    await tester.pumpWidget(const SizedBox());
  });
}
