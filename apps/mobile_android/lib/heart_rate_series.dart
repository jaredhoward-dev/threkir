import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// The heart-rate series as the server holds it: gzipped JSON, one
/// `{bpm, ts?}` per reading, the shape web's `saveRun` writes and
/// `ApiClient.fetchHrSeries` reads (decisions § 116).
Uint8List encodeHeartRateSeries(
        Iterable<({int bpm, DateTime? timestamp})> readings) =>
    Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode([
      for (final (:bpm, :timestamp) in readings)
        {
          'bpm': bpm,
          if (timestamp != null) 'ts': timestamp.toUtc().toIso8601String(),
        },
    ]))));
