import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibDecoder;

import 'import_refusal.dart';

/// The most one zip member, or one gzipped track, may unpack to. The same
/// figures as web's `MAX_MEMBER_BYTES` (`core/zip_archive.ts`) and
/// `BACKUP_ZIP_LIMITS` (`backup_reader.ts`), where they are explained.
const kMaxZipMemberBytes = 320 * 1024 * 1024;
const kMaxBackupMemberBytes = 512 * 1024 * 1024;

/// A member that unpacks past the limit. The message says "too large", which
/// is how `classifyImportFailure` files it.
class ZipMemberTooLarge extends ImportRefused {
  ZipMemberTooLarge(int maxBytes)
      : super(ImportRefusalKind.fileTooLarge,
            'File too large: it unpacks to more than ${maxBytes ~/ (1024 * 1024)} MB');
}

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
        final sink = _CappedSink(maxBytes);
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
  } finally {
    packed.setPosition(start);
  }
}

/// `gzip.decode`, stopped at [maxBytes]. As that does, it gives back what it
/// has of a stream cut short.
Uint8List gunzipCapped(List<int> packed, {int maxBytes = kMaxZipMemberBytes}) {
  final sink = _CappedSink(maxBytes);
  gzip.decoder.startChunkedConversion(sink)
    ..add(packed)
    ..close();
  return sink.takeBytes();
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this._maxBytes);

  final int _maxBytes;
  final _held = BytesBuilder(copy: false);

  Uint8List takeBytes() => _held.takeBytes();

  @override
  void add(List<int> chunk) {
    if (_held.length + chunk.length > _maxBytes) {
      throw ZipMemberTooLarge(_maxBytes);
    }
    _held.add(chunk);
  }

  @override
  void close() {}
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
