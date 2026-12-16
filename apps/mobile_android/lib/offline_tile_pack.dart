import 'dart:async';
import 'dart:io';
import 'dart:math' show max;
import 'dart:ui'
    show
        Canvas,
        FilterQuality,
        Image,
        Offset,
        Paint,
        PictureRecorder,
        instantiateImageCodec;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' hide Image;
import 'package:flutter_map/flutter_map.dart';
import 'package:path_provider/path_provider.dart';

import 'tile_pack.dart';

/// Directory under the app cache root that holds one subdirectory per pinned
/// route. The downloader writes it and `TileCache.tileProviderForRoute` reads
/// it, so both name it from here.
const kOfflinePacksDirName = 'offline_packs';

/// Status of a route's offline tile pack.
enum OfflinePackStatus { absent, downloading, ready, partial, tooLarge }

/// Immutable snapshot of a pack's progress, surfaced to the UI.
class OfflinePackProgress {
  const OfflinePackProgress({
    required this.status,
    this.done = 0,
    this.total = 0,
    this.bytes = 0,
  });

  final OfflinePackStatus status;
  final int done;
  final int total;
  final int bytes;

  static const absent = OfflinePackProgress(status: OfflinePackStatus.absent);
}

File _tileFileIn(Directory packDir, TileCoord t) =>
    File('${packDir.path}/${t.z}/${t.x}/${t.y}.png');

/// Signature of the per-tile fetcher. Returns the raw tile bytes, or null when
/// the fetch failed (a 404, a network drop). Injected so tests can drive the
/// downloader without real HTTP. Production uses [_dioFetch] over the shared
/// tile-cache Dio.
typedef TileBytesFetcher = Future<Uint8List?> Function(String url);

/// Downloads + manages on-disk offline map-tile packs for saved routes.
///
/// A pack is the set of `{z}/{x}/{y}` raster tiles covering a route's bounding
/// box across the live map's zoom band, written to a directory that is a
/// **sibling** of the general LRU tile cache (`map_tiles`), so a pinned pack
/// is never LRU-evicted out from under a runner heading offline (decisions
/// §170). The live map checks this dir first for a followed route, then falls
/// through to the network/LRU cache (a read-through pack).
///
/// Layered resilience (L4): the downloader is an auxiliary effect. Every tile
/// fetch is wrapped in its own try/catch — a failed tile is skipped and the
/// pack completes partially (status `partial`, surfaced as "N of M cached,
/// retry") rather than aborting the whole pack or the pin toggle that
/// triggered it. A failed/partial pack never breaks the online map path.
class OfflineTilePackStore extends ChangeNotifier {
  OfflineTilePackStore({
    required this.tileUrlTemplate,
    TileBytesFetcher? fetcher,
  }) : _fetcher = fetcher ?? _dioFetch;

  /// The raster-tile URL template (`.../{z}/{x}/{y}...`) — resolve once at
  /// construction from the same source the live map uses so a pack matches
  /// the tiles the runner will actually render.
  final String tileUrlTemplate;
  final TileBytesFetcher _fetcher;

  Directory? _root;
  final Map<String, OfflinePackProgress> _packs = {};

  // Per-route download coordination (issue #401). `_inFlight` holds the running
  // download future for a route id; `_cancelled` names the route ids whose
  // download has been asked to stop. deletePack sets the cancel flag then awaits
  // the in-flight future before touching disk or _packs, so an unpin during a
  // download can never be followed by resurrected tiles or a stale present-state.
  final Map<String, Future<void>> _inFlight = {};
  final Set<String> _cancelled = {};

  OfflinePackProgress progressFor(String routeId) =>
      _packs[routeId] ?? OfflinePackProgress.absent;

