import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'diary_day.dart';
import 'run_upload_signal.dart';
import 'watch_sent_routes.dart';

/// The durable home of every watch-run payload until the server has it.
///
/// `WatchIngest` writes each run here under
/// `<documents>/watch_ingest_queue/<uuid>.json` BEFORE anything else — signed
/// in or not, online or not — and [drain] uploads and deletes. Drain runs on
/// sign-in, on every newly received run, and on each `SyncService` trigger
/// (startup, foreground, connectivity), so an entry left by a failed upload is
/// retried on the next of those rather than on the next sign-in only.
///
/// The Apple Watch bridge (`WatchIngestBridge.swift`) keeps a run on disk of
/// its own only until [enqueue] answers `true`, so a run that arrives before
/// Dart is up survives (decisions § 3771). Every retry after that is this
/// side's, which knows the auth state and why an upload failed (§ 1801).
/// The bridge can hand the same run over twice: two files here, and one run on
/// the server, as [send] upserts on the run's id.
///
/// **Shared-device owner-tag (added 2026-05).** Each queued file carries
/// the user_id of the account the phone had when the run STARTED, and
/// [drain] skips files whose stamp names a different user from the one
/// signed in. The watch does not say whose run it is and can deliver it days
/// later, so the account signed in at delivery says nothing about it
/// (decisions § 3181). main.dart reports each sign-in via
/// [setLastKnownOwner], and the queue keeps when each one began.
///
/// **A route link that has to wait.** A run whose route is not on the server
/// yet lands without its link. It is not in `LocalRunStore`, so the link waits
/// here instead: the payload's file is replaced by one that holds only the
/// link, and [drain] makes it once the route is there (decisions § 3438).
class WatchIngestQueue {
  /// Fires after a watch run reaches the server, through [drain] or the
  /// direct save `WatchIngest` falls back to.
  final RunUploadSignal landed = RunUploadSignal();

  /// Whether a link to a route the server lacks can still be made later. Set by
  /// `RouteLinkKeeper`, which knows the routes on this phone; null keeps the
  /// link.
  static Future<bool> Function(String routeId)? routeCanLand;

  /// The runs being sent, and the route each one was left without.
  static final Map<String, String?> _sending = {};

  /// `ApiClient` landed [runId] without its link to [routeId].
  static void noteRouteLeftOff(String runId, String routeId) {
    if (_sending.containsKey(runId)) _sending[runId] = routeId;
  }

  /// Save [run], and return the route it was left without, if any.
  static Future<String?> send(ApiClient api, cm.Run run,
      {bool? isPublic}) async {
    _sending[run.id] = null;
    try {
      await api.saveRun(run, isPublic: isPublic);
      return _sending[run.id];
    } finally {
      _sending.remove(run.id);
    }
  }

  static const _uuid = Uuid();
  static const _linkKey = 'route_link';

  /// The payload's route when this phone had sent it to the watch, else null.
  /// Settled as the run arrives: a sign-out empties the list of what was sent,
  /// and the run may wait past one. Absent from a run with no route, and from
  /// files written before the key.
  static const _sentRouteKey = 'sent_route_id';
  static const _historyFilename = 'account_history.txt';

  /// What builds before the history kept: the last signed-in user alone.
  static const _legacyOwnerFilename = 'last_owner.txt';

  /// Suffix for an entry [drain] can never parse. Renaming takes it out of the
  /// `.json` glob every listing here uses, so it stops being retried on every
  /// sign-in and stops inflating [pendingCount] — but it is kept, not deleted,
  /// because the alternative is silently destroying a real run over what may
  /// be a decoder bug.
  static const _rejectedSuffix = '.rejected';

  /// How long a rejected entry is kept before the sweep drops it. Mirrors the
  /// bounded-retention rule the other local caches follow: a payload nothing
  /// can read is residue, and it carries GPS.
  static const _rejectedRetention = Duration(days: 30);

  late Directory _queueDir;

  /// Which account the phone had, oldest first.
  List<_AccountSpan> _history = [];

  /// Whether [_history] holds something the disk does not: a write that failed
  /// is made again by the next report, as nothing else would.
  bool _historyUnsaved = false;

  String? get _lastKnownOwner => _history.isEmpty ? null : _history.last.user;

  File get _historyFile => File('${_queueDir.path}/$_historyFilename');
  File get _legacyOwnerFile =>
      File('${_queueDir.path}/$_legacyOwnerFilename');

