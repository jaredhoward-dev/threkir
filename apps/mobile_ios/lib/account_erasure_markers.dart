import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'gym_discards_owed.dart';
import 'local_food_store.dart';
import 'local_gear_store.dart';
import 'local_gym_store.dart';
import 'local_run_store.dart' 
    show checkpointOwner, setAsideIn;
import 'offline_store_wipe.dart';
import 'offline_sync_store.dart';

/// Which deleted accounts this phone still has to forget: one empty file per
/// account, named by its user id and holding at most how its session ended.
/// Written once the
/// server has confirmed the deletion, removed when everything of the account's
/// is gone, so an erasure the app was killed in is finished at the next start
/// (decisions § 3177).
///
/// Files, not a preference, because the background task runs in an isolate
/// with its own cached copy of the preferences and has to see a marker written
/// after it started.
///
/// The marker's own write time is when the deletion was confirmed. Some
/// folders carry no owner (gym, food), and sign-out has
/// always emptied them outright; a file last written before that time is what
/// it should have removed, and a newer one is somebody's work since.
class AccountErasureMarkers {
  AccountErasureMarkers(this.documents, {this.temp});

  final Directory documents;

  /// The app's own temporary folder, where backups and exports are built
  /// before they are shared.
  final Directory? temp;

  static Future<AccountErasureMarkers> open() async {
    final documents = await getApplicationDocumentsDirectory();
    Directory? temp;
    try {
      temp = await getTemporaryDirectory();
    } catch (e) {
      debugPrint('Account erasure: no temporary folder: $e');
    }
    return AccountErasureMarkers(documents, temp: temp);
  }

  /// [open], plus [sweepDeviceWide] for an erasure that was cut short. Call
  /// before any store loads. Null when the folders cannot be resolved.
  static Future<AccountErasureMarkers?> sweepAtLaunch() async {
    try {
      final markers = await open();
      for (final userId in markers.pending) {
        markers.sweepDeviceWide(markers.confirmedAt(userId));
      }
      if (markers.signOutUnfinished case final cut?) {
        await GymDiscardsOwed.rememberDeletes(
          Directory('${markers.documents.path}/${LocalGymStore().storeSubdir}'),
          owner: cut.userId,
          writtenBy: cut.at,
        ).timeout(kGymDeletesNotedWithin, onTimeout: () {});
        markers.sweepDeviceWide(cut.at, importsToo: false);
      }
      return markers;
    } catch (e) {
      debugPrint('Account erasure: not checked at launch: $e');
      return null;
    }
  }

  Directory get _dir => Directory('${documents.path}/account_erasure');

  File _file(String userId) =>
      File('${_dir.path}/${Uri.encodeComponent(userId)}');

  /// [endedBy] is for a deletion proven only after the account's session had
  /// ended: what was written after that time is somebody else's, or nobody's.
  void write(String userId, {DateTime? endedBy}) {
    _dir.createSync(recursive: true);
    final file = _file(userId);
    if (endedBy == null) {
      file.createSync();
      return;
    }
    // Renamed into place: with today's time on it, the marker would sweep
    // what somebody else has written since.
    final part = File('${documents.path}/account_erasure.part')
      ..writeAsStringSync(_sessionEnded, flush: true)
      ..setLastModifiedSync(endedBy);
    part.renameSync(file.path);
  }

  static const _sessionEnded = 'session-ended';

  /// Whether the account had already been signed out, and its settings with
  /// it, when its deletion was proven.
  bool sessionHadEnded(String userId) {
    final file = _file(userId);
    return file.existsSync() && file.readAsStringSync() == _sessionEnded;
  }

  void clear(String userId) {
    final file = _file(userId);
    if (file.existsSync()) file.deleteSync();
  }

  Directory get _unconfirmedDir =>
      Directory('${documents.path}/account_erasure_unconfirmed');

  File _unconfirmedFile(String userId) =>
      File('${_unconfirmedDir.path}/${Uri.encodeComponent(userId)}');

  /// The deletion of [userId] is about to be asked for and may already have
  /// happened when no answer comes. Erases nothing by itself: it only has the
  /// next start ask (decisions § 3186). [ticket] is what it can ask with once
  /// the session has ended (§ 3421); without one, an earlier ticket is kept.
  void writeUnconfirmed(String userId, {String? ticket}) {
    _unconfirmedDir.createSync(recursive: true);
    final kept = ticket ?? ticketFor(userId) ?? '';
    _unconfirmedFile(userId).writeAsStringSync(kept, flush: true);
  }

  String? ticketFor(String userId) {
    final file = _unconfirmedFile(userId);
    if (!file.existsSync()) return null;
    final ticket = file.readAsStringSync().trim();
    return ticket.isEmpty ? null : ticket;
  }

  DateTime askedAt(String userId) =>
      _unconfirmedFile(userId).lastModifiedSync();

  void clearUnconfirmed(String userId) {
    final file = _unconfirmedFile(userId);
    if (file.existsSync()) file.deleteSync();
  }

  List<String> get unconfirmed => _named(_unconfirmedDir);

  List<String> get pending => _named(_dir);

