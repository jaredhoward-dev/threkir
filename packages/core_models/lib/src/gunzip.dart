import 'dart:io' show gzip;
import 'dart:typed_data';

/// The most one packed file may unpack to. The same figure as web's
/// `MAX_MEMBER_BYTES` (`core/unpack_limit.ts`), where it is explained.
const int kMaxUnpackedBytes = 320 * 1024 * 1024;

/// A file that unpacks past the limit. Not a [FormatException]: the file is
/// whole for all this device can tell, and one taken for corrupt may be
/// written over.
class UnpackedTooLarge implements Exception {
  const UnpackedTooLarge(this.maxBytes);

  final int maxBytes;

  @override
  String toString() =>
      'File too large: it unpacks to more than ${maxBytes ~/ (1024 * 1024)} MB';
}

/// Holds what is inflated into it, and throws [UnpackedTooLarge] rather than
/// more than [maxBytes].
class CappedByteSink implements Sink<List<int>> {
  CappedByteSink(this.maxBytes);

  final int maxBytes;
  final _held = BytesBuilder(copy: false);

  Uint8List takeBytes() => _held.takeBytes();

  @override
  void add(List<int> chunk) {
    if (_held.length + chunk.length > maxBytes) throw UnpackedTooLarge(maxBytes);
    _held.add(chunk);
  }

  @override
  void close() {}
}

/// `gzip.decode`, stopped at [maxBytes]. As that does, it gives back what it
/// has of a stream cut short.
Uint8List gunzip(List<int> packed, {int maxBytes = kMaxUnpackedBytes}) {
  final sink = CappedByteSink(maxBytes);
  gzip.decoder.startChunkedConversion(sink)
    ..add(packed)
    ..close();
  return sink.takeBytes();
}
