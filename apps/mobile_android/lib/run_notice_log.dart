import 'dart:io';

import 'row_file.dart';

/// What a sync did with a run that the runner has not been told yet.
enum RunNotice {
  /// It is back: Recently deleted could not take it as they were promised.
  back,

  /// It is back: the account will not delete it, because it is still being
  /// recorded or its fundraiser has donations.
  inUse,

  /// It was not added to the account, because it is in Recently deleted.
  leftOut,

  /// The same for a run of a Strava archive, which the import's card says while
  /// it is up.
  leftOutOfStrava,
}

/// Notices waiting on disk for the app to be open (decisions § 3402). The
/// background task writes them and another isolate reads them, so each is one
/// empty file whose name is the record, as in `RunDeleteLog`: nothing to read,
/// change and write back.
class RunNoticeLog {
  RunNoticeLog(this.dir);

  final Directory dir;

  void add(RunNotice notice, Iterable<String> ids, String owner) {
    for (final id in ids.where(isRowId)) {
      dir.createSync(recursive: true);
      File('${dir.path}/${notice.name}~$id~$owner').createSync();
    }
  }

  Set<String> read(RunNotice notice, String owner) => {
        for (final (name, id, of) in _records())
          if (name == notice.name && of == owner) id,
      };

  void remove(RunNotice notice, Iterable<String> ids, String owner) {
    for (final id in ids.where(isRowId)) {
      final file = File('${dir.path}/${notice.name}~$id~$owner');
      if (file.existsSync()) file.deleteSync();
    }
  }

  void removeOwner(String owner) {
    for (final (name, id, of) in _records()) {
      if (of == owner) File('${dir.path}/$name~$id~$of').deleteSync();
    }
  }

  List<(String, String, String)> _records() => [
        if (dir.existsSync())
          for (final f in dir.listSync().whereType<File>())
            if (f.uri.pathSegments.last.split('~') case [
                  final name,
                  final id,
                  final owner
                ])
              (name, id, owner),
      ];
}