  List<String> _named(Directory dir) {
    try {
      if (!dir.existsSync()) return const [];
      return [
        for (final f in dir.listSync().whereType<File>())
          Uri.decodeComponent(f.uri.pathSegments.last),
      ];
    } catch (e) {
      debugPrint('Account erasure: markers not read: $e');
      return const [];
    }
  }

  bool get any => pending.isNotEmpty;

  File get _signOutFile => File('${documents.path}/sign_out_unfinished');

  /// [userId] has just been signed out and what the phone keeps of it is about
  /// to be emptied. Written before the first of it, so a kill part way is
  /// finished at the next start (decisions § 3421).
  void noteSignOut(String? userId) {
    try {
      _signOutFile.writeAsStringSync(userId ?? '', flush: true);
    } catch (e) {
      debugPrint('Sign-out: not noted: $e');
    }
  }

  void clearSignOut() {
    try {
      if (_signOutFile.existsSync()) _signOutFile.deleteSync();
    } catch (e) {
      debugPrint('Sign-out: note not cleared: $e');
    }
  }

  /// The sign-out the app was closed in, and when it happened.
  ({String? userId, DateTime at})? get signOutUnfinished {
    try {
      if (!_signOutFile.existsSync()) return null;
      final userId = _signOutFile.readAsStringSync();
      return (
        userId: userId.isEmpty ? null : userId,
        at: _signOutFile.lastModifiedSync(),
      );
    } catch (e) {
      debugPrint('Sign-out: note not read: $e');
      return null;
    }
  }

  /// What was built to be shared and stays in the temporary folder: run and
  /// route images, GPX, FIT and CSV files, an export. Leaves an archive an
  /// import is still reading.
  bool sweepShared(DateTime writtenBy) {
    try {
      return _sweep(_sharedFiles(), writtenBy);
    } catch (e) {
      debugPrint('Shared files not listed: $e');
      return false;
    }
  }

  List<File> _sharedFiles() {
    final temp = this.temp;
    if (temp == null) return const [];
    return [
      for (final f in _filesIn(temp))
        if (_isShared(f.uri.pathSegments.last)) f,
      ..._filesIn(Directory('${temp.path}/share_plus')),
    ];
  }

  static const _sharedExtensions = {
    'csv', 'fit', 'gpx', 'jpg', 'kml', 'pdf', 'png', 'tcx', //
  };

  static bool _isShared(String name) {
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    return _sharedExtensions.contains(extension) ||
        (extension == 'zip' && name.startsWith('threkir-'));
  }

  List<File> _filesIn(Directory dir) =>
      dir.existsSync() ? dir.listSync().whereType<File>().toList() : const [];

  /// Now, for an account whose marker could not be written.
  DateTime confirmedAt(String userId) {
    final file = _file(userId);
    return file.existsSync() ? file.lastModifiedSync() : DateTime.now();
  }

  /// Delete what was last written no later than [confirmedAt] in the places
  /// that carry no owner. False when a file could not be removed.
  /// [importsToo] false leaves the archive of an import and a run in progress:
  /// signing out does not end those, deleting the account does.
  bool sweepDeviceWide(DateTime confirmedAt, {bool importsToo = true}) {
    final folders = [
      for (final store in <OfflineSyncStore>[
        LocalGearStore(),
        LocalGymStore(),
        LocalFoodStore(),
        ...buildScreenOwnedOfflineStores(),
      ])
        store.storeSubdir,
      'gym_compose_draft',
    ];
    final files = <File>[];
    var complete = true;
    for (final dir in [
      for (final name in folders) Directory('${documents.path}/$name'),
      // Its own files only: the folders under it are caches.
      if (importsToo) ?temp,
      // Where the share plugin keeps its copy until the next share.
      if (temp case final temp?) Directory('${temp.path}/share_plus'),
    ]) {
      try {
        files.addAll(_filesIn(dir));
      } catch (e) {
        debugPrint('Account erasure: ${dir.path} not listed: $e');
        complete = false;
      }
    }
    // Signing out keeps a run in progress for its account.
    if (importsToo) {
      final checkpoint = File('${documents.path}/runs/in_progress.json');
      try {
        // One that names its account goes with that account's runs, which
        // also leaves word that there was one, or stays if it is another's.
        if (!checkpoint.existsSync() || checkpointOwner(checkpoint) == null) {
          files.addAll([
            checkpoint,
            File('${documents.path}/runs/in_progress_route.json'),
          ]);
        }
        files.addAll(setAsideIn(Directory('${documents.path}/runs'))
            .where((f) => checkpointOwner(f) == null));
      } catch (e) {
        debugPrint('Account erasure: checkpoint not read: $e');
        complete = false;
      }
    }
    if (!importsToo) complete = sweepShared(confirmedAt) && complete;
    return _sweep(files, confirmedAt) && complete;
  }

  bool _sweep(List<File> files, DateTime writtenBy) {
    var complete = true;
    for (final file in files) {
      try {
        if (!file.existsSync() ||
            file.lastModifiedSync().isAfter(writtenBy)) {
          continue;
        }
        file.deleteSync();
      } on PathNotFoundException {
        continue;
      } catch (e) {
        debugPrint('Account erasure: ${file.path} not removed: $e');
        complete = false;
      }
    }
    return complete;
  }
}
