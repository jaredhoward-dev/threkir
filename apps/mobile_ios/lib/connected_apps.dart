/// The apps the runner has let into their account through Threkir's OAuth
/// server (Claude, say), from Supabase Auth's own grant list, and removing
/// one (issue #1672 K2, decisions § 3117).
///
/// The same two calls web makes through supabase-js (`auth.oauth.listGrants`
/// and `revokeGrant`): `GET` and `DELETE /auth/v1/user/oauth/grants`. The Dart
/// SDK has no wrapper for them, so they go over HTTP with the session's token.
///
/// Web twin: `apps/web/src/lib/components/ConnectedAppsCard.svelte`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

class ConnectedApp {
  const ConnectedApp({
    required this.name,
    required this.clientIds,
    required this.latestGrantedAt,
  });

  /// The client's registered name, or its id when it registered none.
  final String name;

  /// Every grant behind this row: an assistant such as Claude registers a new
  /// client each time it connects, so one app can hold several.
  final List<String> clientIds;
  final DateTime? latestGrantedAt;
}

/// The grant list as one row per app name (case-folded), newest first, as
/// web's `groupConnectedApps` (N4).
List<ConnectedApp> parseConnectedApps(Object? body) {
  if (body is! List) return const [];
  final byName = <String, ({String name, List<String> ids, DateTime? latest})>{};
  final order = <String>[];
  for (final g in body) {
    if (g is! Map) continue;
    final client = g['client'];
    if (client is! Map) continue;
    final id = client['id'];
    if (id is! String || id.isEmpty) continue;
    final rawName = client['name'];
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : id;
    final grantedRaw = g['granted_at'];
    final granted = grantedRaw is String ? DateTime.tryParse(grantedRaw) : null;
    final key = name.toLowerCase();
    final app = byName[key];
    if (app == null) {
      byName[key] = (name: name, ids: [id], latest: granted);
      order.add(key);
      continue;
    }
    if (!app.ids.contains(id)) app.ids.add(id);
    final latest = app.latest;
    if (granted != null && (latest == null || granted.isAfter(latest))) {
      byName[key] = (name: app.name, ids: app.ids, latest: granted);
    }
  }
  final apps = [
    for (final k in order)
      ConnectedApp(
        name: byName[k]!.name,
        clientIds: List.unmodifiable(byName[k]!.ids),
        latestGrantedAt: byName[k]!.latest,
      ),
  ];
  apps.sort((a, b) {
    final x = a.latestGrantedAt, y = b.latestGrantedAt;
    if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
    return y.compareTo(x);
  });
  return apps;
}

/// Revokes every grant behind one app row, in order. Stops at the first
/// failure and returns the ids already removed, so the row keeps only the
/// grants still live (web's `revokeConnectedAppGroup`).
Future<({List<String> revoked, Object? error})> revokeConnectedAppGroup(
  ConnectedAppsApi api,
  List<String> clientIds,
) async {
  final revoked = <String>[];
  for (final id in clientIds) {
    try {
      await api.revoke(id);
    } catch (e) {
      return (revoked: revoked, error: e);
    }
    revoked.add(id);
  }
  return (revoked: revoked, error: null);
}

abstract class ConnectedAppsApi {
  Future<List<ConnectedApp>> list();
  Future<void> revoke(String clientId);
}

class ConnectedAppsException implements Exception {
  const ConnectedAppsException(this.status);
  final int status;
  @override
  String toString() => 'ConnectedAppsException($status)';
}

class SupabaseConnectedAppsApi implements ConnectedAppsApi {
  SupabaseConnectedAppsApi([SupabaseClient? client])
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Uri _grants([Map<String, String>? query]) {
    final rest = Uri.parse(_client.rest.url);
    return rest.replace(
      path: rest.path.replaceFirst(
        RegExp(r'/rest/v1/?$'),
        '/auth/v1/user/oauth/grants',
      ),
      queryParameters: query,
    );
  }

  Future<(int, String)> _send(String method, Uri uri) async {
    final token = _client.auth.currentSession?.accessToken;
    if (token == null) throw const ConnectedAppsException(401);
    final http = HttpClient();
    try {
      final req = await http.openUrl(method, uri);
      _client.auth.headers.forEach((k, v) {
        if (k.toLowerCase() != 'authorization') req.headers.set(k, v);
      });
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      return (res.statusCode, body);
    } finally {
      http.close();
    }
  }

  @override
  Future<List<ConnectedApp>> list() async {
    final (status, body) = await _send('GET', _grants());
    if (status != 200) throw ConnectedAppsException(status);
    return parseConnectedApps(jsonDecode(body));
  }

  @override
  Future<void> revoke(String clientId) async {
    final (status, _) = await _send('DELETE', _grants({'client_id': clientId}));
    if (status < 200 || status >= 300) throw ConnectedAppsException(status);
  }
}
