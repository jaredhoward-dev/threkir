import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:uuid/uuid.dart';
import 'package:xml/xml.dart';

import 'xml_doctype.dart';

/// Parses GPX, KML, and GeoJSON files into [Route] objects.
///
/// All methods are pure file parsing — no network calls.
class RouteParser {
  /// Parse a GPX XML string into a [Route] — the FIRST track in the file.
  /// Use [routesFromGpx] to get every track.
  static Route fromGpx(String xmlString) => _firstRouteIn(parseXml(xmlString));

  static Route _firstRouteIn(XmlDocument doc) {
    final all = _routesIn(doc);
    if (all.isNotEmpty) return all.first;
    // A pointless file still surfaces the name it declared, so the caller can
    // say WHICH import came back empty.
    return _buildRoute(
        _containerName(doc, const ['trk', 'metadata', 'rte']), const []);
  }

  /// The one recording a GPX file stands for when something else says it holds
  /// one, as a row of a Strava export does, and the run this app wrote it from
  /// ([exportedRunId]). Some converters write a pause as a new `<trk>`, so
  /// consecutive tracks that carry each other on are one recording
  /// ([_carriesOn]), and `firstTrack` is then the first of them alone. Of
  /// several recordings, it is the first with a line in it.
  /// Web's `parseActivityFile` has the same rule (decisions § 3656).
  static ({Route route, String? exportedRunId, List<Waypoint>? firstTrack})
      recordingFromGpx(String xmlString) {
    final doc = parseXml(xmlString);
    final recordings = <List<_GpxTrack>>[];
    for (final trk in doc.findAllElements('trk', namespace: '*')) {
      final points = _waypointsFrom(trk, 'trkpt');
      if (points.isEmpty) continue;
      final track = _GpxTrack(
        name: _elementName(trk),
        sport: _childText(trk, 'type'),
        exportedRunId: _exportedRunIdIn(trk),
        points: points,
      );
      if (recordings.isNotEmpty && _carriesOn(recordings.last.last, track)) {
        recordings.last.add(track);
      } else {
        recordings.add([track]);
      }
    }
    if (recordings.isEmpty) {
      return (
        route: _firstRouteIn(doc),
        exportedRunId: _exportedRunIdIn(doc),
        firstTrack: null,
      );
    }
    final onlyTrack = recordings.length == 1 && recordings.single.length == 1;
    final recording = recordings.firstWhere(
        (tracks) => tracks.first.points.length >= 2,
        orElse: () => recordings.first);
    return (
      route: _buildRoute(
          recording.first.name ?? _containerName(doc, const ['metadata']),
          [for (final track in recording) ...track.points]),
      exportedRunId:
          onlyTrack ? _exportedRunIdIn(doc) : recording.first.exportedRunId,
      firstTrack: recording.length > 1 ? recording.first.points : null,
    );
  }

  /// The longest pause, and the furthest move, between two tracks of one
  /// recording.
  static const _carriesOnWithin = Duration(minutes: 10);
  static const _carriesOnWithinMetres = 100;

  /// Whether GPX track [next] carries on the recording [prev] ends: it starts
  /// where and when that one stopped, and nothing in the file tells the two
  /// apart. Web's `isContinuation`.
  static bool _carriesOn(_GpxTrack prev, _GpxTrack next) {
    if (prev.points.length < 2 || next.points.length < 2) return false;
    if (prev.name != next.name || prev.sport != next.sport) return false;
    if (prev.exportedRunId != null || next.exportedRunId != null) return false;
    final (end, start) = (prev.points.last, next.points.first);
    final (stopped, resumed) = (end.timestamp, start.timestamp);
    if (stopped == null || resumed == null) return false;
    final pause = resumed.difference(stopped);
    return !pause.isNegative &&
        pause <= _carriesOnWithin &&
        _haversine(end.lat, end.lng, start.lat, start.lng) <=
            _carriesOnWithinMetres;
  }

  /// Every route in a GPX file: one per `<trk>`, else one per `<rte>`, else a
  /// single route built from the loose `<wpt>`s.
  ///
  /// Scoped per container on purpose. Collecting `trkpt` document-wide joined
  /// unrelated tracks into ONE polyline, so a file holding a London loop and a
  /// New York loop imported as a single route with a 5,500 km transatlantic
  /// leg — poisoning its distance, elevation and map. Mirrors the web
  /// importer's one-route-per-track contract (`integrations/import.ts`).
  static List<Route> routesFromGpx(String xmlString) =>
      _routesIn(parseXml(xmlString));