  Future<void> init() async {
    final appDir = await getApplicationDocumentsDirectory();
    _queueDir = Directory('${appDir.path}/watch_ingest_queue');
    if (!_queueDir.existsSync()) {
      _queueDir.createSync(recursive: true);
    }
    _sweepRejected();
    cm.sweepStoreScratchFiles(_queueDir,
        onError: (m) => debugPrint('WatchIngestQueue: $m'));
    // Read before anything can be enqueued, so a payload that arrives before
    // the auth-state listener fires still gets the right stamp.
    try {
      if (_historyFile.existsSync()) {
        _history = [
          for (final e in jsonDecode(await _historyFile.readAsString()) as List)
            _AccountSpan.fromJson(e as Map<String, dynamic>),
        ];
      } else if (_legacyOwnerFile.existsSync()) {
        final user = (await _legacyOwnerFile.readAsString()).trim();
        if (user.isNotEmpty) {
          _history = [_AccountSpan(_always, user)];
          _historyUnsaved = true;
        }
      }
    } catch (e) {
      debugPrint('WatchIngestQueue.init account history read failed: $e');
    }
  }

  /// Record that [userId] is signed in on this phone from now on. Called from
  /// main.dart's auth-state listener on every [signedIn] event, and at
  /// bootstrap when a cached session is restored. A sign-out is not reported:
  /// a run recorded after one is still the last account's.
  ///
  /// The first account ever seen has the phone from the beginning, since a run
  /// from before it can be nobody else's.
  ///
  /// Both call sites in `main.dart` fire this UNAWAITED — the bootstrap
  /// restore and the `signedIn` listener — so a sign-out followed by a sign-in
  /// puts a delete and an atomic write over one file in flight together. The
  /// delete then ran while the write's `.tmp` had not been renamed yet, found
  /// nothing to remove, and the rename put a stamp back that the store had
  /// been told to clear: the in-memory cache said signed-out while the next
  /// cold start hydrated a stale owner, and that owner is what decides which
  /// account a queued watch run adopts to. Serialised on the queue directory
  /// (§ 828); the in-memory half is already last-caller-wins because it is set
  /// before the first await.
  ///
  /// [enqueue] and [drain] stay off the chain deliberately. An enqueue's path
  /// is a fresh uuid nothing else names, and a drain awaits `api.saveRun` per
  /// file — putting a watch payload's write behind a stalled upload is the one
  /// thing this must not do.
  Future<void> setLastKnownOwner(String? userId) async {
    final user = userId == null || userId.isEmpty ? null : userId;
    _pullBackToNow();
    if (user != _lastKnownOwner) {
      _setHistory([
        ..._history,
        _AccountSpan(_history.isEmpty ? _always : DateTime.now().toUtc(), user),
      ]);
    }
    if (_historyUnsaved) await _writeHistory();
  }

  static final DateTime _always = DateTime.utc(1970);

  void _setHistory(List<_AccountSpan> history) {
    _history = history;
    _historyUnsaved = true;
  }

  /// A span that starts in the future was written while the clock ran fast.
  /// Left there it would give the runs until then to the account before.
  void _pullBackToNow() {
    final now = DateTime.now().toUtc();
    if (!_history.any((span) => span.from.isAfter(now))) return;
    _setHistory([
      for (final span in _history)
        span.from.isAfter(now) ? span.startingAt(now) : span,
    ]);
  }

  /// False when the disk does not hold the history as it is now.
  Future<bool> _writeHistory() async {
    await cm.serialiseStoreWrite(_queueDir.path, () async {
      final writing = _history;
      try {
        // Atomic like the envelope write: a file truncated by a kill reads as
        // no history, and the next account would adopt the last one's runs.
        await cm.writeStringAtomic(_historyFile,
            jsonEncode([for (final span in writing) span.toJson()]));
        if (_legacyOwnerFile.existsSync()) await _legacyOwnerFile.delete();
        if (identical(writing, _history)) _historyUnsaved = false;
      } catch (e) {
        debugPrint('WatchIngestQueue: account history write failed: $e');
      }
    });
    return !_historyUnsaved;
  }

  /// The account the phone had at [startedAt], or null before the first.
  _AccountSpan? _spanAt(DateTime startedAt) {
    for (final span in _history.reversed) {
      if (!span.from.isAfter(startedAt)) return span;
    }
    return null;
  }