  /// Init the packs root + reconcile in-memory status with what's on disk so a
  /// cold start reflects already-downloaded packs. Best-effort.
  Future<void> init({Directory? overrideDirectory}) async {
    try {
      final Directory root;
      if (overrideDirectory != null) {
        root = overrideDirectory;
      } else {
        final cacheRoot = await getApplicationCacheDirectory();
        root = Directory('${cacheRoot.path}/$kOfflinePacksDirName');
      }
      if (!root.existsSync()) root.createSync(recursive: true);
      _root = root;
      await for (final entity in root.list()) {
        if (entity is! Directory) continue;
        final routeId = entity.path.split(Platform.pathSeparator).last;
        final bytes = await _dirBytes(entity);
        final count = await _tileCount(entity);
        if (count > 0) {
          _packs[routeId] = OfflinePackProgress(
            status: OfflinePackStatus.ready,
            done: count,
            total: count,
            bytes: bytes,
          );
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('OfflineTilePackStore.init failed: $e');
    }
  }

  Future<Directory> _ensureRoot() async {
    final existing = _root;
    if (existing != null) return existing;
    final cacheRoot = await getApplicationCacheDirectory();
    final root = Directory('${cacheRoot.path}/$kOfflinePacksDirName');
    if (!root.existsSync()) root.createSync(recursive: true);
    _root = root;
    return root;
  }

  Directory _packDir(Directory root, String routeId) =>
      Directory('${root.path}/$routeId');

  /// Move a route's pack to [newRouteId], for a route whose id was replaced
  /// (`legacy_route_id.dart`). Best-effort: a pack can be downloaded again.
  static Future<void> renamePack(
    String oldRouteId,
    String newRouteId, {
    Directory? root,
  }) async {
    try {
      final base = root?.path ??
          '${(await getApplicationCacheDirectory()).path}/$kOfflinePacksDirName';
      final from = Directory('$base/$oldRouteId');
      if (!from.existsSync()) return;
      if (Directory('$base/$newRouteId').existsSync()) {
        await from.delete(recursive: true);
      } else {
        await from.rename('$base/$newRouteId');
      }
    } catch (e) {
      debugPrint('OfflineTilePackStore.renamePack failed: $e');
    }
  }

  /// File path a tile is stored at inside a pack. Public so the live-map
  /// read-through can check the same location.
  File tileFile(Directory packDir, TileCoord t) => _tileFileIn(packDir, t);

  /// Look up an on-disk tile for a followed route's pack, or null when the
  /// pack or tile is absent. The read-through entry point for the live map.
  Future<File?> cachedTile(String routeId, int z, int x, int y) async {
    final root = _root;
    if (root == null) return null;
    final f = tileFile(_packDir(root, routeId), TileCoord(z, x, y));
    return f.existsSync() ? f : null;
  }

  /// Download (or re-attempt) the tile pack covering [bbox] for [routeId].
  /// Skips tiles already on disk so a retry only fetches the gaps. Updates
  /// progress as it goes; settles on `ready` (every tile cached) or `partial`
  /// (some tile fetches failed). Throws nothing — caller-facing failures are
  /// reflected in the progress status.
  Future<void> downloadPack(
    String routeId,
    TileBbox bbox, {
    int minZoom = kDefaultMinZoom,
    int maxZoom = kDefaultMaxZoom,
  }) {
    // Register the in-flight future synchronously (before the first await) so a
    // concurrent deletePack for the same route can find and await it.
    final existing = _inFlight[routeId];
    if (existing != null) return existing;
    _cancelled.remove(routeId);
    final future =
        _downloadPack(routeId, bbox, minZoom: minZoom, maxZoom: maxZoom);
    _inFlight[routeId] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[routeId], future)) _inFlight.remove(routeId);
    });
  }

  Future<void> _downloadPack(
    String routeId,
    TileBbox bbox, {
    required int minZoom,
    required int maxZoom,
  }) async {
    final List<TileCoord> tiles;
    try {
      tiles = tilesForBbox(bbox, minZoom: minZoom, maxZoom: maxZoom);
    } catch (e) {
      // Over the per-pack cap — surface "too large" rather than starting an
      // unbounded download.
      debugPrint('OfflineTilePackStore.downloadPack enumerate failed: $e');
      _packs[routeId] =
          const OfflinePackProgress(status: OfflinePackStatus.tooLarge);
      notifyListeners();
      return;
    }

    final root = await _ensureRoot();
    final dir = _packDir(root, routeId);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final total = tiles.length;
    var done = 0;
    var failed = 0;
    _packs[routeId] = OfflinePackProgress(
        status: OfflinePackStatus.downloading, done: 0, total: total);
    notifyListeners();

    for (final t in tiles) {
      // Unpinned mid-download: stop writing into a pack that deletePack is about
      // to remove. deletePack owns clearing _packs, so bail without touching it.
      if (_cancelled.contains(routeId)) return;
      final f = tileFile(dir, t);
      if (f.existsSync()) {
        done++;
        continue;
      }
      // L4: each tile fetch isolated — a failure skips this tile only.
      try {
        final url = _tileUrlFor(t);
        final bytes = await _fetcher(url);
        if (bytes != null && bytes.isNotEmpty) {
          await f.parent.create(recursive: true);
          await f.writeAsBytes(bytes, flush: true);
          done++;
        } else {
          failed++;
        }
      } catch (e) {
        debugPrint('OfflineTilePackStore tile fetch failed (${t.z}/${t.x}/${t.y}): $e');
        failed++;
      }
      // Throttle UI updates to ~every 16 tiles plus the final one.
      if (done % 16 == 0 || done + failed == total) {
        _packs[routeId] = OfflinePackProgress(
          status: OfflinePackStatus.downloading,
          done: done,
          total: total,
        );
        notifyListeners();
      }
    }

    final bytes = await _dirBytes(dir);
    _packs[routeId] = OfflinePackProgress(
      status: failed == 0
          ? OfflinePackStatus.ready
          : OfflinePackStatus.partial,
      done: done,
      total: total,
      bytes: bytes,
    );
    notifyListeners();
  }

  /// Delete a route's pack from disk (called when the offline pin is removed).
  Future<void> deletePack(String routeId) async {
    // Cancel + await any in-flight download for this route BEFORE deleting, so
    // no tile write (or directory re-create) can land after the delete and no
    // download-completion can re-populate _packs behind us (issue #401).
    final inFlight = _inFlight[routeId];
    if (inFlight != null) {
      _cancelled.add(routeId);
      try {
        await inFlight;
      } catch (_) {
        // A failed download still leaves a (partial) dir to remove below.
      }
    }
    _cancelled.remove(routeId);

    final root = _root;
    _packs.remove(routeId);
    notifyListeners();
    if (root == null) return;
    final dir = _packDir(root, routeId);
    try {
      if (dir.existsSync()) await dir.delete(recursive: true);
    } catch (e) {
      debugPrint('OfflineTilePackStore.deletePack failed: $e');
    }
  }

  String _tileUrlFor(TileCoord t) => tileUrlTemplate
      .replaceAll('{z}', '${t.z}')
      .replaceAll('{x}', '${t.x}')
      .replaceAll('{y}', '${t.y}');

  Future<int> _tileCount(Directory dir) async {
    var n = 0;
    try {
      await for (final e in dir.list(recursive: true)) {
        if (e is File && e.path.endsWith('.png')) n++;
      }
    } catch (e) {
      debugPrint('OfflineTilePackStore._tileCount failed: $e');
    }
    return n;
  }

  Future<int> _dirBytes(Directory dir) async {
    var total = 0;
    try {
      await for (final e in dir.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    } catch (e) {
      debugPrint('OfflineTilePackStore._dirBytes failed: $e');
    }
    return total;
  }
}

