/// A route file's `<wpt>` points read as course markers: aid stations,
/// cut-offs, crew access, hazards, notes and climbs.
///
/// The app's own "GPX + markers" export comes back as it went out: `<type>`
/// names the kind and `<desc>` carries the cut-offs, the services and the note
/// (`route_gpx`). Any other file is read by the words in its `<sym>` and
/// `<type>`, which is all GPX gives, and a point they do not place is a custom
/// marker rather than a guess. A planner's turn instructions are left out: the
/// app works out its own turns, and theirs name the wrong side on a route run
/// in reverse.
///
/// Reading the XML is each platform's own (`RouteParser.waypointsFromGpx`
/// here, `readWaypoint` on web); everything after it is this pair, held to
/// `fixtures/route_marker_import_cases.json`.
///
/// Twin of `apps/web/src/lib/routes/route_marker_import.ts`.
library;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:gpx_parser/gpx_parser.dart' show GpxWaypoint;

import 'route_markers.dart';
import 'route_snap.dart';

class ImportedMarker {
  final String kind;

  /// Empty when the file names the point nowhere; the saver uses the kind's
  /// name.
  final String label;
  final double lat;
  final double lng;
  final Map<String, dynamic> meta;

  const ImportedMarker({
    required this.kind,
    required this.label,
    required this.lat,
    required this.lng,
    this.meta = const {},
  });
}

/// A file can hold thousands of points (a geocaching export); a course does
/// not.
const int maxImportedMarkers = 200;

/// `route_markers.label`'s own CHECK.
const int _labelMax = 120;
const int _noteMax = 500;

const Set<String> _turnInstructions = {
  'left', 'right', 'straight', 'slight left', 'slight right', 'sharp left', 'sharp right',
  'turn left', 'turn right', 'keep left', 'keep right', 'bear left', 'bear right',
  'left fork', 'right fork', 'middle fork', 'u turn', 'uturn', 'turn around',
};

const Map<String, List<String>> _serviceWords = {
  'water': ['water', 'drink', 'drinking', 'fountain'],
  'food': ['food', 'restaurant', 'feed', 'gel', 'energy'],
  'medical': ['medical', 'hospital', 'first aid'],
  'toilets': ['toilet', 'toilets', 'restroom', 'restrooms', 'wc'],
};

const Map<String, List<String>> _kindWords = {
  'aid_station': ['aid station', 'aid'],
  'hazard': ['danger', 'hazard', 'caution', 'warning', 'skull'],
  'climb': ['summit', 'climb', 'peak', 'category'],
  'crew_access': ['parking', 'crew'],
  'note': ['information', 'info', 'note'],
};

final RegExp _cutoffClock = RegExp(r'^Cutoff ((?:[01]\d|2[0-3]):[0-5]\d)$');
final RegExp _cutoffElapsed = RegExp(r'^Cutoff (\d{1,4})h([0-5]\d)m elapsed$');
final RegExp _services = RegExp(r'^Services: (.+)$');

/// Words and spaces only, so "First-Aid" and "Danger Area" match by word.
String _plain(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

bool _hasWord(String text, List<String> words) =>
    words.any((w) => ' $text '.contains(' $w '));

String _oneLine(String text, int max) => String.fromCharCodes(
        text.replaceAll(RegExp(r'\s+'), ' ').trim().runes.take(max))
    .trim();

/// One waypoint as a marker, or null for a turn instruction or no position.
ImportedMarker? markerFromWaypoint(GpxWaypoint wpt) {
  if (!wpt.lat.isFinite || !wpt.lng.isFinite) return null;
  final type = _plain(wpt.type);
  final sym = _plain(wpt.sym);
  if (_turnInstructions.contains(type) || _turnInstructions.contains(sym)) {
    return null;
  }

  final meta = <String, dynamic>{};
  final rest = <String>[];
  for (final part in wpt.desc.split(' | ')) {
    final text = part.trim();
    final clock = _cutoffClock.firstMatch(text);
    final elapsed = _cutoffElapsed.firstMatch(text);
    final services = _services.firstMatch(text);
    if (clock != null) {
      meta['cutoff_clock'] = clock[1]!;
    } else if (elapsed != null) {
      meta['cutoff_elapsed_s'] =
          int.parse(elapsed[1]!) * 3600 + int.parse(elapsed[2]!) * 60;
    } else if (services != null) {
      final named = {for (final s in services[1]!.split(',')) s.trim()};
      final known = [for (final s in aidServices) if (named.contains(s)) s];
      if (known.isNotEmpty) meta['services'] = known;
    } else if (text.isNotEmpty) {
      rest.add(text);
    }
  }

  final own = routeMarkerKinds.any((k) => k.kind == wpt.type.trim());
  final String kind;
  if (own) {
    kind = wpt.type.trim();
  } else {
    final words = '$sym $type';
    final services = [
      for (final e in _serviceWords.entries)
        if (_hasWord(words, e.value)) e.key,
    ];
    if (services.isNotEmpty) {
      kind = 'aid_station';
      meta['services'] ??= services;
    } else {
      final cutoff = meta.containsKey('cutoff_clock') ||
          meta.containsKey('cutoff_elapsed_s');
      kind = _kindWords.entries
              .where((e) => _hasWord(words, e.value))
              .firstOrNull
              ?.key ??
          (cutoff ? 'cutoff' : 'custom');
    }
  }

  final symbol = wpt.sym.isNotEmpty ? wpt.sym : wpt.type;
  final label = [wpt.name, wpt.cmt, own ? '' : symbol]
      .map((t) => _oneLine(t, _labelMax))
      .firstWhere((t) => t.isNotEmpty, orElse: () => '');
  final note = _oneLine(rest.join(' | '), _noteMax);
  if (note.isNotEmpty && note != label) meta['note'] = note;
  return ImportedMarker(
      kind: kind, label: label, lat: wpt.lat, lng: wpt.lng, meta: meta);
}

/// Each line's markers, in file order. A file with several lines does not say
/// which of them a point belongs to, so a point goes to the line it is
/// nearest; how far off the line it may be is not limited, because crew
/// parking is off the course by nature. A point written twice is one marker.
List<List<ImportedMarker>> markersForLines(
  List<GpxWaypoint> waypoints,
  List<List<Waypoint>> lines,
) {
  final out = [for (final _ in lines) <ImportedMarker>[]];
  final coords = [
    for (final line in lines) [for (final p in line) [p.lng, p.lat]],
  ];
  final seen = <(String, String, double, double)>{};
  for (final wpt in waypoints) {
    final marker = markerFromWaypoint(wpt);
    if (marker == null) continue;
    final key = (marker.kind, marker.label, marker.lat, marker.lng);
    if (seen.contains(key)) continue;
    var nearest = -1;
    var nearestM = double.infinity;
    for (var i = 0; i < coords.length; i++) {
      final offM =
          snapToPolyline((lng: marker.lng, lat: marker.lat), coords[i])
                  ?.offsetM ??
              double.infinity;
      if (offM < nearestM) {
        nearest = i;
        nearestM = offM;
      }
    }
    if (nearest < 0 || out[nearest].length >= maxImportedMarkers) continue;
    seen.add(key);
    out[nearest].add(marker);
  }
  return out;
}