  static List<Route> _routesIn(XmlDocument doc) {
    final docName = _containerName(doc, const ['metadata']);
    final routes = <Route>[];

    for (final trk in doc.findAllElements('trk', namespace: '*')) {
      final points = _waypointsFrom(trk, 'trkpt');
      if (points.isNotEmpty) {
        routes.add(_buildRoute(_elementName(trk) ?? docName, points));
      }
    }
    if (routes.isEmpty) {
      for (final rte in doc.findAllElements('rte', namespace: '*')) {
        final points = _waypointsFrom(rte, 'rtept');
        if (points.isNotEmpty) {
          routes.add(_buildRoute(_elementName(rte) ?? docName, points));
        }
      }
    }
    // Loose waypoints are a single ordered route — they have no container to
    // split on.
    if (routes.isEmpty) {
      final points = <Waypoint>[];
      for (final pt in doc.findAllElements('wpt', namespace: '*')) {
        final w = _waypointFromGpxNode(pt);
        if (w != null) points.add(w);
      }
      if (points.isNotEmpty) routes.add(_buildRoute(docName, points));
    }
    return routes;
  }

  /// The `<wpt>` points of a GPX file that also draws a line, as written: they
  /// are places along it. Empty for a file with no track and no planned route,
  /// whose points are its line ([routesFromGpx]). Mirrors `readWaypoint` in
  /// web's `routes/route_marker_import.ts`.
  static List<GpxWaypoint> waypointsFromGpx(String xmlString) {
    final doc = parseXml(xmlString);
    final drawsALine = doc
            .findAllElements('trk', namespace: '*')
            .any((e) => _waypointsFrom(e, 'trkpt').isNotEmpty) ||
        doc
            .findAllElements('rte', namespace: '*')
            .any((e) => _waypointsFrom(e, 'rtept').isNotEmpty);
    if (!drawsALine) return const [];
    return [
      for (final el in doc.findAllElements('wpt', namespace: '*'))
        if (_waypointFromGpxNode(el) case final at?)
          GpxWaypoint(
            lat: at.lat,
            lng: at.lng,
            name: _childText(el, 'name'),
            cmt: _childText(el, 'cmt'),
            desc: _childText(el, 'desc'),
            sym: _childText(el, 'sym'),
            type: _childText(el, 'type'),
          ),
    ];
  }

  static String _childText(XmlElement el, String tag) =>
      el.findElements(tag, namespace: '*').firstOrNull?.innerText.trim() ?? '';

  static const _fallbackName = 'Imported route';

  static String? _elementName(XmlElement el) {
    final n = el.findElements('name', namespace: '*').firstOrNull?.innerText.trim();
    return (n == null || n.isEmpty) ? null : n;
  }

  static List<Waypoint> _waypointsFrom(XmlElement container, String tag) {
    final points = <Waypoint>[];
    for (final pt in container.findAllElements(tag, namespace: '*')) {
      final w = _waypointFromGpxNode(pt);
      if (w != null) points.add(w);
    }
    return points;
  }

  /// Parse a KML XML string into a [Route] — the FIRST line in the file.
  /// Use [routesFromKml] to get every line.
  static Route fromKml(String xmlString) {
    final all = routesFromKml(xmlString);
    if (all.isNotEmpty) return all.first;
    final doc = parseXml(xmlString);
    final name = doc.findAllElements('name', namespace: '*').firstOrNull?.innerText.trim();
    return _buildRoute(
        (name == null || name.isEmpty) ? _fallbackName : name, const []);
  }

