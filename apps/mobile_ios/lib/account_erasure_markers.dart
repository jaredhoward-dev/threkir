import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'local_food_store.dart';
import 'local_gear_store.dart';
import 'local_gym_store.dart';
import 'offline_store_wipe.dart';
import 'offline_sync_store.dart';

/// Which deleted accounts this phone still has to forget: one empty file per
/// account, named by its user id and holding nothing else. Written once the
/// server has confirmed the deletion, removed when everything of the account's
/// is gone, so an erasure the app was killed in is finished at the next start
/// (decisions § 3177).
///
/// Files, not a preference, because the background task runs in an isolate
/// with its own cached copy of the preferences and has to see a marker written
/// after it started.
///
/// The marker's own write time is when the deletion was confirmed. Some
/// folders carry no owner (gym, food, the run in progress), and sign-out has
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
      return markers;
    } catch (e) {
      debugPrint('Account erasure: not checked at launch: $e');
      return null;
    }
  }

  Directory get _dir => Directory('${documents.path}/account_erasure');

  File _file(String userId) =>
      File('${_dir.path}/${Uri.encodeComponent(userId)}');

  void write(String userId) {
    _dir.createSync(recursive: true);
    _file(userId).createSync();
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
  /// next start ask (decisions § 3186).
  void writeUnconfirmed(String userId) {
    _unconfirmedDir.createSync(recursive: true);
    _unconfirmedFile(userId).writeAsStringSync('');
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

  /// Now, for an account whose marker could not be written.
  DateTime confirmedAt(String userId) {
    final file = _file(userId);
    return file.existsSync() ? file.lastModifiedSync() : DateTime.now();
  }

  /// Delete what was last written no later than [confirmedAt] in the places
  /// that carry no owner. False when a file could not be removed.
  bool sweepDeviceWide(DateTime confirmedAt) {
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
      ?temp,
      // Where the share plugin keeps its copy until the next share.
      if (temp case final temp?) Directory('${temp.path}/share_plus'),
    ]) {
      try {
        if (dir.existsSync()) files.addAll(dir.listSync().whereType<File>());
      } catch (e) {
        debugPrint('Account erasure: ${dir.path} not listed: $e');
        complete = false;
      }
    }
    files.addAll([
      File('${documents.path}/runs/in_progress.json'),
      File('${documents.path}/runs/in_progress_route.json'),
    ]);
    for (final file in files) {
      try {
        if (!file.existsSync() ||
            file.lastModifiedSync().isAfter(confirmedAt)) {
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