  /// Whose run [payload] is, with [signedIn] on the phone now. `erased` when it
  /// was recorded for an account that has since been deleted.
  ({String? owner, bool erased}) _ownerOf(
      Map<String, dynamic> payload, String? signedIn) {
    try {
      return ownerAt(
          cm.parseIsoStrictRequired(payload['started_at'], 'started_at'),
          signedIn);
    } catch (_) {
      // It can never be uploaded. Kept for a look at what is wrong with it,
      // unless it may be a deleted account's.
      final fallback = signedIn ?? _lastKnownOwner;
      return (
        owner: fallback,
        erased: fallback == null && _history.any((span) => span.erased),
      );
    }
  }

  /// Whose run one started at [startedAt] is. Also asked about the finisher
  /// times the watch sends, which can wait for the app past a sign-out.
  ({String? owner, bool erased}) ownerAt(DateTime startedAt, String? signedIn) {
    _pullBackToNow();
    final fallback = signedIn ?? _lastKnownOwner;
    final span = _spanAt(startedAt);
    if (span == null) return (owner: fallback, erased: false);
    if (span.erased) return (owner: null, erased: true);
    // Someone is signed in whom the open span does not name: their sign-in was
    // never reported, so the span is out of date.
    if (identical(span, _history.last)) return (owner: fallback, erased: false);
    return (owner: span.user ?? fallback, erased: false);
  }

  /// Whether [userId], signed in now, may upload [payload] as their own.
  bool isRunOf(String userId, Map<String, dynamic> payload) {
    final whose = _ownerOf(payload, userId);
    return !whose.erased && whose.owner == userId;
  }

  @visibleForTesting
  String? get debugLastKnownOwner => _lastKnownOwner;

  /// Write a raw watch-run payload to the queue directory, wrapped
  /// with an owner stamp so [drain] can skip it under a different user
  /// (shared-device guard). The stamp is the account the phone had when the
  /// run started, else [owner], the user signed in now.
  ///
  /// Returns whether the payload is now on disk. The Apple Watch bridge
  /// lets go of its copy on `true`, so `true` must never be said of a
  /// write that did not land. The one exception is a deleted account's run,
  /// which is dropped so the watch forgets it too (decisions § 3177).
  Future<bool> enqueue(Map<String, dynamic> payload, {String? owner}) async {
    final route = payload['route_id'];
    final wasSent = route is String &&
        (await WatchSentRoutes.load()).contains(route.toLowerCase());
    final whose = _ownerOf(payload, owner);
    if (whose.erased) {
      debugPrint('WatchIngestQueue.enqueue: dropped a deleted account\'s run');
      return true;
    }
    final filename = '${_uuid.v4()}.json';
    final file = File('${_queueDir.path}/$filename');
    final envelope = <String, dynamic>{
      'intended_owner_user_id': ?whose.owner,
      // The list is the signed-in account's, so a no while nobody or somebody
      // else is signed in is not an answer: the upload asks again.
      if (route != null && (wasSent || owner != null && owner == whose.owner))
        _sentRouteKey: wasSent ? route.toLowerCase() : null,
      'payload': payload,
    };
    try {
      // Atomic, like every sibling store: a bare writeAsString truncates the
      // target first, so a process death mid-write leaves a truncated file
      // that drain can never parse.
      await cm.writeStringAtomic(
          file, jsonEncode(envelope, toEncodable: _nonFiniteAsNull));
      return true;
    } catch (e) {
      debugPrint('WatchIngestQueue.enqueue failed: $e');
      return false;
    }
  }

  /// `jsonEncode` refuses a non-finite double (decisions § 986), which made a
  /// NaN anywhere in a payload a write that could never land. Encoded as null
  /// it lands, and the decoder then refuses the entry on the parse side, where
  /// [drain] quarantines it rather than the run being lost.
  static Object? _nonFiniteAsNull(Object? value) {
    if (value is double && !value.isFinite) return null;
    throw JsonUnsupportedObjectError(value);
  }

  /// Replay queued runs via [api.saveRun]. Each file is deleted on
  /// success. A transient failure leaves the file on disk for the next
  /// trigger; a failure the same bytes will always hit — an unparseable
  /// entry, or a track the bucket refused as too large (decisions § 1009)
  /// — quarantines it instead, so no trigger retries it forever.
  ///
  /// One drain at a time. Every received run starts one, so they overlap
  /// with the sign-in and sync triggers; a call that lands mid-pass joins
  /// it and asks for one more pass, which picks up whatever it came for.
  ///
  /// Files whose `intended_owner_user_id` stamp names a DIFFERENT user
  /// from the one currently signed in are skipped (and left on disk
  /// for their rightful owner to drain when they sign back in).
  /// Untagged files (legacy / pre-stamp / queued before init wrote
  /// the sidecar) drain unconditionally, matching the pre-stamp
  /// "adopt to whoever signs in next" behaviour.
  Future<void> drain(ApiClient api) {
    final inFlight = _draining;
    if (inFlight != null) {
      _drainAgain = true;
      return inFlight;
    }
    final passes = _drainPasses(api);
    _draining = passes;
    return passes;
  }

