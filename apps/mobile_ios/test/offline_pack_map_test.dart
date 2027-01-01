import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/offline_tile_pack.dart';
import '../lib/tile_cache.dart';
import '../lib/widgets/live_run_map.dart';
import 'pump_until.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this._root);
  final Directory _root;

  @override
  Future<String?> getApplicationCachePath() async => '${_root.path}/cache';

  @override
  Future<String?> getApplicationDocumentsPath() async => '${_root.path}/docs';
}

/// The network: [answer] settles every tile request, or never does.
class _Network extends TileProvider {
  _Network(this.answer);
  final Future<ui.Image> Function() answer;
  int calls = 0;

  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) {
    calls++;
    return _NetworkImage(answer);
  }
}

class _NetworkImage extends ImageProvider<_NetworkImage> {
  _NetworkImage(this.answer);
  final Future<ui.Image> Function() answer;

  @override
  Future<_NetworkImage> obtainKey(ImageConfiguration configuration) async =>
      this;

  @override
  ImageStreamCompleter loadImage(
          _NetworkImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(
          answer().then((image) => ImageInfo(image: image)));
}

Future<ui.Image> _noSignal() async =>
    throw const SocketException('Failed host lookup');

Future<ui.Image> _neverAnswers() => Completer<ui.Image>().future;

Future<ui.Image> _solid(Color colour) {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(colour, BlendMode.src);
  return recorder.endRecording().toImage(256, 256);
}

/// The colour of one zoom 19 tile's patch in [_patchwork].
(int, int) _patch(int x19, int y19) => ((x19 % 8) * 32, (y19 % 8) * 32);

/// A zoom 16 tile with each of the 64 zoom 19 tiles under it its own colour.
Future<List<int>> _patchwork() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  for (var x = 0; x < 8; x++) {
    for (var y = 0; y < 8; y++) {
      final (r, g) = _patch(x, y);
      canvas.drawRect(Rect.fromLTWH(x * 32.0, y * 32.0, 32, 32),
          Paint()..color = Color.fromARGB(255, r, g, 200));
    }
  }
  final image = await recorder.endRecording().toImage(256, 256);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

Future<(int, int, int)> _pixel(ui.Image image, double fx, double fy) async {
  final rgba = (await image.toByteData())!;
  final at = ((image.height * fy).floor() * image.width +
          (image.width * fx).floor()) *
      4;
  return (rgba.getUint8(at), rgba.getUint8(at + 1), rgba.getUint8(at + 2));
}

Matcher _colour((int, int, int) want) =>
    predicate<(int, int, int)>(
        (got) =>
            (got.$1 - want.$1).abs() <= 3 &&
            (got.$2 - want.$2).abs() <= 3 &&
            (got.$3 - want.$3).abs() <= 3,
        'is close to $want');

// Zoom 19 tile (262000, 174403), under zoom 16 tile (32750, 21800).
const _x19 = 262000;
const _y19 = 174403;

void main() {
  late Directory root;

  setUpAll(() async {
    dotenv.loadFromString(isOptional: true);
    root = Directory.systemTemp.createTempSync('offline_pack_map_test');
    PathProviderPlatform.instance = _FakePathProvider(root);
    await TileCache.init();
  });
  tearDownAll(() => root.deleteSync(recursive: true));

  late TileProvider? suiteProvider;
  setUp(() => suiteProvider = TileCache.debugTileProviderOverride);
  tearDown(() {
    TileCache.debugTileProviderOverride = suiteProvider;
    PaintingBinding.instance.imageCache.clear();
  });

  Future<void> store(String routeId, int z, int x, int y, List<int> png) async {
    final packs = (TileCache.tileProviderForRoute(routeId)
            as OfflinePackTileProvider)
        .packDir;
    final file = File('${packs.path}/$z/$x/$y.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png);
  }

  /// Every image one tile shows, in order, or the error it fails with.
  Stream<ui.Image> showing(String routeId, TileCoordinates tile) {
    final layer = basemapTileLayer(
        urlTemplate: 'http://localhost/{z}/{x}/{y}.png',
        offlinePackRouteId: routeId);
    final images = StreamController<ui.Image>();
    layer.tileProvider
        .getImageWithCancelLoadingSupport(
            tile, layer, Completer<void>().future)
        .resolve(ImageConfiguration.empty)
        .addListener(ImageStreamListener((info, _) => images.add(info.image),
            onError: images.addError));
    return images.stream.timeout(const Duration(seconds: 10));
  }

  Future<ui.Image> shown(String routeId, TileCoordinates tile) =>
      showing(routeId, tile).first;

  testWidgets(
      'the recording map at its default zoom draws the pack with no signal',
      (tester) async {
    final network = _Network(_noSignal);
    TileCache.debugTileProviderOverride = network;
    await tester.runAsync(() async {
      final png = await _patchwork();
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          await store('recorded', 16, 32750 + dx, 21800 + dy, png);
        }
      }
    });
    final runner = const Epsg3857().offsetToLatLng(
        const Offset((_x19 + 0.5) * 256, (_y19 + 0.5) * 256), 19);

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: LiveRunMap(
        track: const [],
        plannedRoute: const [],
        currentPosition:
            Waypoint(lat: runner.latitude, lng: runner.longitude),
        followRunner: true,
        offlinePackRouteId: 'recorded',
      ),
    ));
    final tiles = find.descendant(
        of: find.byType(TileLayer), matching: find.byType(RawImage));
    List<ui.Image> drawn() => [
          for (final raw in tester.widgetList<RawImage>(tiles))
            if (raw.image != null) raw.image!,
        ];
    await pumpUntil(tester, () => drawn().length >= 6,
        describe: 'map tiles to be drawn with no signal');

