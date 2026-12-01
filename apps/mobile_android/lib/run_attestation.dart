import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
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

/// What one platform produced for one run, and the `run-attest` body that
/// carries it. Play Integrity sends only [token]; App Attest (decisions
/// § 2671) also names the key and whether [token] is the key's attestation
/// object or an assertion, both base64 CBOR.
///
/// [relayed] marks a watch's run that this phone received from the paired
/// watch and uploaded (decisions § 2677): the phone attests the bytes it
/// uploaded with its own platform attestation, and the body says so with
/// `via: 'paired_phone'`.
class AttestToken {
  const AttestToken.playIntegrity(this.token)
      : platform = 'play_integrity',
        keyId = null,
        kind = null,
        relayed = false;

  const AttestToken.appAttest({required this.token, required String this.keyId, required String this.kind})
      : platform = 'app_attest',
        relayed = false;

  const AttestToken._(this.platform, this.token, this.keyId, this.kind, this.relayed);

  final String platform;
  final String token;
  final String? keyId;
  final String? kind;
  final bool relayed;

  AttestToken asRelayed() => AttestToken._(platform, token, keyId, kind, true);

  Map<String, dynamic> body(String runId) => {
        'run_id': runId,
        'platform': platform,
        'token': token,
        if (keyId != null) 'key_id': keyId,
        if (kind != null) 'kind': kind,
        if (relayed) 'via': 'paired_phone',
      };
}

/// Asks the platform to vouch for each run the phone recorded and just
/// uploaded, and hands the token to the `run-attest` Edge Function, which
/// decides whether the run counts toward the verified tier.
///
/// With [attestsWatchRuns], a watch-recorded run the phone uploaded is
/// attested too, by this phone, as a relay (decisions § 2677). Only the
/// iPhone sets it: an Apple Watch run reaches the server only through the
/// paired iPhone's `WatchIngestQueue`, while a Wear OS watch uploads its own
/// runs straight to the server, so an Android phone never relays one.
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
    this.attestsWatchRuns = false,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final bool attestsWatchRuns;

  /// Whether the server wants attestations (`run_attestation_enabled`).
  final Future<bool> Function() gateOpen;

  /// A platform token bound to [requestHash], or null when none came back.
  final Future<AttestToken?> Function(String requestHash) requestToken;

  /// Sends the token for [runId] to the server.
  final Future<void> Function(String runId, AttestToken token) submit;

  final Future<String> Function(List<Waypoint> track) trackSha;
  final Duration gateTtl;
  final DateTime Function() _now;

  bool? _gate;
  DateTime? _gateReadAt;

  /// Saves can land back to back; their attestations run one after another,
  /// so an App Attest key is never generated or asserted with twice at once.
  Future<void> _tail = Future.value();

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

  /// Attest every phone-recorded run in [runs], and every watch-recorded one
  /// when [attestsWatchRuns]. Never throws.
  Future<void> attest(List<Run> runs) => _tail = _tail.then((_) => _attest(runs));

  Future<void> _attest(List<Run> runs) async {
    final eligible = [
      for (final r in runs)
        if ((r.source == RunSource.app || (attestsWatchRuns && r.source == RunSource.watch)) &&
            r.track.isNotEmpty)
          r,
    ];
    if (eligible.isEmpty) return;
    if (!await _gateIsOpen()) return;
    for (final run in eligible) {
      try {
        final hash = attestRequestHash(run.id, await trackSha(run.track));
        final token = await requestToken(hash);
        if (token == null || token.token.isEmpty) continue;
        await submit(run.id, run.source == RunSource.watch ? token.asRelayed() : token);
      } catch (e) {
        debugPrint('RunAttestor: run ${run.id} not attested: $e');
      }
    }
  }
}

/// The App Attest key this install attests runs with, and whether the server
/// has seen its attestation.
class AppAttestKeyState {
  const AppAttestKeyState(this.keyId, {this.attested = false});
  final String keyId;
  final bool attested;
}

/// iOS App Attest (decisions § 2671) over `run_app/app_attest`
/// (`AppAttestBridge` in AppDelegate.swift). One key per install: its first
/// run carries the key's attestation object, which registers the key on the
/// server; every later run carries an assertion. Both are made over the
/// § 2670 request hash as the 32-byte client data hash.
///
/// The key is dropped, so the next run starts over with a new one, when the
/// device says it is invalid, when an attestation could not be delivered (a
/// key can be attested only once), and when the server does not know it.
class IosAppAttestSource {
  IosAppAttestSource({
    required this.invoke,
    required this.loadState,
    required this.saveState,
    required this.post,
  });

  /// The platform channel call.
  final Future<Object?> Function(String method, [Map<String, Object?>? args]) invoke;
  final Future<AppAttestKeyState?> Function() loadState;
  final Future<void> Function(AppAttestKeyState? state) saveState;

  /// Posts a `run-attest` body; throws on a non-2xx answer.
  final Future<void> Function(Map<String, dynamic> body) post;

  /// Set for the rest of the session when this build cannot use App Attest
  /// (no appattest-environment entitlement, an unsupported device) or the
  /// server has no App Attest configured: nothing more is asked of the device,
  /// and the key, if any, is kept.
  bool _paused = false;

