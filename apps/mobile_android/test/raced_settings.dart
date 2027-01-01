import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/settings_cache.dart';

/// Holds both settings bags, as the server does. [offline] takes no write.
class BagServer extends http.BaseClient {
  BagServer({required this.universal, required this.device});

  Map<String, dynamic> universal;
  Map<String, dynamic> device;
  bool offline = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final ofDevice = path.contains('device');
    final now = DateTime.now().microsecondsSinceEpoch;
    Object body = {'prefs': ofDevice ? device : universal};
    if (offline && path.contains('/rpc/')) {
      throw http.ClientException('Failed host lookup');
    }
    if (path.endsWith('/rpc/settings_clock_us')) {
      body = now;
    } else if (path.contains('/rpc/merge_')) {
      final changes = Map<String, dynamic>.from(
          (jsonDecode((request as http.Request).body) as Map)['p_changes']
              as Map);
      body = {
        'clock_us': now,
        'prefs': ofDevice
            ? device = SettingsService.applyPrefsChanges(device, changes)
            : universal = SettingsService.applyPrefsChanges(universal, changes),
        'not_applied': const <String>[],
      };
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// The settings of a phone with no saved copy, whose unit was changed while
/// the first read was out and could not be sent. The server is back after.
/// Run inside `tester.runAsync`.
Future<SettingsService> settingsChangedDuringFirstRead(BagServer server) async {
  SharedPreferences.setMockInitialValues({});
  final client =
      SupabaseClient('http://127.0.0.1:24321', 'anon', httpClient: server);
  await client.auth.setInitialSession(jsonEncode({
    'access_token': 'fake-token',
    'token_type': 'bearer',
    'user': {
      'id': 'user-1',
      'aud': 'authenticated',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  }));
  final service = SettingsService.withClient(
    client,
    deviceId: 'device-1',
    platform: 'android',
    cache: SharedPrefsSettingsCache(await SharedPreferences.getInstance()),
  );
  server.offline = true;
  final read = service.load();
  await service.updateUniversal({SettingsKeys.preferredUnit: 'mi'});
  await read;
  server.offline = false;
  return service;
}