    expect(network.calls, greaterThan(0),
        reason: 'the map asked for zoom 19 tiles, which no pack holds');
    final (r, g) = _patch(_x19, _y19);
    final centres = await tester.runAsync(() => Future.wait(
        [for (final image in drawn()) _pixel(image, 0.5, 0.5)]));
    expect(centres, contains(_colour((r, g, 200))),
        reason: "the ground under the runner is on the map");
    await tester.pumpWidget(const SizedBox());
  });

  test('a missing tile is cut from the nearest stored one, at 17, 18 and 19',
      () async {
    TileCache.debugTileProviderOverride = _Network(_noSignal);
    final far = await _solid(const Color(0xFF000000));
    final farPng = (await far.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    await store('cut', 14, 32750 >> 2, 21800 >> 2, farPng);
    await store('cut', 16, 32750, 21800, await _patchwork());

    for (final z in [17, 18, 19]) {
      final up = 19 - z;
      final image = await shown(
          'cut', TileCoordinates(_x19 >> up, _y19 >> up, z));
      // The middle of the one zoom 19 patch in question, as a fraction of the
      // tile it falls in.
      final across = 1 << up;
      final (r, g) = _patch(_x19, _y19);
      expect(
        await _pixel(image, (_x19 % across + 0.5) / across,
            (_y19 % across + 0.5) / across),
        _colour((r, g, 200)),
        reason: 'zoom $z',
      );
      expect(image.width, greaterThanOrEqualTo(256));
    }
  });

  test('a network that never answers does not hold the stored tile back',
      () async {
    TileCache.debugTileProviderOverride = _Network(_neverAnswers);
    await store('hung', 16, 32750, 21800, await _patchwork());

    final image =
        await shown('hung', const TileCoordinates(_x19, _y19, 19));

    final (r, g) = _patch(_x19, _y19);
    expect(await _pixel(image, 0.5, 0.5), _colour((r, g, 200)));
  });

  test('a slow network tile replaces the enlarged one when it arrives',
      () async {
    final arrives = Completer<ui.Image>();
    TileCache.debugTileProviderOverride = _Network(() => arrives.future);
    await store('slow', 16, 32750, 21800, await _patchwork());

    final images = StreamIterator(
        showing('slow', const TileCoordinates(_x19, _y19, 19)));
    addTearDown(images.cancel);

    expect(await images.moveNext(), isTrue);
    final (r, g) = _patch(_x19, _y19);
    expect(await _pixel(images.current, 0.5, 0.5), _colour((r, g, 200)));

    arrives.complete(await _solid(const Color(0xFFFF8000)));
    expect(await images.moveNext(), isTrue);
    expect(await _pixel(images.current, 0.5, 0.5), _colour((255, 128, 0)));
  });

  test('a prompt network tile is shown without an enlarged one first',
      () async {
    TileCache.debugTileProviderOverride =
        _Network(() => _solid(const Color(0xFFFF8000)));
    await store('prompt', 16, 32750, 21800, await _patchwork());

    final image =
        await shown('prompt', const TileCoordinates(_x19, _y19, 19));

    expect(await _pixel(image, 0.5, 0.5), _colour((255, 128, 0)));
  });

  test('a corrupt stored tile gives way to the next one up', () async {
    TileCache.debugTileProviderOverride = _Network(_noSignal);
    await store('corrupt', 17, _x19 >> 2, _y19 >> 2, [0x89, 0x50, 0x4E]);
    await store('corrupt', 16, 32750, 21800, await _patchwork());

    final image =
        await shown('corrupt', const TileCoordinates(_x19, _y19, 19));

    final (r, g) = _patch(_x19, _y19);
    expect(await _pixel(image, 0.5, 0.5), _colour((r, g, 200)));
  });

  test('a tile with nothing stored above it still fails', () async {
    TileCache.debugTileProviderOverride = _Network(_noSignal);
    await store('elsewhere', 16, 1, 1, await _patchwork());

    await expectLater(
      shown('elsewhere', const TileCoordinates(_x19, _y19, 19)),
      throwsA(isA<SocketException>()),
    );
  });
}
