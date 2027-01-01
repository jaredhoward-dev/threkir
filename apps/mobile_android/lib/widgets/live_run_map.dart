import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart';

import '../basemap_credits.dart' show tileEnv;
import '../l10n/gen/app_localizations.dart';
import '../map_heading.dart';
import '../map_tile_readiness.dart' show BasemapHealth;
import 'package:core_models/core_models.dart' show ActivityType;
import '../preferences.dart' show activeMapStyle;
import '../map_zoom_step.dart';
import '../tile_cache.dart';
import '../course_gates.dart' show CourseGate, gateBoxParts;
import '../course_line_geometry.dart'
    show
        CourseDistanceMark,
        CoursePillSize,
        CoursePoint,
        checkpointNumbersZoom,
        checkpointTagGrowth,
        grownTagSize,
        seatDistanceMarks,
        widestTagSize;
import '../gate_crossing.dart' show Gate;
import 'course_lines_map.dart' show courseGateLayers;
import 'park_course_map.dart'
    show courseGateBoxLayers, courseStartBoxLayers, courseWalkInLayer;
import 'course_walk_tag.dart';
import 'map_attribution.dart';
import 'pace_segments.dart';
import 'route_ahead_layer.dart';
import 'route_arrows_layer.dart';
import 'route_ends_layer.dart';
import 'track_decorations.dart';
import 'track_segment.dart';

/// Apply a 1-2-3-2-1 weighted moving average to the track so GPS jitter
/// shows as a smoother line instead of a visible zig-zag. The first two
/// and last two points are preserved unchanged. Display-only — the stored
/// run keeps the raw waypoints.
///
/// This reduces noise but cannot correct systematic offset from the road
/// (i.e. when GPS reports you 5 m off the centreline). The real fix is
/// backend map matching — see docs/product/roadmap.md.
List<LatLng> smoothTrack(List<LatLng> points) {
  if (points.length < 5) return points;
  final out = List<LatLng>.from(points);
  for (int i = 2; i < points.length - 2; i++) {
    out[i] = _kernel(points, i);
  }
  return out;
}

/// One 1-2-3-2-1 weighted-average sample at index [i] of [p] — the body of
/// [smoothTrack]'s interior loop, factored out so the incremental path can
/// evaluate it at a single index. Callers guarantee `2 <= i < p.length - 2`.
LatLng _kernel(List<LatLng> p, int i) {
  final a = p[i - 2], b = p[i - 1], c = p[i], d = p[i + 1], e = p[i + 2];
  return LatLng(
    (a.latitude +
            b.latitude * 2 +
            c.latitude * 3 +
            d.latitude * 2 +
            e.latitude) /
        9,
    (a.longitude +
            b.longitude * 2 +
            c.longitude * 3 +
            d.longitude * 2 +
            e.longitude) /
        9,
  );
}

/// Two-pass smoothing of [raw] (== `smoothTrack(smoothTrack(raw))`) that
/// reuses [prev] — the smoothed output for raw's first [prevLen] points —
/// when the track has only grown by appended points.
///
/// Why this is exact: the kernel at index `i` reads `[i-2, i+2]`, so two
/// passes make `s2[i]` depend on `raw[i-4 .. i+4]`. Appending tail points
/// therefore cannot change `s2[i]` for `i < prevLen - 4`; that prefix is
/// copied verbatim from [prev] and only the `[prevLen-4, len)` suffix is
/// recomputed. Cost is O(appended) instead of O(n), turning the live map's
/// per-GPS-fix resmooth from O(n) (→ O(n^2) over a multi-hour ultra) into a
/// bounded tail update. Falls back to a full rebuild when [prev] can't serve
/// as a prefix (cold start, reset, shrink, or sub-5-point tracks where
/// `smoothTrack` is the identity).
@visibleForTesting
List<LatLng> smoothTrackIncremental(
  List<LatLng> raw,
  List<LatLng>? prev,
  int prevLen,
) {
  final m = raw.length;
  if (prev == null || prevLen < 5 || prev.length != prevLen || m <= prevLen) {
    return smoothTrack(smoothTrack(raw));
  }
  final from = prevLen - 4; // prevLen >= 5 ⇒ from >= 1
  final s1from = from - 2 < 0 ? 0 : from - 2;
  // First pass over just the window the suffix needs: indices [s1from, m).
  final s1 = List<LatLng>.generate(m - s1from, (k) {
    final j = s1from + k;
    return (j < 2 || j >= m - 2) ? raw[j] : _kernel(raw, j);
  });
  return List<LatLng>.generate(m, (i) {
    if (i < from) return prev[i];
    if (i < 2 || i >= m - 2) return s1[i - s1from];
    final a = s1[i - 2 - s1from],
        b = s1[i - 1 - s1from],
        c = s1[i - s1from],
        d = s1[i + 1 - s1from],
        e = s1[i + 2 - s1from];
    return LatLng(
      (a.latitude +
              b.latitude * 2 +
              c.latitude * 3 +
              d.latitude * 2 +
              e.latitude) /
          9,
      (a.longitude +
              b.longitude * 2 +
              c.longitude * 3 +
              d.longitude * 2 +
              e.longitude) /
          9,
    );
  });
}

/// Live map shown during a run, displaying the GPS track and current position.
///
/// Inspired by Nike Run Club: dark map, bright route line, pulsing blue dot.
/// OSM-tile fallback URL. Public, free, rate-limited per OSM's
/// tile-usage policy — appropriate for the no-config dev path but
/// NOT for production. The fallback exists so the map renders
/// SOMETHING when neither MAPTILER_KEY nor TILE_URL_TEMPLATE is
/// set (via `--dart-define` or `.env.development`); MissingMapTilesHint
/// surfaces the diagnostic
/// alongside.
const _kOsmTileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// MapTiler raster style slug for a [kMapStyles] preference. Mirrors the
/// slug switch in web's `buildMapStyleUrl`
/// (`apps/web/src/lib/routes/map-style-url.ts`) so the roaming `map_style`
/// preference resolves to the same basemap on both platforms: `streets`
/// follows the app theme, the other three name a fixed basemap.
String _maptilerSlug(String mapStyle, bool prefersDark) {
  switch (mapStyle) {
    case 'satellite':
      return 'satellite';
    case 'outdoors':
      return 'outdoor-v2';
    case 'dark':
      return 'streets-v2-dark';
    default:
      return prefersDark ? 'streets-v2-dark' : 'streets-v2';
  }
}

bool _slugIsDark(String slug) =>
    slug == 'streets-v2-dark' || slug == 'satellite';

/// The `TILE_URL_TEMPLATE` override, moved onto the dev server's `dark`
/// style when the preference under this theme resolves to dark ground.
/// `bin/protomaps-dev.sh` serves the same layers as `basic` (light) and
/// `dark`, and the override names one of them; without this swap the dark
/// theme drew light maps and thumbnails in dev while production followed
/// the theme through [_maptilerSlug]. An override naming any other style
/// is used as written. Twin of web's `localStyleForSlug`
/// (`map-style-url.ts`).
String _themedOverride(String override, String mapStyle, Brightness brightness) {
  if (!_slugIsDark(_maptilerSlug(mapStyle, brightness == Brightness.dark))) {
    return override;
  }
  return override.replaceFirst('/styles/basic/', '/styles/dark/');
}

/// Build the raster-tile URL template. Resolution precedence:
///   1. `TILE_URL_TEMPLATE` override (local Protomaps tileserver-gl
///      dev setup — see `docs/ops/protomaps_local_setup.md`)
///   2. `MAPTILER_KEY` → the MapTiler style named by [mapStyle] under
///      [brightness]
///   3. OSM tiles as a last-resort fallback so the map isn\'t blank
///      on a dev setup with neither env var configured
///
/// File-level pure helper so the env-resolution contract is
/// unit-testable without booting the widget. Reads only the keys it
/// needs from the supplied env map so tests can pass a tiny
/// `Map<String, String>` rather than poking dotenv.
///
/// Whitespace-only overrides are treated as absent — a stray space
/// after `TILE_URL_TEMPLATE=` in `.env.development` shouldn't silently
/// disable MapTiler. Matches the Kotlin `buildTileUrl` `isNotBlank`
/// semantics on the Wear OS side; see `decisions.md § 68`.
///
/// The OSM fallback (May 2026 audit) replaces a pre-existing bug
/// where the helper returned `https://api.maptiler.com/...?key=`
/// (empty key) on an unconfigured dev machine — every tile request
/// 403\'d and the map rendered blank. Callers that wanted OSM as a
/// fallback had to reimplement the check themselves; now it\'s the
/// universal contract.
@visibleForTesting
String resolveTileUrl(
  Map<String, String> env, {
  required String mapStyle,
  required Brightness brightness,
}) {
  final override = (env['TILE_URL_TEMPLATE'] ?? '').trim();
  if (override.isNotEmpty) {
    return _themedOverride(override, mapStyle, brightness);
  }
  final key = (env['MAPTILER_KEY'] ?? '').trim();
  if (key.isEmpty) return _kOsmTileUrl;
  final slug = _maptilerSlug(mapStyle, brightness == Brightness.dark);
  return 'https://api.maptiler.com/maps/$slug/{z}/{x}/{y}@2x.png?key=$key';
}

/// Whether the basemap [resolveTileUrl] resolves to under the same
/// arguments is dark. Overlays derive their separator from this rather
/// than from the app theme: the OSM fallback is light whatever the theme
/// is, and a `dark` preference is dark even in the light theme.
///
/// Satellite counts as dark — imagery is mid-to-low luminance, and a light
/// halo is what reads over it.
///
/// A `TILE_URL_TEMPLATE` override points at an arbitrary self-hosted
/// style whose luminance we cannot know, so it is treated as light unless
/// the URL names a dark style. `bin/protomaps-dev.sh` serves the light
/// `basic` style, which is the case that has to be right by default.
@visibleForTesting
bool resolveBasemapIsDark(
  Map<String, String> env, {
  required String mapStyle,
  required Brightness brightness,
}) {
  final override = (env['TILE_URL_TEMPLATE'] ?? '').trim();
  if (override.isNotEmpty) {
    return _themedOverride(override, mapStyle, brightness)
        .toLowerCase()
        .contains('dark');
  }
  if ((env['MAPTILER_KEY'] ?? '').trim().isEmpty) return false;
  return _slugIsDark(_maptilerSlug(mapStyle, brightness == Brightness.dark));
}

/// Static-image URL for a track thumbnail, on the basemap [resolveTileUrl]
/// resolves under the same arguments — same `TILE_URL_TEMPLATE` override,
/// same MapTiler slug for [mapStyle] × [brightness]. Null when neither is
/// configured, so the caller paints its polyline-only fallback rather than
/// requesting a keyless MapTiler URL that can only 4xx.
///
/// [width] × [height] are logical pixels; density is applied here. MapTiler
/// takes an `@2x` suffix. tileserver-gl's static endpoint has none, so the
/// local request is made at twice the size and the widget downsamples it.
/// MapTiler's Static Maps API takes any MapTiler map id, so every slug
/// [_maptilerSlug] returns has a static counterpart and none is remapped.
///
/// [path] is the already-encoded `path=` value. Twin of web's
/// `buildTrackThumbnailUrl` (`routes/static_map.ts`), decisions § 1749.
String? resolveStaticMapUrl(
  Map<String, String> env, {
  required String mapStyle,
  required Brightness brightness,
  required int width,
  required int height,
  required String path,
}) {
  final override = (env['TILE_URL_TEMPLATE'] ?? '').trim();
  if (override.isNotEmpty) {
    final themed = _themedOverride(override, mapStyle, brightness);
    final base = themed.replaceFirst(
      RegExp(r'/\{z\}/\{x\}/\{y\}(@2x)?\.png$'),
      '',
    );
    if (base != themed) {
      return '$base/static/auto/${width * 2}x${height * 2}.png?path=$path';
    }
  }
  final key = (env['MAPTILER_KEY'] ?? '').trim();
  if (key.isEmpty) return null;
  final slug = _maptilerSlug(mapStyle, brightness == Brightness.dark);
  return 'https://api.maptiler.com/maps/$slug/static/auto/${width}x$height@2x.png'
      '?key=$key&path=$path';
}

/// Tile URL for an explicit basemap choice. The share cards call this with
/// a pinned dark basemap; every on-screen map goes through
/// [currentTileUrl].
String tileUrlFor(String mapStyle, Brightness brightness) =>
    resolveTileUrl(tileEnv(), mapStyle: mapStyle, brightness: brightness);

/// Production-callsite convenience: the user's basemap preference under
/// the ambient theme. Use this from screen build() methods.
String currentTileUrl(BuildContext context) =>
    tileUrlFor(activeMapStyle, Theme.of(context).brightness);

/// Companion to [currentTileUrl] — whether the basemap it just resolved is
/// dark, so overlays can pick a separator that shows against it.
bool currentBasemapIsDark(BuildContext context) => resolveBasemapIsDark(
  tileEnv(),
  mapStyle: activeMapStyle,
  brightness: Theme.of(context).brightness,
);