/// Read-through tile provider for a followed route: serves a tile from the
/// route's offline pack on disk when present, else from [fallback] (the shared
/// network/LRU `TileCache.tileProvider`), else enlarged from the nearest
/// shallower tile the pack holds. A pack stops at [kDefaultMaxZoom] while the
/// recorder follows at zoom 19, so without that last step a runner with no
/// signal has a blank map over a complete pack.
///
/// The enlarged tile never waits for the network to give up: it is drawn as
/// soon as [fallback] fails, or after [_kFallbackHeadStart] if it is slow, and
/// the real tile replaces it when one arrives.
///
/// The pack is never the reason a tile is missing: an absent file, a stat or
/// read that throws, and a truncated or corrupt file all move on to the next
/// source, each logged. The lookup runs inside the image load rather than in
/// [getImageWithCancelLoadingSupport] so building the map never does
/// synchronous disk I/O.
class OfflinePackTileProvider extends TileProvider {
  OfflinePackTileProvider({
    required this.packDir,
    required this.fallback,
  });

  /// The route's pack directory (`offline_packs/<routeId>`). Tiles are at
  /// `{z}/{x}/{y}.png` inside it.
  final Directory packDir;
  final TileProvider fallback;

  // The shared CachedTileProvider implements only the cancellable path (its
  // getImage throws), so this provider must take that path too and hand the
  // fallback the same cancel signal.
  @override
  bool get supportsCancelLoading => true;

