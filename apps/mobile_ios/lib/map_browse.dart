// The pure half of the Explore map (issue #1558), the Dart twin of
// apps/web/src/lib/explore/map_browse.ts: which layers are on and how a link
// carries them, the one-line summary the search bar shows, the Filters badge,
// where a map opens and what its locate button does. Parity pair `map_browse`.

import 'catalogue_browse.dart' show compareFoldedNames;
import 'explore_viewport.dart' show DistanceBucket, ExploreSort, LatLngPoint;
import 'run_stats.dart' show haversineMetres;

/// Every layer, in the order the Filters sheet lists them and the summary
/// names them.
enum MapLayerId { routes, parks, races, events, segments, heat }

const List<MapLayerId> mapLayers = MapLayerId.values;

/// What Explore shows when a link names no layers.
const List<MapLayerId> defaultLayers = [MapLayerId.routes, MapLayerId.parks];

/// The link's word for "every layer off", so an empty map survives a reopen
/// rather than coming back on the defaults.
const String noLayers = 'none';

MapLayerId? _layer(String s) {
  for (final id in mapLayers) {
    if (id.name == s) return id;
  }
  return null;
}

/// Layers in the canonical order, each once.
List<MapLayerId> canonicalLayers(Iterable<MapLayerId> ids) {
  final set = ids.toSet();
  return [for (final id in mapLayers) if (set.contains(id)) id];
}

/// The layers a `show` value turns on. Absent means the defaults; `none`
/// means every layer off; unknown names are dropped, and a value naming no
/// known layer falls back to the defaults rather than an empty map nobody
/// asked for.
List<MapLayerId> parseLayers(String? raw,
    {List<MapLayerId> fallback = defaultLayers}) {
  if (raw == null) return [...fallback];
  final trimmed = raw.trim();
  if (trimmed == noLayers) return [];
  final known = <MapLayerId>[];
  for (final part in trimmed.split(',')) {
    final id = _layer(part.trim());
    if (id != null) known.add(id);
  }
  return known.isEmpty ? [...fallback] : canonicalLayers(known);
}

/// The `show` value for a set of layers: null when it is the defaults, so
/// the plain link stays the plain page.
String? layersParam(List<MapLayerId> on,
    {List<MapLayerId> fallback = defaultLayers}) {
  final ids = canonicalLayers(on);
  final base = canonicalLayers(fallback);
  if (ids.length == base.length) {
    var same = true;
    for (var i = 0; i < ids.length; i++) {
      if (ids[i] != base[i]) same = false;
    }
    if (same) return null;
  }
  return ids.isEmpty ? noLayers : ids.map((id) => id.name).join(',');
}

/// The layers with one switched on or off.
List<MapLayerId> withLayer(List<MapLayerId> on, MapLayerId id, bool enabled) {
  final set = on.toSet();
  if (enabled) {
    set.add(id);
  } else {
    set.remove(id);
  }
  return canonicalLayers(set);
}

/// The search bar's one line naming what is on ("Routes · Park courses"), or
/// [nothing] when every layer is off. [label] reads each layer's name from
/// the catalogue; [separator] is the catalogue's too.
String layerSummary(List<MapLayerId> on, String Function(MapLayerId) label,
    String nothing,
    {String separator = ' · '}) {
  final ids = canonicalLayers(on);
  return ids.isEmpty ? nothing : ids.map(label).join(separator);
}

/// Which of the Heat layer's two sources it draws: everyone's public routes,
/// or the signed-in reader's own runs.
enum HeatSource { popular, mine }

/// The page's own facets, the part of the Filters sheet below the layers.
class MapFacets {
  const MapFacets({
    this.distance = DistanceBucket.any,
    this.surface,
    this.lens = 'popular',
    this.heat = HeatSource.popular,
    this.clubs = false,
  });

  final DistanceBucket distance;

  /// Null for any surface.
  final String? surface;

  /// Which routes the Routes layer reads (the discovery RPC's `p_filter`).
  final String lens;
  final HeatSource heat;

  /// Club pins over the Heat layer, as the popular-routes heatmap had.
  final bool clubs;

  MapFacets copyWith({
    DistanceBucket? distance,
    String? Function()? surface,
    String? lens,
    HeatSource? heat,
    bool? clubs,
  }) =>
      MapFacets(
        distance: distance ?? this.distance,
        surface: surface != null ? surface() : this.surface,
        lens: lens ?? this.lens,
        heat: heat ?? this.heat,
        clubs: clubs ?? this.clubs,
      );

