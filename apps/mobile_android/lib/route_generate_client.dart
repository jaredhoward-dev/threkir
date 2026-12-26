import 'dart:convert';
import 'dart:io';

import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'payload_hash.dart';
import 'web_base_url.dart';

/// Network glue for the route builder's "Generate loop": one POST to the
/// server generator at `/api/routes/generate`, carrying the runner's street
/// preference, and a tolerant reader of its reply.
///
/// The builder treats every failure here (signed out, not Pro, offline, a
/// timeout, an engine that is down, a body it cannot read) as "generate on
/// the phone instead", so nothing in this file may be the only way to get a
/// loop. The web counterpart is `generateViaServer` in `RouteBuilder.svelte`;
/// the two are network glue, not a lockstep parity pair.

/// The street preferences the endpoint accepts, by their wire value.
enum LoopPreference {
  quiet('quiet'),
  scenic('scenic'),
  culDeSac('cul_de_sac'),
  quietStrict('quiet_strict');

  const LoopPreference(this.wire);
  final String wire;
}

/// What the map says helps a runner over a busy road. [noneMapped] is no
/// data, never evidence that nothing is there.
enum CrossingControl { signal, stop, marked, noneMapped }

/// Why a strict ask was not served. [unavailable] also stands for a reason
/// this build does not know.
enum StrictFallbackReason {
  startNotQuiet,
  crossingCap,
  distance,
  undetermined,
  unavailable,
}

class LoopCrossing {
  final LatLng point;
  final String? roadName;
  final CrossingControl control;
  const LoopCrossing({
    required this.point,
    required this.control,
    this.roadName,
  });
}

/// A loop the server drew. [crossings] is null when the server did not say,
/// which is not the same as an empty list.
class ServedLoop {
  final List<LatLng> coordinates;
  final double distanceM;
  final List<LoopCrossing>? crossings;

  /// The loop runs out and back along dead-end streets to reach its length.
  final bool padded;
  const ServedLoop({
    required this.coordinates,
    required this.distanceM,
    this.crossings,
    this.padded = false,
  });
}

class RouteGenerateReply {
  /// Null when the server found no loop of the asked length (its 422).
  final ServedLoop? loop;

  /// True only when the server says the loop it served follows the
  /// preference that was asked for.
  final bool preferenceApplied;

  /// Set on an unserved strict ask. A [loop] beside it may run along a busy
  /// road.
  final StrictFallbackReason? strictFallbackReason;

  /// A shorter loop that keeps every strict rule, offered beside
  /// [strictFallbackReason]. Never the same loop as [loop].
  final ServedLoop? shorterQuietLoop;

  const RouteGenerateReply({
    this.loop,
    this.preferenceApplied = false,
    this.strictFallbackReason,
    this.shorterQuietLoop,
  });
}

typedef RouteGenerateFn = Future<RouteGenerateReply> Function({
  required LatLng start,
  required double targetDistanceM,
  LoopPreference? preference,
});

const Duration kRouteGenerateTimeout = Duration(seconds: 25);

Map<String, dynamic> routeGenerateBody(
  LatLng start,
  double targetDistanceM,
  LoopPreference? preference,
) =>
    {
      'start': {'lat': start.latitude, 'lng': start.longitude},
      'targetDistanceM': targetDistanceM,
      if (preference != null) 'preference': preference.wire,
    };

List<LatLng>? _coordinates(Object? raw) {
  if (raw is! List || raw.length < 2) return null;
  final out = <LatLng>[];
  for (final c in raw) {
    if (c is! List || c.length < 2) return null;
    final lng = c[0];
    final lat = c[1];
    if (lng is! num || lat is! num) return null;
    if (!lng.isFinite || !lat.isFinite) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    out.add(LatLng(lat.toDouble(), lng.toDouble()));
  }
  return out;
}

CrossingControl _control(Object? raw) => switch (raw) {
      'signal' => CrossingControl.signal,
      'stop' => CrossingControl.stop,
      'marked' => CrossingControl.marked,
      _ => CrossingControl.noneMapped,
    };

List<LoopCrossing>? _crossings(Object? raw) {
  if (raw is! List) return null;
  final out = <LoopCrossing>[];
  for (final c in raw) {
    if (c is! Map) return null;
    final point = _coordinates([c['point'], c['point']]);
    if (point == null) return null;
    final name = c['roadName'];
    out.add(LoopCrossing(
      point: point.first,
      roadName: name is String && name.trim().isNotEmpty ? name.trim() : null,
      control: _control(c['control']),
    ));
  }
  return out;
}

ServedLoop? _loop(Object? raw) {
  if (raw is! Map) return null;
  final coordinates = _coordinates(raw['coordinates']);
  final distance = raw['distanceM'];
  if (coordinates == null || distance is! num) return null;
  if (!distance.isFinite || distance <= 0) return null;
  return ServedLoop(
    coordinates: coordinates,
    distanceM: distance.toDouble(),
    crossings: _crossings(raw['crossings']),
    // Present means padded, even as null: the server sends null when the
    // loop was lengthened by an amount it could not read.
    padded: raw.containsKey('padding'),
  );
}