/// Colour behind the tile grid. `flutter_map` paints its own `#E0E0E0`
/// default under every layer, which on the dark basemap the app was locked
/// to before § 489 made a failed or still-loading tile a 13:1 bright
/// rectangle. Keying the void to the resolved basemap makes a gap read as
/// map-not-here rather than as a hole punched through the map.
Color basemapVoidColour({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF23252B) : const Color(0xFFE6E1D8);

int _tileFailures = 0;

/// The basemap raster layer, with the failure treatment every map shares.
///
/// A tile that 404s or times out leaves nothing drawn, and `flutter_map`
/// caches the failure: without an eviction strategy the gap survives every
/// later pan back over the same ground for the life of the layer. Evicting
/// error tiles once they leave the pruning margin means the next approach
/// re-requests them, which is what a dropped connection at the start of a
/// run needs.
///
/// No `errorImage`: a per-tile broken-image glyph tiled across the viewport
/// is a worse failure surface than the basemap-coloured void
/// [basemapVoidColour] already paints, and it would ship an asset whose
/// only job is to be seen when something is wrong.
///
/// Logging is an L2 auxiliary effect — first failure then every hundredth,
/// so a flaky network can't drown the log the recording stack writes to.
TileLayer basemapTileLayer({
  required String urlTemplate,
  String? offlinePackRouteId,
  int maxNativeZoom = 19,
  double maxZoom = 19,
  TileBuilder? tileBuilder,
}) => TileLayer(
  urlTemplate: urlTemplate,
  userAgentPackageName: 'com.threkir.app',
  maxNativeZoom: maxNativeZoom,
  maxZoom: maxZoom,
  tileBuilder: tileBuilder,
  evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
  errorTileCallback: (tile, error, _) {
    _tileFailures++;
    if (_tileFailures == 1 || _tileFailures % 100 == 0) {
      debugPrint(
        'basemap tile failed (${tile.coordinates}, '
        '$_tileFailures so far): $error',
      );
    }
  },
  tileProvider: TileCache.tileProviderForRoute(offlinePackRouteId),
  // A tile enlarged from an offline pack is replaced in place when the real
  // one arrives; fading the second in from nothing would blink.
  tileDisplay: const TileDisplay.fadeIn(reloadStartOpacity: 1),
);

/// Separator between an overlay and the basemap: the casing under the
/// recorded track, and the ring around a coloured marker dot.
///
/// Against a representative MapTiler `streets-v2-dark` land fill the old
/// fixed `#1E1B4B` casing computes to 1.08:1 — it did nothing at all on
/// the dark basemap every map was locked to. Flipped by basemap it reads
/// 15.5:1 (white on dark) and 13.9:1 (`#1E1B4B` on an OSM light fill).
Color mapOverlayOutline({required bool darkBasemap}) =>
    darkBasemap ? Colors.white : const Color(0xFF1E1B4B);

/// The saved / recorded track line drawn as one colour — the list
/// thumbnails. The theme's coral (decisions § 1772): bright coral on a dark
/// basemap, a deep coral on a light one, where it also holds 3:1 over water.
/// Same two rungs as web's `mapTrackLine` (`basemap_contrast.ts`), and the
/// middle stop of [trackGradientColours] on each basemap.
Color mapTrackLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFF08A5D) : const Color(0xFFA33D1A);

/// A planned course drawn under a live recording, so the coral track laid
/// over it reads as the distance done and this line as the way ahead. Web's
/// `mapHintLine` rungs: 6.7:1 on the dark land sample, 6.6:1 on the light
/// one and 4.8:1 over light water.
Color mapCourseGuideLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF94A3B8) : const Color(0xFF475569);

/// The route being drafted in the route builder. Twin of web's
/// `mapDraftLine`.
Color mapDraftLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF60A5FA) : const Color(0xFF1D4ED8);

/// The stretch of a drafted route that doubles back over itself. Twin of
/// web's `mapOverlapLine`.
Color mapOverlapLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFC084FC) : const Color(0xFF7E22CE);

/// A previewed route's line. Twin of web's `mapHoverLine`.
Color mapHoverLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF22D3EE) : const Color(0xFF0E7490);

/// A route pinned ("kept on map") on the routes heatmap, distinct from
/// [mapHoverLine]. Twin of web's `mapPinnedLine`.
Color mapPinnedLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFA78BFA) : const Color(0xFF6D28D9);