  /// Every route in a KML file: one per `<Placemark>` that draws a line.
  ///
  /// Several lines inside one Placemark (a MultiGeometry) are stretches of the
  /// same route and are joined in order, as a GPX track's `<trkseg>`s are. A
  /// `<Point>` is skipped while there is a line: the "start pin" a Google My Maps
  /// export writes BEFORE the track once won the lookup, so the whole route
  /// imported as a single point with zero distance. A file with no line in any
  /// Placemark is read as one route from its bare `<coordinates>`. Mirrors
  /// `parseKml` in the web importer (`integrations/import.ts`).
  static List<Route> routesFromKml(String xmlString) {
    final doc = parseXml(xmlString);
    final document = doc.findAllElements('Document', namespace: '*').firstOrNull;
    final docName =
        (document == null ? null : _elementName(document)) ?? _fallbackName;

    final routes = <Route>[];
    for (final placemark in doc.findAllElements('Placemark', namespace: '*')) {
      final points = [
        for (final line in placemark.descendantElements)
          if (line.name.local == 'LineString' || line.name.local == 'LinearRing')
            for (final coords in line.findAllElements('coordinates', namespace: '*'))
              ..._kmlCoords(coords.innerText),
      ];
      if (points.length < 2) continue;
      routes.add(_buildRoute(_elementName(placemark) ?? docName, points));
    }
    if (routes.isEmpty) {
      final points = [
        for (final coords in doc.findAllElements('coordinates', namespace: '*'))
          ..._kmlCoords(coords.innerText),
      ];
      if (points.length >= 2) routes.add(_buildRoute(docName, points));
    }
    return routes;
  }

  static List<Waypoint> _kmlCoords(String raw) {
    final points = <Waypoint>[];
    for (final triple in raw.trim().split(RegExp(r'\s+'))) {
      final parts = triple.split(',');
      if (parts.length < 2) continue;
      final lng = double.tryParse(parts[0]);
      final lat = double.tryParse(parts[1]);
      final ele = _finiteOrNull(parts.length >= 3 ? double.tryParse(parts[2]) : null);
      if (_isUsableLat(lat) && _isUsableLng(lng)) {
        points.add(Waypoint(lat: lat!, lng: lng!, elevationMetres: ele));
      }
    }
    return points;
  }

  /// Parse a TCX (Training Center XML) string into a [Route] — the FIRST
  /// activity or course in it. Use [routesFromTcx] to get every one.
  ///
  /// TCX is the format Garmin Connect, COROS, Suunto, and many fitness
  /// devices export to. It can also include heart rate and cadence streams,
  /// which we ignore here — we only care about the lat/lng/elevation track
  /// for route purposes.
  static Route fromTcx(String xmlString) =>
      routesFromTcx(xmlString).firstOrNull ?? tcxWithDistances(xmlString).route;

  /// Every route in a TCX file: one per `<Activity>` or `<Course>`, else one
  /// from the whole file's `<Trackpoint>`s. Joining them drew a leg between
  /// unrelated courses. Mirrors `parseTcx` in the web importer
  /// (`integrations/import.ts`), names included.
  static List<Route> routesFromTcx(String xmlString) {
    final doc = parseXml(xmlString);
    final courses = [
      for (final el in doc.descendantElements)
        if (el.name.local == 'Activity' || el.name.local == 'Course') el,
    ];
    final routes = <Route>[];
    for (final scope in courses.isEmpty ? [doc.rootElement] : courses) {
      final points = _tcxTrack(scope).points;
      if (points.isEmpty) continue;
      // Its own notes or name only: an activity's `<Id>` is its start time,
      // and the `<Name>` further down is the watch's.
      final name = const ['Notes', 'Name']
          .map((tag) => scope.findElements(tag, namespace: '*').firstOrNull?.innerText.trim())
          .firstWhere((n) => n != null && n.isNotEmpty, orElse: () => null);
      routes.add(_buildRoute(name ?? _fallbackName, points));
    }
    return routes;
  }

  /// The part of a TCX file that is the one recording it stands for: the first
  /// `<Activity>` with a line in it, else the first with a position, else the
  /// first; the whole file when it has none. An `<Activity>` is one recording by
  /// definition, so two are never joined: that drew a leg between them. Web's
  /// `parseActivityFile` has the same rule (decisions § 3656).
  static XmlElement _tcxRecording(XmlDocument doc) {
    final activities = [
      for (final el in doc.descendantElements)
        if (el.name.local == 'Activity') el,
    ];
    if (activities.length < 2) return activities.firstOrNull ?? doc.rootElement;
    XmlElement? positioned;
    for (final activity in activities) {
      final points = _tcxTrack(activity).points.length;
      if (points >= 2) return activity;
      if (points == 1) positioned ??= activity;
    }
    return positioned ?? activities.first;
  }