  @override
  ImageProvider getImageWithCancelLoadingSupport(
    TileCoordinates coordinates,
    TileLayer options,
    Future<void> cancelLoading,
  ) =>
      _PackTileImage(
        packDir: packDir,
        tile: TileCoord(coordinates.z, coordinates.x, coordinates.y),
        cancelLoading: cancelLoading,
        fallback: () => fallback.supportsCancelLoading
            ? fallback.getImageWithCancelLoadingSupport(
                coordinates, options, cancelLoading)
            : fallback.getImage(coordinates, options),
      );
}

/// How long the network or the general tile cache gets to answer before an
/// enlarged pack tile is drawn in the meantime. Long enough that a cached tile
/// or a good connection never shows a soft tile first.
const _kFallbackHeadStart = Duration(milliseconds: 150);

/// The fallback provider's image is built lazily so a pack hit never opens a
/// network request.
class _PackTileImage extends ImageProvider<_PackTileImage> {
  _PackTileImage({
    required this.packDir,
    required this.tile,
    required this.cancelLoading,
    required this.fallback,
  });

  final Directory packDir;
  final TileCoord tile;
  final Future<void> cancelLoading;
  final ImageProvider Function() fallback;

  File get file => _tileFileIn(packDir, tile);

  @override
  Future<_PackTileImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _PackTileImage key,
    ImageDecoderCallback decode,
  ) =>
      _PackTileCompleter(this);
}

class _PackTileCompleter extends ImageStreamCompleter {
  _PackTileCompleter(this._source) {
    unawaited(_source.cancelLoading.then((_) => _cancelled = true));
    unawaited(_load());
  }

  final _PackTileImage _source;
  bool _cancelled = false;
  bool _closed = false;

  @override
  void onDisposed() {
    _closed = true;
    super.onDisposed();
  }

  void _show(ImageInfo info) => _closed ? info.dispose() : setImage(info);

  Future<void> _load() async {
    final stored = await _decodeTile(_source.file);
    if (stored != null) {
      return _show(ImageInfo(image: stored, debugLabel: _source.file.path));
    }

    ImageInfo? fetched;
    Object? failure;
    StackTrace? failureStack;
    final settled = _firstImage(_source.fallback).then(
      (info) {
        fetched = info;
      },
      onError: (Object e, StackTrace st) {
        failure = e;
        failureStack = st;
      },
    );
    await settled.timeout(_kFallbackHeadStart, onTimeout: () {});

    var enlarged = false;
    if (fetched == null && !_cancelled) {
      final image = await _ParentTiles.enlarge(_source.packDir, _source.tile);
      if (image != null && fetched == null) {
        enlarged = true;
        _show(ImageInfo(image: image, debugLabel: _source.file.path));
      } else {
        image?.dispose();
      }
    }

    await settled;
    final info = fetched;
    if (info != null) {
      _show(info);
    } else if (!enlarged && !_closed) {
      reportError(
        context: ErrorDescription('resolving a map tile'),
        exception: failure!,
        stack: failureStack,
        informationCollector: () =>
            [DiagnosticsProperty('Pack tile', _source.file.path)],
        silent: true,
      );
    }
  }