/// Explore's club events pins. Twin of web's `mapClimbLine`, the rung web's
/// `mapLayerColour('events')` draws in.
Color mapClimbLine({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFF472B6) : const Color(0xFF9D174D);

/// A park course's start and finish zones: the band's edge, the timing line
/// and its arrow, and the key swatch. Twin of web's `mapStartZoneColour` /
/// `mapFinishZoneColour` (`basemap_contrast.ts`, decisions § 2582). Not the
/// semantic success / danger caps: on a light basemap the danger red reads
/// 1.00:1 against the coral track, and a deuteranope sees the two caps at
/// 1.03:1. These split by lightness as well as hue, and each clears 3:1
/// against every ground of its own basemap.
Color mapStartZoneColour({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF86EFAC) : const Color(0xFF15803D);

Color mapFinishZoneColour({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFEF4444) : const Color(0xFF701A1A);

/// Ink on a start or finish box's name tag, which is filled with the box's
/// colour. Twin of web's `mapBoxInk`: white on the deep light-basemap rungs,
/// near-black on the bright dark-basemap ones, AA on both box colours.
Color mapBoxInk({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFF0F172A) : Colors.white;

/// The zone band's fill opacity; the wash is decoration, the edge and the
/// cased line carry the floor. Twin of web's `MAP_ZONE_FILL_OPACITY`.
const double mapZoneFillOpacity = 0.3;

/// The opacity the personal heatmap's cells and its track lines rest at.
/// Each rung of [mapHeatRamp] and the [mapTrackLine] it crossfades into is
/// held to 3:1 composited at this value. Twin of web's `MAP_HEAT_OPACITY`.
const double mapHeatOpacity = 0.85;

/// The personal heatmap's density ramp, low to high, for the basemap it is
/// drawn over. Twin of web's `mapHeatRamp` (`basemap_contrast.ts`): the
/// cool-to-hot hue order of the fixed set it replaced, at the rung of each
/// hue that clears the floor on every ground of its own basemap.
List<Color> mapHeatRamp({required bool darkBasemap}) => darkBasemap
    ? const [
        Color(0xFF60A5FA),
        Color(0xFF34D399),
        Color(0xFFFBBF24),
        Color(0xFFF87171),
      ]
    : const [
        Color(0xFF1D4ED8),
        Color(0xFF065F46),
        Color(0xFF92400E),
        Color(0xFF991B1B),
      ];

/// Dark casing under every solid map line, wider than the line so a 1.5 px
/// edge shows either side and holds it apart from the raster's road
/// strokes, which are baked into the tile and cannot be drawn under it.
const Color mapLineCasing = Color(0x8C0B0A14);
const double mapLineCasingWidth = 8;

/// The opaque dark casing under a course drawn as a line to follow
/// (`CourseLine`, decisions § 2920): near-black on either basemap, so the
/// narrow line keeps a hard edge against the light basemap's pale roads and
/// the dark one's grey ones alike, where a white casing read as a second
/// road beside it.
const Color mapCourseLineCasing = Color(0xFF101014);
const double mapLineWidth = 5;

/// [points] as one opaque line over its casing, round-capped and
/// round-joined so a hairpin does not spike. [width] narrows or widens the
/// line; the casing keeps its 1.5 px edge either side.
List<Polyline> solidMapLine(
  List<LatLng> points,
  Color color, {
  double width = mapLineWidth,
}) => [
  Polyline(
    points: points,
    strokeWidth: width + mapLineCasingWidth - mapLineWidth,
    color: mapLineCasing,
    strokeCap: StrokeCap.round,
    strokeJoin: StrokeJoin.round,
  ),
  Polyline(
    points: points,
    strokeWidth: width,
    color: color,
    strokeCap: StrokeCap.round,
    strokeJoin: StrokeJoin.round,
  ),
];

/// Amber accent for the map's transient overlays — the selected-segment
/// highlight, the coarse last-seen ring, and the elevation-chart hover dot.
///
/// One amber served every map while all seven were locked to the dark
/// basemap. § 489 unlocked the light ones and left `#F59E0B` at 1.87:1
/// against a representative light land fill (1.96:1 against a paler one) —
/// under WCAG 1.4.11's 3:1 floor for a non-text element carrying meaning.
/// The light-basemap rung is the first darker amber that clears it, at
/// 4.38:1, and still holds 3.13:1 over a light basemap's water fill.
/// `#F59E0B` stays on the dark basemap, where it reads 8.00:1.
@visibleForTesting
Color mapAccentColour({required bool darkBasemap}) =>
    darkBasemap ? const Color(0xFFF59E0B) : const Color(0xFFB45309);

/// Gradient stops for the recorded track, oldest → newest. Both coral ramps
/// move away from the basemap, so the newest stretch is always the most
/// prominent and every stop clears 3:1 against its basemap.
@visibleForTesting
List<Color> trackGradientColours({required bool darkBasemap}) => darkBasemap
    ? const [Color(0xFFD9683A), Color(0xFFF08A5D), Color(0xFFF8B597)]
    : const [Color(0xFFB5461F), Color(0xFFA33D1A), Color(0xFF7A2C12)];

/// Point at a fractional [index] along [line], linearly interpolated
/// between the two adjacent vertices (clamped to the line's range).
/// The replay dot animates through this instead of tweening raw
/// lat/lng chords: every interpolated position lies exactly on the
/// polyline segment it falls in, so the dot can never leave the
/// rendered line. Returns null for an empty line.
LatLng? latLngAtFractionalIndex(List<LatLng> line, double index) {
  if (line.isEmpty) return null;
  final maxIdx = (line.length - 1).toDouble();
  final fi = index.isNaN ? 0.0 : index.clamp(0.0, maxIdx).toDouble();
  final lo = fi.floor();
  final hi = fi.ceil();
  if (lo == hi) return line[lo];
  final t = fi - lo;
  final a = line[lo];
  final b = line[hi];
  return LatLng(
    a.latitude + (b.latitude - a.latitude) * t,
    a.longitude + (b.longitude - a.longitude) * t,
  );
}

/// A course marker (aid station, cutoff, …) to paint on the map. `color`
/// is the shared hex from `routeMarkerKinds` so a pin matches the web twin
/// and the schedule list.
class MapMarkerPin {
  final String id;
  final String label;
  final String color;
  final double lat;
  final double lng;
  const MapMarkerPin({
    required this.id,
    required this.label,
    required this.color,
    required this.lat,
    required this.lng,
  });
}

/// A park course checkpoint on the live map during a timed course run
/// (#1446): its 1-based number and whether this attempt has passed it.
class LiveCheckpointMark {
  final double lat;
  final double lng;
  final int number;
  final bool passed;
  const LiveCheckpointMark({
    required this.lat,
    required this.lng,
    required this.number,
    required this.passed,
  });
}

class LiveRunMap extends StatefulWidget {
  /// The GPS track recorded so far.
  final List<Waypoint> track;

  /// Latest raw GPS fix. When present, drives the blue dot so it can refresh
  /// faster than the track-append threshold. Falls back to the last track
  /// point when null.
  final Waypoint? currentPosition;

  /// Authoritative index of [currentPosition] within [track]. When set,
  /// the smoothed-dot snap looks up `smoothed[currentPositionIndex]`
  /// directly instead of scanning for a lat/lng match. Required for
  /// loop routes where multiple track waypoints share the same coord
  /// (start == end) — without the explicit index the scan would
  /// snap-to-start every time the user scrubbed to the end. Pass it
  /// from the replay path; leave null for live recording (where the
  /// latest fix isn't in the track and the dot renders at raw coords).
  final int? currentPositionIndex;

  /// Optional planned route to show underneath the live track.
  final List<Waypoint>? plannedRoute;

  /// Whether to auto-follow the runner's position.
  final bool followRunner;

  /// While following, turn the camera so the direction of travel is at the
  /// top (decisions § 2895). North-up when false, when stopped, and until
  /// two moving fixes have given a heading.
  final bool headingUp;

  /// Shows the heading-up toggle in the control stack's top seat (with
  /// [controlStack]); null hides it.
  final ValueChanged<bool>? onHeadingUpChanged;

  /// Logical pixels at the bottom of the widget that are covered by an
  /// overlay (e.g. the run stats panel). The follow-cam shifts the dot up by
  /// half of this so it sits in the visible area above the overlay instead
  /// of behind it.
  final double bottomPadding;

  /// The same at the map's end edge, for a host that stands its panel beside
  /// the map (the recording screen in landscape): the dot, the credit and the
  /// control stack keep to what is left.
  final double endPadding;

  /// Activity type that produced this track. When non-null the track is
  /// drawn as a per-segment pace heatmap (NRC-style) with an age-based
  /// alpha fade; when null it falls back to the legacy single gradient
  /// polyline — used by route_detail (no pace data) and manual-entry runs.
  /// Ignored when [finishedRun] is set.
  final ActivityType? activity;

  /// Draw [track] as a finished run rather than a live one: one solid line
  /// over a thin dark casing, with no glow and no age fade (both are
  /// recording-time signals), or — with [colourByPace] — a smoothed pace
  /// gradient on the run's own scale.
  final bool finishedRun;

  /// With [finishedRun], colour the line by smoothed pace
  /// ([buildPaceGradientPolylines]). Falls back to the solid line when the
  /// track carries no timing.
  final bool colourByPace;

  /// When true, decorate the recorded track with km / mile distance
  /// markers and direction chevrons (mirrors web's run-detail map).
  /// Defaults to false — the live recording surface already has a
  /// pulsing dot so direction is implicit.
  final bool showDecorations;

  /// Whether to label distance markers in miles instead of kilometres.
  final bool useMilesForDecorations;

  /// Authoritative route distance in metres. Used to scale the
  /// distance-marker positions when the polyline is sparser than the
  /// real route (legacy seed data + sparse user clicks). Mirrors the
  /// `totalDistanceM` prop on `RunMap.svelte`.
  final double? totalDistanceM;

  /// Fires when the user taps the map and the tap is close enough to
  /// the recorded track to be considered a segment selection. The
  /// callback receives a [SelectedSegment] for the ±150 m window
  /// around the nearest track point, or `null` when the tap was
  /// outside that radius (in which case the caller should clear any
  /// rendered popup). When `null`, the map disables the gesture.
  final ValueChanged<SelectedSegment?>? onSegmentSelect;

  /// Optional ghost-pacer marker — when non-null, renders a faint
  /// silhouette at the supplied position. The host (`run_screen.dart`)
  /// computes it during a structured workout step via
  /// [`ghostPacerPosition`]; when no workout is active it stays null
  /// and the marker is hidden. See `docs/features/workout_execution.md`
  /// § Ghost pacer.
  final Waypoint? ghostPosition;

  /// Linked-cursor index — when non-null AND within bounds of [track],
  /// paints a pulsing marker at `track[hoverIdx]`. Driven by the
  /// run-detail elevation chart's pointer crosshair (Nike/Strava-style
  /// brushing pattern). `null` clears the marker.
  final int? hoverIdx;

  /// Free-form "runner" marker position — when non-null, paints a
  /// pulsing dot at this lat/lng. Used by the route-detail screen's
  /// scrubber: a horizontal slider feeds an interpolated position
  /// along the planned polyline (computed by
  /// [interpolateAlongRoute] in `route_geometry.dart`) so the user
  /// can drag from start to finish and see the direction of the run.
  ///
  /// Independent of [hoverIdx] — that's an index into a recorded
  /// `track`, this is a free position along an arbitrary
  /// [plannedRoute]. Both can be set at once; both render the same
  /// `_PulsingDot` so the visual language stays consistent.
  final Waypoint? previewPosition;

  /// When true the current-position marker renders as the approximate
  /// `_CoarseDot` (a hollow amber ring) instead of the solid pulsing
  /// dot. Set by the spectator screen for the privacy-zone last-seen
  /// fix (migration 20270121_001) so it reads as a ~1 km cell, not a
  /// precise current position.
  final bool coarsePosition;

  /// When true the current-position marker is the live dot inside a wide
  /// translucent halo: a weak-GPS fix (migration 20271112000030) the
  /// recorder kept for distance but not for its line, so the spectator
  /// reads it as "somewhere around here". [coarsePosition] wins when both
  /// are set.
  final bool weakPosition;

  /// The live run records under an approximate location grant. With no fix
  /// to centre on, the empty map says so instead of a "Waiting for GPS"
  /// spinner, because no precise fix is coming until the runner turns
  /// precision on; the run screen's strip carries the settings action.
  final bool approximateLocation;

  /// The runner chose an indoor run before Start, so the recorder opened no
  /// position stream: the empty map says that instead of waiting for a fix
  /// that is not coming.
  final bool indoor;

  const LiveRunMap({
    super.key,
    required this.track,
    this.currentPosition,
    this.currentPositionIndex,
    this.plannedRoute,
    this.followRunner = true,
    this.headingUp = false,
    this.onHeadingUpChanged,
    this.bottomPadding = 0,
    this.endPadding = 0,
    this.activity,
    this.finishedRun = false,
    this.colourByPace = false,
    this.showDecorations = false,
    this.useMilesForDecorations = false,
    this.totalDistanceM,
    this.onSegmentSelect,
    this.ghostPosition,
    this.hoverIdx,
    this.previewPosition,
    this.coarsePosition = false,
    this.weakPosition = false,
    this.approximateLocation = false,
    this.indoor = false,
    this.courseMarkers = const [],
    this.courseStartGate,
    this.courseFinishGate,
    this.courseBoxes,
    this.offeredCourseBoxes = const [],
    this.courseWalkIn,
    this.keepInView,
    this.liveCheckpoints = const [],
    this.pinLayers = const [],
    this.coveredBottom,
    this.markerPlacing = false,
    this.onMarkerPlace,
    this.onMarkerTap,
    this.offlinePackRouteId,
    this.interactive = true,
    this.controlStack = false,
    this.controlStackLift = 0,
    this.creditMaxTextScale = double.infinity,
    this.controlStackTop = 0,
    this.onReplay,
    this.replaying = false,
    this.tileHealth,
    this.recentreLabel,
    this.dimTiles = false,
    this.routeAlongM,
    this.routeReversed = false,
    this.showRouteEnds = false,
    this.routeArrows = false,
  });

  /// Where the recorder matched the runner on [plannedRoute], metres from its
  /// start. Given on a following map, the route just past it is drawn over
  /// the recorded track ([RouteAheadLayer]).
  final double? routeAlongM;

  /// The runner is covering [plannedRoute] from its last point to its first,
  /// so the way ahead and the start and finish swap ends.
  final bool routeReversed;

  /// Marks the start and finish of [plannedRoute] ([RouteEndsLayer]). A
  /// course's own lines or boxes take their place.
  final bool showRouteEnds;

  /// Arrows along the whole of [plannedRoute] ([RouteArrowsLayer]), for a map
  /// the route is being chosen on.
  final bool routeArrows;

  /// Darkens the basemap and nothing drawn on it: the recording screen's
  /// battery saver. The lines, marker rings and credit take their
  /// dark-basemap colours, because light tiles under the dim are a mid grey
  /// the light-basemap ones disappear into.
  final bool dimTiles;

  /// The battery saver's veil over the tiles.
  static const Color tileDim = Color(0x99000000);

  /// Names the re-centre button where the dot is somebody else: a spectator's
  /// map goes back to the runner, not to "my location".
  final String? recentreLabel;

  /// Draws Replay as the stack's top round button on a finished run's map,
  /// a pause while [replaying]. The host owns the playback and moves
  /// [currentPosition].
  final VoidCallback? onReplay;
  final bool replaying;

  /// Logical pixels between [bottomPadding] and the control stack taken by
  /// a host's own bottom-anchored cards (the recording screen's cutoff,
  /// treadmill and race-undo column), so the stack sits above them rather
  /// than under them. The stack slides to a new lift.
  final double controlStackLift;

  /// Ceiling on the map credit's text scale, for a page with no room for it.
  final double creditMaxTextScale;

  /// Logical pixels from the map's top edge to the foot of an overlay the
  /// host draws over the map there (the recording screen's top band), 0 for
  /// none. The stack's seat starts 8 dp under it; with no row of room
  /// between it and the cards or the credit, the stack is not drawn.
  final double controlStackTop;

  /// What a [controlStackLift] raises the stack by: the host's cards and the
  /// seat's gap above them, or nothing without cards.
  static double controlStackLifted(double lift) =>
      lift > 0 ? lift + MapControlSeat.gap : 0;

  /// What one row of the stack needs under a host's top overlay: a 48 dp
  /// button and the 8 dp gap above it.
  static const double controlStackRow = 56;

  /// The top of the stack's seat under a top overlay ending [controlStackTop]
  /// from the map's top edge.
  static double controlStackSeatTop(double controlStackTop) =>
      controlStackTop > 0 ? controlStackTop + 8 : 12.0;

  /// What the stack's foot stands above a host's bottom overlay on a map
  /// [mapWidth] wide: the map credit's own height, which wraps and grows with
  /// the text size, and the gap over it. A host's bottom-anchored cards start
  /// there too.
  static double controlStackBase(BuildContext context, double mapWidth,
          {double creditMaxTextScale = double.infinity}) =>
      MapControlSeat.gap +
      mapAttributionHeight(context, mapWidth,
          maxTextScale: creditMaxTextScale);

  /// The height a host's bottom overlay leaves above itself so one row of
  /// the stack still fits between [controlStackSeatTop] and
  /// [controlStackBase].
  static double controlStackRoom(
          BuildContext context, double mapWidth, double controlStackTop,
          {double creditMaxTextScale = double.infinity}) =>
      controlStackSeatTop(controlStackTop) +
      48 +
      controlStackBase(context, mapWidth,
          creditMaxTextScale: creditMaxTextScale);

  /// Draws the shared map control stack (issue #1558, explore_map.md): the
  /// round Re-centre in the locate seat above the zoom pair, ui_kit's
  /// [MapRoundButton]. A rotate gesture is off, so the map turns only when
  /// the reader asks: given [onHeadingUpChanged], the stack's top seat is the
  /// heading-up toggle, which is the stack's compass. The spectator's map and
  /// the recording map take it. [onHeadingUpChanged] draws nothing without
  /// the stack.
  ///
  /// A framed map ([followRunner] false, [interactive]) takes the stack
  /// without asking: the zoom pair, and beside it Show the whole route once
  /// the reader has moved the map. It has no runner to re-centre on.
  final bool controlStack;

  /// False for a map that is only a glance inside a scrolling page (the idle
  /// Run page), so a drag over it scrolls the page rather than the map.
  final bool interactive;

  /// Told how each basemap tile settled, for a host that says when the map
  /// could not load.
  final BasemapHealth? tileHealth;

  /// The route this map is showing or following. Its offline pack, if one
  /// was pinned, is read first and the network/LRU cache fills the rest
  /// (decisions § 170). Null → the network/LRU cache alone.
  final String? offlinePackRouteId;

  /// Course markers (aid stations, cutoffs, …) painted as coloured pins
  /// with a label above the trace. Empty = no marker layer.
  final List<MapMarkerPin> courseMarkers;

  /// A race course's start and finish lines (decisions § 2390), drawn under
  /// the markers. Null for no line at that end.
  final CourseGate? courseStartGate;
  final CourseGate? courseFinishGate;

  /// A park course's start and finish boxes, drawn as its course page does.
  final ({Gate start, Gate finish})? courseBoxes;

  /// The boxes of park courses offered to the runner and not chosen (#1661):
  /// only each one's start box is drawn.
  final List<({Gate start, Gate finish})> offeredCourseBoxes;

  /// A park course's stored walk to its start line, drawn dashed under the
  /// course as its page draws it. It takes the place of the straight pointer
  /// to [keepInView] and is framed with it. Fewer than two points draw
  /// nothing.
  final List<({double lat, double lng})>? courseWalkIn;

  /// A place the follow camera frames together with the runner, with a
  /// dashed pointer between the two: a followed course's start while the
  /// runner is not yet in its box.
  final Waypoint? keepInView;

  /// A timed park course's checkpoints: numbered and grey until passed, then
  /// ticked. Empty = no checkpoint layer.
  final List<LiveCheckpointMark> liveCheckpoints;

  /// A host's own layers of pins, drawn over the route and the course boxes
  /// and under the runner's dot: the Look around map's nearby course starts
  /// (issue #1630). Each is a flutter_map layer.
  final List<Widget> pinLayers;

  /// The height a sheet over the map's foot will rest at, read when the map
  /// frames [keepInView]. [MapChromeInsets] alone has the height the sheet
  /// still has while a pick is raising it.
  final double Function()? coveredBottom;

  /// When true, a map tap reports its lat/lng up via [onMarkerPlace]
  /// (the marker-editor "tap to drop a pin" mode) instead of doing
  /// segment selection.
  final bool markerPlacing;
  final ValueChanged<Waypoint>? onMarkerPlace;
  final ValueChanged<String>? onMarkerTap;

  @override
  State<LiveRunMap> createState() => _LiveRunMapState();
}

class _LiveRunMapState extends State<LiveRunMap> with TickerProviderStateMixin {
  final MapController _mapController = MapController();
  bool _userPanned = false;
  bool _mapReady = false;

  /// The zoom the follow camera keeps: street zoom until the reader picks
  /// another with the zoom pair or a pinch (clamped to
  /// [_followZoomMin]..[_followZoomMax]).
  double _followZoom = _followZoomMax;
  static const double _followZoomMin = 12;
  static const double _followZoomMax = 19;

  final HeadingSmoother _heading = HeadingSmoother();
  double _rotationStart = 0;
  double _rotationEnd = 0;
  double _rotation = 0;

  // Currently-highlighted segment from the most-recent tap, when
  // segment-selection is enabled. Null when no segment is selected (or
  // the feature is disabled).
  SelectedSegment? _selectedSegment;

  // Cumulative-distance vector for the segment-selection nearest-index
  // path. Recomputed only when the track length changes — the host
  // only ever appends to the track during a recording, so a matching
  // length means the cumulative array is still valid.
  List<double>? _cachedCumulative;
  int _cachedCumulativeForLen = -1;

  // Shared disk-backed tile cache (via [TileCache.init] at app startup).
  // Survives app restarts — a previously-loaded area renders offline.
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  // Position interpolation — tweens the dot from the previous GPS fix to the
  // next one over [_positionTweenDuration] so it glides instead of hopping.
  // The camera (when following) rides the interpolated position too.
  static const _positionTweenDuration = Duration(milliseconds: 900);
  late final AnimationController _positionController;
  LatLng? _animatedLatLng;

  // The glide to a new [LiveRunMap.keepInView] frame. Both ends are null
  // when no glide is running.
  late final AnimationController _easeController;
  ({LatLng center, double zoom})? _easeFrom;
  ({LatLng center, double zoom})? _easeTo;
  LatLng? _tweenStart;
  LatLng? _tweenEnd;

  // Replay (authoritative-index) tween state. The replay path animates
  // the dot in INDEX space along the smoothed polyline instead of the
  // lat/lng chord tween above — see didUpdateWidget for the why. Null
  // whenever the caller isn't driving `currentPositionIndex`.
  double? _animatedIdx;
  double? _idxTweenStart;
  double? _idxTweenEnd;

  // Cached smoothed track polyline. The tween controller drives ~1 Hz
  // rebuilds of LiveRunMap. A naive resmooth is two O(n) passes over the
  // full track; during a recording the length grows every GPS fix, so a
  // length-keyed cache misses every time → O(n^2) over a multi-hour run.
  // `_smoothedTrackFor` therefore extends this cache incrementally
  // (`smoothTrackIncremental`): equal length → reuse, longer → recompute
  // only the suffix the kernel can reach.
  List<LatLng>? _cachedSmoothedTrack;
  int _cachedSmoothedForLength = -1;

  // Cached per-segment pace buckets, keyed by activity. A segment's speed is
  // fixed once both endpoints exist, so appending only adds tail segments —
  // we extend this list rather than re-walk the whole track (O(n) haversine)
  // every fix. Feeds `buildPaceSegments` so it skips its own classify pass.
  List<int>? _cachedPaceBuckets;
  ActivityType? _cachedPaceBucketsForActivity;

  // Cached pace-heatmap polylines. Keyed by (length, activity) so a
  // manual activity change during preload rebuilds the buckets.
  List<Polyline>? _cachedPaceSegments;
  int _cachedPaceSegmentsForLength = -1;
  ActivityType? _cachedPaceSegmentsForActivity;

  // Cached finished-run pace gradient, keyed by the track it was built from.
  List<Polyline>? _cachedPaceGradient;
  List<Waypoint>? _cachedPaceGradientFor;

  // Cached halo + casing polylines for the recorded track. Without this,
  // the 45 Hz position-tween setState path re-allocates three Polyline +
  // three PolylineLayer widgets every frame even though their points are
  // unchanged. Keyed by length and by basemap — the casing flips with the
  // latter, so a style change must not serve a stale cache.
  List<Polyline>? _cachedHaloPolylines;
  int _cachedHaloForLength = -1;
  bool? _cachedHaloForDarkBasemap;

  String get _tileUrl => currentTileUrl(context);

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: AppMotion.pulse,
    );
    _pulseAnimation = Tween<double>(begin: 0.4, end: 0.0).animate(
      CurvedAnimation(parent: _pulseController, curve: AppMotion.curveStandard),
    );
    _positionController = AnimationController(
      vsync: this,
      duration: _positionTweenDuration,
    )..addListener(_onPositionTick);
    _easeController = AnimationController(
      vsync: this,
      duration: AppMotion.standard,
    )
      ..addListener(_onEaseTick)
      ..addStatusListener((status) {
        if (status != AnimationStatus.completed) return;
        _easeFrom = _easeTo = null;
        final pos = _animatedLatLng;
        if (mounted && pos != null && !_userPanned) _moveCamera(pos);
      });
    final first = _latestPosition;
    if (first != null && widget.followRunner) {
      _feedHeading(first);
      _rotation = _rotationEnd;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The pulse is L4 on the recording stack, and this map is L2 under it: a
    // failure to start or park the halo must not reach the trace, the camera
    // or the clock. It is also the reason the loop is driven from here rather
    // than from `initState` — the runner can turn reduce-motion on mid-run,
    // and a ticker left repeating for a 100-hour race costs battery on the
    // app's highest-traffic screen for an effect nobody asked to see.
    try {
      syncMotionLoop(context, _pulseController);
    } catch (e) {
      debugPrint('live run map: position-pulse motion sync failed: $e');
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _positionController.dispose();
    _easeController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  List<({double lat, double lng})>? get _walkIn {
    final walk = widget.courseWalkIn;
    return walk == null || walk.length < 2 ? null : walk;
  }

  List<Widget> _walkInLayers(bool darkBasemap) {
    final walk = _walkIn;
    if (walk == null) return const [];
    try {
      return [courseWalkInLayer(walk, darkBasemap: darkBasemap)];
    } catch (e) {
      debugPrint('live run map: course walk failed: $e');
      return const [];
    }
  }

  // Made once per line: the tag knows its walk and course by identity, and
  // both are the same from one fix to the next.
  List<({double lat, double lng})>? _walkTagWalkOf;
  List<LatLng> _walkTagWalk = const [];
  List<Waypoint>? _walkTagCourseOf;
  List<LatLng> _walkTagCourse = const [];

  void _readWalkTagLines(List<({double lat, double lng})> walk) {
    if (!identical(walk, _walkTagWalkOf)) {
      _walkTagWalk = [for (final p in walk) LatLng(p.lat, p.lng)];
      _walkTagWalkOf = walk;
    }
    final course = widget.plannedRoute;
    if (!identical(course, _walkTagCourseOf)) {
      _walkTagCourse = [
        for (final p in course ?? const <Waypoint>[]) LatLng(p.lat, p.lng),
      ];
      _walkTagCourseOf = course;
    }
  }

  /// The walk's name, over the course line and under every mark and the dot,
  /// so it covers none of them.
  List<Widget> _walkTagLayer(
      BuildContext context, bool darkBasemap, LatLng? runner) {
    final walk = _walkIn;
    if (walk == null) return const [];
    try {
      _readWalkTagLines(walk);
      final chrome = MapChromeInsets.of(context);
      const seat = MapControlSeat.end + 48 + 8;
      double foot(MapCamera camera) =>
          math.max(chrome.bottom + widget.bottomPadding,
              widget.coveredBottom?.call() ?? 0) +
          mapAttributionHeight(context,
              camera.nonRotatedSize.width - chrome.left - chrome.right);
      return [
        CourseWalkTag(
          walk: _walkTagWalk,
          course: _walkTagCourse,
          label: AppLocalizations.of(context).parksLegendWalkIn,
          darkBasemap: darkBasemap,
          clear: (camera) => EdgeInsets.fromLTRB(
            chrome.left + 8,
            chrome.top +
                (_stack
                    ? LiveRunMap.controlStackSeatTop(widget.controlStackTop)
                    // The idle glance's two status chips.
                    : 12 +
                        2 * (MediaQuery.textScalerOf(context).scale(14) * 1.5 +
                            16)),
            chrome.right + widget.endPadding + (_stack ? seat : 8),
            foot(camera) +
                LiveRunMap.controlStackLifted(widget.controlStackLift) +
                8,
          ),
          avoid: (camera) => _markRects(camera, runner, seat, foot(camera)),
        ),
      ];
    } catch (e) {
      debugPrint('live run map: course walk tag failed: $e');
      return const [];
    }
  }

  /// Where the marks over the walk's name are on screen: the course's start
  /// and finish tags, the checkpoints, the route's pins and the dot.
  List<Rect> _markRects(
      MapCamera camera, LatLng? runner, double seat, double foot) {
    final scale = MediaQuery.textScalerOf(context).scale(11) / 11;
    final grow = math.max(1.0, scale);
    Offset at(double lat, double lng) =>
        camera.latLngToScreenOffset(LatLng(lat, lng));
    final b = widget.courseBoxes;
    final centreLng = b == null ? 0.0 : _boxesCentreLng(b);
    final turned = camera.rotation % 360 != 0;
    final size = camera.nonRotatedSize;
    // With no height for its column the control stack lies in a row
    // ([_controls]), across the map rather than down its edge.
    final count = 2 +
        (widget.onHeadingUpChanged == null ? 0 : 1) +
        (widget.followRunner ? 1 : 0) +
        (widget.onReplay == null ? 0 : 1);
    final stackFoot = size.height -
        foot -
        MapControlSeat.gap -
        LiveRunMap.controlStackLifted(widget.controlStackLift);
    final row = _stack &&
        stackFoot - LiveRunMap.controlStackSeatTop(widget.controlStackTop) <
            count * LiveRunMap.controlStackRow - 8;
    return [
      if (row)
        Rect.fromLTRB(
          size.width -
              MapChromeInsets.of(context).right -
              widget.endPadding -
              MapControlSeat.end -
              count * LiveRunMap.controlStackRow,
          stackFoot - LiveRunMap.controlStackRow,
          size.width,
          size.height,
        ),
      if (b != null)
        for (final mk in gateBoxParts(b.start, b.finish).markers)
          // The tags turn with the map, so a turned one is given a circle.
          turned
              ? Rect.fromCircle(
                  center: at(mk.at.lat, mk.at.lng), radius: _boxTagWidth)
              : Rect.fromLTWH(
                  at(mk.at.lat, mk.at.lng).dx -
                      (mk.at.lng <= centreLng ? 12 : _boxTagWidth),
                  at(mk.at.lat, mk.at.lng).dy - 20,
                  _boxTagWidth + 12,
                  40,
                ),
      for (final m in widget.liveCheckpoints)
        if (m.lat.isFinite && m.lng.isFinite)
          Rect.fromCenter(
            center: at(m.lat, m.lng),
            width: (30.0 + 8 * '${m.number}'.length) * grow,
            height: 24 * grow,
          ),
      for (final m in widget.courseMarkers)
        Rect.fromLTWH(at(m.lat, m.lng).dx - 60 * grow,
            at(m.lat, m.lng).dy - 10, 120 * grow, 24 + 18 * grow),
      if (runner != null)
        Rect.fromCircle(
            center: at(runner.latitude, runner.longitude), radius: 24),
      if (!widget.interactive)
        Rect.fromLTRB(size.width - seat, size.height - foot - seat, size.width,
            size.height),
    ];
  }

  static const double _boxTagWidth = 190;

  List<Widget> _courseBoxLayers(BuildContext context, bool darkBasemap) {
    final b = widget.courseBoxes;
    final offered = widget.offeredCourseBoxes;
    if (b == null && offered.isEmpty) return const [];
    try {
      final l10n = AppLocalizations.of(context);
      return [
        ...courseStartBoxLayers(
          courses: offered,
          darkBasemap: darkBasemap,
          startLabel: l10n.parksLegendStart,
          bothLabel: l10n.parksLegendStartFinish,
        ),
        if (b != null)
          ...courseGateBoxLayers(
            start: b.start,
            finish: b.finish,
            darkBasemap: darkBasemap,
            startLabel: l10n.parksLegendStart,
            finishLabel: l10n.parksLegendFinish,
            bothLabel: l10n.parksLegendStartFinish,
            centreLng: _boxesCentreLng(b),
          ),
      ];
    } catch (e) {
      debugPrint('live run map: course boxes failed: $e');
      return const [];
    }
  }

  /// The longitude a box's name tag points away from: the middle of the
  /// course line, or of the two boxes when no line is drawn.
  double _boxesCentreLng(({Gate start, Gate finish}) b) {
    final line = widget.plannedRoute;
    if (line == null || line.isEmpty) return (b.start.lng + b.finish.lng) / 2;
    var lo = line.first.lng;
    var hi = lo;
    for (final p in line) {
      if (p.lng < lo) lo = p.lng;
      if (p.lng > hi) hi = p.lng;
    }
    return (lo + hi) / 2;
  }

  void _onPositionTick() {
    final idxStart = _idxTweenStart;
    final idxEnd = _idxTweenEnd;
    if (idxStart != null && idxEnd != null) {
      final t = _positionController.value;
      final fi = idxStart + (idxEnd - idxStart) * t;
      _animatedIdx = fi;
      final next = latLngAtFractionalIndex(_smoothedTrackFor(widget.track), fi);
      if (next == null) return;
      setState(() => _animatedLatLng = next);
      if (widget.followRunner && !_userPanned) {
        _moveCamera(next);
      }
      return;
    }

    final start = _tweenStart;
    final end = _tweenEnd;
    if (start == null || end == null) return;
    final t = AppMotion.curveLinear.transform(_positionController.value);
    final next = LatLng(
      start.latitude + (end.latitude - start.latitude) * t,
      start.longitude + (end.longitude - start.longitude) * t,
    );
    _rotation = normalizeHeading(
      _rotationStart + headingDelta(_rotationStart, _rotationEnd) * t,
    );
    setState(() => _animatedLatLng = next);

    if (widget.followRunner && !_userPanned) {
      _moveCamera(next);
    }
  }

  Waypoint? get _latestPosition =>
      widget.currentPosition ??
      (widget.track.isNotEmpty ? widget.track.last : null);

  /// `_latestPosition` snapped onto the SMOOTHED polyline that the
  /// map actually draws — REPLAY ONLY. The polyline gets a two-pass
  /// weighted moving average via `smoothTrack(smoothTrack(raw))` to
  /// remove GPS jitter. On the replay path, `currentPosition`
  /// equals `run.track[replayIndex]` (an EXACT raw-track member);
  /// returning the smoothed waypoint at the same index aligns the
  /// dot with the rendered line.
  ///
  /// CRITICAL: only snap on an EXACT index match (the replay path
  /// where `pos === run.track[i]`). For live recording, the latest
  /// GPS fix isn't in `widget.track` — snapping there would lie
  /// about position (a runner 50 m off-route would visually appear
  /// on the route). The May 2026 audit caught the nearest-by-delta
  /// fallback I'd originally written + scoped it to exact match
  /// only.
  ///
  /// Returns `null` for the live-recording case so the caller falls
  /// back to the raw `_latestPosition` coords.
  LatLng? _smoothedDotLatLng() {
    final pos = _latestPosition;
    if (pos == null) return null;
    if (widget.track.length < 5) {
      // smoothTrack short-circuits below 5 points → raw === smoothed,
      // no snap needed.
      return LatLng(pos.lat, pos.lng);
    }
    // Preferred path: caller passed the authoritative index (replay,
    // hover-marker). Look it up directly in the smoothed track —
    // critical for loop routes where start == end coordinates would
    // make a coord-only scan return the wrong index.
    final idx = widget.currentPositionIndex;
    if (idx != null && idx >= 0 && idx < widget.track.length) {
      final smoothed = _smoothedTrackFor(widget.track);
      if (idx < smoothed.length) return smoothed[idx];
    }
    // Fallback: identity-on-(lat,lng) scan for callers that haven't
    // adopted the explicit index yet. Live recording (where the
    // latest GPS fix isn't in the track and no index is meaningful)
    // falls through to `return null` and the caller renders raw
    // coords unmodified. The `break` keeps replay walks at
    // O(index) for non-loop tracks; loop tracks SHOULD use the
    // explicit index path above to avoid snap-to-start.
    for (int i = 0; i < widget.track.length; i++) {
      final w = widget.track[i];
      if ((w.lat - pos.lat).abs() < 1e-9 && (w.lng - pos.lng).abs() < 1e-9) {
        final smoothed = _smoothedTrackFor(widget.track);
        if (i < smoothed.length) return smoothed[i];
        return null;
      }
    }
    return null;
  }

  /// Smoothed polyline for [widget.track]. Equal length → return the cache;
  /// a grown track → extend it incrementally via [smoothTrackIncremental] so
  /// the per-GPS-fix cost is O(appended) instead of O(n) (the recorder only
  /// appends, so the prior smoothed prefix is still valid). Result is
  /// byte-identical to `smoothTrack(smoothTrack(raw))`.
  List<LatLng> _smoothedTrackFor(List<Waypoint> track) {
    if (_cachedSmoothedTrack != null &&
        _cachedSmoothedForLength == track.length) {
      return _cachedSmoothedTrack!;
    }
    final raw = track.map((w) => LatLng(w.lineLat, w.lineLng)).toList();
    final smoothed = smoothTrackIncremental(
      raw,
      _cachedSmoothedTrack,
      _cachedSmoothedForLength,
    );
    _cachedSmoothedTrack = smoothed;
    _cachedSmoothedForLength = track.length;
    return smoothed;
  }

  /// Per-segment pace buckets for [track], extended in place as the track
  /// grows. Appending a point only adds new tail segments (existing segments'
  /// endpoints don't move), so we classify just the tail rather than re-run
  /// the full O(n) haversine pass every fix.
  List<int> _paceBucketsFor(List<Waypoint> track, ActivityType activity) {
    final segCount = track.length < 2 ? 0 : track.length - 1;
    final cached = _cachedPaceBuckets;
    if (cached != null &&
        _cachedPaceBucketsForActivity == activity &&
        segCount >= cached.length) {
      if (segCount == cached.length) return cached;
      final out = List<int>.from(cached);
      for (int i = cached.length; i < segCount; i++) {
        out.add(paceBucketForSegment(track[i], track[i + 1], activity));
      }
      _cachedPaceBuckets = out;
      return out;
    }
    final buckets = computePaceBuckets(track, activity);
    _cachedPaceBuckets = buckets;
    _cachedPaceBucketsForActivity = activity;
    return buckets;
  }

  /// Pace-coloured + age-faded polylines for [widget.track], cached by
  /// (length, activity). Rebuilds at GPS rate as the track grows but
  /// coalesces consecutive same-bucket segments, so a 10 km run typically
  /// lands at a few dozen polylines rather than one-per-fix.
  List<Polyline> _pacedSegmentsFor(
    List<Waypoint> track,
    List<LatLng> rendered,
    ActivityType activity,
  ) {
    if (_cachedPaceSegments != null &&
        _cachedPaceSegmentsForLength == track.length &&
        _cachedPaceSegmentsForActivity == activity) {
      return _cachedPaceSegments!;
    }
    final segs = buildPaceSegments(
      track: track,
      rendered: rendered,
      activity: activity,
      paceBuckets: _paceBucketsFor(track, activity),
    );
    _cachedPaceSegments = segs;
    _cachedPaceSegmentsForLength = track.length;
    _cachedPaceSegmentsForActivity = activity;
    return segs;
  }

  List<Polyline> _paceGradientFor(List<Waypoint> track, List<LatLng> rendered) {
    if (_cachedPaceGradient != null &&
        identical(_cachedPaceGradientFor, track)) {
      return _cachedPaceGradient!;
    }
    final out = buildPaceGradientPolylines(track: track, rendered: rendered);
    _cachedPaceGradient = out;
    _cachedPaceGradientFor = track;
    return out;
  }

  /// A finished run's line: a thin dark casing for separation from the
  /// basemap, then either the pace gradient or one solid track colour.
  List<Widget> _finishedRunLayers(List<LatLng> rendered, bool darkBasemap) {
    final pace = widget.colourByPace
        ? _paceGradientFor(widget.track, rendered)
        : const <Polyline>[];
    final solid = solidMapLine(
      rendered,
      mapTrackLine(darkBasemap: darkBasemap),
    );
    return [
      PolylineLayer(polylines: [solid.first]),
      PolylineLayer(polylines: pace.isNotEmpty ? pace : [solid.last]),
    ];
  }

  /// Halo + casing polylines for [rendered], cached by length + basemap.
  /// Three Polylines bundled into a single layer (replacing three
  /// PolylineLayers in the previous version) — fewer Layer widgets means
  /// fewer diffs per position-tween tick.
  List<Polyline> _haloPolylinesFor(List<LatLng> rendered, bool darkBasemap) {
    if (_cachedHaloPolylines != null &&
        _cachedHaloForLength == rendered.length &&
        _cachedHaloForDarkBasemap == darkBasemap) {
      return _cachedHaloPolylines!;
    }
    final out = <Polyline>[
      Polyline(
        points: rendered,
        strokeWidth: 18,
        color: const Color(0xFF818CF8).withValues(alpha: 0.18),
      ),
      Polyline(
        points: rendered,
        strokeWidth: 10,
        color: const Color(0xFF818CF8).withValues(alpha: 0.35),
      ),
      Polyline(
        points: rendered,
        strokeWidth: 8,
        color: mapOverlayOutline(darkBasemap: darkBasemap),
      ),
    ];
    _cachedHaloPolylines = out;
    _cachedHaloForLength = rendered.length;
    _cachedHaloForDarkBasemap = darkBasemap;
    return out;
  }

  /// Offset (in logical pixels) to shift the camera by so the dot sits in the
  /// centre of the visible area above [LiveRunMap.bottomPadding] and beside
  /// [LiveRunMap.endPadding]. flutter_map's positive dy moves the [center]
  /// down the screen, so we pass a negative value to lift the dot above the
  /// overlay.
  Offset get _cameraOffset =>
      Offset(-widget.endPadding / 2, -widget.bottomPadding / 2);

  /// A tap is considered a segment selection when the nearest track point
  /// is within this distance. Beyond it, the tap clears the current
  /// selection (so a tap on empty map dismisses the popup).
  static const double _tapMatchRadiusMetres = 80;

  void _handleMapTap(TapPosition _, LatLng tap) {
    final track = widget.track;
    final cb = widget.onSegmentSelect;
    if (cb == null || track.length < 2) return;

    if (_cachedCumulative == null || _cachedCumulativeForLen != track.length) {
      _cachedCumulative = buildCumulativeDistances(track);
      _cachedCumulativeForLen = track.length;
    }
    final idx = nearestTrackIdx(tap, track);
    final nearest = LatLng(track[idx].lineLat, track[idx].lineLng);
    final distanceToTrack = const Distance().as(LengthUnit.Meter, tap, nearest);
    if (distanceToTrack > _tapMatchRadiusMetres) {
      if (_selectedSegment != null) {
        setState(() => _selectedSegment = null);
        cb(null);
      }
      return;
    }
    final seg = buildSegmentAt(track, idx, cumulative: _cachedCumulative);
    setState(() => _selectedSegment = seg);
    cb(seg);
  }

  bool get _stack =>
      widget.controlStack || (widget.interactive && !widget.followRunner);

  /// The control stack's zoom pair. On a following map it changes the
  /// follow's zoom and keeps the follow: the runner stays where the camera
  /// puts them and the next fix keeps the new zoom. A map the reader has
  /// moved, one that does not follow, or one framing [LiveRunMap.keepInView]
  /// (the fit owns its zoom there) zooms about its centre and stops the
  /// follow until Re-centre; on a framed map that is the reader's move, which
  /// brings up Show the whole route.
  void _zoomBy(double delta) {
    if (!_mapReady) return;
    final camera = _mapController.camera;
    final here = widget.currentPosition;
    final pos = _animatedLatLng ??
        (here == null ? null : LatLng(here.lat, here.lng));
    if (widget.followRunner &&
        !_userPanned &&
        widget.keepInView == null &&
        pos != null) {
      _followZoom = _clampFollowZoom(mapZoomStep(camera, delta));
      _moveCamera(pos, zoom: _followZoom);
      return;
    }
    _stopEase();
    setState(() => _userPanned = true);
    final z = mapZoomStep(camera, delta);
    _followZoom = _clampFollowZoom(z);
    _mapController.move(camera.center, z);
  }

  static double _clampFollowZoom(double z) =>
      z.clamp(_followZoomMin, _followZoomMax).toDouble();

  /// The frame holding [target] and [LiveRunMap.keepInView], or null with
  /// nothing to keep in view.
  CameraFit? _frameWith(LatLng target) {
    final also = widget.keepInView;
    if (also == null) return null;
    // Clear of a sheet the map stands under, which covers its foot, and
    // never so much that no map is left to frame in.
    final covered = math.max(
        MapChromeInsets.of(context).bottom, widget.coveredBottom?.call() ?? 0);
    final room = _mapController.camera.nonRotatedSize.height - 88 - 80;
    return CameraFit.bounds(
      bounds: LatLngBounds.fromPoints([
        target,
        LatLng(also.lat, also.lng),
        for (final p in _walkIn ?? const <({double lat, double lng})>[])
          LatLng(p.lat, p.lng),
      ]),
      padding: EdgeInsets.fromLTRB(
          40, 88, 40, math.max(0, math.min(40 + covered, room))),
      maxZoom: 19,
    );
  }

  /// Glides to the frame for a new [LiveRunMap.keepInView]: the courses near
  /// the runner land a moment after the map opens, and a cut from street
  /// zoom out to the nearest one read as a glitch.
  void _easeCamera(LatLng target) {
    if (!_mapReady) return;
    final frame = _frameWith(target);
    if (frame == null || reduceMotion(context)) {
      _stopEase();
      _moveCamera(target);
      return;
    }
    final camera = _mapController.camera;
    final to = frame.fit(camera);
    _easeFrom = (center: camera.center, zoom: camera.zoom);
    _easeTo = (center: to.center, zoom: to.zoom);
    _easeController.forward(from: 0);
  }

  /// A frame is fitted to the map's size, so a map that gets shorter (a row
  /// of the page landing above it) would leave the runner or the place kept
  /// in view past its edge.
  void _onMapEvent(MapEvent event) {
    if (event is! MapEventNonRotatedSizeChange || widget.keepInView == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.followRunner || _userPanned) return;
      final here = widget.currentPosition;
      final pos = _animatedLatLng ??
          (here == null ? null : LatLng(here.lat, here.lng));
      if (pos == null) return;
      _easeTo == null ? _moveCamera(pos) : _easeCamera(pos);
    });
  }

  void _stopEase() {
    _easeController.stop();
    _easeFrom = _easeTo = null;
  }

  void _onEaseTick() {
    final from = _easeFrom;
    final to = _easeTo;
    if (from == null || to == null || !_mapReady) return;
    final t = AppMotion.curveStandard.transform(_easeController.value);
    double lerp(double a, double b) => a + (b - a) * t;
    _mapController.move(
      LatLng(lerp(from.center.latitude, to.center.latitude),
          lerp(from.center.longitude, to.center.longitude)),
      lerp(from.zoom, to.zoom),
    );
  }

  void _moveCamera(LatLng target, {double? zoom}) {
    if (!_mapReady) return;
    if (_easeTo != null) {
      if (zoom == null) return;
      _stopEase();
    }
    final frame = zoom == null ? _frameWith(target) : null;
    if (frame != null) {
      _applyRotation();
      _mapController.fitCamera(frame);
      return;
    }
    final z = zoom ?? _followZoom;
    // L2: a turn that fails still moves the camera to the runner, and never
    // reaches the trace, the distance or the clock.
    try {
      final rotation = _nextRotation;
      _mapController.moveAndRotate(
          _centreFor(target, z, rotation), z, rotation);
    } catch (e) {
      debugPrint('live run map: heading-up camera failed: $e');
      _mapController.move(target, z, offset: _cameraOffset);
    }
  }

  /// The map centre that puts [target] at [_cameraOffset] once the camera
  /// faces [rotation]. `MapController.move` works its offset out from the
  /// rotation the camera still has, and `rotate` turns about the middle of
  /// the screen, so the two in turn swing the dot off its place.
  LatLng _centreFor(LatLng target, double zoom, double rotation) {
    final camera = _mapController.camera;
    final a = rotation * math.pi / 180;
    final o = _cameraOffset;
    return camera.unprojectAtZoom(
      camera.projectAtZoom(target, zoom) -
          Offset(
            o.dx * math.cos(a) + o.dy * math.sin(a),
            o.dy * math.cos(a) - o.dx * math.sin(a),
          ),
      zoom,
    );
  }

  /// The way the camera should face, or the way it faces already when the
  /// turn is too small to see.
  double get _nextRotation {
    final now = _mapController.camera.rotation;
    final next = widget.followRunner && widget.headingUp ? _rotation : 0.0;
    return headingDelta(now, next).abs() < 0.01 ? now : next;
  }

  void _applyRotation() {
    if (!_mapReady) return;
    try {
      _mapController.rotate(_nextRotation);
    } catch (e) {
      debugPrint('live run map: heading-up rotation failed: $e');
    }
  }

  void _feedHeading(Waypoint pos) {
    try {
      final heading = _heading.update(
        lat: pos.lat,
        lng: pos.lng,
        speedMps: pos.speedMps,
        courseDeg: pos.bearingDeg,
      );
      _rotationStart = _rotation;
      _rotationEnd = rotationForHeading(heading);
    } catch (e) {
      debugPrint('live run map: heading update failed: $e');
    }
  }

  @override
  void didUpdateWidget(covariant LiveRunMap oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Detect a run reset: when the parent clears its track and current
    // position (discard / finish → new run), wipe the interpolated dot,
    // the tween endpoints, and the user-panned flag. Without this, the
    // next run's first fix would tween from the previous run's location
    // and the camera would stay parked where the last run ended.
    final resetDetected =
        oldWidget.track.isNotEmpty &&
        widget.track.isEmpty &&
        widget.currentPosition == null;
    if (resetDetected) {
      _positionController.stop();
      _animatedLatLng = null;
      _tweenStart = null;
      _tweenEnd = null;
      _animatedIdx = null;
      _idxTweenStart = null;
      _idxTweenEnd = null;
      _userPanned = false;
      _followZoom = _followZoomMax;
      _heading.reset();
      _rotationStart = 0;
      _rotationEnd = 0;
      _rotation = 0;
      _cachedSmoothedTrack = null;
      _cachedSmoothedForLength = -1;
      _cachedPaceBuckets = null;
      _cachedPaceBucketsForActivity = null;
      _cachedPaceSegments = null;
      _cachedPaceSegmentsForLength = -1;
      _cachedPaceSegmentsForActivity = null;
      _cachedHaloPolylines = null;
      _cachedHaloForLength = -1;
    }

    final also = widget.keepInView;
    final was = oldWidget.keepInView;
    final reframed = (also?.lat != was?.lat || also?.lng != was?.lng) &&
        widget.followRunner &&
        !_userPanned;
    if (reframed) {
      final here = widget.currentPosition;
      final pos = _animatedLatLng ??
          (here == null ? null : LatLng(here.lat, here.lng));
      if (pos != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_userPanned) _easeCamera(pos);
        });
      }
    }

    // Replay path — the only caller that passes currentPositionIndex.
    // Animate in INDEX space along the smoothed polyline rather than
    // the lat/lng chord tween below: the replay controller advances
    // the index up to once per frame, so the 900 ms chord tween never
    // caught up — the dot chased a moving target across straight-line
    // chords that cut every corner, visibly off the rendered line.
    // Interpolating a fractional index between adjacent smoothed
    // vertices keeps every intermediate position ON the drawn
    // polyline by construction.
    final replayIdx = widget.currentPositionIndex;
    if (replayIdx != null && widget.track.isNotEmpty) {
      final target = replayIdx
          .toDouble()
          .clamp(0.0, (widget.track.length - 1).toDouble())
          .toDouble();
      if (_animatedIdx == null) {
        // Entering replay: snap. Tweening from the dot's resting spot
        // (usually the end of the track) would glide a chord across
        // the whole map to the start.
        _positionController.stop();
        _animatedIdx = target;
        _idxTweenStart = target;
        _idxTweenEnd = target;
        final snapped = latLngAtFractionalIndex(
          _smoothedTrackFor(widget.track),
          target,
        );
        if (snapped != null) _animatedLatLng = snapped;
        return;
      }
      if (_idxTweenEnd == target) return;
      _idxTweenStart = _animatedIdx;
      _idxTweenEnd = target;
      _positionController
        ..stop()
        ..value = 0
        ..forward();
      return;
    }
    // Not (or no longer) replaying — drop the index-space state so the
    // lat/lng tween below owns the dot again.
    _animatedIdx = null;
    _idxTweenStart = null;
    _idxTweenEnd = null;

    final pos = _latestPosition;
    if (pos == null) return;
    // Snap to the smoothed polyline so the dot tween targets the
    // SAME line the user sees rendered. Without this the tween
    // walked between raw GPS points which can be ±5 m off the
    // smoothed polyline — replay dot visibly drifted off the line.
    final target = _smoothedDotLatLng() ?? LatLng(pos.lat, pos.lng);

    final turned = widget.headingUp != oldWidget.headingUp;
    if (turned) _rotationStart = _rotation = _rotationEnd;
    final here = _animatedLatLng;
    if (here != null &&
        widget.followRunner &&
        !_userPanned &&
        (turned ||
            widget.bottomPadding != oldWidget.bottomPadding ||
            widget.endPadding != oldWidget.endPadding)) {
      _moveCamera(here);
    } else if (turned) {
      _applyRotation();
    }
    if (widget.followRunner &&
        (widget.currentPosition != oldWidget.currentPosition ||
            widget.track.length != oldWidget.track.length)) {
      _feedHeading(pos);
    }

    // First fix — snap, don't animate. Subsequent fixes tween from the
    // current interpolated position to the new target.
    if (_animatedLatLng == null) {
      _animatedLatLng = target;
      _tweenStart = target;
      _tweenEnd = target;
      _rotation = _rotationEnd;
      if (widget.followRunner && !_userPanned && !reframed) {
        _moveCamera(target);
      }
      return;
    }

    final prevEnd = _tweenEnd;
    if (prevEnd != null &&
        prevEnd.latitude == target.latitude &&
        prevEnd.longitude == target.longitude) {
      return; // same target, nothing to animate
    }

    _tweenStart = _animatedLatLng;
    _tweenEnd = target;
    _positionController
      ..stop()
      ..value = 0
      ..forward();
  }

  /// Back to the runner at the follow's zoom. Re-centre does it, and so does
  /// either tap on the heading-up toggle: its arrow reads as "take me to
  /// where I am", and turning a map that no longer follows shows the ground
  /// beside the runner instead.
  void _resumeFollow(LatLng runner) {
    _stopEase();
    if (_userPanned) setState(() => _userPanned = false);
    _moveCamera(runner);
  }

  /// Re-centre, filled and with an empty crosshair while the map has stopped
  /// following, so a brushed screen does not quietly leave the runner behind.
  /// The button's own toggle semantics would call that "on", so a screen
  /// reader gets a plain button whose value says what happened.
  Widget _recentreButton(AppLocalizations l10n, LatLng runner) {
    final label = widget.recentreLabel ?? l10n.liveRunMapRecentre;
    return Semantics(
      container: true,
      button: true,
      label: label,
      value: _userPanned ? l10n.liveRunMapFollowStopped : null,
      onTap: () => _resumeFollow(runner),
      excludeSemantics: true,
      child: MapRoundButton(
        key: const ValueKey('live-run-map-recentre'),
        icon: Icons.my_location,
        selectedIcon: Icons.location_searching,
        label: label,
        selected: _userPanned,
        onPressed: () => _resumeFollow(runner),
      ),
    );
  }

  /// The control stack: a column when [height] holds it, otherwise one row
  /// along the map's foot.
  Widget _controls(
    BuildContext context,
    double height, {
    required LatLng? currentLatLng,
    required List<LatLng>? wholeRoute,
  }) {
    final l10n = AppLocalizations.of(context);
    const gap = SizedBox.square(dimension: 8);
    final buttons = <Widget>[
      if (_stack) ...[
        // The stack's compass: the one control that turns the map, so the
        // map is north-up unless the reader asked otherwise.
        if (widget.onHeadingUpChanged != null)
          MapRoundButton(
            key: const ValueKey('heading-up-toggle'),
            icon: Icons.explore,
            selectedIcon: Icons.navigation,
            label: l10n.liveRunMapHeadingUp,
            selected: widget.headingUp,
            onPressed: () {
              if (currentLatLng != null) _resumeFollow(currentLatLng);
              widget.onHeadingUpChanged!(!widget.headingUp);
            },
          ),
        if (widget.followRunner && currentLatLng != null)
          _recentreButton(l10n, currentLatLng),
        if (widget.onReplay != null)
          MapRoundButton(
            key: const ValueKey('live-run-map-replay'),
            icon: widget.replaying ? Icons.pause : Icons.play_arrow,
            label: widget.replaying
                ? l10n.runDetailPauseReplay
                : l10n.runDetailReplay,
            onPressed: widget.onReplay!,
          ),
        MapRoundButton(
          key: const ValueKey('live-run-map-zoom-in'),
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _zoomBy(1),
        ),
        MapRoundButton(
          key: const ValueKey('live-run-map-zoom-out'),
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _zoomBy(-1),
        ),
      ],
    ];
    final column = buttons.length * 48 + (buttons.length - 1) * 8;
    final tall = height >= column;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // After a pan or a zoom button, the one tap back to the whole line
        // on a map that opened framed on it. Beside the pair, not above it:
        // a detail page's map is short.
        if (wholeRoute != null) ...[
          MapRoundButton(
            key: const ValueKey('live-run-map-whole-route'),
            icon: Icons.zoom_out_map,
            label: l10n.liveRunMapWholeRoute,
            onPressed: () {
              setState(() => _userPanned = false);
              _mapController.fitCamera(
                CameraFit.bounds(
                  bounds: LatLngBounds.fromPoints(wholeRoute),
                  padding: const EdgeInsets.all(32),
                ),
              );
            },
          ),
          gap,
        ],
        Flex(
          key: const ValueKey('live-run-map-control-stack'),
          direction: tall ? Axis.vertical : Axis.horizontal,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, button) in buttons.indexed) ...[
              if (i > 0) gap,
              button,
            ],
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // The stack takes the one control seat wherever the map is hosted, clear
    // of the bars a map-first page draws it under.
    final chrome = MapChromeInsets.of(context) +
        EdgeInsets.only(right: widget.endPadding);
    final seatEnd = chrome.right + MapControlSeat.end;
    // The stack stands above the credit on every map: beside it the zoom row
    // reached the credit at large text.
    double seatGap(double mapWidth) => LiveRunMap.controlStackBase(
        context, mapWidth - chrome.left - chrome.right,
        creditMaxTextScale: widget.creditMaxTextScale);
    final trackLatLngs = _smoothedTrackFor(widget.track);
    final plannedLatLngs =
        widget.plannedRoute?.map((w) => LatLng(w.lat, w.lng)).toList() ?? [];
    final latest = _latestPosition;
    // Prefer the interpolated (tweened) position when available so
    // the dot glides between GPS fixes instead of hopping. Fall back
    // to the SMOOTHED snap of the latest fix so the dot stays on the
    // rendered polyline (which is also smoothed) — see
    // `_smoothedDotLatLng` for the why.
    final currentLatLng =
        _animatedLatLng ??
        _smoothedDotLatLng() ??
        (latest != null ? LatLng(latest.lat, latest.lng) : null);

    // No GPS fix yet and no planned route — wait for GPS
    if (currentLatLng == null && plannedLatLngs.isEmpty) {
      if (widget.indoor || widget.approximateLocation) {
        final l10n = AppLocalizations.of(context);
        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(widget.indoor ? Icons.roofing : Icons.location_disabled),
                const SizedBox(height: 12),
                Text(
                  widget.indoor
                      ? l10n.liveRunMapIndoor
                      : l10n.liveRunMapApproximateLocation,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(strokeWidth: 2),
            const SizedBox(height: 12),
            Text(AppLocalizations.of(context).liveRunMapWaitingGps),
          ],
        ),
      );
    }

    final center = currentLatLng ?? plannedLatLngs.first;

    // When not following the runner (detail screen), fit the camera to the
    // full track so the user sees the whole run at a glance.
    final allPoints = trackLatLngs.isNotEmpty ? trackLatLngs : plannedLatLngs;
    final fitBounds = !widget.followRunner && allPoints.length >= 2;

    final darkTiles = currentBasemapIsDark(context);
    final darkBasemap = darkTiles || widget.dimTiles;
    final outline = mapOverlayOutline(darkBasemap: darkBasemap);
    final accent = mapAccentColour(darkBasemap: darkBasemap);
    // A course marker's disc and its one-line label, which grows with the
    // text size.
    final markerText = MediaQuery.textScalerOf(context).scale(11);
    final markerHeight = math.max(44.0, 24 + markerText * 1.6);
    final markerWidth = math.max(120.0, 120 * markerText / 11);

    return Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            backgroundColor: basemapVoidColour(darkBasemap: darkTiles),
            initialCenter: fitBounds ? allPoints.first : center,
            initialZoom: fitBounds ? 14 : 19,
            // Cap gesture zoom to what the tile layer can actually cover
            // (with up-sampling above 19). Without this, users on the
            // finished-run screen pinch past the tile layer's display
            // ceiling and see only the polyline on a white background.
            minZoom: 3,
            maxZoom: 22,
            initialCameraFit: fitBounds
                ? CameraFit.bounds(
                    bounds: LatLngBounds.fromPoints(allPoints),
                    padding: const EdgeInsets.all(32),
                  )
                : null,
            interactionOptions: InteractionOptions(
              flags: !widget.interactive
                  ? InteractiveFlag.none
                  : _stack
                  ? InteractiveFlag.all & ~InteractiveFlag.rotate
                  : InteractiveFlag.all,
            ),
            onMapEvent: _onMapEvent,
            onMapReady: () {
              _mapReady = true;
              // Apply the bottom-padding offset once we know the viewport.
              // A map built on its first fix has no tweened position yet.
              final pos = _animatedLatLng ?? currentLatLng;
              if (pos != null && widget.followRunner) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && !_userPanned) _moveCamera(pos);
                });
              }
            },
            // Any gesture moves the centre off the runner, so it stops the
            // follow; the zoom it leaves is the one Re-centre comes back at.
            onPositionChanged: (pos, hasGesture) {
              if (!hasGesture) return;
              _stopEase();
              _followZoom = _clampFollowZoom(pos.zoom);
              setState(() => _userPanned = true);
            },
            onTap: (widget.onSegmentSelect == null && !widget.markerPlacing)
                ? null
                : (tapPos, latLng) {
                    if (widget.markerPlacing) {
                      widget.onMarkerPlace?.call(
                        Waypoint(lat: latLng.latitude, lng: latLng.longitude),
                      );
                      return;
                    }
                    _handleMapTap(tapPos, latLng);
                  },
          ),
          children: [
            // Map tiles with HTTP cache. `maxNativeZoom` caps tile
            // fetches at 19 (MapTiler's ceiling for this style) while
            // `maxZoom` lets flutter_map keep displaying the layer at
            // gesture-zoom 20–22 by up-sampling the z=19 tiles. Without
            // the split the layer goes blank past 19 and the user sees
            // the polyline floating on a white background.
            basemapTileLayer(
              urlTemplate: _tileUrl,
              offlinePackRouteId: widget.offlinePackRouteId,
              maxNativeZoom: 19,
              maxZoom: 22,
              tileBuilder: widget.tileHealth?.observe,
            ),
            if (widget.dimTiles)
              const Positioned.fill(
                key: ValueKey('live-run-map-tile-dim'),
                child: IgnorePointer(
                  child: ColoredBox(color: LiveRunMap.tileDim),
                ),
              ),

            ..._walkInLayers(darkBasemap),

            // On a detail surface the route is the subject and takes the
            // track's coral; under a live recording it is the guide the
            // coral track is laid over.
            if (plannedLatLngs.length >= 2)
              PolylineLayer(
                key: const ValueKey('planned-route'),
                polylines: solidMapLine(
                  plannedLatLngs,
                  widget.followRunner
                      ? mapCourseGuideLine(darkBasemap: darkBasemap)
                      : mapTrackLine(darkBasemap: darkBasemap),
                ),
              ),

            if (widget.routeArrows && plannedLatLngs.length >= 2)
              RouteArrowsLayer(line: widget.plannedRoute!),

            if (widget.keepInView != null &&
                currentLatLng != null &&
                _walkIn == null)
              PolylineLayer(
                key: const ValueKey('keep-in-view-pointer'),
                polylines: [
                  Polyline(
                    points: [
                      currentLatLng,
                      LatLng(widget.keepInView!.lat, widget.keepInView!.lng),
                    ],
                    color: outline,
                    strokeWidth: 3,
                    pattern: StrokePattern.dashed(segments: const [6, 6]),
                  ),
                ],
              ),

            // Recorded track — Nike-Run-Club-style glowing line.
            // Stack from bottom to top:
            //   1. outer halo (soft glow)
            //   2. mid halo (denser glow)
            //   3. dark underline (provides contrast without needing a
            //      per-segment border, which would show visible seams
            //      between coalesced pace buckets)
            //   4. pace heatmap OR legacy gradient on top
            if (trackLatLngs.length >= 2 && widget.finishedRun)
              ..._finishedRunLayers(trackLatLngs, darkBasemap)
            else if (trackLatLngs.length >= 2) ...[
              PolylineLayer(
                polylines: _haloPolylinesFor(trackLatLngs, darkBasemap),
              ),
              if (widget.activity != null)
                PolylineLayer(
                  polylines: _pacedSegmentsFor(
                    widget.track,
                    trackLatLngs,
                    widget.activity!,
                  ),
                )
              else
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: trackLatLngs,
                      strokeWidth: 6,
                      gradientColors: trackGradientColours(
                        darkBasemap: darkBasemap,
                      ),
                    ),
                  ],
                ),
            ],

            // Selected-segment highlight — drawn over the trace + heatmap
            // so the user sees what they tapped. The host renders the
            // stats popup; the map only owns the visual highlight.
            if (_selectedSegment != null && trackLatLngs.length >= 2)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: trackLatLngs.sublist(
                      _selectedSegment!.startIdx,
                      _selectedSegment!.endIdx + 1,
                    ),
                    strokeWidth: 9,
                    color: accent,
                  ),
                ],
              ),

            if (widget.followRunner &&
                plannedLatLngs.length >= 2 &&
                (widget.routeAlongM?.isFinite ?? false))
              RouteAheadLayer(
                key: const ValueKey('route-ahead'),
                route: widget.plannedRoute!,
                alongM: widget.routeAlongM!,
                darkBasemap: darkBasemap,
                reversed: widget.routeReversed,
              ),

            if (widget.showRouteEnds &&
                plannedLatLngs.length >= 2 &&
                widget.courseStartGate == null &&
                widget.courseFinishGate == null &&
                widget.courseBoxes == null)
              RouteEndsLayer(
                key: const ValueKey('route-ends'),
                route: widget.plannedRoute!,
                darkBasemap: darkBasemap,
                reversed: widget.routeReversed,
              ),

            // Direction chevrons + km / mile markers — rendered only on
            // detail surfaces (followRunner = false). Live recording
            // already has a pulsing dot so direction is implicit; cluttering
            // the live map with arrows would compete with that signal.
            if (widget.showDecorations && trackLatLngs.length >= 2) ...[
              _ChevronLayer(coords: trackLatLngs),
              _DistanceMarkerLayer(
                coords: trackLatLngs,
                useMiles: widget.useMilesForDecorations,
                totalDistanceM: widget.totalDistanceM,
              ),
            ],

            // Ghost-pacer marker — faint silhouette showing where a
            // runner on the workout step's target pace would be right
            // now. Rendered UNDER the blue dot so the live position
            // wins for attention; the ghost is informational. Hidden
            // when no workout is active (the host passes null).
            if (widget.ghostPosition != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: LatLng(
                      widget.ghostPosition!.lat,
                      widget.ghostPosition!.lng,
                    ),
                    width: 28,
                    height: 28,
                    child: const _GhostDot(),
                  ),
                ],
              ),

            // Linked-cursor marker — pinned to the elevation chart's
            // current pointer position. Mirrors the web RunMap.svelte
            // `hover-marker` div + pulse animation. Hidden when
            // hoverIdx is null or out of range.
            if (widget.hoverIdx != null &&
                widget.hoverIdx! >= 0 &&
                widget.hoverIdx! < widget.track.length)
              MarkerLayer(
                key: const ValueKey('chart-hover-marker'),
                markers: [
                  Marker(
                    point: LatLng(
                      widget.track[widget.hoverIdx!].lineLat,
                      widget.track[widget.hoverIdx!].lineLng,
                    ),
                    width: 28,
                    height: 28,
                    child: _HoverMarkerDot(
                      animation: _pulseAnimation,
                      ringColour: outline,
                      accent: accent,
                    ),
                  ),
                ],
              ),

            // Free-form preview marker driven by the route-detail
            // scrubber. Pulsing dot rendered at an interpolated
            // position along the planned polyline so the user can
            // drag a slider from 0 → 100 % and watch the "runner"
            // glide along the route.
            if (widget.previewPosition != null)
              MarkerLayer(
                key: const ValueKey('route-preview-runner'),
                markers: [
                  Marker(
                    point: LatLng(
                      widget.previewPosition!.lat,
                      widget.previewPosition!.lng,
                    ),
                    width: 48,
                    height: 48,
                    child: _PulsingDot(
                      animation: _pulseAnimation,
                      ringColour: outline,
                    ),
                  ),
                ],
              ),

            ...courseGateLayers(
              start: widget.courseStartGate,
              finish: widget.courseFinishGate,
              darkBasemap: darkBasemap,
            ),
            ..._walkTagLayer(context, darkBasemap, currentLatLng),
            // L3: boxes that cannot be drawn cost their layers, not the map.
            ..._courseBoxLayers(context, darkBasemap),

            // L3: a checkpoint that cannot be drawn costs its layer, never
            // the map under it.
            if (widget.liveCheckpoints.isNotEmpty)
              _LiveCheckpointLayer(marks: widget.liveCheckpoints),

            // Course markers (aid stations, cutoffs, …). Coloured pins
            // above the trace with a label; tapping one (in edit mode)
            // reports its id up so the host can edit / delete it.
            if (widget.courseMarkers.isNotEmpty)
              MarkerLayer(
                key: const ValueKey('course-markers'),
                rotate: true,
                markers: [
                  for (final m in widget.courseMarkers)
                    Marker(
                      point: LatLng(m.lat, m.lng),
                      width: markerWidth,
                      height: markerHeight,
                      // Centre the coloured dot on the coordinate (the label
                      // hangs below). flutter_map anchors the point at the
                      // given fraction of the marker box; the dot sits ~8 px
                      // down in the top-packed box, so the point must land
                      // at 1 - 2*8/height. The old Alignment.topCenter
                      // put the box's BOTTOM on the point, floating the whole
                      // pin ~30 px ABOVE the line — a marker placed exactly on
                      // the route (e.g. by distance-along) then read as off it.
                      alignment: Alignment(0, 1 - 16 / markerHeight),
                      child: MergeSemantics(
                        child: Semantics(
                          button: widget.onMarkerTap != null,
                          child: GestureDetector(
                            onTap: widget.onMarkerTap == null
                                ? null
                                : () => widget.onMarkerTap!(m.id),
                            child: _CourseMarkerPin(
                              label: m.label,
                              color: m.color,
                              ringColour: outline,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),

            ...widget.pinLayers,

            // Current position marker — drawn from the interpolated tween
            // position so the dot glides smoothly between GPS fixes, with
            // the raw latest fix as a fallback on the very first frame.
            if (currentLatLng != null)
              MarkerLayer(
                key: const ValueKey('current-position-marker'),
                rotate: true,
                markers: [
                  Marker(
                    point: currentLatLng,
                    width: 48,
                    height: 48,
                    child: widget.coarsePosition
                        ? _CoarseDot(accent: accent)
                        : widget.weakPosition
                            ? _WeakHalo(
                                accent: accent,
                                child: _PulsingDot(
                                  animation: _pulseAnimation,
                                  ringColour: outline,
                                ),
                              )
                            : _PulsingDot(
                                animation: _pulseAnimation,
                                ringColour: outline,
                              ),
                  ),
                ],
              ),

            Padding(
              padding: EdgeInsets.only(
                  left: chrome.left, right: chrome.right),
              child: MapAttribution(
                darkBasemap: darkBasemap,
                bottomInset: widget.bottomPadding + chrome.bottom,
                maxTextScale: widget.creditMaxTextScale,
              ),
            ),
          ],
        ),

        if (_stack)
          Positioned.fill(
            child: LayoutBuilder(builder: (context, map) {
            final seatTop =
                LiveRunMap.controlStackSeatTop(widget.controlStackTop);
            // A sheet the map stands under can rise past the stack's room;
            // the seat keeps one row of the stack on the map.
            final foot =
                widget.bottomPadding + chrome.bottom + seatGap(map.maxWidth);
            final seatBase = math.min(
              foot,
              math.max(0.0, map.maxHeight - seatTop - 48),
            );
            final lift =
                LiveRunMap.controlStackLifted(widget.controlStackLift);
            // No row of the stack fits between the host's top overlay and its
            // cards or the credit, so there is no map to work either.
            if ((lift > 0 || widget.controlStackTop > 0) &&
                map.maxHeight - seatTop - foot - lift < 48) {
              return const SizedBox.shrink();
            }
            return Align(
              alignment: Alignment.centerRight,
              child: AnimatedPadding(
              key: const ValueKey('live-run-map-control-stack-seat'),
              duration: motionDuration(context, AppMotion.brief),
              curve: AppMotion.curveEmphasised,
              padding: EdgeInsets.only(
                  top: seatTop, right: seatEnd, bottom: seatBase + lift),
              child: LayoutBuilder(
                builder: (context, room) => Align(
                  alignment: Alignment.bottomRight,
                  child: _controls(
                    context,
                    room.maxHeight,
                    currentLatLng: currentLatLng,
                    wholeRoute: _userPanned && fitBounds ? allPoints : null,
                  ),
                ),
              ),
              ),
            );
            }),
          ),
      ],
    );
  }
}

