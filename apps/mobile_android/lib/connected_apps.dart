/// The apps the runner has let into their account through Threkir's OAuth
/// server (Claude, say), from Supabase Auth's own grant list, and removing
/// one (issue #1672 K2, decisions § 3117).
///
/// The same two calls web makes through supabase-js (`auth.oauth.listGrants`
/// and `revokeGrant`): `GET` and `DELETE /auth/v1/user/oauth/grants`. The Dart
/// SDK has no wrapper for them, so they go over HTTP with the session's token.
///
/// How much each app may change is Threkir's own setting, not Auth's (issue
/// #1684 P3.2): `list_connector_levels` and `set_connector_level`, which the
/// database enforces. Whether an app may read run titles and notes is a
/// separate choice per app, off until the runner turns it on (issue #1684
/// P4.1b): `list_connector_run_notes` and `set_connector_run_notes`.
///
/// Web twin: `apps/web/src/lib/components/ConnectedAppsCard.svelte`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'backend_timeout.dart';
import 'client_name.dart';

/// One client's approval, as Auth lists it.
class ConnectedGrant {
  const ConnectedGrant({
    required this.clientId,
    required this.name,
    required this.grantedAt,
  });

  final String clientId;

  /// What the client registered, unread text from a stranger until
  /// [groupConnectedApps] cleans it.
  final Object? name;
  final DateTime? grantedAt;
}

/// One row on the screen. An app registers a new client for each place it
/// connects from, so one runner can hold several grants all named "Claude".
/// They are one app to the runner, and what is set or removed on the row is
/// set or removed on every one.
class ConnectedApp {
  const ConnectedApp({
    required this.name,
    required this.clientIds,
    required this.latestGrantedAt,
  });

  /// The registered name, or the client's id when it registered none.
  final String name;
  final List<String> clientIds;
  final DateTime? latestGrantedAt;
}

int _newestFirst(DateTime? a, DateTime? b) {
  if (a == null || b == null) {
    return a == b ? 0 : (a == null ? 1 : -1);
  }
  return b.compareTo(a);
}

/// Parity pair: `groupConnectedApps` in `apps/web/src/lib/oauth/consent.ts`.
List<ConnectedApp> groupConnectedApps(Iterable<ConnectedGrant> grants) {
  final byName = <String, ConnectedApp>{};
  for (final g in grants) {
    final name = clientDisplayName(g.name) ?? g.clientId;
    final key = name.toLowerCase();
    final app = byName[key];
    byName[key] = ConnectedApp(
      name: app?.name ?? name,
      clientIds: [...?app?.clientIds, g.clientId],
      latestGrantedAt:
          app != null && _newestFirst(app.latestGrantedAt, g.grantedAt) <= 0
          ? app.latestGrantedAt
          : g.grantedAt,
    );
  }
  return byName.values.toList()
    ..sort((a, b) => _newestFirst(a.latestGrantedAt, b.latestGrantedAt));
}

/// Duplicate rows for one client are read once.
List<ConnectedGrant> parseConnectedGrants(Object? body) {
  if (body is! List) return const [];
  final seen = <String>{};
  final out = <ConnectedGrant>[];
  for (final g in body) {
    if (g is! Map) continue;
    final client = g['client'];
    if (client is! Map) continue;
    final id = client['id'];
    if (id is! String || id.isEmpty || !seen.add(id)) continue;
    final granted = g['granted_at'];
    out.add(
      ConnectedGrant(
        clientId: id,
        name: client['name'],
        grantedAt: granted is String ? DateTime.tryParse(granted) : null,
      ),
    );
  }
  return out;
}

/// How much a connected app may change, least first. The names are the
/// server's values.
enum ConnectorLevel { read, add, edit }

/// Null for anything the server could send that this build does not know, so
/// a new level is never shown as one of these.
ConnectorLevel? parseConnectorLevel(Object? value) {
  for (final level in ConnectorLevel.values) {
    if (level.name == value) return level;
  }
  return null;
}

/// The first consent page that offered [ConnectorLevel.edit]; web's
/// `EDIT_LEVEL_PAGE`. The server refuses it to an app approved before.
const kEditLevelPage = 3;

class ConnectorAccess {
  const ConnectorAccess({
    required this.level,
    this.canEdit = false,
    this.olderPage = false,
  });

  /// Null when the server's level is not one this build knows.
  final ConnectorLevel? level;

  final bool canEdit;

  /// The app was approved on an earlier consent page, so it gets only what
  /// that page listed (decisions § 3189).
  final bool olderPage;
}

Map<String, ConnectorAccess> parseConnectorLevels(Object? body) {
  if (body is! List) return const {};
  final out = <String, ConnectorAccess>{};
  for (final row in body) {
    if (row is! Map) continue;
    final id = row['client_id'];
    if (id is! String || id.isEmpty) continue;
    final page = row['page_version'];
    out[id] = ConnectorAccess(
      level: parseConnectorLevel(row['level']),
      canEdit: page is int && page >= kEditLevelPage,
      olderPage: row['page_is_current'] == false,
    );
  }
  return out;
}

/// One row's access, over every connection behind it.
class AppLevel {
  const AppLevel({
    required this.level,
    required this.mixed,
    required this.canEdit,
    required this.olderPage,
  });

  /// Null when the connections differ, or the server's level is not one this
  /// build knows.
  final ConnectorLevel? level;
  final bool mixed;
  final bool canEdit;
  final bool olderPage;
}