  Future<void>? _draining;
  bool _drainAgain = false;

  Future<void> _drainPasses(ApiClient api) async {
    try {
      do {
        _drainAgain = false;
        await _drainOnce(api);
      } while (_drainAgain);
    } finally {
      _draining = null;
    }
  }

  Future<void> _drainOnce(ApiClient api) async {
    final currentUserId = api.userId;
    if (currentUserId == null) return;

    final files = _queueDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();

    for (final file in files) {
      if (api.userId != currentUserId) return;
      // Two failure classes, and they need opposite handling. A decode
      // failure is PERMANENT — the bytes will not improve, so retrying it on
      // every sign-in is a forever-loop that also reports a phantom queued run
      // — while a failed read or upload is TRANSIENT and must keep retrying.
      final List<int> bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (e) {
        debugPrint('WatchIngestQueue.drain read failed for ${file.path}: $e');
        continue;
      }
      final cm.Run run;
      final bool? isPublic;
      try {
        final raw = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        // Envelope-or-bare format detection. New format has a `payload`
        // key whose value is a Map; bare format is the payload itself
        // (which carries `id`/`started_at`/...). Legacy files from
        // before the envelope shipped land in the bare branch and
        // drain unconditionally (untagged → adoption rule).
        final link = raw[_linkKey] as Map<String, dynamic>?;
        final Map<String, dynamic> payload;
        final String? intendedOwner;
        if (raw['payload'] is Map) {
          intendedOwner = raw['intended_owner_user_id'] as String?;
          payload = Map<String, dynamic>.from(raw['payload'] as Map);
        } else {
          intendedOwner =
              link == null ? null : raw['intended_owner_user_id'] as String?;
          payload = raw;
        }
        if (intendedOwner != null && intendedOwner != currentUserId) {
          debugPrint(
            'WatchIngestQueue.drain: skipping ${file.path} — intended '
            'owner $intendedOwner does not match current user $currentUserId',
          );
          continue;
        }
        if (link != null) {
          if (api.userId != currentUserId) return;
          await _makeLink(api, file, link['run_id'] as String,
              link['route_id'] as String);
          continue;
        }
        run = runFromWatchPayload(
          payload,
          sentRouteIds: raw['payload'] is Map && raw.containsKey(_sentRouteKey)
              ? {?raw[_sentRouteKey] as String?}
              : await WatchSentRoutes.load(),
        );
        isPublic = isPublicFromWatchPayload(payload);
      } catch (e) {
        _reject(file, e);
        continue;
      }
      // The file was read since the check above, and saveRun writes to whoever
      // is signed in when it is called.
      if (api.userId != currentUserId) return;
      final String? leftOff;
      try {
        leftOff = await send(api, run, isPublic: isPublic);
      } on TrackTooLargeException catch (e) {
        _reject(file, e);
        continue;
      } catch (e) {
        debugPrint('WatchIngestQueue.drain upload failed for ${file.path}: $e');
        continue; // transient — left on disk for the next trigger
      }
      landed.fire();
      // When the link cannot be written the run stays as it is, to be sent
      // again.
      if (leftOff == null) {
        await _done(file);
      } else {
        await _writeLink(file, run.id, leftOff, currentUserId);
      }
    }
  }

  Future<void> _done(File file) async {
    try {
      await file.delete();
    } catch (e) {
      debugPrint('WatchIngestQueue: could not delete drained file: $e');
    }
  }

  /// Accounts erased since launch, whose link must not be written after their
  /// files were removed.
  final Set<String> _erasedOwners = {};

  /// Keep the link of [owner]'s run [runId] to [routeId] until the route is on
  /// the server. False when it is not on disk.
  Future<bool> keepRouteLink(String runId, String routeId, String owner) =>
      _writeLink(File('${_queueDir.path}/${_uuid.v4()}.json'), runId, routeId,
          owner);