/// The numbered pin for a km / mile. Mirrors the `distance-marker-bg` +
/// `distance-marker-text` MapLibre layers on `RunMap.svelte` (white circle,
/// coral border, dark digit), and widens to a pill where the number needs it.
class _DistanceMarkerPin extends StatelessWidget {
  final int label;
  const _DistanceMarkerPin({required this.label});

  static const double diameter = 26;
  static const EdgeInsets _padding =
      EdgeInsets.symmetric(horizontal: 5, vertical: 2);
  static const TextStyle _style = TextStyle(
    fontSize: 11,
    height: 1.3,
    fontWeight: FontWeight.w700,
    color: Color(0xFF1E293B),
  );

  /// The size the pin for [label] takes at the reader's text size.
  static CoursePillSize sizeOf(BuildContext context, int label) {
    final painter = TextPainter(
      text: TextSpan(
        text: '$label',
        style: DefaultTextStyle.of(context).style.merge(_style),
      ),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final size = _padding.inflateSize(painter.size);
    painter.dispose();
    final height = math.max(diameter, size.height.ceilToDouble());
    return (width: math.max(height, size.width.ceilToDouble()), height: height);
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const ShapeDecoration(
        color: Colors.white,
        shape: StadiumBorder(
          side: BorderSide(color: Color(0xFFC24E24), width: 2),
        ),
        shadows: [
          BoxShadow(color: Colors.black26, blurRadius: 3, spreadRadius: 0.5),
        ],
      ),
      child: Center(child: Text('$label', maxLines: 1, style: _style)),
    );
  }
}

