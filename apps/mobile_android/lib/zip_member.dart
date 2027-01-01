import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibDecoder;
import 'package:core_models/core_models.dart'
    show CappedByteSink, UnpackedTooLarge, gunzip, kMaxUnpackedBytes;

import 'import_refusal.dart';

/// The most one zip member, or one gzipped track, may unpack to. The same
/// figures as web's `MAX_MEMBER_BYTES` (`core/zip_archive.ts`) and
/// `BACKUP_ZIP_LIMITS` (`backup_reader.ts`), where they are explained.
const kMaxZipMemberBytes = kMaxUnpackedBytes;
const kMaxBackupMemberBytes = 512 * 1024 * 1024;

/// A member that unpacks past the limit. The message says "too large", which
/// is how `classifyImportFailure` files it.
class ZipMemberTooLarge extends ImportRefused {
  ZipMemberTooLarge(int maxBytes)
      : super(ImportRefusalKind.fileTooLarge,
            'File too large: it unpacks to more than ${maxBytes ~/ (1024 * 1024)} MB');
}

/// The members of the zip in [input], with nothing unpacked.
///
/// `ZipDecoder` inflates a member marked as a symbolic link whole while it
/// lists the archive, to read where the link points, so a small zip could
/// unpack to any size before [readZipMember] is asked for anything. This lists
/// the same directory and leaves the links out: nothing imported here is one.
Archive openZipArchive(InputStream input) {
  final archive = Archive();
  for (final header in (ZipDirectory()..read(input)).fileHeaders) {
    final file = header.file!;
    final name = file.filename;
    if (_isSymbolicLink(header) || archive.find(name) != null) continue;
    archive.add(name.endsWith('/') || name.endsWith(r'\')
        ? ArchiveFile.directory(name)
        : ArchiveFile.file(name, file.uncompressedSize, file));
  }
  return archive;
}

/// A Unix file type of "link", which means that only in a zip made on Unix.
bool _isSymbolicLink(ZipFileHeader header) =>
    header.versionMadeBy >> 8 == 3 &&
    (header.externalFileAttributes >> 16) & 0xf000 == 0xa000;

/// The unpacked bytes of [file], or null when the archive holds none.
///
/// `ArchiveFile.readBytes` inflates a member whole, and the library's own
/// stream decoder keeps every piece until the end, so a small zip could unpack
/// to more than the phone has. This inflates the packed bytes itself and stops
/// at [maxBytes], whatever size the zip declares.
Uint8List? readZipMember(ArchiveFile file,
    {int maxBytes = kMaxZipMemberBytes}) {
  final raw = file.rawContent;
  if (raw == null) return null;
  if (file.size > maxBytes) throw ZipMemberTooLarge(maxBytes);
  final packed = raw.getStream(decompress: false);
  final start = packed.position;
  try {
    switch (raw is ZipFile ? raw.compressionMethod : CompressionType.none) {
      case CompressionType.none:
        if (packed.length > maxBytes) throw ZipMemberTooLarge(maxBytes);
        return packed.toUint8List();
      case CompressionType.deflate:
        final sink = CappedByteSink(maxBytes);
        final inflate =
            ZLibCodec(raw: true).decoder.startChunkedConversion(sink);
        while (!packed.isEOS) {
          final n = math.min(1 << 16, packed.length);
          inflate.add(packed.readBytes(n).toUint8List());
        }
        inflate.close();
        return sink.takeBytes();
      case CompressionType.bzip2:
        final out = _CappedOutput(maxBytes);
        BZip2Decoder().decodeStream(packed, out);
        return out.getBytes();
    }
  } on UnpackedTooLarge {
    throw ZipMemberTooLarge(maxBytes);
  } finally {
    packed.setPosition(start);
  }
}

/// `gunzip`, with a track too large to open told as an importer tells it.
Uint8List gunzipCapped(List<int> packed, {int maxBytes = kMaxZipMemberBytes}) {
  try {
    return gunzip(packed, maxBytes: maxBytes);
  } on UnpackedTooLarge {
    throw ZipMemberTooLarge(maxBytes);
  }
}

class _CappedOutput extends OutputMemoryStream {
  _CappedOutput(this._maxBytes);

  final int _maxBytes;

  void _admit(int n) {
    if (length + n > _maxBytes) throw ZipMemberTooLarge(_maxBytes);
  }

  @override
  void writeByte(int value) {
    _admit(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _admit(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }
}