  Future<bool> _writeLink(
      File file, String runId, String routeId, String owner) async {
    if (_erasedOwners.contains(owner)) {
      // The run's own file may carry no owner, and so have outlived them.
      if (file.existsSync()) await _done(file);
      return true;
    }
    try {
      await cm.writeStringAtomic(
          file,
          jsonEncode({
            'intended_owner_user_id': owner,
            _linkKey: {'run_id': runId, 'route_id': routeId},
          }));
    } catch (e) {
      debugPrint('WatchIngestQueue: route link of $runId not kept: $e');
      return false;
    }
    if (_erasedOwners.contains(owner)) await _done(file);
    return true;
  }

  /// Never throws: what could not be made now stays for the next drain.
  Future<void> _makeLink(
      ApiClient api, File file, String runId, String routeId) async {
    // Asked each time: the route can be given a new id while the link waits.
    final now = WatchSentRoutes.currentRouteId?.call(routeId) ?? routeId;
    Future<bool> waits() async => await routeCanLand?.call(now) ?? true;
    try {
      if (ApiClient.leavesOffRunRoute(now)) {
        if (!await waits()) await _done(file);
        return;
      }
      await api.linkRunToLandedRoute(runId, now);
      await _done(file);
      landed.fire();
    } catch (e) {
      debugPrint('WatchIngestQueue: route link of $runId not made: $e');
      try {
        if (ApiClient.isDeadRunRouteLink(e, now) && !await waits()) {
          await _done(file);
        }
      } catch (e) {
        debugPrint('WatchIngestQueue: could not tell whether $now waits: $e');
      }
    }
  }

  /// Remove every payload, waiting or rejected, stamped for [userId], whose
  /// account the server has confirmed deleted, and from here drop the runs of
  /// it that the watch has still to deliver. An entry with another stamp, none,
  /// or nothing readable stays. [confirmedAt] is when the server confirmed: a
  /// run started after it is not the account's, however late this is called.
  /// False when something could not be removed.
  Future<bool> eraseOwner(String userId, {DateTime? confirmedAt}) async {
    _erasedOwners.add(userId);
    // First, so a run arriving meanwhile is not stamped with the account.
    if (_history.any((span) => span.user == userId)) {
      final end = (confirmedAt ?? DateTime.now()).toUtc();
      _setHistory([
        for (final (i, span) in _history.indexed)
          if (span.user != userId)
            span
          else ...[
            _AccountSpan.erased(span.from),
            if (i + 1 == _history.length || _history[i + 1].from.isAfter(end))
              _AccountSpan(end.isAfter(span.from) ? end : span.from, null),
          ],
      ]);
    }
    var complete = !_historyUnsaved || await _writeHistory();
    for (final file in _queueDir.listSync().whereType<File>()) {
      if (!file.path.endsWith('.json') &&
          !file.path.endsWith(_rejectedSuffix)) {
        continue;
      }
      try {
        final Object? raw;
        try {
          raw = jsonDecode(await file.readAsString());
        } on FormatException {
          continue;
        }
        if (raw is! Map || raw['intended_owner_user_id'] != userId) continue;
        await file.delete();
      } on PathNotFoundException {
        continue;
      } catch (e) {
        debugPrint('Account erasure: watch run not removed: $e');
        complete = false;
      }
    }
    return complete;
  }

  /// Move an entry no retry can land out of the queue glob.
  void _reject(File file, Object error) {
    debugPrint('WatchIngestQueue.drain rejecting ${file.path}: $error');
    try {
      file.renameSync('${file.path}$_rejectedSuffix');
    } catch (e) {
      debugPrint('WatchIngestQueue: could not quarantine ${file.path}: $e');
    }
  }

  /// Drop rejected entries past [_rejectedRetention]. Best-effort, at init.
  void _sweepRejected() {
    final cutoff = DateTime.now().subtract(_rejectedRetention);
    try {
      for (final entity in _queueDir.listSync()) {
        if (entity is! File || !entity.path.endsWith(_rejectedSuffix)) continue;
        try {
          if (entity.statSync().modified.isAfter(cutoff)) continue;
          entity.deleteSync();
        } catch (e) {
          debugPrint('WatchIngestQueue: rejected sweep failed for '
              '${entity.path}: $e');
        }
      }
    } catch (e) {
      debugPrint('WatchIngestQueue: rejected sweep failed: $e');
    }
  }

  int get pendingCount {
    try {
      return _queueDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.json'))
          .length;
    } catch (_) {
      return 0;
    }
  }

  /// Entries [drain] could not parse and has quarantined. Test-visible so the
  /// retry-forever regression stays pinned.
  @visibleForTesting
  int get rejectedCount {
    try {
      return _queueDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith(_rejectedSuffix))
          .length;
    } catch (_) {
      return 0;
    }
  }
}

