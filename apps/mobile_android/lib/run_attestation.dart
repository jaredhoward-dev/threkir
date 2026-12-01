import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The Google Cloud project number Play Integrity's Standard API is prepared
/// with. Not a secret; built in with
/// `--dart-define=PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER=...`. Empty (every build
/// today), the attestor is never installed and nothing reaches Google.
const String kPlayIntegrityCloudProjectNumber =
    String.fromEnvironment('PLAY_INTEGRITY_CLOUD_PROJECT_NUMBER');

/// The value a Play Integrity token is bound to for one uploaded run
/// (decisions § 2670; `run-attest/lib.ts` holds the server's copy):
/// hex SHA-256 of `threkir-run-attest-v1:<run id>:<track sha256>`, where the
/// track sha is [ApiClient.localTrackSha256], the hex SHA-256 of the inflated
/// blob the upload stored.
String attestRequestHash(String runId, String trackSha256) => sha256
    .convert(utf8.encode('threkir-run-attest-v1:${runId.toLowerCase()}:$trackSha256'))
    .toString();

/// Asks the platform to vouch for each run the phone recorded and just
/// uploaded, and hands the token to the `run-attest` Edge Function, which
/// decides whether the run counts toward the verified tier.
///
/// Layered resilience (conventions.md): this is an L4 auxiliary effect on an
/// upload that has already succeeded. Every step is caught and logged; a
/// failure leaves the run unattested, which only matters while the server's
/// `park_course_attestation` gate is on, and never touches the run, its sync
/// state or the recorder.
class RunAttestor {
  RunAttestor({
    required this.gateOpen,
    required this.requestToken,
    required this.submit,
    this.trackSha = _trackShaOffIsolate,
    this.gateTtl = const Duration(hours: 1),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// Whether the server wants attestations (`run_attestation_enabled`).
  final Future<bool> Function() gateOpen;

  /// A platform token bound to [requestHash], or null when none came back.
  final Future<String?> Function(String requestHash) requestToken;

  /// Sends the token for [runId] to the server.
  final Future<void> Function(String runId, String token) submit;

  final Future<String> Function(List<Waypoint> track) trackSha;
  final Duration gateTtl;
  final DateTime Function() _now;

  bool? _gate;
  DateTime? _gateReadAt;

  static Future<String> _trackShaOffIsolate(List<Waypoint> track) =>
      compute(ApiClient.localTrackSha256, track);

  Future<bool> _gateIsOpen() async {
    final readAt = _gateReadAt;
    if (_gate != null && readAt != null && _now().difference(readAt) < gateTtl) {
      return _gate!;
    }
    try {
      _gate = await gateOpen();
    } catch (e) {
      debugPrint('RunAttestor: gate read failed: $e');
      _gate = false;
    }
    _gateReadAt = _now();
    return _gate!;
  }

  /// Attest every phone-recorded run in [runs]. Never throws.
  Future<void> attest(List<Run> runs) async {
    final eligible = [
      for (final r in runs)
        if (r.source == RunSource.app && r.track.isNotEmpty) r,
    ];
    if (eligible.isEmpty) return;
    if (!await _gateIsOpen()) return;
    for (final run in eligible) {
      try {
        final hash = attestRequestHash(run.id, await trackSha(run.track));
        final token = await requestToken(hash);
        if (token == null || token.isEmpty) continue;
        await submit(run.id, token);
      } catch (e) {
        debugPrint('RunAttestor: run ${run.id} not attested: $e');
      }
    }
  }
}

/// Wire the attestor into [ApiClient.onTracksSaved] on an Android build that
/// carries a Cloud project number. Anywhere else this does nothing: iOS App
/// Attest and the watches are a later slice (decisions § 2670).
void installRunAttestor() {
  if (kIsWeb || !Platform.isAndroid || kPlayIntegrityCloudProjectNumber.isEmpty) {
    return;
  }
  const channel = MethodChannel('run_app/play_integrity');
  final attestor = RunAttestor(
    gateOpen: () async =>
        await Supabase.instance.client.rpc<dynamic>('run_attestation_enabled', params: const {}, get: true) == true,
    requestToken: (hash) => channel.invokeMethod<String>('requestToken', {
      'requestHash': hash,
      'cloudProjectNumber': kPlayIntegrityCloudProjectNumber,
    }),
    submit: (runId, token) async {
      await Supabase.instance.client.functions.invoke(
        'run-attest',
        body: {'run_id': runId, 'platform': 'play_integrity', 'token': token},
      );
    },
  );
  ApiClient.onTracksSaved = (runs) => unawaited(attestor.attest(runs));
}