  static Future<ImageInfo> _firstImage(
    ImageProvider Function() provider,
  ) async {
    final completer = Completer<ImageInfo>();
    final stream = provider().resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        // A listener owns the clone it is handed; completing with it passes
        // that ownership on to this tile's completer.
        if (completer.isCompleted) {
          info.dispose();
        } else {
          completer.complete(info);
        }
      },
      onError: (Object error, StackTrace? stack) {
        stream.removeListener(listener);
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    return completer.future;
  }
}

/// A stored tile's image, or null when the file is absent or does not decode.
Future<Image?> _decodeTile(File file) async {
  try {
    if (!await file.exists()) return null;
    final codec = await instantiateImageCodec(await file.readAsBytes());
    try {
      return (await codec.getNextFrame()).image;
    } finally {
      codec.dispose();
    }
  } catch (e) {
    debugPrint('OfflinePackTileProvider: pack tile ${file.path} unreadable: '
        '$e');
    return null;
  }
}

/// Cuts a missing tile out of the nearest shallower tile its pack holds.
///
/// One zoom 16 tile covers 64 tiles at zoom 19, and a screen asks for about 20
/// at once, so the decoded parents are kept: enough for the few a screen sits
/// on, at about 4 MB each.
abstract final class _ParentTiles {
  static const _kept = 6;

  /// Past this a tile is a few source pixels of flat colour.
  static const _maxLevelsUp = 7;
  static const _minTilePx = 256;

  static final _parents = <String, _ParentTile>{};

  static Future<Image?> enlarge(Directory packDir, TileCoord tile) async {
    try {
      if (!await packDir.exists()) return null;
      for (var up = 1; up <= _maxLevelsUp && up <= tile.z; up++) {
        final file = _tileFileIn(
            packDir, TileCoord(tile.z - up, tile.x >> up, tile.y >> up));
        if (!await file.exists()) continue;
        final parent = _hold(file);
        try {
          final image = await parent.image;
          if (image != null) return await _cut(image, tile, up);
        } finally {
          parent.users--;
          parent.disposeIfUnused();
        }
      }
    } catch (e) {
      debugPrint('OfflinePackTileProvider: could not enlarge a pack tile for '
          '${tile.z}/${tile.x}/${tile.y}: $e');
    }
    return null;
  }

  static _ParentTile _hold(File file) {
    final parent = _parents.remove(file.path) ?? _ParentTile(_decodeTile(file));
    _parents[file.path] = parent;
    parent.users++;
    if (_parents.length > _kept) {
      _parents.remove(_parents.keys.first)!
        ..evicted = true
        ..disposeIfUnused();
    }
    return parent;
  }

  static Future<Image> _cut(Image parent, TileCoord tile, int up) async {
    final across = 1 << up;
    final size = max(_minTilePx, parent.width ~/ across);
    final recorder = PictureRecorder();
    // The whole parent is drawn and clipped by the target, not a source rect
    // copied out, so the filter blends across the cut edges and neighbouring
    // tiles meet without a seam.
    Canvas(recorder)
      ..scale(size * across / parent.width, size * across / parent.height)
      ..translate(
        -(tile.x % across) * parent.width / across,
        -(tile.y % across) * parent.height / across,
      )
      ..drawImage(
          parent, Offset.zero, Paint()..filterQuality = FilterQuality.high);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(size, size);
    } finally {
      picture.dispose();
    }
  }
}

class _ParentTile {
  _ParentTile(this.image);

  final Future<Image?> image;
  int users = 0;
  bool evicted = false;

  void disposeIfUnused() {
    if (evicted && users == 0) image.then((i) => i?.dispose());
  }
}

/// Production tile fetcher over the shared tile-cache Dio. Returns null on any
/// non-200 / failure so the downloader treats it as a skippable miss.
Future<Uint8List?> _dioFetch(String url) async {
  try {
    final res = await Dio().get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final data = res.data;
    if (res.statusCode == 200 && data != null && data.isNotEmpty) {
      return Uint8List.fromList(data);
    }
    return null;
  } catch (_) {
    return null;
  }
}