  Future<AttestToken?> requestToken(String requestHash) async {
    if (_paused) return null;
    if (await invoke('isSupported') != true) {
      _paused = true;
      return null;
    }
    var state = await loadState();
    try {
      if (state == null) {
        final keyId = await invoke('generateKey');
        if (keyId is! String || keyId.isEmpty) return null;
        state = AppAttestKeyState(keyId);
        await saveState(state);
      }
      final bytes = await invoke(state.attested ? 'generateAssertion' : 'attestKey', {
        'keyId': state.keyId,
        'clientDataHash': Uint8List.fromList(_hexBytes(requestHash)),
      });
      if (bytes is! Uint8List || bytes.isEmpty) return null;
      return AttestToken.appAttest(
        token: base64Encode(bytes),
        keyId: state.keyId,
        kind: state.attested ? 'assertion' : 'attestation',
      );
    } on PlatformException catch (e) {
      if (e.code == 'unsupported') {
        _paused = true;
        return null;
      }
      if (e.code == 'invalid_key') await saveState(null);
      rethrow;
    }
  }

  /// Drops the key only when it is unusable: the server does not know it, or
  /// an attestation never reached the server (a key attests only once). Any
  /// other answer (stale, gate off, not configured) keeps it.
  Future<void> submit(String runId, AttestToken token) async {
    try {
      await post(token.body(runId));
    } on FunctionException catch (e) {
      if (isUnknownKey(e)) {
        await saveState(null);
      } else if (errorOf(e) == 'not_configured') {
        _paused = true;
      }
      rethrow;
    } catch (_) {
      if (token.kind == 'attestation') await saveState(null);
      rethrow;
    }
    if (token.kind == 'attestation') await saveState(AppAttestKeyState(token.keyId!, attested: true));
  }

  static String? errorOf(FunctionException e) {
    final details = e.details;
    return details is Map ? details['error'] as String? : null;
  }

  static bool isUnknownKey(FunctionException e) => e.status == 409 && errorOf(e) == 'unknown_key';

  static List<int> _hexBytes(String hex) => [
        for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
      ];
}

const _appAttestKeyPref = 'run_attest.app_attest_key_id';
const _appAttestAttestedPref = 'run_attest.app_attest_key_attested';

/// Wire the attestor into [ApiClient.onTracksSaved]: Play Integrity on an
/// Android build that carries a Cloud project number, App Attest on iOS,
/// which also attests the Apple Watch runs it relays (decisions § 2670,
/// § 2671, § 2677). Anywhere else this does nothing.
void installRunAttestor() {
  if (kIsWeb) return;
  final AttestorSource source;
  // An Apple Watch run reaches the server only through this iPhone; a Wear OS
  // watch uploads its own (decisions § 2677).
  final attestsWatchRuns = Platform.isIOS;
  if (Platform.isAndroid && kPlayIntegrityCloudProjectNumber.isNotEmpty) {
    const channel = MethodChannel('run_app/play_integrity');
    source = (
      requestToken: (hash) async {
        final token = await channel.invokeMethod<String>('requestToken', {
          'requestHash': hash,
          'cloudProjectNumber': kPlayIntegrityCloudProjectNumber,
        });
        return token == null ? null : AttestToken.playIntegrity(token);
      },
      submit: (runId, token) => _postRunAttest(token.body(runId)),
    );
  } else if (Platform.isIOS) {
    const channel = MethodChannel('run_app/app_attest');
    final ios = IosAppAttestSource(
      invoke: (method, [args]) => channel.invokeMethod<Object?>(method, args),
      loadState: () async {
        final prefs = await SharedPreferences.getInstance();
        final keyId = prefs.getString(_appAttestKeyPref);
        if (keyId == null) return null;
        return AppAttestKeyState(keyId, attested: prefs.getBool(_appAttestAttestedPref) ?? false);
      },
      saveState: (state) async {
        final prefs = await SharedPreferences.getInstance();
        if (state == null) {
          await prefs.remove(_appAttestKeyPref);
          await prefs.remove(_appAttestAttestedPref);
        } else {
          await prefs.setString(_appAttestKeyPref, state.keyId);
          await prefs.setBool(_appAttestAttestedPref, state.attested);
        }
      },
      post: _postRunAttest,
    );
    source = (requestToken: ios.requestToken, submit: ios.submit);
  } else {
    return;
  }
  final attestor = RunAttestor(
    gateOpen: () async =>
        await Supabase.instance.client.rpc<dynamic>('run_attestation_enabled', params: const {}, get: true) == true,
    requestToken: source.requestToken,
    submit: source.submit,
    attestsWatchRuns: attestsWatchRuns,
  );
  ApiClient.onTracksSaved = (runs) => unawaited(attestor.attest(runs));
}

typedef AttestorSource = ({
  Future<AttestToken?> Function(String requestHash) requestToken,
  Future<void> Function(String runId, AttestToken token) submit,
});

Future<void> _postRunAttest(Map<String, dynamic> body) async {
  await Supabase.instance.client.functions.invoke('run-attest', body: body);
}
