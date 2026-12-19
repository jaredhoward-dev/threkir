import 'dart:io';

import 'package:flutter/foundation.dart';

import 'backup.dart';
import 'loggable_message.dart';

/// The full backup being made on this phone.
///
/// It belongs to the app and not to the Account screen: a deep history takes
/// minutes to collect, and the file used to be thrown away if the runner left
/// the screen while it was being made. The screen shows what this says, and a
/// finished file waits here until it is saved, replaced, or the account
/// changes.
class FullBackupJob extends ChangeNotifier {
  FullBackupJob();

  static final FullBackupJob instance = FullBackupJob();

  bool _running = false;
  int _generation = 0;
  BackupProgress? _progress;
  BackupOutcome? _ready;
  Object? _error;

  bool get running => _running;
  BackupProgress? get progress => _progress;

  /// The finished archive, until it is replaced or cleared.
  BackupOutcome? get ready => _ready;

  /// Why the last one was not made, or null.
  Object? get error => _error;

  /// Run [build] unless one is already running. Returns the finished archive,
  /// or null when it failed, was already running, or was [clear]ed meanwhile.
  Future<BackupOutcome?> start(
    Future<BackupOutcome> Function(void Function(BackupProgress) onProgress)
        build,
  ) async {
    if (_running) return null;
    final generation = ++_generation;
    _running = true;
    _progress = null;
    _ready = null;
    _error = null;
    notifyListeners();
    try {
      final outcome = await build((p) {
        if (generation != _generation) return;
        _progress = p;
        notifyListeners();
      });
      if (generation != _generation) {
        _delete(outcome.file);
        return null;
      }
      _ready = outcome;
      return outcome;
    } catch (e) {
      debugPrint('full backup failed: ${loggableMessage('$e')}');
      if (generation == _generation) _error = e;
      return null;
    } finally {
      if (generation == _generation) {
        _running = false;
        _progress = null;
        notifyListeners();
      }
    }
  }

  /// Forget the backup. The file holds one account's whole history, so a
  /// change of account must not leave it for the next one to share.
  void clear() {
    _generation++;
    final file = _ready?.file;
    _running = false;
    _progress = null;
    _ready = null;
    _error = null;
    if (file != null) _delete(file);
    notifyListeners();
  }

  static void _delete(File file) {
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (e) {
      debugPrint('full backup file not deleted: ${loggableMessage('$e')}');
    }
  }
}
