import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The id an archive photo is stored under: the same file on the same run
/// always gives the same one, on web and on the phone, so a photo either has
/// already added is not added twice. Mirrors web `strava_photo_id.ts`.
String stravaPhotoId(String runId, String archivePath) {
  final digest =
      sha256.convert(utf8.encode('$runId\n$archivePath')).bytes.sublist(0, 16);
  // Version 8 (caller-defined) and the RFC 9562 variant bits.
  digest[6] = (digest[6] & 0x0f) | 0x80;
  digest[8] = (digest[8] & 0x3f) | 0x80;
  final hex = [for (final b in digest) b.toRadixString(16).padLeft(2, '0')].join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
