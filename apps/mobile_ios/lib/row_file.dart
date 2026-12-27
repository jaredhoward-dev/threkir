import 'dart:io';

/// Whether [id] can name a file or folder without naming another one. A row's
/// id can come from a file somebody else made, and `../runs/r1` would reach a
/// different store's rows (decisions § 3421). Every store that names files by
/// id goes through here.
bool isRowId(String id) =>
    id.isNotEmpty &&
    id != '.' &&
    id != '..' &&
    !id.contains('/') &&
    !id.contains(r'\') &&
    !id.codeUnits.any((c) => c < 0x20 || c == 0x7f);

/// [id] was refused: it is not a plain file name, or it is one the store keeps
/// for itself.
class UnusableRowId implements Exception {
  const UnusableRowId();

  @override
  String toString() => 'UnusableRowId';
}

/// The JSON files of one folder of rows. [taken] are the names in it that are
/// not rows, such as `index.json`.
class RowFiles {
  const RowFiles(this.dir, {this.taken = const {}});

  final Directory dir;
  final Set<String> taken;

  /// Whether [id]'s row can have a file here.
  bool names(String id) =>
      isRowId(id) && !taken.contains('$id.json'.toLowerCase());

  /// Throws [UnusableRowId].
  File of(String id) => names(id)
      ? File('${dir.path}/$id.json')
      : throw const UnusableRowId();

  /// [of], or null when there is no such file or can be none.
  File? existing(String id) {
    if (!names(id)) return null;
    final file = of(id);
    return file.existsSync() ? file : null;
  }
}