/// The live checkpoints, each tag grown with the reader's text as far as the
/// closest two have room at the camera's zoom.
class _LiveCheckpointLayer extends StatefulWidget {
  final List<LiveCheckpointMark> marks;
  const _LiveCheckpointLayer({required this.marks});

  @override
  State<_LiveCheckpointLayer> createState() => _LiveCheckpointLayerState();
}

class _LiveCheckpointLayerState extends State<_LiveCheckpointLayer> {
  (TextStyle, TextScaler, TextDirection)? _measuredFor;
  final Map<int, ({CoursePillSize base, CoursePillSize full})> _sizes = {};

  @override
  Widget build(BuildContext context) {
    try {
      final scaler = MediaQuery.textScalerOf(context);
      final key = (
        LiveCheckpointMarker._textStyle(context),
        scaler,
        Directionality.of(context),
      );
      if (_measuredFor != key) {
        _measuredFor = key;
        _sizes.clear();
      }
      final marks = [
        for (final m in widget.marks)
          if (m.lat.isFinite && m.lng.isFinite) m,
      ];
      final sizes = [
        for (final m in marks)
          _sizes[m.number] ??= (
            base: LiveCheckpointMarker.sizeOf(
                context, m.number, TextScaler.noScaling),
            full: LiveCheckpointMarker.sizeOf(context, m.number, scaler),
          ),
      ];
      final base = [for (final s in sizes) s.base];
      final full = [for (final s in sizes) s.full];
      final widest = widestTagSize(base);
      final widestFull = widestTagSize(full);
      final growth = widestFull == widest
          ? 0.0
          : checkpointTagGrowth(
              zoom: MapCamera.of(context).zoom,
              onePxZoom: checkpointNumbersZoom(
                  [for (final m in marks) (lat: m.lat, lng: m.lng)],
                  minGapPx: 1),
              base: widest,
              full: widestFull,
            );
      return MarkerLayer(
        key: const ValueKey('live-course-checkpoints'),
        rotate: true,
        markers: [
          for (final (i, m) in marks.indexed)
            if (grownTagSize(base[i], full[i], growth) case final size)
              Marker(
                point: LatLng(m.lat, m.lng),
                width: size.width,
                height: size.height,
                child: LiveCheckpointMarker(mark: m),
              ),
        ],
      );
    } catch (e) {
      debugPrint('live checkpoint layer failed: $e');
      return const SizedBox.shrink();
    }
  }
}