  /// A TCX file's recording as one track ([_tcxRecording]), plus the device's cumulative distance (`<DistanceMeters>` on
  /// each `<Trackpoint>`, metres) at each of the route's waypoints,
  /// index-aligned with `route.waypoints`. An entry is null where that point
  /// carried none or an unreadable one; the whole list is null when none
  /// did. Read off the Trackpoint's own child only: a Lap's `<DistanceMeters>`
  /// is the lap total. The run importers stamp it as
  /// `Waypoint.cumulativeDistanceMetres` through `deviceCumulativeMetres`,
  /// as they do a FIT's (`FitParser.parseWithDistances`); a saved route never
  /// carries it. Mirrors `trackpointDistance` in the web importer
  /// (apps/web/src/lib/integrations/import.ts).
  static ({Route route, List<double?>? distancesMetres}) tcxWithDistances(
      String xmlString) {
    final doc = parseXml(xmlString);

    final name = doc
            .findAllElements('Name', namespace: '*')
            .firstOrNull
            ?.innerText
            .trim() ??
        doc.findAllElements('Notes', namespace: '*').firstOrNull?.innerText.trim() ??
        'Imported route';

    final track = _tcxTrack(_tcxRecording(doc));
    return (
      route: _buildRoute(name, track.points),
      distancesMetres:
          track.distances.any((d) => d != null) ? track.distances : null,
    );
  }

  /// The id of the run this app wrote a GPX or TCX from, or null for any other
  /// file: `<threkir:run>` in the track's or the activity's extensions. A file
  /// that names two is not one run's export; of a TCX with several activities,
  /// only the recording it stands for is asked ([_tcxRecording]). Web's `exportedRunId` applies the
  /// same rule (`exported_run_id.ts`, decisions § 3417).
  static String? exportedRunId(String xmlString) {
    if (!xmlString.contains(_runIdNamespace)) return null;
    final doc = parseXml(xmlString);
    final activities =
        doc.findAllElements('Activity', namespace: '*').take(2).length;
    return _exportedRunIdIn(activities > 1 ? _tcxRecording(doc) : doc);
  }

  static String? _exportedRunIdIn(XmlNode scope) {
    final named = scope.descendantElements
        .where((el) =>
            el.name.local == 'run' && el.name.namespaceUri == _runIdNamespace)
        .toList();
    if (named.length != 1) return null;
    final id = named.single.innerText.trim().toLowerCase();
    return _runId.hasMatch(id) ? id : null;
  }

  static const _runIdNamespace = 'https://threkir.com/xmlschemas/run/1';
  static final _runId =
      RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

  /// The distance of a TCX file's recording ([_tcxRecording]) as its laps total
  /// it, for a treadmill run with no positions to measure: a lap's own
  /// `<DistanceMeters>`, else the furthest Trackpoint distance in the lap.
  /// Null when the file has no activity. Lockstep with `tcxIndoorSummary` in
  /// apps/web/src/lib/integrations/import.ts.
  static double? tcxLapDistanceMetres(String xmlString) {
    final activity = _tcxRecording(parseXml(xmlString));
    if (activity.name.local != 'Activity') return null;
    double? metres(XmlElement parent) {
      final text =
          parent.findElements('DistanceMeters', namespace: '*').firstOrNull?.innerText.trim();
      final n = text == null || text.isEmpty ? null : double.tryParse(text);
      return n != null && n.isFinite && n >= 0 ? n : null;
    }

    var total = 0.0;
    for (final lap in activity.findElements('Lap', namespace: '*')) {
      var d = metres(lap);
      if (d == null) {
        d = 0;
        for (final track in lap.findElements('Track', namespace: '*')) {
          for (final pt in track.findElements('Trackpoint', namespace: '*')) {
            final at = metres(pt);
            if (at != null && at > d!) d = at;
          }
        }
      }
      total += d!;
    }
    return total;
  }

  /// The recording's heart rate ([_tcxRecording]), in file order, for a TCX with no usable
  /// position: a treadmill run, whose points [tcxWithDistances] leaves out.
  /// Empty for a file that has one, whose waypoints carry their own. Lockstep
  /// with `parseActivityFile` in apps/web/src/lib/integrations/import.ts.
  static List<HeartRateSample> tcxHeartRateSeries(String xmlString) {
    final root = _tcxRecording(parseXml(xmlString));
    if (_tcxTrack(root).points.isNotEmpty) return const [];
    final series = <HeartRateSample>[];
    for (final pt in root.findAllElements('Trackpoint', namespace: '*')) {
      final bpm = _tcxBpm(pt);
      if (bpm == null) continue;
      series.add((bpm: bpm, timestamp: _tcxTime(pt)));
    }
    return series;
  }

