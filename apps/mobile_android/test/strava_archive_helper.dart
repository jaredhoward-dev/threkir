import 'dart:io';
import 'dart:typed_data';

import 'package:core_models/core_models.dart';

import '../lib/import_failures.dart';
import '../lib/strava_importer.dart';

/// Everything a Strava archive holds, read to the end. The app never holds it
/// all; a test that looks at one small archive can.
class WholeArchive {
  final List<Run> runs = [];
  final Map<String, Uint8List> heartRate = {};
  final Map<StravaLeftOutKind, int> leftOut = {};
  final ImportFailureLog failures = newImportFailureLog();
  int alreadyHere = 0;
  int photos = 0;
  int batches = 0;
}

Future<WholeArchive> readWholeArchive(
  File zip, {
  int startRow = 0,
  Set<String> knownIds = const {},
  List<RunEffort> efforts = const [],
}) async {
  final archive = await StravaArchive.open(zip,
      startRow: startRow, knownIds: knownIds, efforts: efforts);
  final out = WholeArchive();
  try {
    while (true) {
      final batch = await archive.next();
      if (batch == null) return out;
      out.batches++;
      out.runs.addAll(batch.runs);
      out.heartRate.addAll(batch.heartRate);
      batch.leftOut
          .forEach((k, n) => out.leftOut[k] = (out.leftOut[k] ?? 0) + n);
      out.failures.items.addAll(batch.failures);
      out.alreadyHere += batch.alreadyHere;
      out.photos += batch.photos;
    }
  } finally {
    await archive.close();
  }
}