/// Coloured course-marker pin + label. Mirrors the `route-marker-bg` +
/// `route-marker-label` MapLibre layers on `RunMap.svelte` (coloured
/// circle, white halo, label below).
class LiveCheckpointMarker extends StatelessWidget {
  const LiveCheckpointMarker({super.key, required this.mark});

  final LiveCheckpointMark mark;

  static const double _tick = 14;
  static const double _tickGap = 2;
  static const EdgeInsets _padding =
      EdgeInsets.symmetric(horizontal: 6, vertical: 2);

  static TextStyle? _style(BuildContext context) => Theme.of(context)
      .textTheme
      .labelMedium
      ?.copyWith(fontWeight: FontWeight.w700);

  static TextStyle _textStyle(BuildContext context) =>
      DefaultTextStyle.of(context).style.merge(_style(context));

  /// How many numbers have been measured, for the test that a map rebuilt on
  /// every fix measures each one once.
  @visibleForTesting
  static int measured = 0;

  /// The marker's size with its text at [scaler], with room for the tick
  /// whether or not it is there yet.
  static CoursePillSize sizeOf(
      BuildContext context, int number, TextScaler scaler) {
    measured++;
    final painter = TextPainter(
      text: TextSpan(text: '$number', style: _textStyle(context)),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: scaler,
    )..layout();
    final size = _padding.inflateSize(Size(
        scaler.scale(_tick) + _tickGap + painter.width, painter.height));
    painter.dispose();
    return (
      width: size.width.ceilToDouble(),
      height: size.height.ceilToDouble(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final passed = mark.passed;
    final fill = passed ? scheme.primary : scheme.surfaceContainerHighest;
    final ink = passed ? scheme.onPrimary : scheme.onSurfaceVariant;
    final style = _style(context)?.copyWith(color: ink);
    // Never colour alone: a passed checkpoint carries a tick beside its
    // number, an unpassed one only the number.
    final body = DecoratedBox(
      key: ValueKey(
          'live-checkpoint-${mark.number}-${passed ? 'passed' : 'ahead'}'),
      decoration: ShapeDecoration(
        color: fill,
        shape: StadiumBorder(side: BorderSide(color: ink, width: 1.5)),
      ),
      child: Padding(
        padding: _padding,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (passed) ...[
                Icon(Icons.check,
                    size: MediaQuery.textScalerOf(context).scale(_tick),
                    color: ink),
                const SizedBox(width: _tickGap),
              ],
              Text('${mark.number}', style: style),
            ],
          ),
        ),
      ),
    );
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    return Semantics(
      label: passed
          ? l10n.runCourseCheckpointPassedLabel(mark.number)
          : l10n.runCourseCheckpointLabel(mark.number),
      excludeSemantics: true,
      child: AnimatedSwitcher(
        duration: reduceMotion ? Duration.zero : AppMotion.brief,
        child: body,
      ),
    );
  }
}