  static int? _tcxBpm(XmlElement trackpoint) => _plausibleBpm(trackpoint
      .findElements('HeartRateBpm', namespace: '*')
      .firstOrNull
      ?.findElements('Value', namespace: '*')
      .firstOrNull
      ?.innerText);

  static DateTime? _tcxTime(XmlElement trackpoint) {
    final text = trackpoint.findElements('Time', namespace: '*').firstOrNull?.innerText;
    return text == null ? null : DateTime.tryParse(text);
  }

  static ({List<Waypoint> points, List<double?> distances}) _tcxTrack(
      XmlElement scope) {
    final points = <Waypoint>[];
    final distances = <double?>[];
    for (final pt in scope.findAllElements('Trackpoint', namespace: '*')) {
      final position = pt.findElements('Position', namespace: '*').firstOrNull;
      if (position == null) continue;

      final latNode = position.findElements('LatitudeDegrees', namespace: '*').firstOrNull;
      final lngNode = position.findElements('LongitudeDegrees', namespace: '*').firstOrNull;
      if (latNode == null || lngNode == null) continue;

      final lat = double.tryParse(latNode.innerText);
      final lng = double.tryParse(lngNode.innerText);
      if (!_isUsableLat(lat) || !_isUsableLng(lng)) continue;

      final eleNode = pt.findElements('AltitudeMeters', namespace: '*').firstOrNull;
      final ele = _finiteOrNull(
          eleNode != null ? double.tryParse(eleNode.innerText) : null);

      points.add(Waypoint(
        lat: lat!,
        lng: lng!,
        elevationMetres: ele,
        timestamp: _tcxTime(pt),
        bpm: _tcxBpm(pt),
      ));
      final distNode = pt.findElements('DistanceMeters', namespace: '*').firstOrNull;
      final dist = _finiteOrNull(
          distNode != null ? double.tryParse(distNode.innerText.trim()) : null);
      distances.add(dist);
    }
    return (points: points, distances: distances);
  }

  /// Parse a GeoJSON document into a [Route] — the FIRST line in it. Use
  /// [routesFromGeoJson] to get every line.
  static Route fromGeoJson(Map<String, dynamic> json) {
    final all = routesFromGeoJson(json);
    if (all.isNotEmpty) return all.first;
    return _buildRoute(_geoJsonName(json, null), const []);
  }

  /// Every route a GeoJSON document describes: one per `LineString`, and one
  /// per member line of a `MultiLineString`.
  ///
  /// The document shape is the whole point. Only a bare `Feature` was ever
  /// read — `json['geometry']['coordinates']` and nothing else — so a
  /// `FeatureCollection`, which is what geojson.io, QGIS, Overpass turbo and
  /// most other exporters actually emit, found no `geometry` key and imported
  /// as a route with zero waypoints and zero distance. So did a bare geometry
  /// (`{type: LineString, coordinates: [...]}`) and a `MultiLineString`, whose
  /// coordinates are a list of LINES rather than of points. That is the same
  /// silent-empty failure the `<Point>`-wins-the-lookup bug produced on KML,
  /// and the web importer has read all four shapes since it was written.
  ///
  /// A `MultiLineString` becomes one route per member line rather than one
  /// polyline through all of them, for the reason [routesFromGpx] gives:
  /// joining unrelated lines invents a leg between them that poisons the
  /// route's distance, elevation and map.
  ///
  /// Every container read is shape-checked rather than cast. A cast threw a
  /// [TypeError] — an [Error], not an [Exception] — on a document whose
  /// `geometry` was a list or whose `properties` was a string, so a malformed
  /// file crashed the caller instead of coming back as an import that found
  /// nothing. The coordinate reads inside the line were hardened for exactly
  /// this a level down; the containers around them were not.
  static List<Route> routesFromGeoJson(Map<String, dynamic> json) {
    final routes = <Route>[];
    final docName = _geoJsonName(json, null);

    void addGeometry(Object? geometry, String name) {
      if (geometry is! Map) return;
      final type = geometry['type'];
      final coords = geometry['coordinates'];
      if (coords is! List) return;
      if (type == 'MultiLineString') {
        for (final line in coords) {
          final points = _geoJsonLine(line);
          if (points.isNotEmpty) routes.add(_buildRoute(name, points));
        }
        return;
      }
      // Anything else that carries a flat coordinate list reads as a line.
      // The `type` is deliberately not required: a hand-written document that
      // omits it still imported before this, and refusing it now would be a
      // regression dressed as strictness.
      final points = _geoJsonLine(coords);
      if (points.isNotEmpty) routes.add(_buildRoute(name, points));
    }

    final type = json['type'];
    final features = json['features'];
    if (type == 'FeatureCollection' && features is List) {
      for (final feature in features) {
        if (feature is! Map) continue;
        addGeometry(feature['geometry'], _geoJsonName(feature, docName));
      }
      return routes;
    }
    if (json.containsKey('geometry')) {
      addGeometry(json['geometry'], docName);
      return routes;
    }
    // A bare geometry object: the document IS the LineString.
    addGeometry(json, docName);
    return routes;
  }