  @override
  bool operator ==(Object other) =>
      other is MapFacets &&
      other.distance == distance &&
      other.surface == surface &&
      other.lens == lens &&
      other.heat == heat &&
      other.clubs == clubs;

  @override
  int get hashCode => Object.hash(distance, surface, lens, heat, clubs);

  @override
  String toString() =>
      'MapFacets($distance, $surface, $lens, $heat, clubs: $clubs)';
}

const MapFacets anyFacets = MapFacets();

/// The count on the Filters button: the facets that narrow what is shown
/// away from "any" (distance, surface, a lens other than Popular). The layers
/// are not counted, because the search bar already names them; nor are the
/// heat source and the club pins, which choose what to draw rather than
/// narrow it.
int filtersBadgeCount(MapFacets facets) =>
    (facets.distance != DistanceBucket.any ? 1 : 0) +
    (facets.surface != null ? 1 : 0) +
    (facets.lens != 'popular' ? 1 : 0);

const List<String> _surfaces = ['road', 'trail', 'mixed'];
const List<String> lenses = [
  'popular',
  'official',
  'featured',
  'friends',
  'hidden_gems'
];

DistanceBucket? _distance(String? s) {
  for (final b in DistanceBucket.values) {
    if (b.name == s) return b;
  }
  return null;
}

/// The facets a link carries (`distance`, `surface`, `route_lens`, `heat`,
/// `clubs`); anything unknown is the default.
MapFacets parseFacets(Map<String, String> params) {
  final s = params['surface'];
  final l = params['route_lens'];
  return MapFacets(
    distance: _distance(params['distance']) ?? DistanceBucket.any,
    surface: s != null && _surfaces.contains(s) ? s : null,
    lens: l != null && lenses.contains(l) ? l : 'popular',
    heat: params['heat'] == 'mine' ? HeatSource.mine : HeatSource.popular,
    clubs: params['clubs'] == '1',
  );
}

/// The list's orders. Nearest is to the map's centre, so it needs no
/// location grant.
const List<ExploreSort> browseSorts = [
  ExploreSort.nearest,
  ExploreSort.mostRun,
  ExploreSort.name
];

String sortParam(ExploreSort sort) => switch (sort) {
      ExploreSort.nearest => 'nearest',
      ExploreSort.mostRun => 'most_run',
      ExploreSort.name => 'name',
    };

ExploreSort parseSort(String? raw) {
  for (final s in browseSorts) {
    if (sortParam(s) == raw) return s;
  }
  return ExploreSort.nearest;
}

abstract interface class BrowseItem {
  String get id;
  String get name;
  double get lat;
  double get lng;

  /// Routes only; every other layer sorts after them under Most run.
  int? get runCount;
}

/// The list in the reader's order. Every branch ends on the folded name and
/// the id, so equal keys never swap between reads.
List<T> sortBrowseItems<T extends BrowseItem>(
    List<T> items, ExploreSort sort, LatLngPoint? centre) {
  int byName(T a, T b) => compareFoldedNames(a.name, a.id, b.name, b.id);
  final out = [...items];
  if (sort == ExploreSort.nearest && centre != null) {
    final d = Map<T, double>.identity();
    for (final i in out) {
      d[i] = haversineMetres(centre.lat, centre.lng, i.lat, i.lng);
    }
    out.sort((a, b) {
      final c = d[a]!.compareTo(d[b]!);
      return c != 0 ? c : byName(a, b);
    });
    return out;
  }
  if (sort == ExploreSort.mostRun) {
    out.sort((a, b) {
      final c = (b.runCount ?? -1) - (a.runCount ?? -1);
      return c != 0 ? c : byName(a, b);
    });
    return out;
  }
  out.sort(byName);
  return out;
}

/// What one routes read returns at most. A view holding that many shows
/// "100+", since more may be there than came back.
const int routesCap = 100;

bool routesCapped(int rows) => rows >= routesCap;

/// The map's view in a link (`at=lat,lng,zoom`), five decimals (about a
/// metre).
class MapAt {
  const MapAt({required this.lat, required this.lng, required this.zoom});
  final double lat;
  final double lng;
  final double zoom;

  @override
  bool operator ==(Object other) =>
      other is MapAt &&
      other.lat == lat &&
      other.lng == lng &&
      other.zoom == zoom;

  @override
  int get hashCode => Object.hash(lat, lng, zoom);

  @override
  String toString() => 'MapAt($lat, $lng, $zoom)';
}