StrictFallbackReason? _reason(Object? raw) => switch (raw) {
      null => null,
      'start_not_quiet' => StrictFallbackReason.startNotQuiet,
      'crossing_cap' => StrictFallbackReason.crossingCap,
      'distance' => StrictFallbackReason.distance,
      'undetermined' => StrictFallbackReason.undetermined,
      _ => StrictFallbackReason.unavailable,
    };

/// The endpoint's 403 `pro_required`: the engines are live and the caller is
/// not Pro. The builder still falls back to its own loop; this only lets it
/// say why (decisions § 3341).
class RouteGenerateProRequired implements Exception {
  const RouteGenerateProRequired();

  @override
  String toString() => 'route_generate_pro_required';
}

bool isProRequiredRefusal(int status, String body) {
  if (status != 403) return false;
  try {
    final json = jsonDecode(body);
    return json is Map && json['error'] == 'pro_required';
  } catch (_) {
    return false;
  }
}

/// Read the endpoint's answer. Null means "nothing here the builder can use":
/// any status but 200 and 422, a body that is not the documented shape, or a
/// 422 that says nothing about a strict ask.
RouteGenerateReply? parseRouteGenerateReply(
  int status,
  String body, {
  LoopPreference? asked,
}) {
  if (status != 200 && status != 422) return null;
  Object? json;
  try {
    json = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (json is! Map) return null;
  final strictAsked = asked == LoopPreference.quietStrict;
  final reason = strictAsked ? _reason(json['strictFallbackReason']) : null;
  final shorter = reason == null ? null : _loop(json['largestQuietLoop']);
  if (status == 422) {
    if (reason == null) return null;
    return RouteGenerateReply(
      strictFallbackReason: reason,
      shorterQuietLoop: shorter,
    );
  }
  final loop = _loop(json);
  if (loop == null) return null;
  final applied = asked != null &&
      reason == null &&
      json['preferenceApplied'] == asked.wire;
  return RouteGenerateReply(
    loop: applied && strictAsked
        ? loop
        : ServedLoop(coordinates: loop.coordinates, distanceM: loop.distanceM),
    preferenceApplied: applied,
    strictFallbackReason:
        strictAsked && !applied ? reason ?? StrictFallbackReason.unavailable : null,
    shorterQuietLoop: shorter,
  );
}

typedef RouteGeneratePoster = Future<(int, String)> Function(
  Uri url,
  Map<String, String> headers,
  String body,
);

Future<(int, String)> _defaultPost(
  Uri url,
  Map<String, String> headers,
  String body,
) async {
  final client = HttpClient()..connectionTimeout = kRouteGenerateTimeout;
  try {
    return await () async {
      final r = await client.postUrl(url);
      headers.forEach(r.headers.set);
      r.add(utf8.encode(body));
      final res = await r.close();
      return (res.statusCode, await res.transform(utf8.decoder).join());
    }()
        .timeout(kRouteGenerateTimeout);
  } finally {
    client.close(force: true);
  }
}

String? _currentToken() =>
    Supabase.instance.client.auth.currentSession?.accessToken;

/// Ask the server for a loop. Throws on every failure, so the caller has one
/// place to fall back from: signed out, a request error, the timeout,
/// [RouteGenerateProRequired] for a caller who is not Pro, or a reply
/// [parseRouteGenerateReply] cannot use (which covers rate limits and an
/// unconfigured or unreachable engine).
Future<RouteGenerateReply> requestGeneratedLoop({
  required LatLng start,
  required double targetDistanceM,
  LoopPreference? preference,
  RouteGeneratePoster? post,
  String? Function()? currentToken,
  String? baseUrl,
}) async {
  final token = (currentToken ?? _currentToken)();
  if (token == null) throw StateError('not_authenticated');
  final body = jsonEncode(routeGenerateBody(start, targetDistanceM, preference));
  final uri = Uri.parse(
    '${resolveWebBaseUrl(override: baseUrl)}/api/routes/generate',
  );
  // The production Lambda reads `x-supabase-authorization` only, and
  // CloudFront's OAC needs the client's own payload hash (#590).
  final (status, raw) = await (post ?? _defaultPost)(uri, {
    HttpHeaders.contentTypeHeader: 'application/json',
    'x-supabase-authorization': 'Bearer $token',
    'x-amz-content-sha256': payloadSha256Hex(body),
  }, body);
  if (isProRequiredRefusal(status, raw)) {
    throw const RouteGenerateProRequired();
  }
  final reply = parseRouteGenerateReply(status, raw, asked: preference);
  if (reply == null) throw StateError('route_generate_failed_$status');
  return reply;
}