  /// `properties.name` when it is a non-empty string, else [fallback], else
  /// the generic import name.
  static String _geoJsonName(Map<Object?, Object?> json, String? fallback) {
    final props = json['properties'];
    final name = props is Map ? props['name'] : null;
    if (name is String && name.trim().isNotEmpty) return name.trim();
    return fallback ?? _fallbackName;
  }

  /// One GeoJSON `LineString` coordinate array into waypoints.
  static List<Waypoint> _geoJsonLine(Object? coords) {
    final points = <Waypoint>[];
    if (coords is! List) return points;
    for (final c in coords) {
      if (c is! List || c.length < 2) continue;
      // GeoJSON from hand-edits or non-conformant exporters can carry
      // string / null coordinate elements. A blind `as num` cast threw
      // and aborted the entire import on the first bad point; skip the
      // point instead, matching the GPX/KML paths and the web twin.
      final lngRaw = c[0];
      final latRaw = c[1];
      if (lngRaw is! num || latRaw is! num) continue;
      final lat = latRaw.toDouble();
      final lng = lngRaw.toDouble();
      if (!_isUsableLat(lat) || !_isUsableLng(lng)) continue;
      final eleRaw = c.length >= 3 ? c[2] : null;
      final ele = _finiteOrNull(eleRaw is num ? eleRaw.toDouble() : null);
      points.add(Waypoint(lat: lat, lng: lng, elevationMetres: ele));
    }
    return points;
  }

  /// Whether a parsed latitude can be used as one. `double.tryParse`
  /// accepts the literals `NaN`, `Infinity` and `-Infinity`, so a
  /// null-check alone lets a non-finite coordinate into a [Waypoint] — and
  /// nothing downstream re-checks. One such point poisons the route's
  /// haversine distance to NaN, and, once the route is being run, collapses
  /// the recorder's off-route projection to a non-finite reading that the
  /// sustained-off-route detector had to be taught to refuse.
  ///
  /// Finite is not sufficient, which is why the bound is here rather than a
  /// bare `isFinite`: `lat="1e308"` is finite, clears every null and NaN
  /// check, and then overflows the haversine's `lat2 - lat1` to infinity —
  /// `sin(infinity)` is NaN, so the route lands with exactly the NaN
  /// `distanceMetres` the finiteness guard exists to prevent, one step
  /// later. A NaN there is not merely a wrong number: `Route.toJson` is
  /// written to disk through `jsonEncode`, which refuses a non-finite
  /// double outright, so the import parses "successfully" and then cannot
  /// be saved. The range is not a heuristic either — GPX's `latitudeType`,
  /// RFC 7946 and the KML spec all constrain latitude to ±90 and longitude
  /// to ±180, so a value outside it is a malformed file, not a place.
  static bool _isUsableLat(double? v) => v != null && v.isFinite && v.abs() <= 90;

  /// Longitude half of [_isUsableLat]. Separate bound, same contract.
  static bool _isUsableLng(double? v) =>
      v != null && v.isFinite && v.abs() <= 180;

  /// Elevation is optional, so an unusable one degrades to absent rather than
  /// dropping the whole point — the same choice the web importer makes.
  static double? _finiteOrNull(double? v) => v != null && v.isFinite ? v : null;