/// From when the phone had an account, until the next span begins. [user] is
/// null while it has none, and once the account is deleted, which [erased]
/// tells apart: no deleted account's id is kept.
@immutable
class _AccountSpan {
  const _AccountSpan(this.from, this.user) : erased = false;
  const _AccountSpan.erased(this.from)
      : user = null,
        erased = true;

  factory _AccountSpan.fromJson(Map<String, dynamic> json) {
    final from = cm.parseIsoStrictRequired(json['from'], 'from');
    return json['erased'] == true
        ? _AccountSpan.erased(from)
        : _AccountSpan(from, json['user'] as String?);
  }

  final DateTime from;
  final String? user;
  final bool erased;

  _AccountSpan startingAt(DateTime from) =>
      erased ? _AccountSpan.erased(from) : _AccountSpan(from, user);

  Map<String, dynamic> toJson() => {
        'from': from.toUtc().toIso8601String(),
        'user': ?user,
        if (erased) 'erased': true,
      };
}

/// Decode a raw watch-run payload (the JSON shape that lives in the
/// queue directory) into a [cm.Run]. Pure — exposed for tests so the
/// payload schema can be exercised without disk IO.
///
/// [sentRouteIds] is `WatchSentRoutes.load()`: the payload's `route_id`
/// becomes the run's route only when this phone put that route on the watch.
/// Any other id is dropped and the run lands without a link.
cm.Run runFromWatchPayload(
  Map<String, dynamic> raw, {
  Set<String> sentRouteIds = const {},
}) {
  final id = raw['id'] as String?;
  if (id == null || id.isEmpty) {
    // A blank id can never be uploaded — Postgres rejects it as a uuid — so it
    // has to fail on the PARSE side, where drain quarantines it. Left to the
    // upload branch it is classified transient and retried on every sign-in
    // for the life of the install, inflating pendingCount with a phantom run.
    throw const FormatException('watch payload has no id');
  }
  final startedAt = cm.parseIsoStrictRequired(raw['started_at'], 'started_at');
  final durationS = (raw['duration_s'] as num).toInt();
  final distanceM = (raw['distance_m'] as num).toDouble();
  final source = raw['source'] as String? ?? 'watch';
  final trackRaw = raw['track'];
  // Two senders, two shapes. The custom watch's BLE sync reshapes the blob
  // into a List of point maps (`sim_watch_sync.payloadFromBlob`); the Apple
  // Watch bridge forwards the raw JSON TEXT of the file the watch wrote
  // (`apps/mobile_ios/ios/Runner/WatchIngestBridge.swift` sets
  // `payload["track"] = str`). Both reach this one decoder, and understanding
  // only the List shape is why an Apple Watch run that arrived while the
  // runner was signed out used to be replayed with no track at all — the
  // signed-IN copy of this decode knew about the string and this one did not.
  // A malformed string throws rather than degrading to an empty track: drain
  // quarantines the entry, the same treatment a blank id gets above, because
  // silently landing a trackless run is the defect, not the fallback.
  final points = trackRaw is String ? jsonDecode(trackRaw) : trackRaw;
  final track = <cm.Waypoint>[];
  if (points is List) {
    for (final p in points) {
      if (p is Map) {
        track.add(cm.Waypoint(
          lat: (p['lat'] as num).toDouble(),
          lng: (p['lng'] as num).toDouble(),
          elevationMetres: (p['ele'] as num?)?.toDouble(),
          timestamp: cm.parseIsoStrictValue(p['ts']),
          // Per-point heart rate: both Apple Watch (HKLiveWorkoutBuilder)
          // and Wear OS (Health Services) ship a `bpm` field per
          // sample. `Waypoint.bpm` is `int?` so floor any decimal that
          // sneaks through and skip non-numeric values.
          bpm: (p['bpm'] as num?)?.toInt(),
          accuracyMetres: _finiteOrNull(p['accuracyMetres']),
          speedMps: _finiteOrNull(p['speedMps']),
          speedAccuracyMps: _finiteOrNull(p['speedAccuracyMps']),
          bearingDeg: _finiteOrNull(p['bearingDeg']),
          cumulativeDistanceMetres: _finiteOrNull(p['distM']),
          // A fix the wrist's estimator took past its 30 m track gate,
          // stored for the server's replay and skipped by every line reader.
          offTrack: p['offTrack'] == true,
          // The first fix of a segment after a pause or a source switch
          // (spec v1.8): the server replays each segment apart from it.
          segmentStart: p['segmentStart'] == true,
          // The wrist's own mock-location flag (issue #1455): kept so the
          // server refuses a catalogue effort timed over a spoofed fix.
          mocked: p['mocked'] == true,
        ));
      }
    }
  }

  final metadata = <String, dynamic>{};
  final avgBpm = raw['avg_bpm'];
  if (avgBpm is num) metadata[cm.MetadataKeys.avgBpm] = avgBpm.toDouble();
  // The share of the run the average above was taken over. Forwarded
  // verbatim like `avg_bpm` — every reader grades the range itself
  // (`hrCoveragePercent`, `_hrCoveragePercent`, the export's
  // `hrCoverageCell`), and the export deliberately keeps the raw value in
  // its `metadata` column, so a figure this build cannot interpret is
  // better stored and refused at render than dropped into the ambiguous
  // "no key" population `docs/backend/metadata.md` enumerates. Only
  // finiteness is required, and that is not fastidiousness: `metadata`
  // is JSON-encoded on the way to Postgres, so a non-finite double throws
  // and takes the whole run upload with it.
  final hrCoverage = raw['hr_coverage'];
  if (hrCoverage is num && hrCoverage.toDouble().isFinite) {
    metadata[cm.MetadataKeys.hrCoverage] = hrCoverage.toDouble();
  }
  // Steps taken during the run. Only a positive count is recorded: a sender
  // that measured nothing omits the key, and a zero forwarded onto the row
  // would claim the runner stood still rather than that no pedometer ran.
  final steps = raw['steps'];
  if (steps is num && steps.toInt() > 0) {
    metadata[cm.MetadataKeys.steps] = steps.toInt();
  }
  // The race this run was run in. Promoted to `runs.event_id` by
  // `runRowFromRun`, so it is a link on the row rather than a bag key by the
  // time it reaches Postgres — the run detail can then get back to the event
  // without joining through `event_results`, which only carries a finisher.
  // The wrist's forward filter, stamped so the server can tell a Wear OS /
  // watchOS run (whose track holds every fix that filter took, and which the
  // runs_enqueue_watch_distance_recompute trigger queues for the smoother)
  // from a custom-watch breadcrumb track, which carries no stamp.
  final estimator = raw['distance_estimator'];
  if (estimator is String && estimator.isNotEmpty) {
    metadata[cm.MetadataKeys.distanceEstimator] = estimator;
    // How many estimator segments the wrist stored. The server reads
    // `distance_step_over_chord_m` only when its replay of the uploaded
    // track finds as many, so a track that lost its `segmentStart` marks
    // keeps the run-total rule; dropping this key costs the same fallback.
    final segments = raw['distance_segments'];
    if (segments is num &&
        segments.isFinite &&
        segments >= 1 &&
        segments == segments.truncate()) {
      metadata[cm.MetadataKeys.distanceSegments] = segments.toInt();
    }
  }
  // The wrist stored every fix its estimator took, off-track ones flagged,
  // so the server replay of this track sees the watch's own input.
  if (raw['track_complete'] == true) {
    metadata[cm.MetadataKeys.trackComplete] = true;
  }
  final stepFilled = raw['distance_step_filled_m'];
  if (stepFilled is num && stepFilled.toDouble().isFinite && stepFilled > 0) {
    metadata[cm.MetadataKeys.distanceStepFilledM] = stepFilled.toDouble();
    // What of those metres the gaps' chords would not have credited, which
    // the server's stepless replay needs to credit the gaps as the wrist did.
    // Meaningless without the step-filled figure, so forwarded only beside it.
    final overChord = raw['distance_step_over_chord_m'];
    if (overChord is num && overChord.toDouble().isFinite && overChord >= 0) {
      metadata[cm.MetadataKeys.distanceStepOverChordM] = overChord.toDouble();
    }
  }
  final eventId = raw['event_id'];
  if (eventId is String && eventId.isNotEmpty) {
    metadata[cm.MetadataKeys.eventId] = eventId;
  }
  final activity = raw['activity_type'];
  if (activity is String) metadata[cm.MetadataKeys.activityType] = activity;
  final lastModified = raw['last_modified_at'];
  if (lastModified is String) {
    metadata[cm.MetadataKeys.lastModifiedAt] = lastModified;
  }
  // A watch run recovered from its last mid-run checkpoint after a reset
  // carries `finished: false` (the run_store header's FLAG_FINISHED is clear).
  // Its footer totals are its totals-so-far, so without this stamp it lands in
  // the runner's history looking like a complete run — a reboot at mile 60
  // silently presents 60 miles as the whole day. Only the explicit false is
  // recorded: a sender that says nothing (every WCSession / Wear OS bridge)
  // only ever produces finished runs, and stamping every one of them `false`
  // would put a meaningless key on every watch row.
  if (raw['finished'] == false) {
    metadata[cm.MetadataKeys.recoveredUnfinished] = true;
  }
  // Lap splits: registered shape per `docs/backend/metadata.md` § laps —
  // `[{ index, start_offset_s, distance_m, duration_s }]`. Forward
  // verbatim so a watch sender that follows the registry survives a
  // round-trip through the queue without losing the user's mid-run
  // lap markers.
  final laps = raw['laps'];
  if (laps is List) {
    metadata[cm.MetadataKeys.laps] = List<Map<String, dynamic>>.from(
      laps.whereType<Map>().map((e) => Map<String, dynamic>.from(e)),
    );
  }
  // The custom watch's planned-vs-actual workout trail (run-store v4,
  // decisions §356): registered shape per `docs/backend/metadata.md`
  // § watch_workout. Forwarded whole — the section only exists when the
  // decoder found it attributable (a summary with the pushed WKT1 frame's
  // CRC), and the join to a plan_workout_id stays a phone-side concern for
  // when the workout-push surface lands.
  final workout = raw['workout'];
  if (workout is Map) {
    metadata[cm.MetadataKeys.watchWorkout] = Map<String, dynamic>.from(workout);
  }
  // The planned-vs-actual review of an Apple Watch run started from today's
  // workout, the shape the phone's own runner writes. The three keys travel
  // as a group or not at all (with `plan_workout_date` when the watch sent
  // one): `plan_workout_id` links the run to the plan
  // workout in the database matcher (decisions § 2079), and a link with no
  // review, or a review naming no workout, would render half a workout
  // section. A malformed group is dropped, never the run.
  final review = _workoutReviewFromWatch(raw);
  if (review != null) metadata.addAll(review);

  return cm.Run(
    id: id,
    startedAt: startedAt,
    duration: Duration(seconds: durationS),
    distanceMetres: distanceM,
    track: track,
    source: parseRunSource(source),
    routeId: WatchSentRoutes.accepted(raw['route_id'], sentRouteIds),
    metadata: metadata.isEmpty ? null : metadata,
  );
}