class _CourseMarkerPin extends StatelessWidget {
  final String label;
  final String color;
  final Color ringColour;
  const _CourseMarkerPin({
    required this.label,
    required this.color,
    required this.ringColour,
  });

  Color get _color {
    final hex = color.replaceFirst('#', '');
    final v = int.tryParse(hex, radix: 16);
    if (v == null) return const Color(0xFF6B7280);
    return Color(0xFF000000 | v);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: _color,
            shape: BoxShape.circle,
            border: Border.all(color: ringColour, width: 2),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 3,
                spreadRadius: 0.5,
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
        ),
      ],
    );
  }
}

/// Faint marker at the ghost-pacer position. No animation — the dot
/// already pulses for the live position, so a second pulsing element
/// would compete for attention. Outline-only with a low-alpha fill so
/// it reads as "secondary signal" against the route line.
class _GhostDot extends StatelessWidget {
  const _GhostDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0x55FFFFFF),
        border: Border.all(color: const Color(0xCCC24E24), width: 2),
      ),
    );
  }
}

/// Approximate last-seen marker for a privacy-zone coarse fix
/// (migration 20270121_001). A hollow amber ring with a wide soft halo,
/// deliberately distinct from the solid live `_PulsingDot` so a SAR
/// watcher reads it as a ~1 km cell, not a precise current position.
/// Mirrors the web `.runner-dot.coarse` style. No pulse — it is a
/// stale-but-retained last position, not a live fix.
class _CoarseDot extends StatelessWidget {
  final Color accent;
  const _CoarseDot({required this.accent});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 22,
        height: 22,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.transparent,
          border: Border.all(color: accent, width: 3),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.22),
              blurRadius: 4,
              spreadRadius: 8,
            ),
          ],
        ),
      ),
    );
  }
}