/// Null when the server listed none of [clientIds]. A connection it does not
/// list yet is not guessed at, and keeps editing from being offered.
///
/// Parity pair: `appLevel` in `apps/web/src/lib/oauth/consent.ts`.
AppLevel? appLevel(
  Map<String, ConnectorAccess> levels,
  List<String> clientIds,
) {
  final own = [for (final id in clientIds) ?levels[id]];
  if (own.isEmpty) return null;
  final mixed = own.any((a) => a.level != own.first.level);
  return AppLevel(
    level: mixed ? null : own.first.level,
    mixed: mixed,
    canEdit: own.length == clientIds.length && own.every((a) => a.canEdit),
    olderPage: own.any((a) => a.olderPage),
  );
}

/// By client id; a connection the server lists as anything but allowed is
/// not allowed.
Map<String, bool> parseConnectorRunNotes(Object? body) {
  if (body is! List) return const {};
  final out = <String, bool>{};
  for (final row in body) {
    if (row is! Map) continue;
    final id = row['client_id'];
    if (id is! String || id.isEmpty) continue;
    out[id] = row['run_notes_allowed'] == true;
  }
  return out;
}

/// One row's run-notes choice, over every connection behind it.
class AppRunNotes {
  const AppRunNotes({required this.allowed, required this.mixed});

  /// True when any connection may read them, so a row never reads as off
  /// while one of its connections is on.
  final bool allowed;
  final bool mixed;
}

/// A connection the server does not list has never been allowed.
AppRunNotes appRunNotes(Map<String, bool> notes, List<String> clientIds) {
  final own = [for (final id in clientIds) notes[id] ?? false];
  final allowed = own.contains(true);
  return AppRunNotes(allowed: allowed, mixed: allowed && own.contains(false));
}

abstract class ConnectedAppsApi {
  /// Newest first.
  Future<List<ConnectedGrant>> list();
  Future<void> revoke(String clientId);

  /// By client id. Throws [ConnectorLevelsUnavailable] while the feature is
  /// off.
  Future<Map<String, ConnectorAccess>> levels();

  /// Returns the level now in force, which the server decides; null when it
  /// is one this build does not know.
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level);

  /// Whether each app may read run titles and notes, by client id. Throws
  /// [ConnectorRunNotesOff] while the feature is off or not on the server.
  Future<Map<String, bool>> runNotes();
  Future<void> setRunNotes(String clientId, bool allowed);
}

/// Reading run titles and notes is switched off on the server (0A000), or this
/// server has no such functions yet (PGRST202).
class ConnectorRunNotesOff implements Exception {
  const ConnectorRunNotesOff();
  @override
  String toString() => 'ConnectorRunNotesOff';
}

/// The levels are switched off (0A000), or this server has no such functions
/// yet (PGRST202).
class ConnectorLevelsUnavailable implements Exception {
  const ConnectorLevelsUnavailable();
  @override
  String toString() => 'ConnectorLevelsUnavailable';
}

class ConnectedAppsException implements Exception {
  const ConnectedAppsException(this.status);
  final int status;
  @override
  String toString() => 'ConnectedAppsException($status)';
}

/// The server refused `edit` (55000): the app was approved on a consent page
/// that did not offer it, so it has to be connected again first.
class ConnectorReconnectRequired implements Exception {
  const ConnectorReconnectRequired();
  @override
  String toString() => 'ConnectorReconnectRequired';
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
  Future<List<ConnectedGrant>> list() async {
    final (status, body) = await _send('GET', _grants());
    if (status != 200) throw ConnectedAppsException(status);
    return parseConnectedGrants(jsonDecode(body))
      ..sort((a, b) => _newestFirst(a.grantedAt, b.grantedAt));
  }

  @override
  Future<void> revoke(String clientId) async {
    final (status, _) = await _send('DELETE', _grants({'client_id': clientId}));
    if (status < 200 || status >= 300) throw ConnectedAppsException(status);
  }

  @override
  Future<Map<String, ConnectorAccess>> levels() => _levelCall(() async {
    final rows = await _client.rpc<Object?>(
      'list_connector_levels',
      params: const {},
      get: true,
    );
    return parseConnectorLevels(rows);
  });

  @override
  Future<ConnectorLevel?> setLevel(String clientId, ConnectorLevel level) =>
      _levelCall(() async {
        final now = await _client.rpc<Object?>(
          'set_connector_level',
          params: {'p_client_id': clientId, 'p_level': level.name},
        );
        return parseConnectorLevel(now);
      });

  @override
  Future<Map<String, bool>> runNotes() => _runNotesCall(() async {
    final rows = await _client.rpc<Object?>(
      'list_connector_run_notes',
      params: const {},
      get: true,
    );
    return parseConnectorRunNotes(rows);
  });

  @override
  Future<void> setRunNotes(String clientId, bool allowed) =>
      _runNotesCall(() async {
        await _client.rpc<Object?>(
          'set_connector_run_notes',
          params: {'p_client_id': clientId, 'p_allowed': allowed},
        );
      });

  Future<T> _runNotesCall<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(timeout);
    } on PostgrestException catch (e) {
      if (e.code == '0A000' || e.code == 'PGRST202') {
        throw const ConnectorRunNotesOff();
      }
      rethrow;
    }
  }

  Future<T> _levelCall<T>(Future<T> Function() call) async {
    try {
      return await call().timeout(timeout);
    } on PostgrestException catch (e) {
      if (e.code == '0A000' || e.code == 'PGRST202') {
        throw const ConnectorLevelsUnavailable();
      }
      if (e.code == '55000') throw const ConnectorReconnectRequired();
      rethrow;
    }
  }
}