  /// First non-empty `<name>` that is a DIRECT child of one of the given
  /// container elements, tried in priority order. Avoids picking up a
  /// `<name>` nested inside an individual waypoint / point / style.
  static String _containerName(XmlDocument doc, List<String> containers) {
    for (final tag in containers) {
      final n = doc
          .findAllElements(tag, namespace: '*')
          .firstOrNull
          ?.findElements('name', namespace: '*')
          .firstOrNull
          ?.innerText
          .trim();
      if (n != null && n.isNotEmpty) return n;
    }
    return 'Imported route';
  }

  static Waypoint? _waypointFromGpxNode(XmlElement node) {
    final lat = double.tryParse(node.getAttribute('lat') ?? '');
    final lng = double.tryParse(node.getAttribute('lon') ?? '');
    if (!_isUsableLat(lat) || !_isUsableLng(lng)) return null;

    final eleNode = node.findElements('ele', namespace: '*').firstOrNull;
    final ele = _finiteOrNull(
        eleNode != null ? double.tryParse(eleNode.innerText) : null);

    final timeNode = node.findElements('time', namespace: '*').firstOrNull;
    final time = timeNode != null
        ? DateTime.tryParse(timeNode.innerText.trim())
        : null;

    return Waypoint(
      lat: lat!,
      lng: lng!,
      elevationMetres: ele,
      timestamp: time,
      bpm: _gpxBpm(node),
    );
  }

  /// Garmin's `TrackPointExtension` puts `<hr>` under `<extensions>`; the
  /// prefix varies by exporter, so match the local name, as web does.
  static int? _gpxBpm(XmlElement node) {
    final ext = node.findElements('extensions', namespace: '*').firstOrNull;
    if (ext == null) return null;
    final hr = ext.findAllElements('hr', namespace: '*').firstOrNull ??
        ext.findAllElements('heartrate', namespace: '*').firstOrNull;
    return _plausibleBpm(hr?.innerText);
  }

  /// A heart rate a person can have, or null. The bounds are web's and the
  /// Strava importers'.
  static int? _plausibleBpm(String? text) {
    final v = text == null ? null : double.tryParse(text.trim())?.round();
    return v != null && v >= 30 && v <= 230 ? v : null;
  }

  static Route _buildRoute(String name, List<Waypoint> points) {
    double distance = 0;
    for (int i = 1; i < points.length; i++) {
      distance += _haversine(
        points[i - 1].lat,
        points[i - 1].lng,
        points[i].lat,
        points[i].lng,
      );
    }
    return Route(
      id: const Uuid().v4(),
      name: name,
      waypoints: points,
      distanceMetres: distance,
      elevationGainMetres: importedElevationGain(points),
    );
  }

  static double _haversine(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(a));
  }
}

class _GpxTrack {
  final String? name;
  final String sport;
  final String? exportedRunId;
  final List<Waypoint> points;

  const _GpxTrack({
    required this.name,
    required this.sport,
    required this.exportedRunId,
    required this.points,
  });
}

/// What a GPX `<wpt>` says, as written; empty where it says nothing.
class GpxWaypoint {
  final double lat;
  final double lng;
  final String name;
  final String cmt;
  final String desc;
  final String sym;
  final String type;

  const GpxWaypoint({
    required this.lat,
    required this.lng,
    this.name = '',
    this.cmt = '',
    this.desc = '',
    this.sym = '',
    this.type = '',
  });
}

/// A file's climb, graded through the same noise band a recorded run is
/// ([computeElevationGain]): a DEM-sampled course file (3DEP, SRTM) wobbles a
/// metre or two between points, and summing every rise read Honolulu's course
/// as 267 m of climb against 139 m (issue #1297). Each elevation is finite on
/// its own, yet `<ele>1e308</ele>` after `<ele>-1e308</ele>` overflows the
/// sum to infinity, which `jsonEncode` refuses as it would a NaN distance, so
/// an infinite total reads as no climb known. Twin of web's `buildRoute` in
/// `integrations/import.ts`.
double importedElevationGain(List<Waypoint> points) {
  final gain = computeElevationGain(points);
  return gain.isFinite ? gain : 0;
}

/// One heart-rate reading that has no position to sit on. Its bounds are the
/// waypoints' own, 30 to 230 bpm.
typedef HeartRateSample = ({int bpm, DateTime? timestamp});