class _WeakHalo extends StatelessWidget {
  final Color accent;
  final Widget child;
  const _WeakHalo({required this.accent, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      key: const Key('weak-position-halo'),
      alignment: Alignment.center,
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent.withValues(alpha: 0.18),
          ),
        ),
        child,
      ],
    );
  }
}

class _PulsingDot extends StatelessWidget {
  final Animation<double> animation;
  final Color ringColour;
  const _PulsingDot({required this.animation, required this.ringColour});

  @override
  Widget build(BuildContext context) {
    // Built once per parent build and handed to AnimatedBuilder as `child`,
    // so the 60 Hz pulse rebuild still only touches the outer ring instead
    // of reallocating this Container + BoxDecoration + BoxShadow tree on
    // every frame.
    final innerDot = Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFFC24E24),
        border: Border.all(color: ringColour, width: 2.5),
        boxShadow: const [
          BoxShadow(color: Color(0x66C24E24), blurRadius: 8, spreadRadius: 2),
        ],
      ),
    );
    return AnimatedBuilder(
      animation: animation,
      child: innerDot,
      builder: (context, child) {
        return Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Outer pulse ring — only this rebuilds at 60 Hz.
              Container(
                width: 48 * (0.5 + animation.value),
                height: 48 * (0.5 + animation.value),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(
                    0xFFC24E24,
                  ).withValues(alpha: animation.value),
                ),
              ),
              if (child != null) child,
            ],
          ),
        );
      },
    );
  }
}

/// Linked-cursor marker dot — pinned at `track[hoverIdx]` when the
/// user is hovering the elevation chart. Visually distinct from the
/// blue PulsingDot (current GPS position) — uses the primary accent
/// so it reads as a "viewer pointer" rather than a recorded position.
/// Mirrors `.hover-marker` + `@keyframes hover-marker-pulse` on the
/// web RunMap.svelte.
class _HoverMarkerDot extends StatelessWidget {
  final Animation<double> animation;
  final Color ringColour;
  final Color accent;
  const _HoverMarkerDot({
    required this.animation,
    required this.ringColour,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final innerDot = Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent,
        border: Border.all(color: ringColour, width: 2),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.4),
            blurRadius: 6,
            spreadRadius: 1,
          ),
        ],
      ),
    );
    return AnimatedBuilder(
      animation: animation,
      child: innerDot,
      builder: (context, child) {
        return Center(
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 28 * (0.6 + animation.value * 0.4),
                height: 28 * (0.6 + animation.value * 0.4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: animation.value * 0.5),
                ),
              ),
              if (child != null) child,
            ],
          ),
        );
      },
    );
  }
}

/// Direction-chevron ink: navy, over a crisp white outline ([chevronOutline]).
///
/// One flat colour cannot read on both track rungs: navy is 6.3:1 on the
/// dark-basemap coral and only 2.4:1 on the deep light-basemap coral, where
/// white is 6.5:1 and navy-on-white is the edge that carries the shape. The
/// outline is what makes a single ink work everywhere, the pace gradient
/// included (>= 3.2:1 on its red end).
const Color chevronInk = Color(0xFF172554);

/// A 1 px white ring around the chevron glyph, built from eight unblurred
/// offset shadows because `Icon` has no stroke.
const List<Shadow> chevronOutline = [
  Shadow(color: Colors.white, offset: Offset(1, 0)),
  Shadow(color: Colors.white, offset: Offset(-1, 0)),
  Shadow(color: Colors.white, offset: Offset(0, 1)),
  Shadow(color: Colors.white, offset: Offset(0, -1)),
  Shadow(color: Colors.white, offset: Offset(1, 1)),
  Shadow(color: Colors.white, offset: Offset(-1, -1)),
  Shadow(color: Colors.white, offset: Offset(1, -1)),
  Shadow(color: Colors.white, offset: Offset(-1, 1)),
];

/// The km / mile pins that fit at the current zoom, seated as a course's
/// distance marks are (`seatDistanceMarks`): on the line, or beside it once
/// the reader's text makes a pin taller than it is at ordinary text. On the
/// line the zoom is snapped down to the half level, as the chevrons do, so a
/// pinch doesn't re-place them every frame; beside it a pin must clear the
/// line as drawn, so the zoom is the camera's own.
class _DistanceMarkerLayer extends StatefulWidget {
  final List<LatLng> coords;
  final bool useMiles;
  final double? totalDistanceM;
  const _DistanceMarkerLayer({
    required this.coords,
    required this.useMiles,
    required this.totalDistanceM,
  });

  @override
  State<_DistanceMarkerLayer> createState() => _DistanceMarkerLayerState();
}

class _DistanceMarkerLayerState extends State<_DistanceMarkerLayer> {
  List<LatLng>? _forCoords;
  bool? _forMiles;
  double? _forTotal;
  double? _forZoom;
  TextScaler? _forScaler;
  bool _beside = false;
  List<CoursePoint> _line = const [];
  List<CourseDistanceMark> _all = const [];
  final Map<int, CoursePillSize> _sizes = {};
  List<Marker> _markers = const [];

  CoursePillSize _sizeOf(int label) =>
      _sizes[label] ??= _DistanceMarkerPin.sizeOf(context, label);

  Marker _marker(CourseDistanceMark m) {
    final size = _sizeOf(m.label);
    return Marker(
      point: LatLng(m.lat, m.lng),
      width: size.width,
      height: size.height,
      alignment: Alignment(2 * m.dx / size.width, 2 * m.dy / size.height),
      child: _DistanceMarkerPin(label: m.label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final resized = _forScaler != scaler;
    if (resized) {
      _forScaler = scaler;
      _sizes.clear();
      _beside = _sizeOf(1).height > _DistanceMarkerPin.diameter;
    }
    final cameraZoom = MapCamera.of(context).zoom;
    final zoom = _beside ? cameraZoom : (cameraZoom * 2).floor() / 2;
    final walk =
        !identical(_forCoords, widget.coords) ||
        _forMiles != widget.useMiles ||
        _forTotal != widget.totalDistanceM;
    if (walk) {
      _forCoords = widget.coords;
      _forMiles = widget.useMiles;
      _forTotal = widget.totalDistanceM;
      _line = [
        for (final p in widget.coords) (lat: p.latitude, lng: p.longitude),
      ];
      _all = [
        for (final m in computeDistanceMarkers(
          widget.coords,
          useMiles: widget.useMiles,
          totalDistanceM: widget.totalDistanceM,
        ))
          CourseDistanceMark(
            lat: m.position.latitude,
            lng: m.position.longitude,
            label: m.label,
          ),
      ];
    }
    if (walk || resized || _forZoom != zoom) {
      _forZoom = zoom;
      _markers = [
        for (final m in seatDistanceMarks(
          _all,
          _line,
          zoom: zoom,
          minGapPx: distanceMarkerGapPx,
          onLineHeightPx: _DistanceMarkerPin.diameter,
          pillSize: _sizeOf,
        ))
          _marker(m),
      ];
    }
    return MarkerLayer(
      key: const ValueKey('distance-pins'),
      rotate: true,
      markers: _markers,
    );
  }
}

/// Direction chevrons along [coords], spaced [chevronSpacingPx] apart on
/// screen at whatever zoom the map is at. Reads the camera so a pinch
/// re-spaces them, and caches per snapped zoom level so a pan doesn't
/// re-walk the track.
class _ChevronLayer extends StatefulWidget {
  final List<LatLng> coords;
  const _ChevronLayer({required this.coords});

  @override
  State<_ChevronLayer> createState() => _ChevronLayerState();
}

class _ChevronLayerState extends State<_ChevronLayer> {
  List<LatLng>? _forCoords;
  double? _forStep;
  List<Marker> _markers = const [];

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    final step = chevronStepMetresForZoom(
      camera.zoom,
      widget.coords[widget.coords.length ~/ 2].latitude,
    );
    if (!identical(_forCoords, widget.coords) || _forStep != step) {
      _forCoords = widget.coords;
      _forStep = step;
      _markers = [
        for (final c in computeChevrons(widget.coords, stepMetres: step))
          Marker(
            point: c.position,
            width: 18,
            height: 18,
            child: Transform.rotate(
              angle: c.angleRadians,
              child: const Icon(
                Icons.play_arrow,
                size: 16,
                color: chevronInk,
                shadows: chevronOutline,
              ),
            ),
          ),
      ];
    }
    return MarkerLayer(markers: _markers);
  }
}