// A whole number prints without the ".0" Dart gives a double, as the web's
// Number does.
String _num(double n, int decimals) {
  final rounded = double.parse(n.toStringAsFixed(decimals));
  if (rounded == 0) return '0';
  final s = rounded.toString();
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

String mapAtParam(MapAt at) =>
    '${_num(at.lat, 5)},${_num(at.lng, 5)},${_num(at.zoom, 2)}';

/// The view an `at` value names, or null when it is missing or not a place.
MapAt? parseMapAt(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final parts = raw.split(',').map((x) => double.tryParse(x.trim())).toList();
  if (parts.length != 3 || parts.any((n) => n == null || !n.isFinite)) {
    return null;
  }
  final lat = parts[0]!;
  final lng = parts[1]!;
  final zoom = parts[2]!;
  if (lat.abs() > 90 || lng.abs() > 180 || zoom < 0 || zoom > 22) return null;
  return MapAt(lat: lat, lng: lng, zoom: zoom);
}

/// "Build a route here": the route builder opened at the map's view.
String buildRouteHref(MapAt at) =>
    '/routes/new?at=${Uri.encodeComponent(mapAtParam(at))}';

/// The page's link for a state: the layers, the facets, the search, the list
/// view and its order, each left out when it is the default so a shared link
/// is short. Every other parameter [current] already holds is kept, in its
/// place.
String browseHref(
  String path,
  Map<String, String> current, {
  required List<MapLayerId> layers,
  required MapFacets facets,
  required String query,
  required bool list,
  ExploreSort? sort,
  List<MapLayerId> fallback = defaultLayers,
}) {
  final p = <String, String>{...current};
  void set(String key, String? value) {
    if (value == null) {
      p.remove(key);
    } else {
      p[key] = value;
    }
  }

  set('show', layersParam(layers, fallback: fallback));
  set('distance',
      facets.distance == DistanceBucket.any ? null : facets.distance.name);
  set('surface', facets.surface);
  set('route_lens', facets.lens == 'popular' ? null : facets.lens);
  set('heat', facets.heat == HeatSource.popular ? null : 'mine');
  set('clubs', facets.clubs ? '1' : null);
  set('sort',
      sort == null || sort == ExploreSort.nearest ? null : sortParam(sort));
  final q = query.trim();
  set('q', q.isEmpty ? null : q);
  set('view', list ? 'list' : null);
  final qs = Uri(queryParameters: p).query;
  return qs.isEmpty ? path : '$path?$qs';
}

/// Where a browse map opens.
enum OpenCamera { remembered, here, fit }

/// One opening for every browse map: the last view this device kept, else
/// the reader's place when location is already granted (opening never asks),
/// else a frame round everything the map shows.
OpenCamera openCamera({required bool remembered, required bool locationGranted}) {
  if (remembered) return OpenCamera.remembered;
  if (locationGranted) return OpenCamera.here;
  return OpenCamera.fit;
}

/// What a search another screen handed the map does to its opening.
enum SearchOpening { frame, pick, none }

/// A search handed over with the screen (`initialQuery`) outranks the kept
/// view and the reader's place: the map opens framing the catalogue items it
/// names, or on the one it names. It answers once, when the catalogues have
/// loaded, and never for a search the reader typed here, a map the reader has
/// moved, or a search naming nothing in the catalogues, which opens as
/// [openCamera] says.
SearchOpening searchOpening({
  required String handed,
  required String query,
  required int matches,
  required bool touched,
  required bool answered,
}) {
  final asked = handed.trim();
  if (answered || touched || asked.isEmpty || query.trim() != asked) {
    return SearchOpening.none;
  }
  if (matches == 0) return SearchOpening.none;
  return matches == 1 ? SearchOpening.pick : SearchOpening.frame;
}

enum LocatePermission { granted, prompt, denied, unsupported }

enum LocateAction { locate, refused, unsupported }

/// What the round locate button does: read the place when the app may
/// (asking first when it has not been asked), or say how to turn location on
/// when the reader refused it or the device cannot locate at all.
LocateAction locateAction(LocatePermission permission) => switch (permission) {
      LocatePermission.denied => LocateAction.refused,
      LocatePermission.unsupported => LocateAction.unsupported,
      LocatePermission.granted || LocatePermission.prompt => LocateAction.locate,
    };

/// What the bottom sheet shows. A selected item wins over everything; a map
/// with every layer off says so before it counts anything.
enum SheetState { selected, nothing, error, empty, peek }

SheetState sheetState({
  required bool selected,
  required int layersOn,
  required bool failed,
  required bool loading,
  required int inView,
}) {
  if (selected) return SheetState.selected;
  if (layersOn == 0) return SheetState.nothing;
  if (failed) return SheetState.error;
  if (!loading && inView == 0) return SheetState.empty;
  return SheetState.peek;
}
