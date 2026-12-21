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

import 'backend_timeout.dart';

class ConnectedApp {
  const ConnectedApp({
    required this.clientId,
    required this.name,
    required this.grantedAt,
  });

  final String clientId;

  /// The client's registered name, or its id when it registered none.
  final String name;
  final DateTime? grantedAt;
}

/// Duplicate rows for one client are shown once (N4).
List<ConnectedApp> parseConnectedApps(Object? body) {
  if (body is! List) return const [];
  final seen = <String>{};
  final out = <ConnectedApp>[];
  for (final g in body) {
    if (g is! Map) continue;
    final client = g['client'];
    if (client is! Map) continue;
    final id = client['id'];
    if (id is! String || id.isEmpty || !seen.add(id)) continue;
    final rawName = client['name'];
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : id;
    final granted = g['granted_at'];
    out.add(
      ConnectedApp(
        clientId: id,
        name: name,
        grantedAt: granted is String ? DateTime.tryParse(granted) : null,
      ),
    );
  }
  return out;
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
  SupabaseConnectedAppsApi({
    SupabaseClient? client,
    this.timeout = kBackendLoadTimeout,
  }) : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  /// Bounds the connection and the whole call: `dart:io` sets no limit, and a
  /// stalled call would leave the list loading and every Remove disabled.
  final Duration timeout;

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
    final http = HttpClient()..connectionTimeout = timeout;
    try {
      return await _exchange(http, method, uri, token).timeout(timeout);
    } finally {
      http.close(force: true);
    }
  }

  Future<(int, String)> _exchange(
    HttpClient http,
    String method,
    Uri uri,
    String token,
  ) async {
    final req = await http.openUrl(method, uri);
    _client.auth.headers.forEach((k, v) {
      if (k.toLowerCase() != 'authorization') req.headers.set(k, v);
    });
    req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    return (res.statusCode, body);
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
