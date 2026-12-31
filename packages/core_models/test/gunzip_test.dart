import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:core_models/core_models.dart';
import 'package:test/test.dart';

void main() {
  test('stops past the limit, and says it is too large rather than corrupt',
      () {
    final packed = gzip.encode(Uint8List(200001));
    expect(
        () => gunzip(packed, maxBytes: 200000),
        throwsA(isA<UnpackedTooLarge>()
            .having((e) => e, 'type', isNot(isA<FormatException>()))
            .having((e) => '$e', 'text', contains('too large'))));
    expect(gunzip(packed, maxBytes: 200001), hasLength(200001));
  });

  test('gives back what gzip.decode does, whole, joined or cut short', () {
    final one = gzip.encode(utf8.encode('one' * 1000));
    for (final packed in [
      one,
      [...one, ...gzip.encode(utf8.encode('two'))],
      one.sublist(0, one.length - 4),
    ]) {
      expect(gunzip(packed), gzip.decode(packed));
    }
    expect(() => gunzip([1, 2, 3, 4]), throwsFormatException);
  });

  test('a heart rate cannot be taken out of a track past the limit', () {
    final bytes = Uint8List.fromList(
        gzip.encode(utf8.encode('[{"bpm":1,"note":"${'x' * 50000}"}]')));
    expect(() => trackBytesWithoutBpm(bytes, maxBytes: 50000),
        throwsA(isA<UnpackedTooLarge>()));
    expect(trackBytesWithoutBpm(bytes), isNotEmpty);
  });
}