/// The visibility a watch run is saved with: `true` only when the wrist
/// stamped `is_public: true` — the runner's `privacy_default` of `public`,
/// snapshotted when the run stopped. Everything else is null, which leaves the
/// column to its default (private), and never `false`: `saveRun` upserts and
/// strips nulls, so a `false` on a re-delivered run would un-publish one the
/// runner has since shared, where a null cannot change it. The same idiom
/// `run_screen` saves the phone's own runs with.
bool? isPublicFromWatchPayload(Map<String, dynamic> raw) =>
    raw['is_public'] == true ? true : null;

/// Parse a run-source enum by name with [cm.RunSource.watch] as the
/// default. Used for the watch-payload `source` field.
cm.RunSource parseRunSource(String raw) {
  for (final s in cm.RunSource.values) {
    if (s.name == raw) return s;
  }
  return cm.RunSource.watch;
}

Map<String, dynamic>? _workoutReviewFromWatch(Map<String, dynamic> raw) {
  final id = raw['plan_workout_id'];
  final adherence = raw['workout_adherence'];
  final steps = raw['workout_step_results'];
  if (id is! String || id.isEmpty) return null;
  if (adherence is! String ||
      !const {'completed', 'partial', 'abandoned'}.contains(adherence)) {
    return null;
  }
  if (steps is! List || steps.any((e) => e is! Map)) return null;
  final date = raw['plan_workout_date'];
  return <String, dynamic>{
    cm.MetadataKeys.planWorkoutId: id,
    // The date the workout carried on the watch, so the server refuses the
    // link when the workout has moved since (decisions § 3112). Forwarded only
    // as a calendar date; anything else is dropped, never the run.
    if (date is String && parseIsoDate(date) != null) cm.MetadataKeys.planWorkoutDate: date,
    cm.MetadataKeys.workoutAdherence: adherence,
    cm.MetadataKeys.workoutStepResults: [
      for (final e in steps) Map<String, dynamic>.from(e as Map),
    ],
  };
}

double? _finiteOrNull(Object? v) =>
    v is num && v.toDouble().isFinite ? v.toDouble() : null;
